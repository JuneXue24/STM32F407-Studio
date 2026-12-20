using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F407 事件驱动定时器外设（基本 / 通用16 / 通用32 / 高级控制定时器）：
    // - 时基：按下一次周期边界或比较翻转事件调度（避免逐 tick 轮询），支持 PSC/ARR/RCR 影子装载、
    //   EGR.UG + URS/UDIS 门控、中心对齐上下边界反转、OPM 单脉冲与 XYDRCC 动态改频无多余 UIF。
    // - 比较输出（PWM1/PWM2/Toggle/Force）：比较翻转同步驱动 Channel1..4 GPIO 并送入 XYDTrace。
    // - 输入捕获（IC1..IC4）：按边沿（上升/下降/双边）、ICxF 滤波门限与 ICxPSC 预分频锁存精确 CNT，
    //   置位 CCxIF/CCxOF（过捕获）并按 DIER.CCxIE 门控中断；读 CCRx 自动清除 CCxIF。
    // - 编码器模式（SMCR.SMS = 1/2/3）：仅接受 A/B 合法正交相位序列，区分方向变化 (CR1.DIR) 与 0<->ARR 回绕。
    public sealed class XYDTimer : IDoubleWordPeripheral, IWordPeripheral, IKnownSize, IGPIOReceiver
    {
        public XYDTimer(
            IMachine machine,
            int instance,
            ulong initialFrequency = 84000000,
            int widthBits = 16,
            bool hasDirection = true,
            bool hasCenterAligned = true,
            bool hasRcr = false,
            XYDTrace trace = null,
            int ch1TracePin = -1,
            int ch2TracePin = -1,
            int ch3TracePin = -1,
            int ch4TracePin = -1)
        {
            this.machine = machine;
            this.instance = instance;
            this.widthBits = widthBits == 32 ? 32 : 16;
            this.counterMask = this.widthBits == 32 ? 0xFFFFFFFFu : 0x0000FFFFu;
            this.hasDirection = hasDirection;
            this.hasCenterAligned = hasCenterAligned;
            this.hasRcr = hasRcr;
            this.frequency = initialFrequency > 0 ? initialFrequency : 16000000UL;
            this.trace = trace;
            this.channelTracePins = new int[] { ch1TracePin, ch2TracePin, ch3TracePin, ch4TracePin };

            IRQ = new GPIO();
            Channel1 = new GPIO();
            Channel2 = new GPIO();
            Channel3 = new GPIO();
            Channel4 = new GPIO();
            channelOutputs = new GPIO[] { Channel1, Channel2, Channel3, Channel4 };

            scheduleTimer = new LimitTimer(
                machine.ClockSource,
                this.frequency,
                this,
                $"xyd-tim{instance}",
                workMode: WorkMode.OneShot,
                eventEnabled: true);
            scheduleTimer.LimitReached += OnScheduledEvent;

            pulseTimer = new LimitTimer(
                machine.ClockSource,
                1000000UL,
                this,
                $"xyd-tim{instance}-icpulse",
                workMode: WorkMode.OneShot,
                eventEnabled: true);
            pulseTimer.LimitReached += OnInjectedPulseEnd;

            Reset();
        }

        public GPIO IRQ { get; }
        public GPIO Channel1 { get; }
        public GPIO Channel2 { get; }
        public GPIO Channel3 { get; }
        public GPIO Channel4 { get; }
        public long Size => 0x400;

        /// 供 XYDRCC 动态改频探测与写入：切频前锁存当前精确 CNT，切频后重排下一次事件，不产生额外 UIF。
        public ulong Frequency
        {
            get
            {
                lock(gate) { return frequency; }
            }
            set
            {
                if(value == 0) return;
                lock(gate)
                {
                    if(frequency == value) return;
                    if(IsInternalClockRunning)
                    {
                        SyncCounterFromElapsed();
                    }
                    frequency = value;
                    scheduleTimer.Frequency = value;
                    if(IsInternalClockRunning)
                    {
                        ArmNextEvent();
                    }
                }
            }
        }

        public void SetChannelTracePin(int channel, int tracePin)
        {
            if(channel < 1 || channel > 4) return;
            lock(gate)
            {
                channelTracePins[channel - 1] = tracePin;
                RefreshAllOutputChannels();
            }
        }

        public void OnGPIO(int number, bool value)
        {
            if(number < 0 || number > 3) return;
            lock(gate)
            {
                HandleExternalChannelEdge(number, value);
            }
        }

        public void InjectCaptureEdge(int channel, bool high)
        {
            if(channel < 1 || channel > 4) return;
            lock(gate)
            {
                HandleExternalChannelEdge(channel - 1, high);
            }
        }

        /// 注入一个可控的虚拟时间高电平脉冲（用于测试输入捕获、毛刺滤波与超声波回波）。
        public void InjectCapturePulseUS(int channel, int widthUS)
        {
            if(channel < 1 || channel > 4 || widthUS <= 0) return;
            lock(gate)
            {
                pulseTimer.Enabled = false;
                pendingPulseChannel = channel - 1;
                HandleExternalChannelEdge(pendingPulseChannel, true);
                pulseTimer.Frequency = 1000000UL;
                pulseTimer.Limit = (ulong)widthUS;
                pulseTimer.ResetValue();
                pulseTimer.Enabled = true;
            }
        }

        /// 向编码器接口注入 A/B 两位电平（遵循正交格雷码）。
        public void InjectEncoderState(bool aHigh, bool bHigh)
        {
            lock(gate)
            {
                bool prevA = inputLevels[0];
                bool prevB = inputLevels[1];
                if(prevA == aHigh && prevB == bHigh) return;
                if(prevA != aHigh && prevB != bHigh)
                {
                    // 同时双边跳变在正交编码器中属于非法相位跳变
                    inputLevels[0] = aHigh;
                    inputLevels[1] = bHigh;
                    if(IsEncoderMode && IsEnabled)
                    {
                        encoderIllegalTransitions++;
                    }
                    return;
                }
                if(prevA != aHigh) HandleExternalChannelEdge(0, aHigh);
                if(prevB != bHigh) HandleExternalChannelEdge(1, bHigh);
            }
        }

        public ushort ReadWord(long offset)
        {
            return (ushort)(ReadDoubleWord(offset) & 0xFFFFu);
        }

        public void WriteWord(long offset, ushort value)
        {
            WriteDoubleWord(offset, value);
        }

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                if(offset == OffsetCNT && IsInternalClockRunning)
                {
                    SyncCounterFromElapsed();
                }
                switch(offset)
                {
                    case OffsetCR1: return cr1;
                    case OffsetCR2: return cr2;
                    case OffsetSMCR: return smcr;
                    case OffsetDIER: return dier;
                    case OffsetSR: return sr;
                    case OffsetEGR: return 0u;
                    case OffsetCCMR1: return ccmr1;
                    case OffsetCCMR2: return ccmr2;
                    case OffsetCCER: return ccer;
                    case OffsetCNT: return cnt & counterMask;
                    case OffsetPSC: return psc;
                    case OffsetARR: return arr & counterMask;
                    case OffsetRCR: return hasRcr ? rcr : 0u;
                    case OffsetCCR1: return ReadCCR(0);
                    case OffsetCCR2: return ReadCCR(1);
                    case OffsetCCR3: return ReadCCR(2);
                    case OffsetCCR4: return ReadCCR(3);
                    case OffsetBDTR: return hasRcr ? bdtr : 0u;
                    default: return 0u;
                }
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return;
            lock(gate)
            {
                switch(offset)
                {
                    case OffsetCR1:
                        HandleCR1Write(value);
                        break;
                    case OffsetCR2:
                        cr2 = value & 0xFFFFu;
                        break;
                    case OffsetSMCR:
                        HandleSMCRWrite(value);
                        break;
                    case OffsetDIER:
                        dier = value & 0xFFFFu;
                        UpdateIRQLine();
                        break;
                    case OffsetSR:
                        // STM32 TIMx_SR: rc_w0（写 0 清除对应标志，写 1 不变）
                        sr &= (value & 0xFFFFu);
                        UpdateIRQLine();
                        break;
                    case OffsetEGR:
                        HandleEGRWrite(value);
                        break;
                    case OffsetCCMR1:
                        if(IsInternalClockRunning) SyncCounterFromElapsed();
                        ccmr1 = value & 0xFFFFu;
                        RefreshAllOutputChannels();
                        if(IsInternalClockRunning) ArmNextEvent();
                        break;
                    case OffsetCCMR2:
                        if(IsInternalClockRunning) SyncCounterFromElapsed();
                        ccmr2 = value & 0xFFFFu;
                        RefreshAllOutputChannels();
                        if(IsInternalClockRunning) ArmNextEvent();
                        break;
                    case OffsetCCER:
                        if(IsInternalClockRunning) SyncCounterFromElapsed();
                        ccer = value & 0xFFFFu;
                        RefreshAllOutputChannels();
                        if(IsInternalClockRunning) ArmNextEvent();
                        break;
                    case OffsetCNT:
                        if(IsInternalClockRunning) SyncCounterFromElapsed();
                        cnt = value & counterMask;
                        pscRemainder = 0;
                        RefreshAllOutputChannels();
                        if(IsInternalClockRunning) ArmNextEvent();
                        break;
                    case OffsetPSC:
                        // PSC 永远缓冲，仅在 UEV 或 UG 时装载至 pscShadow
                        psc = value & 0xFFFFu;
                        break;
                    case OffsetARR:
                        if(IsInternalClockRunning) SyncCounterFromElapsed();
                        arr = value & counterMask;
                        if(!IsARPE)
                        {
                            arrShadow = arr;
                            RefreshAllOutputChannels();
                            if(IsInternalClockRunning) ArmNextEvent();
                        }
                        break;
                    case OffsetRCR:
                        if(hasRcr)
                        {
                            rcr = value & 0xFFu;
                        }
                        break;
                    case OffsetCCR1: WriteCCR(0, value); break;
                    case OffsetCCR2: WriteCCR(1, value); break;
                    case OffsetCCR3: WriteCCR(2, value); break;
                    case OffsetCCR4: WriteCCR(3, value); break;
                    case OffsetBDTR:
                        if(hasRcr)
                        {
                            bdtr = value & 0xFFFFu;
                            RefreshAllOutputChannels();
                        }
                        break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                scheduleTimer.Enabled = false;
                pulseTimer.Enabled = false;
                pendingPulseChannel = -1;
                cr1 = cr2 = smcr = dier = sr = 0u;
                ccmr1 = ccmr2 = ccer = 0u;
                bdtr = 0u;
                for(int i = 0; i < 4; i++)
                {
                    ccr[i] = 0u;
                    ccrShadow[i] = 0u;
                    outputLevels[i] = false;
                    inputLevels[i] = false;
                    lastInputEdgeNs[i] = -1L;
                    icPrescaleCounter[i] = 0;
                    captureCounts[i] = 0;
                    overcaptureCounts[i] = 0;
                    filterRejectCounts[i] = 0;
                    compareMatches[i] = 0;
                    channelOutputs[i].Set(false);
                }
                cnt = 0u;
                psc = pscShadow = 0u;
                arr = arrShadow = counterMask;
                rcr = rcrShadow = repCounter = 0u;
                pscRemainder = 0UL;
                effectiveDirDown = false;
                nextEventIsCompare = false;
                nextCompareTarget = 0u;
                updateEvents = irqRaised = centerTopHits = centerBottomHits = ugEvents = 0;
                encoderSteps = encoderWraps = encoderIllegalTransitions = 0;
                IRQ.Set(false);
            }
        }

        /// 保持与 v0.24.0 完全一致的 25 字段时基快照。
        public string Snapshot()
        {
            lock(gate)
            {
                if(IsInternalClockRunning) SyncCounterFromElapsed();
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "TIM_{0} {1} {2} {3} {4} {5} {6} {7} {8} {9} {10} {11:X8} {12:X4} {13:X4} {14:X8} {15:X8} {16:X2} {17:X2} {18:X4} {19:X4} {20} {21} {22} {23} {24}",
                    instance, widthBits, frequency,
                    IsEnabled ? 1 : 0,
                    IsARPE ? 1 : 0,
                    IsURS ? 1 : 0,
                    IsUDIS ? 1 : 0,
                    IsOPM ? 1 : 0,
                    CmsMode,
                    IsDirDown ? 1 : 0,
                    effectiveDirDown ? 1 : 0,
                    cnt & counterMask,
                    psc, pscShadow,
                    arr & counterMask, arrShadow & counterMask,
                    rcr, rcrShadow,
                    sr, dier,
                    updateEvents, irqRaised, centerTopHits, centerBottomHits, ugEvents
                );
            }
        }

        /// v0.24.1 通道与编码器快照：
        /// `TIMCH_<inst> <sms> <encDir> <encSteps> <encWraps> <encIllegal>|<ch1>;<ch2>;<ch3>;<ch4>`
        /// 每通道格式：`ch,ccxs,ocm,enabled,outLevel,ccrHex,ccrShadowHex,captures,overcaptures,filterRejects,compareMatches`
        public string ChannelSnapshot()
        {
            lock(gate)
            {
                if(IsInternalClockRunning) SyncCounterFromElapsed();
                var parts = new string[4];
                for(int i = 0; i < 4; i++)
                {
                    int ccxs = GetCCxS(i);
                    int ocm = ccxs == 0 ? GetOCxM(i) : 0;
                    int en = IsChannelEnabled(i) ? 1 : 0;
                    int lvl = outputLevels[i] ? 1 : 0;
                    parts[i] = string.Format(
                        CultureInfo.InvariantCulture,
                        "{0},{1},{2},{3},{4},{5:X8},{6:X8},{7},{8},{9},{10}",
                        i + 1, ccxs, ocm, en, lvl,
                        ccr[i] & counterMask, ccrShadow[i] & counterMask,
                        captureCounts[i], overcaptureCounts[i], filterRejectCounts[i], compareMatches[i]);
                }
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "TIMCH_{0} {1} {2} {3} {4} {5}|{6}",
                    instance,
                    EncoderSmsMode,
                    IsDirDown ? 1 : 0,
                    encoderSteps,
                    encoderWraps,
                    encoderIllegalTransitions,
                    string.Join(";", parts));
            }
        }

        private bool IsEnabled => (cr1 & BitCEN) != 0;
        private bool IsUDIS => (cr1 & BitUDIS) != 0;
        private bool IsURS => (cr1 & BitURS) != 0;
        private bool IsOPM => (cr1 & BitOPM) != 0;
        private bool IsDirDown => hasDirection && (cr1 & BitDIR) != 0;
        private int CmsMode => hasCenterAligned ? (int)((cr1 >> 5) & 0x3u) : 0;
        private bool IsARPE => (cr1 & BitARPE) != 0;
        private int EncoderSmsMode => (int)(smcr & 0x7u);
        private bool IsEncoderMode => EncoderSmsMode >= 1 && EncoderSmsMode <= 3;
        private bool IsInternalClockRunning => IsEnabled && !IsEncoderMode;

        private int GetCCxS(int ch)
        {
            uint reg = ch < 2 ? ccmr1 : ccmr2;
            int shift = (ch & 1) * 8;
            return (int)((reg >> shift) & 0x3u);
        }

        private bool IsOCxPE(int ch)
        {
            uint reg = ch < 2 ? ccmr1 : ccmr2;
            int shift = (ch & 1) * 8;
            return ((reg >> (shift + 3)) & 1u) != 0;
        }

        private int GetOCxM(int ch)
        {
            uint reg = ch < 2 ? ccmr1 : ccmr2;
            int shift = (ch & 1) * 8;
            return (int)((reg >> (shift + 4)) & 0x7u);
        }

        private int GetICxPSC(int ch)
        {
            uint reg = ch < 2 ? ccmr1 : ccmr2;
            int shift = (ch & 1) * 8;
            return (int)((reg >> (shift + 2)) & 0x3u);
        }

        private int GetICxF(int ch)
        {
            uint reg = ch < 2 ? ccmr1 : ccmr2;
            int shift = (ch & 1) * 8;
            return (int)((reg >> (shift + 4)) & 0xFu);
        }

        private bool IsChannelEnabled(int ch) => ((ccer >> (ch * 4)) & 1u) != 0;
        private bool IsChannelPolarityInverted(int ch) => ((ccer >> (ch * 4 + 1)) & 1u) != 0;
        private bool IsChannelNPolarity(int ch) => ((ccer >> (ch * 4 + 3)) & 1u) != 0;

        private uint ReadCCR(int ch)
        {
            uint val = ccr[ch] & counterMask;
            if(GetCCxS(ch) != 0)
            {
                // 输入捕获模式读 CCRx 自动清除 CCxIF
                uint ccifBit = 1u << (1 + ch);
                if((sr & ccifBit) != 0)
                {
                    sr &= ~ccifBit;
                    UpdateIRQLine();
                }
            }
            return val;
        }

        private void WriteCCR(int ch, uint value)
        {
            if(IsInternalClockRunning) SyncCounterFromElapsed();
            uint masked = value & counterMask;
            ccr[ch] = masked;
            if(!IsOCxPE(ch))
            {
                ccrShadow[ch] = masked;
                RefreshAllOutputChannels();
                if(IsInternalClockRunning) ArmNextEvent();
            }
        }

        private void HandleCR1Write(uint raw)
        {
            bool wasRunning = IsInternalClockRunning;
            if(wasRunning) SyncCounterFromElapsed();

            uint mask = BitCEN | BitUDIS | BitURS | BitOPM | BitARPE | (3u << 8);
            if(hasDirection) mask |= BitDIR;
            if(hasCenterAligned) mask |= (3u << 5);
            cr1 = raw & mask;

            if(CmsMode == 0)
            {
                effectiveDirDown = IsDirDown;
            }
            else if(!wasRunning && IsInternalClockRunning)
            {
                effectiveDirDown = false;
            }

            RefreshAllOutputChannels();
            if(IsInternalClockRunning)
            {
                ArmNextEvent();
            }
            else
            {
                scheduleTimer.Enabled = false;
            }
        }

        private void HandleSMCRWrite(uint raw)
        {
            if(IsInternalClockRunning) SyncCounterFromElapsed();
            smcr = raw & 0xFFFFu;
            if(IsEncoderMode)
            {
                scheduleTimer.Enabled = false;
            }
            else if(IsEnabled)
            {
                ArmNextEvent();
            }
        }

        private void HandleEGRWrite(uint value)
        {
            if((value & 1u) != 0)
            {
                TriggerUpdateGeneration();
            }
            // 软件捕获/比较事件 CC1G..CC4G (位 1..4)
            for(int ch = 0; ch < 4; ch++)
            {
                if((value & (1u << (1 + ch))) == 0) continue;
                if(GetCCxS(ch) != 0)
                {
                    if(IsInternalClockRunning) SyncCounterFromElapsed();
                    LatchCapture(ch);
                }
                else
                {
                    sr |= (1u << (1 + ch));
                    compareMatches[ch]++;
                    UpdateIRQLine();
                }
            }
        }

        private void TriggerUpdateGeneration()
        {
            if(IsInternalClockRunning) SyncCounterFromElapsed();
            ugEvents++;
            pscShadow = psc;
            arrShadow = arr & counterMask;
            for(int i = 0; i < 4; i++)
            {
                if(GetCCxS(i) == 0) ccrShadow[i] = ccr[i] & counterMask;
            }
            if(hasRcr)
            {
                rcrShadow = rcr;
                repCounter = rcrShadow;
            }
            pscRemainder = 0UL;
            if(CmsMode != 0)
            {
                effectiveDirDown = false;
                cnt = 0u;
            }
            else
            {
                effectiveDirDown = IsDirDown;
                cnt = effectiveDirDown ? arrShadow : 0u;
            }

            if(!IsUDIS && !IsURS)
            {
                sr |= 1u;
                updateEvents++;
                UpdateIRQLine();
            }

            RefreshAllOutputChannels();
            if(IsInternalClockRunning)
            {
                ArmNextEvent();
            }
        }

        private void OnInjectedPulseEnd()
        {
            lock(gate)
            {
                if(pendingPulseChannel >= 0 && pendingPulseChannel < 4)
                {
                    int ch = pendingPulseChannel;
                    pendingPulseChannel = -1;
                    HandleExternalChannelEdge(ch, false);
                }
            }
        }

        private void HandleExternalChannelEdge(int inputPinIndex, bool high)
        {
            bool previous = inputLevels[inputPinIndex];
            if(previous == high) return;

            long nowNs = CurrentTimeNs();
            long prevNs = lastInputEdgeNs[inputPinIndex];
            inputLevels[inputPinIndex] = high;
            lastInputEdgeNs[inputPinIndex] = nowNs;

            // 编码器模式仅处理 TI1 (0) 和 TI2 (1)
            if(IsEncoderMode && IsEnabled && (inputPinIndex == 0 || inputPinIndex == 1))
            {
                ProcessEncoderTransition(inputPinIndex, previous, high);
                return;
            }

            // 输入捕获：支持直接映射 (CCxS=1) 与交叉映射 (CCxS=2: CH1<->TI2, CH2<->TI1, CH3<->TI4, CH4<->TI3)
            for(int ch = 0; ch < 4; ch++)
            {
                int ccxs = GetCCxS(ch);
                if(ccxs != 1 && ccxs != 2) continue;
                int mappedInput = ccxs == 1 ? ch : (ch ^ 1);
                if(mappedInput != inputPinIndex) continue;
                if(!IsChannelEnabled(ch)) continue;

                // 数字滤波门限：ICxF > 0 时过滤短于最小窗口的毛刺脉冲
                int icf = GetICxF(ch);
                if(icf > 0 && prevNs >= 0)
                {
                    long minPulseNs = FilterWindowNs(icf);
                    if(nowNs - prevNs < minPulseNs)
                    {
                        filterRejectCounts[ch]++;
                        continue;
                    }
                }

                bool rising = !previous && high;
                bool falling = previous && !high;
                bool p = IsChannelPolarityInverted(ch);
                bool np = IsChannelNPolarity(ch);
                bool edgeMatched = (!p && !np && rising)
                    || (p && !np && falling)
                    || (p && np && (rising || falling));
                if(!edgeMatched) continue;

                // 输入预分频 ICxPSC: 0=/1, 1=/2, 2=/4, 3=/8
                int prescale = 1 << GetICxPSC(ch);
                icPrescaleCounter[ch]++;
                if(icPrescaleCounter[ch] < prescale) continue;
                icPrescaleCounter[ch] = 0;

                if(IsInternalClockRunning) SyncCounterFromElapsed();
                LatchCapture(ch);
            }
        }

        private long FilterWindowNs(int icf)
        {
            // 按 RM0090 ICxF 编码估算数字滤波最小脉冲宽度（ns）：基于 fTIM 采样周期 * 滤波深度
            ulong f = frequency > 0 ? frequency : 16000000UL;
            int samples;
            switch(icf)
            {
                case 1: samples = 2; break;
                case 2: samples = 4; break;
                case 3: samples = 8; break;
                case 4: samples = 12; break;
                case 5: samples = 16; break;
                case 6: samples = 24; break;
                case 7: samples = 32; break;
                case 8: samples = 48; break;
                case 9: samples = 64; break;
                case 10: samples = 96; break;
                case 11: samples = 128; break;
                case 12: samples = 160; break;
                case 13: samples = 192; break;
                case 14: samples = 256; break;
                default: samples = 320; break;
            }
            return (long)Math.Max(1UL, (ulong)samples * 1000000000UL / f);
        }

        private void LatchCapture(int ch)
        {
            uint ccifBit = 1u << (1 + ch);
            uint ccofBit = 1u << (9 + ch);
            if((sr & ccifBit) != 0)
            {
                sr |= ccofBit;
                overcaptureCounts[ch]++;
            }
            ccr[ch] = cnt & counterMask;
            ccrShadow[ch] = ccr[ch];
            sr |= ccifBit;
            captureCounts[ch]++;
            UpdateIRQLine();
        }

        private void ProcessEncoderTransition(int changedPin, bool previousPinLevel, bool newPinLevel)
        {
            int sms = EncoderSmsMode;
            if(sms == 1 && changedPin != 0) return;
            if(sms == 2 && changedPin != 1) return;

            bool a = inputLevels[0];
            bool b = inputLevels[1];
            bool prevA = changedPin == 0 ? previousPinLevel : a;
            bool prevB = changedPin == 1 ? previousPinLevel : b;

            // 结合 CC1P / CC2P 极性反转
            if(IsChannelPolarityInverted(0)) { a = !a; prevA = !prevA; }
            if(IsChannelPolarityInverted(1)) { b = !b; prevB = !prevB; }

            int prevState = (prevA ? 2 : 0) | (prevB ? 1 : 0);
            int nextState = (a ? 2 : 0) | (b ? 1 : 0);
            int delta = QuadratureStep(prevState, nextState);
            if(delta == 0)
            {
                encoderIllegalTransitions++;
                return;
            }

            encoderSteps++;
            if(delta > 0)
            {
                // 向上递增，DIR=0
                if(hasDirection) cr1 &= ~BitDIR;
                effectiveDirDown = false;
                if(arrShadow > 0 && cnt >= arrShadow)
                {
                    cnt = 0u;
                    encoderWraps++;
                    if(!IsUDIS)
                    {
                        sr |= 1u;
                        updateEvents++;
                        UpdateIRQLine();
                    }
                }
                else
                {
                    cnt = (cnt + 1u) & counterMask;
                }
            }
            else
            {
                // 向下递减，DIR=1
                if(hasDirection) cr1 |= BitDIR;
                effectiveDirDown = true;
                if(cnt == 0u)
                {
                    cnt = arrShadow & counterMask;
                    encoderWraps++;
                    if(!IsUDIS)
                    {
                        sr |= 1u;
                        updateEvents++;
                        UpdateIRQLine();
                    }
                }
                else
                {
                    cnt = (cnt - 1u) & counterMask;
                }
            }
        }

        private static int QuadratureStep(int prev, int next)
        {
            // 合法格雷码正序: 00(0) -> 10(2) -> 11(3) -> 01(1) -> 00(0) (+1)
            // 反序:           00(0) -> 01(1) -> 11(3) -> 10(2) -> 00(0) (-1)
            switch((prev << 2) | next)
            {
                case (0 << 2) | 2:
                case (2 << 2) | 3:
                case (3 << 2) | 1:
                case (1 << 2) | 0:
                    return +1;
                case (0 << 2) | 1:
                case (1 << 2) | 3:
                case (3 << 2) | 2:
                case (2 << 2) | 0:
                    return -1;
                default:
                    return 0;
            }
        }

        private void SyncCounterFromElapsed()
        {
            if(!scheduleTimer.Enabled) return;
            ulong limit = scheduleTimer.Limit;
            ulong remaining = scheduleTimer.Value;
            ulong elapsedClocks = limit >= remaining ? (limit - remaining) : 0UL;
            if(elapsedClocks == 0UL) return;

            ulong divisor = (ulong)pscShadow + 1UL;
            ulong total = pscRemainder + elapsedClocks;
            ulong ticks = total / divisor;
            pscRemainder = total % divisor;

            if(ticks > 0)
            {
                if(CmsMode != 0)
                {
                    if(!effectiveDirDown)
                    {
                        ulong next = (ulong)cnt + ticks;
                        cnt = (uint)Math.Min(next, (ulong)arrShadow);
                    }
                    else
                    {
                        cnt = ticks >= cnt ? 0u : (uint)(cnt - ticks);
                    }
                }
                else if(!effectiveDirDown)
                {
                    cnt = (uint)(((ulong)cnt + ticks) & counterMask);
                }
                else
                {
                    cnt = ticks >= cnt ? 0u : (uint)(cnt - ticks);
                }
            }

            ArmNextEvent();
        }

        private void ArmNextEvent()
        {
            scheduleTimer.Enabled = false;
            nextEventIsCompare = false;
            if(!IsInternalClockRunning || arrShadow == 0u) return;

            ulong ticksToBoundary;
            if(CmsMode != 0)
            {
                if(!effectiveDirDown)
                {
                    ticksToBoundary = cnt < arrShadow ? (ulong)(arrShadow - cnt) : 1UL;
                }
                else
                {
                    ticksToBoundary = cnt > 0u ? (ulong)cnt : 1UL;
                }
            }
            else if(!effectiveDirDown)
            {
                ticksToBoundary = cnt <= arrShadow
                    ? (ulong)arrShadow - (ulong)cnt + 1UL
                    : (ulong)counterMask - (ulong)cnt + 1UL;
            }
            else
            {
                ticksToBoundary = cnt == 0u ? (ulong)arrShadow + 1UL : (ulong)cnt;
            }

            // 查找最近的有效比较输出翻转点（严格在当前 CNT 与下一边界之间，避免逐 tick 轮询）
            ulong bestTicks = ticksToBoundary;
            uint bestCompareTarget = 0u;
            bool foundCompare = false;

            for(int ch = 0; ch < 4; ch++)
            {
                if(GetCCxS(ch) != 0 || !IsChannelEnabled(ch)) continue;
                int ocm = GetOCxM(ch);
                if(ocm != 6 && ocm != 7 && ocm != 3) continue;
                uint target = ccrShadow[ch] & counterMask;
                if(target == 0u || target > arrShadow) continue;

                ulong delta;
                if(!effectiveDirDown)
                {
                    if(target > cnt && (ulong)(target - cnt) < ticksToBoundary)
                    {
                        delta = (ulong)(target - cnt);
                    }
                    else continue;
                }
                else
                {
                    if(target < cnt && (ulong)(cnt - target) < ticksToBoundary)
                    {
                        delta = (ulong)(cnt - target);
                    }
                    else continue;
                }

                if(delta > 0UL && delta < bestTicks)
                {
                    bestTicks = delta;
                    bestCompareTarget = target;
                    foundCompare = true;
                }
            }

            nextEventIsCompare = foundCompare;
            nextCompareTarget = bestCompareTarget;

            ulong divisor = (ulong)pscShadow + 1UL;
            ulong clocks = bestTicks * divisor;
            if(clocks > pscRemainder) clocks -= pscRemainder;
            else clocks = 1UL;

            scheduleTimer.Frequency = frequency;
            scheduleTimer.Limit = clocks > 0UL ? clocks : 1UL;
            scheduleTimer.ResetValue();
            scheduleTimer.Enabled = true;
        }

        private void OnScheduledEvent()
        {
            lock(gate)
            {
                if(!IsInternalClockRunning) return;
                pscRemainder = 0UL;

                if(nextEventIsCompare)
                {
                    cnt = nextCompareTarget;
                    for(int ch = 0; ch < 4; ch++)
                    {
                        if(GetCCxS(ch) != 0 || !IsChannelEnabled(ch)) continue;
                        if((ccrShadow[ch] & counterMask) == cnt)
                        {
                            sr |= (1u << (1 + ch));
                            compareMatches[ch]++;
                        }
                    }
                    RefreshAllOutputChannels();
                    UpdateIRQLine();
                    ArmNextEvent();
                    return;
                }

                // 到达周期边界
                if(CmsMode != 0)
                {
                    if(!effectiveDirDown)
                    {
                        cnt = arrShadow;
                        centerTopHits++;
                        effectiveDirDown = true;
                    }
                    else
                    {
                        cnt = 0u;
                        centerBottomHits++;
                        effectiveDirDown = false;
                    }
                }
                else if(!effectiveDirDown)
                {
                    cnt = 0u;
                }
                else
                {
                    cnt = arrShadow;
                }

                bool emitUpdate = true;
                if(hasRcr)
                {
                    if(repCounter > 0u)
                    {
                        repCounter--;
                        emitUpdate = false;
                    }
                    else
                    {
                        repCounter = rcrShadow;
                    }
                }

                if(emitUpdate && !IsUDIS)
                {
                    pscShadow = psc;
                    arrShadow = arr & counterMask;
                    for(int i = 0; i < 4; i++)
                    {
                        if(GetCCxS(i) == 0) ccrShadow[i] = ccr[i] & counterMask;
                    }
                    if(hasRcr)
                    {
                        rcrShadow = rcr;
                        repCounter = rcrShadow;
                    }
                    if(CmsMode == 0 && effectiveDirDown)
                    {
                        cnt = arrShadow;
                    }
                    sr |= 1u;
                    updateEvents++;
                    UpdateIRQLine();

                    if(IsOPM)
                    {
                        cr1 &= ~BitCEN;
                        scheduleTimer.Enabled = false;
                        RefreshAllOutputChannels();
                        return;
                    }
                }

                RefreshAllOutputChannels();
                ArmNextEvent();
            }
        }

        private void RefreshAllOutputChannels()
        {
            bool moeOk = !hasRcr || ((bdtr & (1u << 15)) != 0);
            for(int ch = 0; ch < 4; ch++)
            {
                if(GetCCxS(ch) != 0) continue;
                bool active = IsChannelEnabled(ch) && moeOk;
                bool level = false;
                if(active)
                {
                    int ocm = GetOCxM(ch);
                    uint cmp = ccrShadow[ch] & counterMask;
                    bool rawHigh;
                    switch(ocm)
                    {
                        case 4: rawHigh = false; break; // Force inactive
                        case 5: rawHigh = true; break;  // Force active
                        case 6: // PWM mode 1: active while CNT < CCR (up) or CNT <= CCR (down)
                            rawHigh = effectiveDirDown ? (cnt <= cmp && cmp > 0u) : (cnt < cmp);
                            break;
                        case 7: // PWM mode 2: inactive while CNT < CCR
                            rawHigh = effectiveDirDown ? (cnt > cmp) : (cnt >= cmp);
                            break;
                        case 3: // Toggle
                            rawHigh = outputLevels[ch] ^ (cnt == cmp);
                            break;
                        default:
                            rawHigh = outputLevels[ch];
                            break;
                    }
                    level = IsChannelPolarityInverted(ch) ? !rawHigh : rawHigh;
                }
                if(outputLevels[ch] != level)
                {
                    outputLevels[ch] = level;
                    channelOutputs[ch].Set(level);
                    int pin = channelTracePins[ch];
                    if(trace != null && pin >= 0 && pin < 128)
                    {
                        trace.OnGPIO(pin, level);
                    }
                }
            }
        }

        private void UpdateIRQLine()
        {
            uint enabledFlags = (sr & 0x1Fu) & (dier & 0x1Fu);
            bool assert = enabledFlags != 0u;
            if(assert && !IRQ.IsSet)
            {
                irqRaised++;
            }
            IRQ.Set(assert);
        }

        private long CurrentTimeNs()
        {
            return (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
        }

        private const long OffsetCR1 = 0x00;
        private const long OffsetCR2 = 0x04;
        private const long OffsetSMCR = 0x08;
        private const long OffsetDIER = 0x0C;
        private const long OffsetSR = 0x10;
        private const long OffsetEGR = 0x14;
        private const long OffsetCCMR1 = 0x18;
        private const long OffsetCCMR2 = 0x1C;
        private const long OffsetCCER = 0x20;
        private const long OffsetCNT = 0x24;
        private const long OffsetPSC = 0x28;
        private const long OffsetARR = 0x2C;
        private const long OffsetRCR = 0x30;
        private const long OffsetCCR1 = 0x34;
        private const long OffsetCCR2 = 0x38;
        private const long OffsetCCR3 = 0x3C;
        private const long OffsetCCR4 = 0x40;
        private const long OffsetBDTR = 0x44;

        private const uint BitCEN = 1u << 0;
        private const uint BitUDIS = 1u << 1;
        private const uint BitURS = 1u << 2;
        private const uint BitOPM = 1u << 3;
        private const uint BitDIR = 1u << 4;
        private const uint BitARPE = 1u << 7;

        private readonly IMachine machine;
        private readonly int instance;
        private readonly int widthBits;
        private readonly uint counterMask;
        private readonly bool hasDirection;
        private readonly bool hasCenterAligned;
        private readonly bool hasRcr;
        private readonly XYDTrace trace;
        private readonly int[] channelTracePins;
        private readonly GPIO[] channelOutputs;
        private readonly LimitTimer scheduleTimer;
        private readonly LimitTimer pulseTimer;
        private readonly object gate = new object();

        private ulong frequency;
        private uint cr1, cr2, smcr, dier, sr;
        private uint ccmr1, ccmr2, ccer, bdtr;
        private readonly uint[] ccr = new uint[4];
        private readonly uint[] ccrShadow = new uint[4];
        private readonly bool[] outputLevels = new bool[4];
        private readonly bool[] inputLevels = new bool[4];
        private readonly long[] lastInputEdgeNs = new long[4];
        private readonly int[] icPrescaleCounter = new int[4];
        private readonly int[] captureCounts = new int[4];
        private readonly int[] overcaptureCounts = new int[4];
        private readonly int[] filterRejectCounts = new int[4];
        private readonly int[] compareMatches = new int[4];

        private uint cnt, psc, pscShadow, arr, arrShadow, rcr, rcrShadow, repCounter;
        private ulong pscRemainder;
        private bool effectiveDirDown;
        private bool nextEventIsCompare;
        private uint nextCompareTarget;
        private int pendingPulseChannel = -1;
        private int updateEvents, irqRaised, centerTopHits, centerBottomHits, ugEvents;
        private int encoderSteps, encoderWraps, encoderIllegalTransitions;
    }
}
