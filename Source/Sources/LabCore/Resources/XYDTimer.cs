using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F407 事件驱动定时器时基外设（支持基本/通用16/通用32/高级控制定时器）。
    // 按下一次溢出/边界事件调度（避免逐 tick 轮询），支持 PSC/ARR/RCR 影子装载、
    // EGR.UG + URS/UDIS 门控、中心对齐上下边界反转、OPM 单脉冲与 XYDRCC 动态改频无多余 UIF。
    public sealed class XYDTimer : IDoubleWordPeripheral, IWordPeripheral, IKnownSize
    {
        public XYDTimer(
            IMachine machine,
            int instance,
            ulong initialFrequency = 84000000,
            int widthBits = 16,
            bool hasDirection = true,
            bool hasCenterAligned = true,
            bool hasRcr = false)
        {
            this.machine = machine;
            this.instance = instance;
            this.widthBits = widthBits == 32 ? 32 : 16;
            this.counterMask = this.widthBits == 32 ? 0xFFFFFFFFu : 0x0000FFFFu;
            this.hasDirection = hasDirection;
            this.hasCenterAligned = hasCenterAligned;
            this.hasRcr = hasRcr;
            this.frequency = initialFrequency > 0 ? initialFrequency : 16000000UL;

            IRQ = new GPIO();
            scheduleTimer = new LimitTimer(
                machine.ClockSource,
                this.frequency,
                this,
                $"xyd-tim{instance}",
                workMode: WorkMode.OneShot,
                eventEnabled: true);
            scheduleTimer.LimitReached += OnBoundaryReached;

            Reset();
        }

        public GPIO IRQ { get; }
        public long Size => 0x400;

        /// 供 XYDRCC 动态改频探测与写入：切频前锁存当前精确 CNT，切频后重排下一次边界，不产生额外 UIF。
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
                    if(IsEnabled)
                    {
                        SyncCounterFromElapsed();
                    }
                    frequency = value;
                    scheduleTimer.Frequency = value;
                    if(IsEnabled)
                    {
                        ArmNextBoundary();
                    }
                }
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
                if(offset == OffsetCNT && IsEnabled)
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
                    case OffsetCCR1: return ccr1 & counterMask;
                    case OffsetCCR2: return ccr2 & counterMask;
                    case OffsetCCR3: return ccr3 & counterMask;
                    case OffsetCCR4: return ccr4 & counterMask;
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
                        smcr = value & 0xFFFFu;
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
                        if((value & 1u) != 0)
                        {
                            TriggerUpdateGeneration();
                        }
                        break;
                    case OffsetCCMR1:
                        ccmr1 = value & 0xFFFFu;
                        break;
                    case OffsetCCMR2:
                        ccmr2 = value & 0xFFFFu;
                        break;
                    case OffsetCCER:
                        ccer = value & 0xFFFFu;
                        break;
                    case OffsetCNT:
                        if(IsEnabled) SyncCounterFromElapsed();
                        cnt = value & counterMask;
                        pscRemainder = 0;
                        if(IsEnabled) ArmNextBoundary();
                        break;
                    case OffsetPSC:
                        // PSC 永远缓冲，仅在 UEV 或 UG 时装载至 pscShadow
                        psc = value & 0xFFFFu;
                        break;
                    case OffsetARR:
                        if(IsEnabled) SyncCounterFromElapsed();
                        arr = value & counterMask;
                        if(!IsARPE)
                        {
                            arrShadow = arr;
                            if(IsEnabled) ArmNextBoundary();
                        }
                        break;
                    case OffsetRCR:
                        if(hasRcr)
                        {
                            rcr = value & 0xFFu;
                        }
                        break;
                    case OffsetCCR1: ccr1 = value & counterMask; break;
                    case OffsetCCR2: ccr2 = value & counterMask; break;
                    case OffsetCCR3: ccr3 = value & counterMask; break;
                    case OffsetCCR4: ccr4 = value & counterMask; break;
                    case OffsetBDTR:
                        if(hasRcr) bdtr = value & 0xFFFFu;
                        break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                scheduleTimer.Enabled = false;
                cr1 = cr2 = smcr = dier = sr = 0u;
                ccmr1 = ccmr2 = ccer = 0u;
                ccr1 = ccr2 = ccr3 = ccr4 = bdtr = 0u;
                cnt = 0u;
                psc = pscShadow = 0u;
                arr = arrShadow = counterMask;
                rcr = rcrShadow = repCounter = 0u;
                pscRemainder = 0UL;
                effectiveDirDown = false;
                updateEvents = irqRaised = centerTopHits = centerBottomHits = ugEvents = 0;
                IRQ.Set(false);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                if(IsEnabled) SyncCounterFromElapsed();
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

        private bool IsEnabled => (cr1 & BitCEN) != 0;
        private bool IsUDIS => (cr1 & BitUDIS) != 0;
        private bool IsURS => (cr1 & BitURS) != 0;
        private bool IsOPM => (cr1 & BitOPM) != 0;
        private bool IsDirDown => hasDirection && (cr1 & BitDIR) != 0;
        private int CmsMode => hasCenterAligned ? (int)((cr1 >> 5) & 0x3u) : 0;
        private bool IsARPE => (cr1 & BitARPE) != 0;

        private void HandleCR1Write(uint raw)
        {
            bool wasEnabled = IsEnabled;
            if(wasEnabled) SyncCounterFromElapsed();

            uint mask = BitCEN | BitUDIS | BitURS | BitOPM | BitARPE | (3u << 8);
            if(hasDirection) mask |= BitDIR;
            if(hasCenterAligned) mask |= (3u << 5);
            cr1 = raw & mask;

            if(CmsMode == 0)
            {
                effectiveDirDown = IsDirDown;
            }
            else if(!wasEnabled && IsEnabled)
            {
                // 中心对齐模式启动时，硬件总是先从向上计数方向开始
                effectiveDirDown = false;
            }

            if(IsEnabled)
            {
                ArmNextBoundary();
            }
            else
            {
                scheduleTimer.Enabled = false;
            }
        }

        private void TriggerUpdateGeneration()
        {
            if(IsEnabled) SyncCounterFromElapsed();
            ugEvents++;
            pscShadow = psc;
            arrShadow = arr & counterMask;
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

            if(IsEnabled)
            {
                ArmNextBoundary();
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

            // 重新对齐剩余定时，避免下次读取重复累加
            ArmNextBoundary();
        }

        private void ArmNextBoundary()
        {
            scheduleTimer.Enabled = false;
            if(!IsEnabled || arrShadow == 0u) return;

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

            ulong divisor = (ulong)pscShadow + 1UL;
            ulong clocks = ticksToBoundary * divisor;
            if(clocks > pscRemainder) clocks -= pscRemainder;
            else clocks = 1UL;

            scheduleTimer.Frequency = frequency;
            scheduleTimer.Limit = clocks > 0UL ? clocks : 1UL;
            scheduleTimer.ResetValue();
            scheduleTimer.Enabled = true;
        }

        private void OnBoundaryReached()
        {
            lock(gate)
            {
                if(!IsEnabled) return;
                pscRemainder = 0UL;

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
                        return;
                    }
                }

                ArmNextBoundary();
            }
        }

        private void UpdateIRQLine()
        {
            bool assert = (sr & 1u) != 0u && (dier & 1u) != 0u;
            if(assert && !IRQ.IsSet)
            {
                irqRaised++;
            }
            IRQ.Set(assert);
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
        private readonly LimitTimer scheduleTimer;
        private readonly object gate = new object();

        private ulong frequency;
        private uint cr1, cr2, smcr, dier, sr;
        private uint ccmr1, ccmr2, ccer;
        private uint ccr1, ccr2, ccr3, ccr4, bdtr;
        private uint cnt, psc, pscShadow, arr, arrShadow, rcr, rcrShadow, repCounter;
        private ulong pscRemainder;
        private bool effectiveDirDown;
        private int updateEvents, irqRaised, centerTopHits, centerBottomHits, ugEvents;
    }
}
