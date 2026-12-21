using System;
using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F103C8T6 RCC 时钟树与 PLL 外设模型（RM0008 7.3, 0x40021000）。
    // 复位默认 HSI 8 MHz（完全兼容仅写 APB2ENR 的 mini103.S），支持 HSE 8 MHz 起振、
    // PLL 2×–16× 锁定（典型 HSE 8 MHz × 9 = 72 MHz）、SW->SWS 异步切换，以及
    // 动态更新挂载的 USART1..3 与 TIM1..4 时钟频率。
    public sealed class XYDF103RCC : IDoubleWordPeripheral, IKnownSize
    {
        public XYDF103RCC(IMachine machine, uint hseFrequency = 8000000, bool dynamicClock = true)
        {
            this.machine = machine;
            this.hseHz = hseFrequency > 0 ? hseFrequency : 8000000u;
            this.dynamicClock = dynamicClock;

            hseTimer = new LimitTimer(machine.ClockSource, 1000000UL, this, "f103-rcc-hse",
                workMode: WorkMode.OneShot, eventEnabled: true);
            hseTimer.LimitReached += OnHseReady;

            pllTimer = new LimitTimer(machine.ClockSource, 1000000UL, this, "f103-rcc-pll",
                workMode: WorkMode.OneShot, eventEnabled: true);
            pllTimer.LimitReached += OnPllReady;

            switchTimer = new LimitTimer(machine.ClockSource, 1000000UL, this, "f103-rcc-sw",
                workMode: WorkMode.OneShot, eventEnabled: true);
            switchTimer.LimitReached += OnSwitchComplete;

            Reset();
        }

        public long Size => 0x400;

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                return registers[offset >> 2];
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return;
            lock(gate)
            {
                int idx = (int)(offset >> 2);
                switch(offset)
                {
                    case OffsetCR:
                        HandleCRWrite(value);
                        break;
                    case OffsetCFGR:
                        HandleCFGRWrite(value);
                        break;
                    case OffsetBDCR:
                        if((value & 1u) != 0) value |= 2u;
                        else value &= ~2u;
                        registers[idx] = value;
                        break;
                    case OffsetCSR:
                        if((value & (1u << 24)) != 0) value &= ~(0xFE000000u | (1u << 24));
                        if((value & 1u) != 0) value |= 2u;
                        else value &= ~2u;
                        registers[idx] = value;
                        break;
                    default:
                        registers[idx] = value;
                        break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                hseTimer.Enabled = false;
                pllTimer.Enabled = false;
                switchTimer.Enabled = false;
                Array.Clear(registers, 0, registers.Length);
                registers[OffsetCR >> 2] = ResetCR;
                registers[OffsetCFGR >> 2] = 0u;
                pendingSwitch = -1;
                switchCount = 0;
                hseReadyEvents = 0;
                pllReadyEvents = 0;
                reclockEvents = 0;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                ComputeClocks(out uint sysclk, out uint hclk, out uint pclk1, out uint pclk2, out uint adcclk, out uint tim1, out uint tim2);
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103RCC_{0:X8} {1:X8} {2:X8} {3:X8} {4:X8} {5} {6} {7} {8} {9} {10} {11} {12} {13} {14} {15}",
                    registers[OffsetCR >> 2],
                    registers[OffsetCFGR >> 2],
                    registers[OffsetAHBENR >> 2],
                    registers[OffsetAPB2ENR >> 2],
                    registers[OffsetAPB1ENR >> 2],
                    hseHz,
                    sysclk, hclk, pclk1, pclk2, adcclk, tim1, tim2,
                    switchCount, hseReadyEvents, pllReadyEvents
                );
            }
        }

        private void HandleCRWrite(uint value)
        {
            uint prev = registers[OffsetCR >> 2];
            uint sws = (registers[OffsetCFGR >> 2] >> 2) & 0x3u;
            const uint rwMask = ~(BitHSIRDY | BitHSERDY | BitPLLRDY);
            uint next = (prev & ~rwMask) | (value & rwMask);

            if(sws == 0u) next |= BitHSION;
            if(sws == 1u) next |= BitHSEON;
            if(sws == 2u) next |= BitPLLON;

            if((next & BitHSION) != 0) next |= BitHSIRDY;
            else next &= ~BitHSIRDY;

            registers[OffsetCR >> 2] = next;

            bool hseOn = (next & BitHSEON) != 0;
            bool prevHseOn = (prev & BitHSEON) != 0;
            if(hseOn && !prevHseOn)
            {
                ScheduleOneShot(hseTimer, 50UL);
            }
            else if(!hseOn)
            {
                hseTimer.Enabled = false;
                registers[OffsetCR >> 2] &= ~BitHSERDY;
            }

            bool pllOn = (next & BitPLLON) != 0;
            bool prevPllOn = (prev & BitPLLON) != 0;
            if(pllOn && !prevPllOn)
            {
                if(CanLockPll()) ScheduleOneShot(pllTimer, 40UL);
            }
            else if(!pllOn)
            {
                pllTimer.Enabled = false;
                registers[OffsetCR >> 2] &= ~BitPLLRDY;
            }
        }

        private void HandleCFGRWrite(uint value)
        {
            uint prev = registers[OffsetCFGR >> 2];
            uint currentSws = (prev >> 2) & 0x3u;
            // PLL 开启期间忽略 PLLSRC / PLLXTPRE / PLLMUL 修改（RM0008）
            if((registers[OffsetCR >> 2] & BitPLLON) != 0)
            {
                const uint pllCfgMask = (1u << 16) | (1u << 17) | (0xFu << 18);
                value = (value & ~pllCfgMask) | (prev & pllCfgMask);
            }
            uint next = (value & ~0xCu) | (currentSws << 2);
            registers[OffsetCFGR >> 2] = next;

            uint reqSw = next & 0x3u;
            bool prescChanged = ((prev ^ next) & 0x0000FFF0u) != 0;
            if(reqSw != currentSws)
            {
                if(IsSourceReady(reqSw))
                {
                    pendingSwitch = (int)reqSw;
                    ScheduleOneShot(switchTimer, 5UL);
                }
                else
                {
                    pendingSwitch = -1;
                    switchTimer.Enabled = false;
                }
            }
            else if(prescChanged && dynamicClock)
            {
                ApplyClocks();
            }
        }

        private void OnHseReady()
        {
            lock(gate)
            {
                if((registers[OffsetCR >> 2] & BitHSEON) != 0)
                {
                    registers[OffsetCR >> 2] |= BitHSERDY;
                    hseReadyEvents++;
                    if((registers[OffsetCR >> 2] & BitPLLON) != 0 && (registers[OffsetCR >> 2] & BitPLLRDY) == 0 && CanLockPll())
                    {
                        ScheduleOneShot(pllTimer, 40UL);
                    }
                    TryResumeSwitch(1u);
                }
            }
        }

        private void OnPllReady()
        {
            lock(gate)
            {
                if((registers[OffsetCR >> 2] & BitPLLON) != 0 && CanLockPll())
                {
                    registers[OffsetCR >> 2] |= BitPLLRDY;
                    pllReadyEvents++;
                    TryResumeSwitch(2u);
                }
            }
        }

        private void TryResumeSwitch(uint readySrc)
        {
            uint cfgr = registers[OffsetCFGR >> 2];
            uint sw = cfgr & 0x3u;
            uint sws = (cfgr >> 2) & 0x3u;
            if(sw == readySrc && sw != sws)
            {
                pendingSwitch = (int)sw;
                ScheduleOneShot(switchTimer, 5UL);
            }
        }

        private void OnSwitchComplete()
        {
            lock(gate)
            {
                if(pendingSwitch < 0) return;
                uint target = (uint)pendingSwitch;
                pendingSwitch = -1;
                if(!IsSourceReady(target)) return;
                uint cfgr = registers[OffsetCFGR >> 2];
                if((cfgr & 0x3u) != target) return;
                registers[OffsetCFGR >> 2] = (cfgr & ~0xCu) | ((target & 0x3u) << 2);
                switchCount++;
                if(dynamicClock) ApplyClocks();
            }
        }

        private bool IsSourceReady(uint src)
        {
            uint cr = registers[OffsetCR >> 2];
            if(src == 0u) return (cr & BitHSIRDY) != 0;
            if(src == 1u) return (cr & BitHSERDY) != 0;
            if(src == 2u) return (cr & BitPLLRDY) != 0;
            return false;
        }

        private bool CanLockPll()
        {
            uint cfgr = registers[OffsetCFGR >> 2];
            bool useHse = (cfgr & (1u << 16)) != 0;
            uint cr = registers[OffsetCR >> 2];
            return useHse ? (cr & BitHSERDY) != 0 : (cr & BitHSIRDY) != 0;
        }

        private void ComputeClocks(out uint sysclk, out uint hclk, out uint pclk1, out uint pclk2, out uint adcclk, out uint timApb1, out uint timApb2)
        {
            uint cfgr = registers[OffsetCFGR >> 2];
            uint sws = (cfgr >> 2) & 0x3u;
            if(sws == 1u)
            {
                sysclk = hseHz;
            }
            else if(sws == 2u)
            {
                bool pllSrcHse = (cfgr & (1u << 16)) != 0;
                bool pllXtpre = (cfgr & (1u << 17)) != 0;
                uint mulCode = (cfgr >> 18) & 0xFu;
                uint mul = Math.Min(mulCode + 2u, 16u);
                uint pllIn = pllSrcHse ? (pllXtpre ? hseHz / 2u : hseHz) : (HsiHz / 2u);
                sysclk = pllIn * mul;
            }
            else
            {
                sysclk = HsiHz;
            }
            uint ahbDiv = AhbDividers[(cfgr >> 4) & 0xFu];
            uint apb1Div = ApbDividers[(cfgr >> 8) & 0x7u];
            uint apb2Div = ApbDividers[(cfgr >> 11) & 0x7u];
            uint adcDiv = (((cfgr >> 14) & 0x3u) + 1u) * 2u;
            hclk = sysclk / ahbDiv;
            pclk1 = hclk / apb1Div;
            pclk2 = hclk / apb2Div;
            adcclk = pclk2 / adcDiv;
            timApb1 = apb1Div == 1u ? pclk1 : pclk1 * 2u;
            timApb2 = apb2Div == 1u ? pclk2 : pclk2 * 2u;
        }

        private void ApplyClocks()
        {
            ComputeClocks(out _, out _, out uint pclk1, out uint pclk2, out _, out uint tim1, out uint tim2);
            bool changed = false;
            changed |= SetPeripheralFrequency("sysbus.usart1", pclk2);
            changed |= SetPeripheralFrequency("sysbus.usart2", pclk1);
            changed |= SetPeripheralFrequency("sysbus.usart3", pclk1);
            changed |= SetPeripheralFrequency("sysbus.timer1", tim2);
            changed |= SetPeripheralFrequency("sysbus.timer2", tim1);
            changed |= SetPeripheralFrequency("sysbus.timer3", tim1);
            changed |= SetPeripheralFrequency("sysbus.timer4", tim1);
            if(changed) reclockEvents++;
        }

        private bool SetPeripheralFrequency(string name, uint targetHz)
        {
            if(targetHz == 0u || !machine.TryGetByName<IPeripheral>(name, out var periph) || periph == null)
            {
                return false;
            }
            const BindingFlags flags = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
            var type = periph.GetType();
            var prop = type.GetProperty("Frequency", flags);
            if(prop != null && prop.CanWrite)
            {
                try
                {
                    prop.SetValue(periph, Convert.ChangeType(targetHz, prop.PropertyType, CultureInfo.InvariantCulture));
                    return true;
                }
                catch { return false; }
            }
            var field = type.GetField("frequency", flags);
            if(field != null && !field.IsInitOnly)
            {
                try
                {
                    field.SetValue(periph, Convert.ChangeType(targetHz, field.FieldType, CultureInfo.InvariantCulture));
                    return true;
                }
                catch { return false; }
            }
            return false;
        }

        private static void ScheduleOneShot(LimitTimer timer, ulong delayUs)
        {
            timer.Enabled = false;
            timer.Limit = delayUs > 0 ? delayUs : 1UL;
            timer.ResetValue();
            timer.Enabled = true;
        }

        private const long OffsetCR = 0x00;
        private const long OffsetCFGR = 0x04;
        private const long OffsetAHBENR = 0x14;
        private const long OffsetAPB2ENR = 0x18;
        private const long OffsetAPB1ENR = 0x1C;
        private const long OffsetBDCR = 0x20;
        private const long OffsetCSR = 0x24;

        private const uint BitHSION = 1u << 0;
        private const uint BitHSIRDY = 1u << 1;
        private const uint BitHSEON = 1u << 16;
        private const uint BitHSERDY = 1u << 17;
        private const uint BitPLLON = 1u << 24;
        private const uint BitPLLRDY = 1u << 25;

        private const uint ResetCR = 0x00000083u;
        private const uint HsiHz = 8000000u;
        private static readonly uint[] AhbDividers = { 1, 1, 1, 1, 1, 1, 1, 1, 2, 4, 8, 16, 64, 128, 256, 512 };
        private static readonly uint[] ApbDividers = { 1, 1, 1, 1, 2, 4, 8, 16 };

        private readonly IMachine machine;
        private readonly uint hseHz;
        private readonly bool dynamicClock;
        private readonly object gate = new object();
        private readonly uint[] registers = new uint[0x100];
        private readonly LimitTimer hseTimer;
        private readonly LimitTimer pllTimer;
        private readonly LimitTimer switchTimer;

        private int pendingSwitch = -1;
        private int switchCount;
        private int hseReadyEvents;
        private int pllReadyEvents;
        private int reclockEvents;
    }

    // STM32F103C8T6 AFIO 复用重映射与 EXTI 端口多路复用器（RM0008 9.4, 0x40010000）。
    public sealed class XYDF103AFIO : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver, INumberedGPIOOutput
    {
        public XYDF103AFIO()
        {
            var lines = new Dictionary<int, IGPIO>();
            for(int pin = 0; pin < Pins; pin++) lines.Add(pin, new GPIO());
            Connections = lines;
        }

        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        public long Size => 0x400;

        public void OnGPIO(int number, bool value)
        {
            if(number < 0 || number >= levels.Length) return;
            lock(gate)
            {
                levels[number] = value;
                int pin = number % Pins;
                if(Port(pin) == number / Pins)
                {
                    Connections[pin].Set(value);
                }
            }
        }

        /// 供测试或虚拟外部激励注入指定端口与引脚电平（port: 0=A,1=B,2=C,3=D）。
        public void InjectPin(int port, int pin, bool high)
        {
            if(port < 0 || port >= Ports || pin < 0 || pin >= Pins) return;
            OnGPIO(port * Pins + pin, high);
        }

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return evcr;
                    case 0x04: return mapr;
                    case 0x08: return exticr[0];
                    case 0x0C: return exticr[1];
                    case 0x10: return exticr[2];
                    case 0x14: return exticr[3];
                    case 0x1C: return mapr2;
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
                    case 0x00: evcr = value & 0xFFu; break;
                    case 0x04: mapr = value; break;
                    case 0x08: UpdateExticr(0, value); break;
                    case 0x0C: UpdateExticr(1, value); break;
                    case 0x10: UpdateExticr(2, value); break;
                    case 0x14: UpdateExticr(3, value); break;
                    case 0x1C: mapr2 = value; break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                evcr = mapr = mapr2 = 0u;
                Array.Clear(exticr, 0, exticr.Length);
                Array.Clear(levels, 0, levels.Length);
                foreach(var o in Connections.Values) o.Unset();
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103AFIO_{0:X8} {1:X8} {2:X8} {3:X8} {4:X8} {5:X8} {6:X8}",
                    evcr, mapr, exticr[0], exticr[1], exticr[2], exticr[3], mapr2
                );
            }
        }

        private void UpdateExticr(int idx, uint value)
        {
            uint prev = exticr[idx];
            exticr[idx] = value & 0xFFFFu;
            for(int f = 0; f < 4; f++)
            {
                if(((prev ^ exticr[idx]) & (0xFu << (f * 4))) == 0) continue;
                int pin = idx * 4 + f;
                int port = Port(pin);
                Connections[pin].Set(port < Ports && levels[port * Pins + pin]);
            }
        }

        private int Port(int pin) => (int)((exticr[pin / 4] >> ((pin % 4) * 4)) & 0xFu);

        private const int Pins = 16;
        private const int Ports = 7;
        private readonly object gate = new object();
        private readonly bool[] levels = new bool[Ports * Pins];
        private readonly uint[] exticr = new uint[4];
        private uint evcr, mapr, mapr2;
    }

    // STM32F103C8T6 DMA1 7 通道控制器（RM0008 13.4, 0x40020000）。
    // 支持 MEM2MEM、外设/存储器 8/16/32 位传输、PINC/MINC、CIRC、F103 地址边界检查、
    // ISR/IFCR 中断标志及 Ch1..7 独立 NVIC 中断（IRQ 11..17）。
    public sealed class XYDF103DMA : IDoubleWordPeripheral, IKnownSize, INumberedGPIOOutput
    {
        public XYDF103DMA(IMachine machine)
        {
            this.machine = machine;
            var lines = new Dictionary<int, IGPIO>();
            for(int ch = 0; ch < 7; ch++) lines.Add(ch, new GPIO());
            Connections = lines;
            Reset();
        }

        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        public long Size => 0x400;

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                if(offset == 0x00) return isr;
                if(offset == 0x04) return 0u;
                if(offset >= 0x08 && offset < 0x08 + 7 * 0x14)
                {
                    int ch = (int)((offset - 0x08) / 0x14);
                    long reg = (offset - 0x08) % 0x14;
                    switch(reg)
                    {
                        case 0x00: return ccr[ch];
                        case 0x04: return cndtr[ch];
                        case 0x08: return cpar[ch];
                        case 0x0C: return cmar[ch];
                    }
                }
                return 0u;
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return;
            lock(gate)
            {
                if(offset == 0x04)
                {
                    for(int ch = 0; ch < 7; ch++)
                    {
                        uint nibble = (value >> (ch * 4)) & 0xFu;
                        if((nibble & 1u) != 0) isr &= ~(0xFu << (ch * 4));
                        else isr &= ~(nibble << (ch * 4));
                        if(((isr >> (ch * 4)) & 0xEu) == 0u) isr &= ~(1u << (ch * 4));
                        UpdateIRQ(ch);
                    }
                    return;
                }
                if(offset >= 0x08 && offset < 0x08 + 7 * 0x14)
                {
                    int ch = (int)((offset - 0x08) / 0x14);
                    long reg = (offset - 0x08) % 0x14;
                    switch(reg)
                    {
                        case 0x00:
                            bool wasEn = (ccr[ch] & 1u) != 0;
                            ccr[ch] = value & 0x7FFFu;
                            if(!wasEn && (ccr[ch] & 1u) != 0)
                            {
                                initialCount[ch] = cndtr[ch];
                                if((ccr[ch] & (1u << 14)) != 0)
                                {
                                    ExecuteMem2Mem(ch);
                                }
                            }
                            UpdateIRQ(ch);
                            break;
                        case 0x04:
                            if((ccr[ch] & 1u) == 0) cndtr[ch] = value & 0xFFFFu;
                            break;
                        case 0x08:
                            if((ccr[ch] & 1u) == 0) cpar[ch] = value;
                            break;
                        case 0x0C:
                            if((ccr[ch] & 1u) == 0) cmar[ch] = value;
                            break;
                    }
                }
            }
        }

        /// 供 ADC1 等 F103 外设触发单次 DMA1 通道搬运（例如 ADC1 -> DMA1 Channel 1）。
        public bool TriggerPeripheralTransfer(int channelOneBased, uint peripheralValue)
        {
            int ch = channelOneBased - 1;
            if(ch < 0 || ch >= 7) return false;
            lock(gate)
            {
                uint cr = ccr[ch];
                if((cr & 1u) == 0 || (cr & (1u << 14)) != 0) return false;
                if(cndtr[ch] == 0) return false;
                uint msize = (cr >> 10) & 3u;
                uint width = msize < 3u ? (1u << (int)msize) : 2u;
                bool minc = (cr & (1u << 7)) != 0;
                bool circ = (cr & (1u << 5)) != 0;
                uint cap = initialCount[ch] > 0 ? initialCount[ch] : cndtr[ch];
                uint idx = cap >= cndtr[ch] ? (cap - cndtr[ch]) : 0u;
                uint dst = minc ? cmar[ch] + idx * width : cmar[ch];
                if(!IsValidSram(dst, width))
                {
                    RaiseChannelFlag(ch, 8u); // TEIF
                    teEvents++;
                    ccr[ch] &= ~1u;
                    return false;
                }
                WriteWidth(dst, width, peripheralValue);
                cndtr[ch]--;
                channelTransfers[ch]++;
                totalTransfers++;
                if(cap >= 2 && cndtr[ch] == cap / 2)
                {
                    RaiseChannelFlag(ch, 4u); // HTIF
                }
                if(cndtr[ch] == 0)
                {
                    RaiseChannelFlag(ch, 2u); // TCIF
                    tcEvents++;
                    if(circ) cndtr[ch] = cap;
                    else ccr[ch] &= ~1u;
                }
                return true;
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                isr = 0u;
                totalTransfers = tcEvents = teEvents = 0;
                for(int ch = 0; ch < 7; ch++)
                {
                    ccr[ch] = cndtr[ch] = cpar[ch] = cmar[ch] = initialCount[ch] = 0u;
                    channelTransfers[ch] = 0;
                    Connections[ch].Set(false);
                }
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                var items = new string[7];
                for(int ch = 0; ch < 7; ch++)
                {
                    uint cr = ccr[ch];
                    items[ch] = string.Format(
                        CultureInfo.InvariantCulture,
                        "{0},{1},{2},{3},{4},{5:X8},{6:X8},{7}",
                        ch + 1,
                        (cr & 1u) != 0 ? 1 : 0,
                        (cr & (1u << 14)) != 0 ? 1 : 0,
                        (cr & (1u << 4)) != 0 ? 1 : 0,
                        cndtr[ch], cpar[ch], cmar[ch], channelTransfers[ch]
                    );
                }
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103DMA1_{0:X8} {1} {2} {3}|{4}",
                    isr, totalTransfers, tcEvents, teEvents, string.Join(";", items)
                );
            }
        }

        private void ExecuteMem2Mem(int ch)
        {
            uint cr = ccr[ch];
            uint count = cndtr[ch];
            if(count == 0) return;
            uint psize = (cr >> 8) & 3u;
            uint msize = (cr >> 10) & 3u;
            if(psize >= 3u || msize >= 3u || psize != msize)
            {
                RaiseChannelFlag(ch, 8u);
                teEvents++;
                ccr[ch] &= ~1u;
                return;
            }
            uint width = 1u << (int)psize;
            bool pinc = (cr & (1u << 6)) != 0;
            bool minc = (cr & (1u << 7)) != 0;
            bool dirM2P = (cr & (1u << 4)) != 0;
            uint srcBase = dirM2P ? cmar[ch] : cpar[ch];
            uint dstBase = dirM2P ? cpar[ch] : cmar[ch];
            bool srcInc = dirM2P ? minc : pinc;
            bool dstInc = dirM2P ? pinc : minc;

            uint srcSpan = srcInc ? count * width : width;
            uint dstSpan = dstInc ? count * width : width;
            if(!IsValidReadable(srcBase, srcSpan) || !IsValidSram(dstBase, dstSpan))
            {
                RaiseChannelFlag(ch, 8u);
                teEvents++;
                ccr[ch] &= ~1u;
                return;
            }

            uint half = count / 2u;
            for(uint i = 0; i < count; i++)
            {
                uint s = srcInc ? srcBase + i * width : srcBase;
                uint d = dstInc ? dstBase + i * width : dstBase;
                WriteWidth(d, width, ReadWidth(s, width));
                channelTransfers[ch]++;
                totalTransfers++;
                if(half > 0 && i + 1 == half) RaiseChannelFlag(ch, 4u);
            }
            cndtr[ch] = 0u;
            ccr[ch] &= ~1u;
            RaiseChannelFlag(ch, 2u);
            tcEvents++;
        }

        private void RaiseChannelFlag(int ch, uint flagBit)
        {
            isr |= (flagBit | 1u) << (ch * 4);
            UpdateIRQ(ch);
        }

        private void UpdateIRQ(int ch)
        {
            uint flags = (isr >> (ch * 4)) & 0xEu; // bit1=TCIF, bit2=HTIF, bit3=TEIF
            uint enables = ccr[ch] & 0xEu;         // bit1=TCIE, bit2=HTIE, bit3=TEIE
            Connections[ch].Set((flags & enables) != 0u);
        }

        private uint ReadWidth(uint addr, uint width)
        {
            var bus = machine.SystemBus;
            if(width == 1) return bus.ReadByte(addr);
            if(width == 2) return bus.ReadWord(addr);
            return bus.ReadDoubleWord(addr);
        }

        private void WriteWidth(uint addr, uint width, uint value)
        {
            var bus = machine.SystemBus;
            if(width == 1) bus.WriteByte(addr, (byte)value);
            else if(width == 2) bus.WriteWord(addr, (ushort)value);
            else bus.WriteDoubleWord(addr, value);
        }

        private static bool IsValidSram(uint addr, uint len) =>
            len > 0 && addr >= 0x20000000u && (ulong)addr + len <= 0x20005000u;

        private static bool IsValidReadable(uint addr, uint len) =>
            IsValidSram(addr, len) || (len > 0 && addr >= 0x08000000u && (ulong)addr + len <= 0x08010000u);

        private readonly IMachine machine;
        private readonly object gate = new object();
        private uint isr;
        private readonly uint[] ccr = new uint[7];
        private readonly uint[] cndtr = new uint[7];
        private readonly uint[] cpar = new uint[7];
        private readonly uint[] cmar = new uint[7];
        private readonly uint[] initialCount = new uint[7];
        private readonly long[] channelTransfers = new long[7];
        private long totalTransfers, tcEvents, teEvents;
    }

    // STM32F103C8T6 ADC1 12 位逐次逼近模数转换器（RM0008 11.12, 0x40012400）。
    // 支持 ADON 上电、RSTCAL/CAL 自校准自动清零、SWSTART 单次/扫描转换、通道注入与 DMA1 Ch1 搬运。
    public sealed class XYDF103ADC : IDoubleWordPeripheral, IKnownSize
    {
        public XYDF103ADC(IMachine machine)
        {
            this.machine = machine;
            IRQ = new GPIO();
            Reset();
        }

        public GPIO IRQ { get; }
        public long Size => 0x400;

        public void SetChannelRaw(int channel, uint raw12Bit)
        {
            if(channel < 0 || channel >= channelRaw.Length) return;
            lock(gate)
            {
                channelRaw[channel] = raw12Bit & 0xFFFu;
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return sr;
                    case 0x04: return cr1;
                    case 0x08: return cr2;
                    case 0x0C: return smpr1;
                    case 0x10: return smpr2;
                    case 0x2C: return sqr1;
                    case 0x30: return sqr2;
                    case 0x34: return sqr3;
                    case 0x4C:
                        sr &= ~(1u << 1); // 读 DR 自动清除 EOC
                        UpdateIRQ();
                        return dr;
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
                    case 0x00:
                        sr &= value; // rc_w0
                        UpdateIRQ();
                        break;
                    case 0x04:
                        cr1 = value;
                        UpdateIRQ();
                        break;
                    case 0x08:
                        HandleCR2Write(value);
                        break;
                    case 0x0C: smpr1 = value; break;
                    case 0x10: smpr2 = value; break;
                    case 0x2C: sqr1 = value; break;
                    case 0x30: sqr2 = value; break;
                    case 0x34: sqr3 = value; break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                sr = cr1 = cr2 = smpr1 = smpr2 = sqr1 = sqr2 = sqr3 = dr = 0u;
                conversions = 0;
                calibrated = false;
                lastChannel = 0;
                for(int i = 0; i < channelRaw.Length; i++)
                {
                    channelRaw[i] = (uint)(512 + i * 128) & 0xFFFu;
                }
                channelRaw[16] = 1750u; // 内部温度传感器约 25 °C
                channelRaw[17] = 1489u; // Vrefint 1.20 V @ 3.3 V
                IRQ.Set(false);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103ADC1_{0:X8} {1:X8} {2:X8} {3:X8} {4:X8} {5:X4} {6} {7} {8}",
                    sr, cr1, cr2, sqr1, sqr3, dr & 0xFFFu, conversions, calibrated ? 1 : 0, lastChannel
                );
            }
        }

        private void HandleCR2Write(uint value)
        {
            bool prevAdon = (cr2 & 1u) != 0;
            bool nextAdon = (value & 1u) != 0;
            // RSTCAL (bit 3) 与 CAL (bit 2) 在 F103 上由硬件完成自校准后自动清零
            if((value & (1u << 2)) != 0 && nextAdon)
            {
                calibrated = true;
            }
            bool swStart = (value & (1u << 22)) != 0;
            cr2 = value & ~((1u << 2) | (1u << 3) | (1u << 22));
            if(nextAdon && (swStart || (prevAdon && (value & 1u) != 0 && (value & (1u << 20)) == 0)))
            {
                RunSequence();
            }
        }

        private void RunSequence()
        {
            bool scan = (cr1 & (1u << 8)) != 0;
            int count = scan ? (int)((sqr1 >> 20) & 0xFu) + 1 : 1;
            bool dmaEn = (cr2 & (1u << 8)) != 0;
            XYDF103DMA dma = null;
            if(dmaEn) machine.TryGetByName<XYDF103DMA>("sysbus.dma1", out dma);

            sr |= (1u << 4); // STRT
            for(int rank = 0; rank < count; rank++)
            {
                int ch = ExtractChannel(rank);
                uint raw = (ch >= 0 && ch < channelRaw.Length) ? channelRaw[ch] : 0u;
                dr = raw & 0xFFFu;
                lastChannel = ch;
                conversions++;
                if(dma != null) dma.TriggerPeripheralTransfer(1, dr);
            }
            sr |= (1u << 1); // EOC
            UpdateIRQ();
        }

        private int ExtractChannel(int rank)
        {
            if(rank < 6) return (int)((sqr3 >> (rank * 5)) & 0x1Fu);
            if(rank < 12) return (int)((sqr2 >> ((rank - 6) * 5)) & 0x1Fu);
            return (int)((sqr1 >> ((rank - 12) * 5)) & 0x1Fu);
        }

        private void UpdateIRQ()
        {
            bool assert = ((sr & (1u << 1)) != 0) && ((cr1 & (1u << 5)) != 0);
            IRQ.Set(assert);
        }

        private readonly IMachine machine;
        private readonly object gate = new object();
        private readonly uint[] channelRaw = new uint[18];
        private uint sr, cr1, cr2, smpr1, smpr2, sqr1, sqr2, sqr3, dr;
        private long conversions;
        private bool calibrated;
        private int lastChannel;
    }

    // STM32F103C8T6 SPI1 控制器（RM0008 25.5, 0x40013000）。
    // 默认提供内置回环/响应模式（可通过 SetLoopback 或 QueueRxByte 控制），
    // 支持 TXE/RXNE 标志与 RXNEIE 中断（IRQ 35）。
    public sealed class XYDF103SPI : IDoubleWordPeripheral, IWordPeripheral, IKnownSize
    {
        public XYDF103SPI()
        {
            IRQ = new GPIO();
            Reset();
        }

        public GPIO IRQ { get; }
        public long Size => 0x400;

        public void SetLoopback(bool enabled)
        {
            lock(gate) { loopback = enabled; }
        }

        public void QueueRxByte(byte value)
        {
            lock(gate) { rxQueue.Enqueue(value); }
        }

        public ushort ReadWord(long offset) => (ushort)(ReadDoubleWord(offset) & 0xFFFFu);
        public void WriteWord(long offset, ushort value) => WriteDoubleWord(offset, value);

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return cr1;
                    case 0x04: return cr2;
                    case 0x08: return sr;
                    case 0x0C:
                        sr &= ~1u; // Clear RXNE
                        UpdateIRQ();
                        return rxData;
                    case 0x10: return crcpr;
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
                    case 0x00: cr1 = value & 0xFFFFu; break;
                    case 0x04: cr2 = value & 0xFFu; UpdateIRQ(); break;
                    case 0x0C:
                        if((cr1 & (1u << 6)) == 0) break; // SPE must be enabled
                        uint tx = value & 0xFFFFu;
                        lastTx = tx;
                        txCount++;
                        if(rxQueue.Count > 0) rxData = rxQueue.Dequeue();
                        else rxData = loopback ? tx : (uint)((tx ^ 0xFFu) & 0xFFu);
                        lastRx = rxData;
                        rxCount++;
                        sr |= 3u; // TXE (bit1) | RXNE (bit0)
                        UpdateIRQ();
                        break;
                    case 0x10: crcpr = value & 0xFFFFu; break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                cr1 = cr2 = 0u;
                sr = 2u; // TXE=1
                crcpr = 7u;
                rxData = lastTx = lastRx = 0u;
                txCount = rxCount = 0;
                loopback = true;
                rxQueue.Clear();
                IRQ.Set(false);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103SPI1_{0:X4} {1:X4} {2:X4} {3} {4} {5:X2} {6:X2} {7}",
                    cr1, cr2, sr, txCount, rxCount, lastTx & 0xFFu, lastRx & 0xFFu, loopback ? 1 : 0
                );
            }
        }

        private void UpdateIRQ()
        {
            bool rxIrq = ((sr & 1u) != 0) && ((cr2 & (1u << 6)) != 0);
            bool txIrq = ((sr & 2u) != 0) && ((cr2 & (1u << 7)) != 0);
            IRQ.Set(rxIrq || txIrq);
        }

        private readonly object gate = new object();
        private readonly Queue<byte> rxQueue = new Queue<byte>();
        private uint cr1, cr2, sr, crcpr, rxData, lastTx, lastRx;
        private long txCount, rxCount;
        private bool loopback = true;
    }

    // STM32F103C8T6 I2C1 主机控制器 + 内置 0x50 虚拟 256 字节 EEPROM（RM0008 26.6, 0x40005400）。
    // 支持真实 START->SB->ADDR(写/读)->TXE/BTF/RXNE->STOP 事务序列，未挂载地址返回 AF(NACK)。
    public sealed class XYDF103I2C : IDoubleWordPeripheral, IWordPeripheral, IKnownSize
    {
        public XYDF103I2C()
        {
            EventIRQ = new GPIO();
            ErrorIRQ = new GPIO();
            Reset();
        }

        public GPIO EventIRQ { get; }
        public GPIO ErrorIRQ { get; }
        public long Size => 0x400;

        public ushort ReadWord(long offset) => (ushort)(ReadDoubleWord(offset) & 0xFFFFu);
        public void WriteWord(long offset, ushort value) => WriteDoubleWord(offset, value);

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0) return 0u;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return cr1;
                    case 0x04: return cr2;
                    case 0x08: return oar1;
                    case 0x10:
                        if(inReadMode && (sr1 & (1u << 6)) != 0)
                        {
                            byte val = eeprom[memPtr];
                            memPtr = (byte)(memPtr + 1);
                            rxBytes++;
                            if((cr1 & (1u << 10)) == 0)
                            {
                                sr1 &= ~(1u << 6); // ACK=0 -> 最后一字节，清 RXNE
                            }
                            UpdateIRQs();
                            return val;
                        }
                        return dr;
                    case 0x14:
                        sr1ReadAfterAddr = (sr1 & (1u << 1)) != 0;
                        return sr1;
                    case 0x18:
                        if(sr1ReadAfterAddr)
                        {
                            sr1 &= ~(1u << 1); // 读 SR1 后读 SR2 清 ADDR
                            sr1ReadAfterAddr = false;
                            if(inReadMode) sr1 |= (1u << 6); // RXNE ready
                            else sr1 |= (1u << 7);           // TXE ready
                            UpdateIRQs();
                        }
                        return sr2;
                    case 0x1C: return ccr;
                    case 0x20: return trise;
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
                    case 0x00:
                        HandleCR1Write(value);
                        break;
                    case 0x04: cr2 = value & 0xFFFFu; UpdateIRQs(); break;
                    case 0x08: oar1 = value & 0xFFFFu; break;
                    case 0x10:
                        HandleDRWrite((byte)(value & 0xFFu));
                        break;
                    case 0x14:
                        sr1 &= value; // AF 等错误位写 0 清除
                        UpdateIRQs();
                        break;
                    case 0x1C: ccr = value & 0xFFFFu; break;
                    case 0x20: trise = value & 0x3Fu; break;
                }
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                cr1 = cr2 = oar1 = dr = sr1 = sr2 = ccr = 0u;
                trise = 2u;
                Array.Fill(eeprom, (byte)0xFF);
                memPtr = 0;
                hasMemPtr = false;
                inReadMode = false;
                sr1ReadAfterAddr = false;
                txBytes = rxBytes = nackCount = 0;
                lastAddress = 0;
                EventIRQ.Set(false);
                ErrorIRQ.Set(false);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return string.Format(
                    CultureInfo.InvariantCulture,
                    "F103I2C1_{0:X4} {1:X4} {2:X4} {3:X4} {4:X4} {5} {6} {7} {8:X2}",
                    cr1, cr2, sr1, sr2, ccr, txBytes, rxBytes, nackCount, lastAddress
                );
            }
        }

        private void HandleCR1Write(uint value)
        {
            if((value & (1u << 15)) != 0) // SWRST
            {
                sr1 = sr2 = 0u;
                inReadMode = false;
                hasMemPtr = false;
            }
            cr1 = value & ~((1u << 8) | (1u << 9)); // START/STOP 自动清零
            if((cr1 & 1u) == 0) // PE=0
            {
                sr1 = sr2 = 0u;
                UpdateIRQs();
                return;
            }
            if((value & (1u << 8)) != 0) // START
            {
                sr1 = (sr1 & ~(1u << 10)) | 1u; // SB=1, clear AF
                sr2 = 3u; // MSL=1, BUSY=1
                hasMemPtr = false;
            }
            if((value & (1u << 9)) != 0) // STOP
            {
                sr1 &= ~((1u << 0) | (1u << 1) | (1u << 2) | (1u << 6) | (1u << 7));
                sr2 = 0u;
                inReadMode = false;
                hasMemPtr = false;
            }
            UpdateIRQs();
        }

        private void HandleDRWrite(byte b)
        {
            dr = b;
            if((sr1 & 1u) != 0) // 地址阶段（SB=1）
            {
                sr1 &= ~1u;
                byte addr7 = (byte)(b >> 1);
                bool read = (b & 1) != 0;
                lastAddress = addr7;
                if(addr7 == 0x50)
                {
                    inReadMode = read;
                    sr1 |= (1u << 1); // ADDR=1
                    sr2 = read ? 3u : 7u; // MSL|BUSY|(TRA if write)
                }
                else
                {
                    nackCount++;
                    sr1 |= (1u << 10); // AF (NACK)
                }
                UpdateIRQs();
                return;
            }
            if(!inReadMode && (sr2 & 1u) != 0)
            {
                if(!hasMemPtr)
                {
                    memPtr = b;
                    hasMemPtr = true;
                }
                else
                {
                    eeprom[memPtr] = b;
                    memPtr = (byte)(memPtr + 1);
                }
                txBytes++;
                sr1 |= (1u << 7) | (1u << 2); // TXE | BTF
                UpdateIRQs();
            }
        }

        private void UpdateIRQs()
        {
            bool itEv = (cr2 & (1u << 9)) != 0;
            bool itBuf = (cr2 & (1u << 10)) != 0;
            bool itErr = (cr2 & (1u << 8)) != 0;
            bool ev = itEv && (((sr1 & 0x07u) != 0) || (itBuf && (sr1 & 0xC0u) != 0));
            bool err = itErr && ((sr1 & 0x400u) != 0);
            EventIRQ.Set(ev);
            ErrorIRQ.Set(err);
        }

        private readonly object gate = new object();
        private readonly byte[] eeprom = new byte[256];
        private uint cr1, cr2, oar1, dr, sr1, sr2, ccr, trise;
        private byte memPtr, lastAddress;
        private bool hasMemPtr, inReadMode, sr1ReadAfterAddr;
        private long txBytes, rxBytes, nackCount;
    }
}
