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
    // STM32F407 RCC 时钟树与 PLL 外设模型（0x40023800）。
    // 使用虚拟时间事件模拟 HSI/HSE/PLL 起振锁定与系统时钟切换（区分 SW 请求与 SWS 生效状态），
    // 动态探测并更新底层 UART/TIM 频率（不触发额外定时器更新事件），对无法动态改频的端点显式回报限制。
    public sealed class XYDRCC : IDoubleWordPeripheral, IKnownSize
    {
        public XYDRCC(IMachine machine, uint hseFrequency = 25000000, bool dynamicClock = false)
        {
            this.machine = machine;
            this.hseHz = hseFrequency > 0 ? hseFrequency : 25000000u;
            this.initialDynamicClock = dynamicClock;
            this.dynamicClock = dynamicClock;

            hsiTimer = new LimitTimer(machine.ClockSource, 1000000, this, "rcc-hsi",
                workMode: WorkMode.OneShot, eventEnabled: true);
            hsiTimer.LimitReached += OnHsiReady;

            hseTimer = new LimitTimer(machine.ClockSource, 1000000, this, "rcc-hse",
                workMode: WorkMode.OneShot, eventEnabled: true);
            hseTimer.LimitReached += OnHseReady;

            pllTimer = new LimitTimer(machine.ClockSource, 1000000, this, "rcc-pll",
                workMode: WorkMode.OneShot, eventEnabled: true);
            pllTimer.LimitReached += OnPllReady;

            switchTimer = new LimitTimer(machine.ClockSource, 1000000, this, "rcc-switch",
                workMode: WorkMode.OneShot, eventEnabled: true);
            switchTimer.LimitReached += OnSwitchComplete;

            Reset();
        }

        public long Size => 0x400;

        public uint ReadDoubleWord(long offset)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0)
            {
                return 0u;
            }
            lock(gate)
            {
                return registers[offset >> 2];
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            if(offset < 0 || offset >= Size || (offset & 3) != 0)
            {
                return;
            }
            lock(gate)
            {
                int idx = (int)(offset >> 2);
                switch(offset)
                {
                    case OffsetCR:
                        HandleCRWrite(value);
                        break;
                    case OffsetPLLCFGR:
                        // RM0090: PLL 使能期间禁止修改 PLLCFGR
                        if((registers[OffsetCR >> 2] & BitPLLON) == 0)
                        {
                            registers[idx] = value;
                        }
                        break;
                    case OffsetCFGR:
                        HandleCFGRWrite(value);
                        break;
                    case OffsetBDCR:
                        // LSEON -> LSERDY 同步镜像，保留 RTC 备份域配置
                        if((value & 1u) != 0) value |= 2u;
                        else value &= ~2u;
                        registers[idx] = value;
                        break;
                    case OffsetCSR:
                        // LSION -> LSIRDY；RMVF 写 1 清除复位标志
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
                hsiTimer.Enabled = false;
                hseTimer.Enabled = false;
                pllTimer.Enabled = false;
                switchTimer.Enabled = false;

                Array.Clear(registers, 0, registers.Length);
                registers[OffsetCR >> 2] = ResetCR;
                registers[OffsetPLLCFGR >> 2] = ResetPLLCFGR;
                registers[OffsetCFGR >> 2] = ResetCFGR;

                hseAvailable = true;
                dynamicClock = initialDynamicClock;
                pendingSwitchTarget = -1;
                switchCount = 0;
                hseReadyEvents = 0;
                pllReadyEvents = 0;
                reclockEvents = 0;
                spuriousTimerUpdates = 0;

                if(dynamicClock)
                {
                    ApplyEffectiveClocks(isReset: true);
                }
            }
        }

        public void SetHseAvailable(bool available)
        {
            lock(gate)
            {
                hseAvailable = available;
                if(!available)
                {
                    hseTimer.Enabled = false;
                    registers[OffsetCR >> 2] &= ~BitHSERDY;
                }
                else if((registers[OffsetCR >> 2] & BitHSEON) != 0 && (registers[OffsetCR >> 2] & BitHSERDY) == 0)
                {
                    ScheduleOneShot(hseTimer, hseStartupUs);
                }
            }
        }

        public void SetDynamicClock(bool enabled)
        {
            lock(gate)
            {
                dynamicClock = enabled;
                if(enabled)
                {
                    ApplyEffectiveClocks(isReset: false);
                }
            }
        }

        public void SetStartupDelays(ulong hseUs, ulong pllUs, ulong switchUs)
        {
            lock(gate)
            {
                hseStartupUs = hseUs > 0 ? hseUs : 1UL;
                pllLockUs = pllUs > 0 ? pllUs : 1UL;
                switchDelayUs = switchUs > 0 ? switchUs : 1UL;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                EnsureEndpointDiscovery();
                ComputeEffectiveFrequencies(out uint sysclk, out uint hclk, out uint pclk1, out uint pclk2, out uint tim1, out uint tim2);
                uint cr = registers[OffsetCR >> 2];
                uint pll = registers[OffsetPLLCFGR >> 2];
                uint cfgr = registers[OffsetCFGR >> 2];

                string header = string.Format(
                    CultureInfo.InvariantCulture,
                    "RCC_{0:X8} {1:X8} {2:X8} {3} {4} {5} {6} {7} {8} {9} {10}",
                    cr, pll, cfgr, hseHz,
                    hseAvailable ? 1 : 0,
                    dynamicClock ? 1 : 0,
                    switchCount, hseReadyEvents, pllReadyEvents, reclockEvents, spuriousTimerUpdates
                );

                var epText = new List<string>
                {
                    FormatEndpoint("usart1", epUsart1, pclk2),
                    FormatEndpoint("usart2", epUsart2, pclk1),
                    FormatEndpoint("tim_apb1", epTimApb1, tim1),
                    FormatEndpoint("tim_apb2", epTimApb2, tim2),
                    FormatEndpoint("systick", epSystick, hclk)
                };

                return header + "|" + string.Join(";", epText);
            }
        }

        private void HandleCRWrite(uint value)
        {
            uint prev = registers[OffsetCR >> 2];
            uint sws = (registers[OffsetCFGR >> 2] >> 2) & 0x3u;
            // HSIRDY / HSERDY / PLLRDY / PLLI2SRDY 为只读硬件状态位
            const uint rwMask = ~(BitHSIRDY | BitHSERDY | BitPLLRDY | (1u << 27));
            uint next = (prev & ~rwMask) | (value & rwMask);

            // 若 HSI 正在作为系统时钟，硬件不允许关闭 HSION
            if(sws == 0u) next |= BitHSION;
            if(sws == 1u) next |= BitHSEON;
            if(sws == 2u) next |= BitPLLON;

            registers[OffsetCR >> 2] = next;

            // HSI 控制
            bool hsiOn = (next & BitHSION) != 0;
            bool prevHsiOn = (prev & BitHSION) != 0;
            if(hsiOn && !prevHsiOn)
            {
                ScheduleOneShot(hsiTimer, 5UL);
            }
            else if(!hsiOn)
            {
                hsiTimer.Enabled = false;
                registers[OffsetCR >> 2] &= ~BitHSIRDY;
            }

            // HSE 控制
            bool hseOn = (next & BitHSEON) != 0;
            bool prevHseOn = (prev & BitHSEON) != 0;
            if(hseOn && !prevHseOn)
            {
                if(hseAvailable)
                {
                    ScheduleOneShot(hseTimer, hseStartupUs);
                }
            }
            else if(!hseOn)
            {
                hseTimer.Enabled = false;
                registers[OffsetCR >> 2] &= ~BitHSERDY;
            }

            // PLL 控制
            bool pllOn = (next & BitPLLON) != 0;
            bool prevPllOn = (prev & BitPLLON) != 0;
            if(pllOn && !prevPllOn)
            {
                if(CanLockPLL())
                {
                    ScheduleOneShot(pllTimer, pllLockUs);
                }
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
            // SWS[3:2] 由硬件维护，写入忽略
            uint next = (value & ~0xCu) | (currentSws << 2);
            registers[OffsetCFGR >> 2] = next;

            uint requestedSw = next & 0x3u;
            bool prescalerChanged = ((prev ^ next) & 0x0000FCF0u) != 0;

            if(requestedSw != currentSws)
            {
                if(IsSourceReady(requestedSw))
                {
                    pendingSwitchTarget = (int)requestedSw;
                    ScheduleOneShot(switchTimer, switchDelayUs);
                }
                else
                {
                    pendingSwitchTarget = -1;
                    switchTimer.Enabled = false;
                }
            }
            else
            {
                pendingSwitchTarget = -1;
                switchTimer.Enabled = false;
                if(prescalerChanged)
                {
                    dynamicClock = true;
                    ApplyEffectiveClocks(isReset: false);
                }
            }
        }

        private void OnHsiReady()
        {
            lock(gate)
            {
                if((registers[OffsetCR >> 2] & BitHSION) != 0)
                {
                    registers[OffsetCR >> 2] |= BitHSIRDY;
                    TryResumePendingSwitch(0u);
                }
            }
        }

        private void OnHseReady()
        {
            lock(gate)
            {
                if(hseAvailable && (registers[OffsetCR >> 2] & BitHSEON) != 0)
                {
                    registers[OffsetCR >> 2] |= BitHSERDY;
                    hseReadyEvents++;
                    TryResumePendingSwitch(1u);
                }
            }
        }

        private void OnPllReady()
        {
            lock(gate)
            {
                if((registers[OffsetCR >> 2] & BitPLLON) != 0 && CanLockPLL())
                {
                    registers[OffsetCR >> 2] |= BitPLLRDY;
                    pllReadyEvents++;
                    TryResumePendingSwitch(2u);
                }
            }
        }

        private void TryResumePendingSwitch(uint newlyReadySource)
        {
            uint cfgr = registers[OffsetCFGR >> 2];
            uint sw = cfgr & 0x3u;
            uint sws = (cfgr >> 2) & 0x3u;
            if(sw == newlyReadySource && sw != sws)
            {
                pendingSwitchTarget = (int)sw;
                ScheduleOneShot(switchTimer, switchDelayUs);
            }
        }

        private void OnSwitchComplete()
        {
            lock(gate)
            {
                if(pendingSwitchTarget < 0) return;
                uint target = (uint)pendingSwitchTarget;
                pendingSwitchTarget = -1;
                if(!IsSourceReady(target)) return;

                uint cfgr = registers[OffsetCFGR >> 2];
                if((cfgr & 0x3u) != target) return;

                registers[OffsetCFGR >> 2] = (cfgr & ~0xCu) | ((target & 0x3u) << 2);
                switchCount++;
                dynamicClock = true;
                ApplyEffectiveClocks(isReset: false);
            }
        }

        private bool IsSourceReady(uint source)
        {
            uint cr = registers[OffsetCR >> 2];
            switch(source)
            {
                case 0u: return (cr & BitHSIRDY) != 0;
                case 1u: return hseAvailable && (cr & BitHSERDY) != 0;
                case 2u: return (cr & BitPLLRDY) != 0;
                default: return false;
            }
        }

        private bool CanLockPLL()
        {
            uint pll = registers[OffsetPLLCFGR >> 2];
            uint m = pll & 0x3Fu;
            uint n = (pll >> 6) & 0x1FFu;
            bool useHse = (pll & (1u << 22)) != 0;
            uint cr = registers[OffsetCR >> 2];
            bool srcReady = useHse ? (hseAvailable && (cr & BitHSERDY) != 0) : ((cr & BitHSIRDY) != 0);
            return srcReady && m >= 2u && n >= 50u;
        }

        private void ComputeEffectiveFrequencies(out uint sysclk, out uint hclk, out uint pclk1, out uint pclk2, out uint timApb1, out uint timApb2)
        {
            uint cfgr = registers[OffsetCFGR >> 2];
            uint pll = registers[OffsetPLLCFGR >> 2];
            uint sws = (cfgr >> 2) & 0x3u;

            if(sws == 1u)
            {
                sysclk = hseHz;
            }
            else if(sws == 2u)
            {
                uint m = pll & 0x3Fu;
                uint n = (pll >> 6) & 0x1FFu;
                uint p = (((pll >> 16) & 0x3u) + 1u) * 2u;
                ulong fin = (pll & (1u << 22)) != 0 ? (ulong)hseHz : (ulong)HsiHz;
                sysclk = (m >= 2u && n >= 50u && p > 0u) ? (uint)(fin * n / (m * p)) : HsiHz;
            }
            else
            {
                sysclk = HsiHz;
            }

            uint ahbDiv = AhbDividers[(cfgr >> 4) & 0xFu];
            uint apb1Div = ApbDividers[(cfgr >> 10) & 0x7u];
            uint apb2Div = ApbDividers[(cfgr >> 13) & 0x7u];
            hclk = sysclk / ahbDiv;
            pclk1 = hclk / apb1Div;
            pclk2 = hclk / apb2Div;
            timApb1 = apb1Div == 1u ? pclk1 : pclk1 * 2u;
            timApb2 = apb2Div == 1u ? pclk2 : pclk2 * 2u;
        }

        private void EnsureEndpointDiscovery()
        {
            if(endpointsDiscovered) return;
            endpointsDiscovered = true;

            epUsart1 = ProbeEndpoint("sysbus.usart1", isTimer: false, isSystick: false);
            epUsart2 = ProbeEndpoint("sysbus.usart2", isTimer: false, isSystick: false);

            var apb1Timers = new List<EndpointBinding>();
            var apb2Timers = new List<EndpointBinding>();
            foreach(int n in new[] { 2, 3, 4, 5, 6, 7, 12, 13, 14 })
            {
                var b = ProbeEndpoint("sysbus.timer" + n, isTimer: true, isSystick: false);
                if(b.Peripheral != null) apb1Timers.Add(b);
            }
            foreach(int n in new[] { 1, 8, 9, 10, 11 })
            {
                var b = ProbeEndpoint("sysbus.timer" + n, isTimer: true, isSystick: false);
                if(b.Peripheral != null) apb2Timers.Add(b);
            }
            apb1TimerBindings = apb1Timers;
            apb2TimerBindings = apb2Timers;
            epTimApb1 = apb1Timers.Count > 0 ? apb1Timers[0] : EndpointBinding.Unavailable("平台未挂载 APB1 定时器");
            epTimApb2 = apb2Timers.Count > 0 ? apb2Timers[0] : EndpointBinding.Unavailable("平台未挂载 APB2 定时器");

            epSystick = ProbeEndpoint("sysbus.nvic", isTimer: false, isSystick: true);
        }

        private EndpointBinding ProbeEndpoint(string name, bool isTimer, bool isSystick)
        {
            if(!machine.TryGetByName<IPeripheral>(name, out var peripheral) || peripheral == null)
            {
                return EndpointBinding.Unavailable("平台未挂载 " + name);
            }
            var type = peripheral.GetType();
            const BindingFlags flags = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;

            if(isSystick)
            {
                // Renode NVIC 的 systick 定时器在构造时以固定频率初始化，若未提供可写属性则显式报告限制。
                var prop = type.GetProperty("SystickFrequency", flags);
                if(prop != null && prop.CanWrite)
                {
                    return new EndpointBinding(peripheral, prop, null, "dynamic", ReadNumeric(prop.GetValue(peripheral)), "-");
                }
                var field = type.GetField("systickFrequency", flags);
                uint current = field != null ? ReadNumeric(field.GetValue(peripheral)) : 0u;
                return new EndpointBinding(peripheral, null, null, "static_only", current,
                    "Renode NVIC SysTick 频率在平台加载时固定，运行中切频不会自动改写");
            }

            var freqProp = type.GetProperty("Frequency", flags);
            if(freqProp != null && freqProp.CanWrite)
            {
                return new EndpointBinding(peripheral, freqProp, null, "dynamic", ReadNumeric(freqProp.GetValue(peripheral)), "-");
            }
            var freqField = type.GetField("frequency", flags) ?? type.GetField("initialFrequency", flags);
            if(freqField != null && !freqField.IsInitOnly)
            {
                return new EndpointBinding(peripheral, null, freqField, "dynamic", ReadNumeric(freqField.GetValue(peripheral)), "-");
            }

            uint observed = freqProp != null ? ReadNumeric(freqProp.GetValue(peripheral))
                          : freqField != null ? ReadNumeric(freqField.GetValue(peripheral)) : 0u;
            string limit = isTimer
                ? "底层定时器未暴露可写 Frequency，运行中无法动态改频"
                : "底层 UART 未暴露可写 frequency，运行中无法动态改频";
            return new EndpointBinding(peripheral, null, null, "static_only", observed, limit);
        }

        private void ApplyEffectiveClocks(bool isReset)
        {
            EnsureEndpointDiscovery();
            ComputeEffectiveFrequencies(out uint sysclk, out uint hclk, out uint pclk1, out uint pclk2, out uint tim1, out uint tim2);

            bool anyChanged = false;
            anyChanged |= UpdateEndpoint(epUsart1, pclk2, checkSpuriousTimer: false);
            anyChanged |= UpdateEndpoint(epUsart2, pclk1, checkSpuriousTimer: false);
            foreach(var tb in apb1TimerBindings)
            {
                anyChanged |= UpdateEndpoint(tb, tim1, checkSpuriousTimer: !isReset);
            }
            foreach(var tb in apb2TimerBindings)
            {
                anyChanged |= UpdateEndpoint(tb, tim2, checkSpuriousTimer: !isReset);
            }
            anyChanged |= UpdateEndpoint(epSystick, hclk, checkSpuriousTimer: false);

            if(anyChanged) reclockEvents++;
        }

        private bool UpdateEndpoint(EndpointBinding binding, uint targetHz, bool checkSpuriousTimer)
        {
            if(binding == null || binding.Peripheral == null || binding.Mode != "dynamic" || targetHz == 0u)
            {
                return false;
            }
            if(binding.EffectiveHz == targetHz)
            {
                return false;
            }

            // 切频前记录定时器 SR.UIF，确保动态改频本身不会多发一次更新事件。
            uint srBefore = 0u;
            IDoubleWordPeripheral dwordTimer = checkSpuriousTimer ? binding.Peripheral as IDoubleWordPeripheral : null;
            if(dwordTimer != null)
            {
                srBefore = dwordTimer.ReadDoubleWord(0x10);
            }

            try
            {
                if(binding.Property != null)
                {
                    object converted = Convert.ChangeType(targetHz, binding.Property.PropertyType, CultureInfo.InvariantCulture);
                    binding.Property.SetValue(binding.Peripheral, converted);
                    binding.EffectiveHz = targetHz;
                }
                else if(binding.Field != null)
                {
                    object converted = Convert.ChangeType(targetHz, binding.Field.FieldType, CultureInfo.InvariantCulture);
                    binding.Field.SetValue(binding.Peripheral, converted);
                    binding.EffectiveHz = targetHz;
                }
                else
                {
                    return false;
                }
            }
            catch
            {
                binding.Mode = "static_only";
                binding.Limitation = "底层外设拒绝运行中改频";
                return false;
            }

            if(dwordTimer != null)
            {
                uint srAfter = dwordTimer.ReadDoubleWord(0x10);
                if((srBefore & 1u) == 0u && (srAfter & 1u) != 0u)
                {
                    spuriousTimerUpdates++;
                }
            }
            return true;
        }

        private static string FormatEndpoint(string id, EndpointBinding binding, uint targetHz)
        {
            if(binding == null)
            {
                return string.Format(CultureInfo.InvariantCulture, "{0},unavailable,{1},0,未探测", id, targetHz);
            }
            return string.Format(
                CultureInfo.InvariantCulture,
                "{0},{1},{2},{3},{4}",
                id,
                binding.Mode,
                targetHz,
                binding.EffectiveHz,
                string.IsNullOrEmpty(binding.Limitation) ? "-" : binding.Limitation.Replace(",", " ").Replace(";", " ").Replace("|", " ")
            );
        }

        private static uint ReadNumeric(object value)
        {
            if(value == null) return 0u;
            try { return Convert.ToUInt32(value, CultureInfo.InvariantCulture); }
            catch { return 0u; }
        }

        private static void ScheduleOneShot(LimitTimer timer, ulong delayUs)
        {
            timer.Enabled = false;
            timer.Limit = delayUs > 0 ? delayUs : 1UL;
            timer.ResetValue();
            timer.Enabled = true;
        }

        private sealed class EndpointBinding
        {
            public readonly IPeripheral Peripheral;
            public readonly PropertyInfo Property;
            public readonly FieldInfo Field;
            public string Mode;
            public uint EffectiveHz;
            public string Limitation;

            public EndpointBinding(IPeripheral peripheral, PropertyInfo prop, FieldInfo field, string mode, uint effectiveHz, string limitation)
            {
                Peripheral = peripheral;
                Property = prop;
                Field = field;
                Mode = mode;
                EffectiveHz = effectiveHz;
                Limitation = limitation;
            }

            public static EndpointBinding Unavailable(string note)
            {
                return new EndpointBinding(null, null, null, "unavailable", 0u, note);
            }
        }

        private const long OffsetCR = 0x00;
        private const long OffsetPLLCFGR = 0x04;
        private const long OffsetCFGR = 0x08;
        private const long OffsetBDCR = 0x70;
        private const long OffsetCSR = 0x74;

        private const uint BitHSION = 1u << 0;
        private const uint BitHSIRDY = 1u << 1;
        private const uint BitHSEON = 1u << 16;
        private const uint BitHSERDY = 1u << 17;
        private const uint BitPLLON = 1u << 24;
        private const uint BitPLLRDY = 1u << 25;

        private const uint ResetCR = 0x00000083u;
        private const uint ResetPLLCFGR = 0x24003010u;
        private const uint ResetCFGR = 0x00000000u;
        private const uint HsiHz = 16000000u;

        private static readonly uint[] AhbDividers = { 1, 1, 1, 1, 1, 1, 1, 1, 2, 4, 8, 16, 64, 128, 256, 512 };
        private static readonly uint[] ApbDividers = { 1, 1, 1, 1, 2, 4, 8, 16 };

        private readonly IMachine machine;
        private readonly uint hseHz;
        private readonly bool initialDynamicClock;
        private readonly object gate = new object();
        private readonly uint[] registers = new uint[0x100];
        private readonly LimitTimer hsiTimer;
        private readonly LimitTimer hseTimer;
        private readonly LimitTimer pllTimer;
        private readonly LimitTimer switchTimer;

        private bool hseAvailable = true;
        private bool dynamicClock;
        private ulong hseStartupUs = 200UL;
        private ulong pllLockUs = 150UL;
        private ulong switchDelayUs = 10UL;
        private int pendingSwitchTarget = -1;
        private int switchCount;
        private int hseReadyEvents;
        private int pllReadyEvents;
        private int reclockEvents;
        private int spuriousTimerUpdates;

        private bool endpointsDiscovered;
        private EndpointBinding epUsart1;
        private EndpointBinding epUsart2;
        private EndpointBinding epTimApb1;
        private EndpointBinding epTimApb2;
        private EndpointBinding epSystick;
        private List<EndpointBinding> apb1TimerBindings = new List<EndpointBinding>();
        private List<EndpointBinding> apb2TimerBindings = new List<EndpointBinding>();
    }
}
