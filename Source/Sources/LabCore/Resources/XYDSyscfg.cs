using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Analog;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32DMA does not model CHSEL, circular reload or HTIF for ADC1.
    // Forward each ADC1 conversion once to an enabled P2M CH0 stream pointing
    // at ADC1_DR, latch per-channel slopes at conversion time, and maintain
    // a non-intrusive transfer dump log (never reading ADC1_DR from inspector).
    public sealed class XYDADCRequest : IPeripheral, IGPIOReceiver
    {
        public XYDADCRequest(IMachine machine, STM32_ADC adc = null, XYDSerialDMA dmaRoute = null)
        {
            this.machine = machine;
            this.adc = adc;
            this.dmaRoute = dmaRoute;
            if(dmaRoute != null) dmaRoute.RegisterFlagClearObserver(OnDMAFlagsCleared);
        }

        private readonly IMachine machine;
        private readonly STM32_ADC adc;
        private readonly XYDSerialDMA dmaRoute;
        private readonly object gate = new object();

        public GPIO Stream0 { get; } = new GPIO();
        public GPIO Stream4 { get; } = new GPIO();

        private struct RampConfig
        {
            public bool Active;
            public int Current;
            public int Step;
            public int Min;
            public int Max;
        }

        private readonly RampConfig[] ramps = new RampConfig[19];
        private readonly Queue<string> transferDump = new Queue<string>();
        private int activeStream = -1;
        private uint configuredCapacity;
        private uint nativeOffset;
        private int sequenceCursor;
        private long totalTransfers, halfTransferCount, fullTransferCount, wrapCount;
        private long dmaBlockedCount, unconsumedHalves, overrunCount, drReadsByInspector;

        public void ConfigureRamp(int channel, int startCode, int stepCode, int minCode, int maxCode)
        {
            if(channel < 0 || channel >= ramps.Length) throw new ArgumentOutOfRangeException(nameof(channel));
            lock(gate)
            {
                int lo = Math.Clamp(minCode, 0, 4095);
                int hi = Math.Clamp(maxCode, lo, 4095);
                ramps[channel] = new RampConfig
                {
                    Active = true,
                    Current = Math.Clamp(startCode, lo, hi),
                    Step = stepCode,
                    Min = lo,
                    Max = hi
                };
                adc?.FeedSample((uint)ramps[channel].Current, (uint)channel, -1);
            }
        }

        public void ClearRamps()
        {
            lock(gate)
            {
                Array.Clear(ramps, 0, ramps.Length);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                Stream0.Unset();
                Stream4.Unset();
                Array.Clear(ramps, 0, ramps.Length);
                transferDump.Clear();
                activeStream = -1;
                configuredCapacity = 0;
                nativeOffset = 0;
                sequenceCursor = 0;
                totalTransfers = halfTransferCount = fullTransferCount = wrapCount = 0;
                dmaBlockedCount = unconsumedHalves = overrunCount = drReadsByInspector = 0;
            }
        }

        private void OnDMAFlagsCleared(int stream, uint clearedMask)
        {
            lock(gate)
            {
                if(stream != activeStream) return;
                if((clearedMask & 16u) != 0 && unconsumedHalves > 0) unconsumedHalves--;
                if((clearedMask & 32u) != 0 && unconsumedHalves > 0) unconsumedHalves--;
            }
        }

        private int[] ReadSequence(IBusController bus)
        {
            uint cr1 = bus.ReadDoubleWord(0x40012004u);
            uint sqr1 = bus.ReadDoubleWord(0x4001202cu);
            uint sqr2 = bus.ReadDoubleWord(0x40012030u);
            uint sqr3 = bus.ReadDoubleWord(0x40012034u);
            bool scan = (cr1 & 256u) != 0;
            int count = scan ? (int)((sqr1 >> 20) & 15u) + 1 : 1;
            var seq = new int[count];
            uint[] words = new[] { sqr3, sqr2, sqr1 };
            for(int i = 0; i < count; i++)
                seq[i] = (int)((words[i / 6] >> ((i % 6) * 5)) & 31u);
            return seq;
        }

        private bool Ready(uint address)
        {
            var bus = machine.SystemBus;
            uint cr2 = bus.ReadDoubleWord(0x40012008u);
            if((cr2 & 0x100u) == 0u) return false; // ADC1_CR2.DMA must be enabled
            uint cr = bus.ReadDoubleWord(address);
            return (cr & 0xc1u) == 1u
                && ((cr >> 25) & 7u) == 0u // ADC1 is strictly Channel 0 on DMA2 Stream0/Stream4
                && bus.ReadDoubleWord(address + 8) == 0x4001204cu
                && (bus.ReadDoubleWord(address + 4) & 0xffffu) != 0u;
        }

        private void DispatchTransfer(int streamIndex, uint baseAddr, GPIO line)
        {
            var bus = machine.SystemBus;
            uint cr = bus.ReadDoubleWord(baseAddr);
            uint left = bus.ReadDoubleWord(baseAddr + 4) & 0xffffu;
            uint m0 = bus.ReadDoubleWord(baseAddr + 12);
            int msize = (int)((cr >> 13) & 3u);
            uint width = msize < 3 ? (1u << msize) : 2u;
            bool minc = (cr & 0x400u) != 0;
            bool circ = (cr & 0x100u) != 0;

            if(activeStream != streamIndex || configuredCapacity == 0 || left > configuredCapacity)
            {
                activeStream = streamIndex;
                configuredCapacity = left;
                nativeOffset = 0;
                sequenceCursor = 0;
            }

            uint index = configuredCapacity - left;
            uint targetAddr = minc ? m0 + index * width : m0;
            uint corrected = minc ? (m0 + index * width - nativeOffset * width) : m0;
            if(corrected != m0) bus.WriteDoubleWord(baseAddr + 12, corrected);
            try { line.Blink(); }
            finally { if(corrected != m0) bus.WriteDoubleWord(baseAddr + 12, m0); }

            uint afterLeft = bus.ReadDoubleWord(baseAddr + 4) & 0xffffu;
            if(afterLeft != left - 1) return;
            dmaRoute?.RecordADCWrite(streamIndex, m0, targetAddr, width);

            // Read the latched value from SRAM destination (never read ADC1_DR).
            uint sample = 0;
            if(targetAddr >= 0x20000000u && (ulong)targetAddr + width <= 0x20020000u)
            {
                sample = width == 1 ? bus.ReadByte(targetAddr)
                    : (width == 2 ? bus.ReadWord(targetAddr) : bus.ReadDoubleWord(targetAddr));
            }

            var seq = ReadSequence(bus);
            int ch = seq.Length > 0 ? seq[sequenceCursor % seq.Length] : 0;
            sequenceCursor = seq.Length > 0 ? (sequenceCursor + 1) % seq.Length : 0;

            // Advance configured ramp for this channel so the next sample latches the next slope point.
            if(ch >= 0 && ch < ramps.Length && ramps[ch].Active)
            {
                int next = ramps[ch].Current + ramps[ch].Step;
                if(next > ramps[ch].Max) next = ramps[ch].Min;
                else if(next < ramps[ch].Min) next = ramps[ch].Max;
                ramps[ch].Current = next;
                adc?.FeedSample((uint)next, (uint)ch, -1);
            }

            totalTransfers++;
            uint halfLen = configuredCapacity >= 2 ? configuredCapacity / 2 : 1;
            int halfIdx = index < halfLen ? 0 : 1;
            if(transferDump.Count == 64) transferDump.Dequeue();
            transferDump.Enqueue(FormattableString.Invariant($"{totalTransfers},{ch},{sample},{index},{halfIdx},{wrapCount}"));

            nativeOffset = afterLeft == 0 ? 0u : nativeOffset + 1u;

            if(configuredCapacity >= 2 && afterLeft == configuredCapacity / 2)
            {
                halfTransferCount++;
                unconsumedHalves++;
                if(unconsumedHalves > 2) overrunCount++;
                dmaRoute?.NotifyNativeFlag(streamIndex, 16u);
            }
            if(afterLeft == 0)
            {
                fullTransferCount++;
                unconsumedHalves++;
                if(unconsumedHalves > 2) overrunCount++;
                dmaRoute?.NotifyNativeFlag(streamIndex, 32u);
                if(circ)
                {
                    bus.WriteDoubleWord(baseAddr + 4, configuredCapacity);
                    wrapCount++;
                }
            }
        }

        public void OnGPIO(int number, bool value)
        {
            if(!value) return;
            lock(gate)
            {
                if(Ready(0x40026410u)) DispatchTransfer(0, 0x40026410u, Stream0);
                else if(Ready(0x40026470u)) DispatchTransfer(4, 0x40026470u, Stream4);
                else dmaBlockedCount++;
            }
        }

        // Non-intrusive snapshot: reads ADC1_SR/CR1/CR2/SMPR1/SMPR2/SQR1..3 and DMA2 config,
        // NEVER reads ADC1_DR (0x4001204C).
        public string CircularSnapshot()
        {
            lock(gate)
            {
                var bus = machine.SystemBus;
                uint sr = bus.ReadDoubleWord(0x40012000u);
                uint cr1 = bus.ReadDoubleWord(0x40012004u);
                uint cr2 = bus.ReadDoubleWord(0x40012008u);
                uint smpr1 = bus.ReadDoubleWord(0x4001200cu);
                uint smpr2 = bus.ReadDoubleWord(0x40012010u);
                var seq = ReadSequence(bus);
                int stream = activeStream >= 0 ? activeStream : 0;
                uint baseAddr = stream == 4 ? 0x40026470u : 0x40026410u;
                uint rem = bus.ReadDoubleWord(baseAddr + 4) & 0xffffu;
                int resCode = (int)((cr1 >> 24) & 3u);
                int resBits = 12 - resCode * 2;
                int scan = (cr1 & 256u) != 0 ? 1 : 0;
                int cont = (cr2 & 2u) != 0 ? 1 : 0;
                int dmaEn = (cr2 & 256u) != 0 ? 1 : 0;
                int dds = (cr2 & 512u) != 0 ? 1 : 0;
                uint exten = (cr2 >> 28) & 3u;
                uint extsel = (cr2 >> 24) & 15u;
                int ovr = (sr & 32u) != 0 ? 1 : 0;
                var sampleCodes = new string[seq.Length];
                for(int i = 0; i < seq.Length; i++)
                {
                    int ch = seq[i];
                    int code = ch >= 10 ? (int)((smpr1 >> ((ch - 10) * 3)) & 7u) : (int)((smpr2 >> (ch * 3)) & 7u);
                    sampleCodes[i] = code.ToString(System.Globalization.CultureInfo.InvariantCulture);
                }
                string seqStr = string.Join(",", seq);
                string smpStr = string.Join(",", sampleCodes);
                string dumpStr = transferDump.Count == 0 ? "-" : string.Join(";", transferDump);
                return FormattableString.Invariant(
                    $"ADCCIRC_{stream} {resBits} {scan} {cont} {dmaEn} {dds} {exten} {extsel} {configuredCapacity} {rem} {totalTransfers} {halfTransferCount} {fullTransferCount} {wrapCount} {dmaBlockedCount} {unconsumedHalves} {overrunCount} {ovr} {drReadsByInspector}|{seqStr}|{smpStr}|{dumpStr}");
            }
        }
    }

    // STM32F407 SYSCFG external interrupt port multiplexer.
    public sealed class XYDSyscfg : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver, INumberedGPIOOutput
    {
        public XYDSyscfg()
        {
            var lines = new Dictionary<int, IGPIO>();
            for(var pin = 0; pin < Pins; pin++)
            {
                lines.Add(pin, new GPIO());
            }
            Connections = lines;
        }

        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        public long Size => 0x400;

        public void OnGPIO(int number, bool value)
        {
            if(number < 0 || number >= levels.Length)
            {
                return;
            }
            levels[number] = value;
            var pin = number % Pins;
            if(Port(pin) == number / Pins)
            {
                Connections[pin].Set(value);
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            var index = Index(offset);
            return index >= 0 ? configuration[index] : 0u;
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            var index = Index(offset);
            if(index < 0)
            {
                return;
            }
            var previous = configuration[index];
            configuration[index] = value & 0xFFFF;
            for(var field = 0; field < 4; field++)
            {
                if(((previous ^ value) & (0xFu << (field * 4))) == 0)
                {
                    continue;
                }
                var pin = index * 4 + field;
                var port = Port(pin);
                Connections[pin].Set(port < Ports && levels[port * Pins + pin]);
            }
        }

        public void Reset()
        {
            Array.Clear(configuration, 0, configuration.Length);
            Array.Clear(levels, 0, levels.Length);
            foreach(var output in Connections.Values)
            {
                output.Unset();
            }
        }

        private int Port(int pin) => (int)((configuration[pin / 4] >> ((pin % 4) * 4)) & 0xF);
        private static int Index(long offset) => offset >= 8 && offset <= 20 && offset % 4 == 0 ? (int)((offset - 8) / 4) : -1;

        private const int Pins = 16;
        private const int Ports = 11;
        private readonly bool[] levels = new bool[Ports * Pins];
        private readonly uint[] configuration = new uint[4];
    }
}

namespace Antmicro.Renode.Peripherals.Lab
{
    using Antmicro.Renode.Peripherals.UART;

    // Host-side endpoint for an actual Renode UART, accessed through the private Monitor.
    public sealed class UARTCapture : IPeripheral
    {
        public UARTCapture(IUART uart, XYDTrace trace, int txSource)
        {
            this.uart = uart;
            this.trace = trace;
            this.txSource = txSource;
            uart.CharReceived += Record;
        }

        public void Inject(string hex)
        {
            var bytes = Convert.FromHexString(hex);
            foreach(var value in bytes)
            {
                trace.Bus(txSource + 1, value);
                uart.WriteChar(value);
            }
        }

        // The monitor returns only metadata. Large binary bursts never pass through
        // the interactive console's line editor or the text decoder.
        public string DrainBuffer()
        {
            lock(received)
            {
                if(received.Count == 0) return "BUFFER_0 0";
                var root = Environment.GetEnvironmentVariable("XYD_SESSION_ROOT");
                var path = Path.Combine(root, txSource == 256 ? "rx1.bin" : "rx2.bin");
                File.WriteAllBytes(path, received.ToArray());
                var report = "BUFFER_" + received.Count + " " + lost;
                received.Clear();
                lost = 0;
                return report;
            }
        }

        public void Reset()
        {
            lock(received)
            {
                received.Clear();
                lost = 0;
            }
        }

        private long lost;
        private void Record(byte value)
        {
            trace.Bus(txSource, value);
            lock(received)
            {
                if(received.Count == 131072)
                {
                    received.Dequeue();
                    lost++;
                }
                received.Enqueue(value);
            }
        }

        private readonly IUART uart;
        private readonly XYDTrace trace;
        private readonly int txSource;
        private readonly Queue<byte> received = new Queue<byte>();
    }
}

namespace Antmicro.Renode.Peripherals.Lab
{
    using Antmicro.Renode.Peripherals.DMA;
    using Antmicro.Renode.Peripherals.Timers;
    using Antmicro.Renode.Time;
    using Antmicro.Renode.Peripherals.UART;

    // UART RX uses the native DMA copy and TC IRQ. Timed TX, SRAM copy and
    // supplemental flags share each stream's NVIC input with its native IRQ.
    public sealed class XYDSerialDMA : IPeripheral, IGPIOReceiver, INumberedGPIOOutput
    {
        public XYDSerialDMA(IMachine machine, STM32DMA dma, STM32_UART uart, XYDTrace trace, int port)
        {
            this.machine = machine;
            this.dma = dma;
            this.uart = uart;
            this.trace = trace;
            controller = 3-port;
            tx = port==1 ? 7 : 6;
            var lines = new Dictionary<int,IGPIO>();
            for(int i=0;i<8;i++) lines.Add(i,new GPIO());
            Connections=lines;
            streams = port == 1 ? new[] { 2, 5 } : new[] { 5 };
            dr = port == 1 ? 0x40011004u : 0x40004404u;
        }

        public void Attach()
        {
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(dma, BeforeWrite);
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(dma, AfterRead);
            // STM32F4 SPL uses volatile uint16_t USART registers. Bus hooks
            // are width-specific, including reads used by the SR/DR sequence.
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(uart, ObserveWrite);
            machine.SystemBus.SetHookBeforePeripheralWrite<ushort>(uart,
                (value,offset) => (ushort)ObserveWrite(value,offset));
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(uart, ObserveRead);
            machine.SystemBus.SetHookAfterPeripheralRead<ushort>(uart,
                (value,offset) => (ushort)ObserveRead(value,offset));
        }

        private uint ObserveWrite(uint value, long offset)
        {
            // DMAT is a tag in STM32_UART. DMAR and the other fields are native.
            if(offset!=20) return value;
            dmat=value & 128;
            return value & ~128u;
        }

        private static long Base(int id) => 16 + 24 * id;
        private const uint DBM = 1u<<18, CT = 1u<<19;
        private const uint Route = (7u<<25) | (3u<<16); // CHSEL, PL
        private const uint Extra = Route | DBM | CT | 0x10c;
        private const uint SPI1_BASE = 0x40013000u, SPI1_DR = 0x4001300cu;
        private const uint I2C1_BASE = 0x40005400u, I2C1_DR = 0x40005410u;
        private const uint I2C2_BASE = 0x40005800u, I2C2_DR = 0x40005810u;
        private const uint GPIOB_ODR = 0x40020414u;
        private readonly uint[] other = new uint[8], flags = new uint[8], managed = new uint[8];
        private readonly bool[] native = new bool[8];
        private readonly bool[] tcFiredForArm = new bool[8];
        private readonly LimitTimer[] timers = new LimitTimer[8];
        private readonly long[] htCount = new long[8], tcCount = new long[8], teCount = new long[8];
        private readonly long[] switchCount = new long[8], abortCount = new long[8];
        private readonly string[] pathMode = new[] { "idle","idle","idle","idle","idle","idle","idle","idle" };
        private readonly string[] lastError = new[] { "none","none","none","none","none","none","none","none" };
        private readonly string[] streamBus = new[] { "MEM2MEM","MEM2MEM","MEM2MEM","MEM2MEM","MEM2MEM","MEM2MEM","MEM2MEM","MEM2MEM" };
        private readonly int controller, tx;
        private uint dmat;
        private long busSeq;
        private readonly Queue<string> busJournal = new Queue<string>();
        private Action<int, uint> flagClearObserver;
        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        private static int Shift(int id) => (id%4)*6 + ((id%4)>=2 ? 4 : 0);

        public void RegisterFlagClearObserver(Action<int, uint> observer) => flagClearObserver = observer;

        private void RecordBusDMA(string busName, int stream, string phase, uint dmaCount, uint rem, int lastByte, string note)
        {
            lock(busJournal)
            {
                busSeq++;
                if(busJournal.Count == 128) busJournal.Dequeue();
                busJournal.Enqueue(FormattableString.Invariant($"{busSeq},{busName},{stream},{phase},{dmaCount},{rem},{lastByte},{note}"));
            }
        }

        public string BusDMAJournal()
        {
            lock(busJournal)
            {
                return FormattableString.Invariant($"BUSDMA_{controller}|{(busJournal.Count==0 ? "-" : string.Join(";", busJournal))}");
            }
        }

        public void RecordADCWrite(int stream, uint origin, uint target, uint width)
        {
            trace.RecordRAMWrite(controller, stream, origin, target, width);
        }

        public void NotifyNativeFlag(int id, uint flag)
        {
            if(id < 0 || id >= 8) return;
            if((flag & 16u) != 0) htCount[id]++;
            if((flag & 32u) != 0) tcCount[id]++;
            Flag(id, flag);
        }

        private void UpdateIRQ(int id)
        {
            uint cr = Control(id);
            Connections[id].Set(native[id] || (flags[id] & ((cr & 28) << 1)) != 0);
        }

        private bool IsSpi1(uint par) => controller == 2 && par == SPI1_DR;
        private bool IsI2c(uint par) => controller == 1 && (par == I2C1_DR || par == I2C2_DR);
        private string UartBusName() => controller == 2 ? "USART1" : "USART2";

        private uint BeforeWrite(uint value, long offset)
        {
            if(offset==8 || offset==12)
            {
                int start = offset==8 ? 0 : 4;
                for(int id=start; id<start+4; id++) {
                    uint cleared = (value>>Shift(id)) & 0x3du;
                    flags[id] &= ~cleared;
                    if(cleared != 0) flagClearObserver?.Invoke(id, cleared);
                    UpdateIRQ(id);
                }
                return value;
            }
            if(offset<16 || offset>=16+8*24) return value;
            int s = (int)((offset-16)/24);
            long b = Base(s);
            if(offset==b+16) other[s]=value;
            if(offset==b+4) capacity[s]=value & 65535;
            if(offset!=b) return value;
            uint par = dma.ReadDoubleWord(b+8);
            bool wasActive = (managed[s] & 1u) != 0;
            bool illegalDir = (value & 0xc0u) == 0xc0u;
            bool copy = (value & 0xc0u) == 0x80u;
            bool send = (value & 0xc0u) == 0x40u && par == dr;
            bool rx = (value & 0xc0u) == 0u && par == dr && Array.IndexOf(streams, s) >= 0;
            bool isSpi = IsSpi1(par) && ((value & 0xc0u) == 0x40u || (value & 0xc0u) == 0x00u);
            bool isI2c = IsI2c(par) && ((value & 0xc0u) == 0x40u || (value & 0xc0u) == 0x00u);
            bool isAdc = controller == 2 && (s == 0 || s == 4) && par == 0x4001204cu;
            bool isSdio = controller == 2 && (s == 3 || s == 6) && par == 0x40012c80u;
            if(timers[s]!=null) timers[s].Enabled=false;
            if(wasActive && (value & 1u)==0)
            {
                uint rem = dma.ReadDoubleWord(b+4) & 0xffffu;
                abortCount[s]++;
                lastError[s]="mid_transfer_disable";
                tcFiredForArm[s]=true;
                string abortMode = pathMode[s]=="managed_spi" ? "SPI" : (pathMode[s]=="managed_i2c" ? "I2C" : ((managed[s] & 0xc0u)==0x40u ? "TX" : "COPY"));
                Log(s, abortMode, "ABORT", rem, par, dma.ReadDoubleWord(b+12));
                RecordBusDMA(streamBus[s], s, "ABORT", capacity[s] >= rem ? capacity[s] - rem : 0u, rem, -1, "mid_transfer_disable");
            }
            if(s==tx && par==dr) lock(txPreview)
            {
                if(txState=="active") { txState="stopped"; txEnd=trace.MediaTime(); }
            }
            managed[s]=0;
            // DMA_Init writes CR before PAR. Retain the actual fields even
            // while the destination is unknown, for DMA_Cmd's read/modify/write.
            // Replace, never accumulate, so CH0 and low priority clear old bits.
            tags[s]=value & Route;
            // SPI3_RX 在 DMA1 Stream0 上使用双缓冲。保留原生模型未回读的 DBM/CT。
            if(controller == 1 && s == 0 && par == 0x40003c0cu)
                tags[s] |= value & (DBM | CT);
            if(illegalDir)
            {
                managed[s]=value;
                if((value & 1u)!=0) FailWith(s, "COPY", "illegal_direction", par, dma.ReadDoubleWord(b+12));
                UpdateIRQ(s);
                return value & ~(Extra | 1u);
            }
            if(!send && !copy && !rx && !isSpi && !isI2c)
            {
                if(isSdio && (value & 1u)!=0)
                {
                    if(((value >> 25) & 7u) != 4u)
                    {
                        lastError[s]="invalid_channel";
                        teCount[s]++;
                        Flag(s, 8);
                        return value & ~(Route | 1u);
                    }
                    pathMode[s]="direct_sdio";
                    lastError[s]="none";
                    // SDIO 在 CMD17/18/24/25 到达后才搬运。原生 DMA 若在 EN 时抢先
                    // 写 FIFO，会消耗 NDTR，甚至把下一扇区数据写进上一条命令的地址。
                    tags[s] |= 1u;
                    return value & ~(Route | 1u);
                }
                else if(isAdc && (value & 1u)!=0)
                {
                    if(((value >> 25) & 7u) != 0u)
                    {
                        lastError[s]="invalid_channel";
                        teCount[s]++;
                        Flag(s, 8);
                        return value & ~(Route | 1u);
                    }
                    pathMode[s]="observe_native";
                    lastError[s]="none";
                }
                else if(par == dr && (value & 1u)!=0)
                {
                    // Wrong stream for USART1/USART2 RX or TX
                    streamBus[s] = UartBusName();
                    lastError[s]="invalid_channel";
                    teCount[s]++;
                    RecordBusDMA(streamBus[s], s, "ERROR", 0, dma.ReadDoubleWord(b+4) & 0xffffu, -1, "invalid_channel");
                    Flag(s, 8);
                    return value & ~(Route | 1u);
                }
                else if((value & 1u)!=0)
                {
                    pathMode[s]="observe_native";
                }
                return value & ~Route;
            }
            tags[s]=value & Extra;
            if(rx) {
                if((value & DBM)!=0) tags[s]|=256;
                streamBus[s] = UartBusName();
                if((value & 1u)!=0) {
                    if(((value >> 25) & 7u) != 4u)
                    {
                        lastError[s]="invalid_channel";
                        teCount[s]++;
                        RecordBusDMA(streamBus[s], s, "ERROR", 0, dma.ReadDoubleWord(b+4) & 0xffffu, -1, "invalid_channel");
                        Flag(s, 8);
                        return value & ~(Extra | 1u);
                    }
                    pathMode[s]="observe_native";
                    lastError[s]="none";
                    tcFiredForArm[s]=false;
                }
                return value & ~Extra;
            }
            // The native controller would perform the entire copy in the EN write.
            // Keep its EN clear for timed transfers and expose the model's EN to firmware.
            managed[s]=value;
            if((value & 1u)!=0)
            {
                if(isSpi) StartSPI(s);
                else if(isI2c) StartI2C(s, par);
                else StartTimed(s,send);
            }
            UpdateIRQ(s);
            return value & ~(Extra | 1u);
        }

        private uint AfterRead(uint value, long offset)
        {
            if(offset==0 || offset==4)
            {
                int start = offset==0 ? 0 : 4;
                for(int id=start; id<start+4; id++) value |= flags[id]<<Shift(id);
                return value;
            }
            if(offset<16 || offset>=16+8*24) return value;
            int s=(int)((offset-16)/24);
            if(offset==Base(s)) return managed[s]!=0 ? managed[s] : value | tags[s];
            if(offset==Base(s)+16) return other[s];
            return value;
        }
        private uint Control(int id) => managed[id]!=0 ? managed[id] : (dma.ReadDoubleWord(Base(id)) | tags[id]);

        private void Log(int id, string mode, string action, uint left, uint source, uint target)
        {
            uint cr = Control(id);
            trace.DMAEvent(controller,id,mode,action,left,(cr & CT)!=0 ? 1 : 0,source,target);
        }
        private void Flag(int id, uint flag)
        {
            flags[id]|=flag;
            UpdateIRQ(id);
        }
        private void FailWith(int id, string mode, string reason, uint source, uint target)
        {
            lastError[id]=reason;
            teCount[id]++;
            managed[id] &= ~1u;
            tcFiredForArm[id]=true;
            if(timers[id]!=null) timers[id].Enabled=false;
            if(id==tx && mode=="TX") lock(txPreview)
            {
                txState="error";
                txEnd=trace.MediaTime();
            }
            uint rem = dma.ReadDoubleWord(Base(id)+4) & 0xffffu;
            Log(id,mode,"ERROR",rem,source,target);
            RecordBusDMA(streamBus[id], id, "ERROR", 0, rem, -1, reason);
            Flag(id,8);
        }

        private void EnsureTimer(int id, ulong limit, Action handler)
        {
            if(timers[id]!=null) timers[id].Enabled=false;
            var timer = new LimitTimer(machine.ClockSource,1000000,this,"stream"+id+"_"+busSeq,
                workMode: WorkMode.Periodic,eventEnabled: true);
            timer.Enabled=false;
            timer.Limit=limit;
            timer.LimitReached += handler;
            timers[id]=timer;
            timer.ResetValue();
        }

        private void StartSPI(int id)
        {
            long b = Base(id);
            uint cr = managed[id], count = dma.ReadDoubleWord(b+4) & 0xffffu, par = dma.ReadDoubleWord(b+8), m0 = dma.ReadDoubleWord(b+12);
            bool isTx = (cr & 0xc0u) == 0x40u;
            int psizeCode = (int)((cr >> 11) & 3u), msizeCode = (int)((cr >> 13) & 3u);
            uint ch = (cr >> 25) & 7u;
            capacity[id] = count;
            pathMode[id] = "managed_spi";
            streamBus[id] = "SPI1";
            tcFiredForArm[id] = false;
            string err = "none";
            if(count == 0) err = "zero_ndtr";
            else if(ch != 3u || (isTx && id != 3 && id != 5) || (!isTx && id != 0 && id != 2)) err = "invalid_channel";
            else if(psizeCode != 0 || msizeCode != 0) err = "width_mismatch";
            else if(isTx ? !ValidRead(m0, (cr & 1024u) != 0 ? count : 1u) : !Valid(m0, (cr & 1024u) != 0 ? count : 1u)) err = "out_of_bounds";
            if(err != "none") { FailWith(id, "SPI", err, isTx ? m0 : par, isTx ? par : m0); return; }
            lastError[id] = "none";
            bool csLow = (machine.SystemBus.ReadDoubleWord(GPIOB_ODR) & 0x4000u) == 0u;
            Log(id, "SPI", "ARM", count, isTx ? m0 : par, isTx ? par : m0);
            RecordBusDMA("SPI1", id, isTx ? "SPI_TX_ARM" : "SPI_RX_ARM", count, count, -1, csLow ? "cs_low" : "cs_high");
            if(isTx)
            {
                EnsureTimer(id, 2UL, () => TickSPI(id));
                timers[id].Enabled = true;
            }
        }

        private void TickSPI(int txId)
        {
            uint txCr = managed[txId];
            if((txCr & 1u) == 0) return;
            var bus = machine.SystemBus;
            uint cr2 = bus.ReadDoubleWord(SPI1_BASE + 4u);
            if((cr2 & 2u) == 0) return; // SPI1_CR2.TXDMAEN
            long b = Base(txId);
            uint left = dma.ReadDoubleWord(b+4) & 0xffffu;
            if(left == 0 || left > capacity[txId])
            { FailWith(txId, "SPI", "zero_ndtr", dma.ReadDoubleWord(b+12), SPI1_DR); return; }
            uint m0 = dma.ReadDoubleWord(b+12);
            uint step = capacity[txId] - left;
            uint src = (txCr & 1024u) != 0 ? m0 + step : m0;
            if(!ValidRead(src, 1u)) { FailWith(txId, "SPI", "out_of_bounds", src, SPI1_DR); return; }
            bool csLow = (bus.ReadDoubleWord(GPIOB_ODR) & 0x4000u) == 0u;
            byte txByte = bus.ReadByte(src);
            bus.WriteDoubleWord(SPI1_DR, txByte);
            byte rxByte = (byte)(bus.ReadDoubleWord(SPI1_DR) & 0xffu);

            // Lock-step full-duplex SPI1 RX DMA stream (Stream 0 or Stream 2, CH3, RXDMAEN=bit0).
            if((cr2 & 1u) != 0)
            {
                int rxId = -1;
                if((managed[0] & 1u) != 0 && pathMode[0] == "managed_spi" && (managed[0] & 0xc0u) == 0u) rxId = 0;
                else if((managed[2] & 1u) != 0 && pathMode[2] == "managed_spi" && (managed[2] & 0xc0u) == 0u) rxId = 2;
                if(rxId >= 0)
                {
                    long rb = Base(rxId);
                    uint rxCr = managed[rxId];
                    uint rxLeft = dma.ReadDoubleWord(rb+4) & 0xffffu;
                    if(rxLeft > 0 && rxLeft <= capacity[rxId])
                    {
                        uint rm0 = dma.ReadDoubleWord(rb+12);
                        uint rstep = capacity[rxId] - rxLeft;
                        uint rdst = (rxCr & 1024u) != 0 ? rm0 + rstep : rm0;
                        if(Valid(rdst, 1u))
                        {
                            bus.WriteByte(rdst, rxByte);
                            trace.RecordRAMWrite(controller, rxId, rm0, rdst, 1);
                            moved[rxId]++;
                            rxLeft--;
                            dma.WriteDoubleWord(rb+4, rxLeft);
                            if(rxLeft == 0 && !tcFiredForArm[rxId])
                            {
                                tcFiredForArm[rxId] = true;
                                tcCount[rxId]++;
                                managed[rxId] &= ~1u;
                                Log(rxId, "SPI", "TC", 0, SPI1_DR, rdst);
                                RecordBusDMA("SPI1", rxId, "SPI_RX_TC", capacity[rxId], 0, rxByte, csLow ? "cs_low" : "cs_high");
                                Flag(rxId, 32);
                            }
                            else if(capacity[rxId] >= 2 && rxLeft == capacity[rxId] / 2)
                            {
                                htCount[rxId]++;
                                Log(rxId, "SPI", "HT", rxLeft, SPI1_DR, rdst);
                                Flag(rxId, 16);
                            }
                        }
                    }
                }
            }

            moved[txId]++;
            left--;
            dma.WriteDoubleWord(b+4, left);
            if(left == 0)
            {
                timers[txId].Enabled = false;
                managed[txId] &= ~1u;
                if(!tcFiredForArm[txId])
                {
                    tcFiredForArm[txId] = true;
                    tcCount[txId]++;
                    Log(txId, "SPI", "TC", 0, src, SPI1_DR);
                    RecordBusDMA("SPI1", txId, "SPI_TX_TC", capacity[txId], 0, txByte, csLow ? "cs_low" : "cs_high");
                    Flag(txId, 32);
                }
            }
            else if(capacity[txId] >= 2 && left == capacity[txId] / 2)
            {
                htCount[txId]++;
                Log(txId, "SPI", "HT", left, src, SPI1_DR);
                Flag(txId, 16);
            }
        }

        private void StartI2C(int id, uint par)
        {
            long b = Base(id);
            uint cr = managed[id], count = dma.ReadDoubleWord(b+4) & 0xffffu, m0 = dma.ReadDoubleWord(b+12);
            bool isTx = (cr & 0xc0u) == 0x40u;
            bool isI2c1 = par == I2C1_DR;
            string busName = isI2c1 ? "I2C1" : "I2C2";
            uint expectedCh = isI2c1 ? 1u : 7u;
            bool streamOk = isI2c1
                ? (isTx ? (id == 6 || id == 7) : (id == 0 || id == 5))
                : (isTx ? (id == 7) : (id == 2 || id == 3));
            int psizeCode = (int)((cr >> 11) & 3u), msizeCode = (int)((cr >> 13) & 3u);
            uint ch = (cr >> 25) & 7u;
            capacity[id] = count;
            pathMode[id] = "managed_i2c";
            streamBus[id] = busName;
            tcFiredForArm[id] = false;
            string err = "none";
            if(count == 0) err = "zero_ndtr";
            else if(ch != expectedCh || !streamOk) err = "invalid_channel";
            else if(psizeCode != 0 || msizeCode != 0) err = "width_mismatch";
            else if(isTx ? !ValidRead(m0, (cr & 1024u) != 0 ? count : 1u) : !Valid(m0, (cr & 1024u) != 0 ? count : 1u)) err = "out_of_bounds";
            if(err != "none") { FailWith(id, "I2C", err, isTx ? m0 : par, isTx ? par : m0); return; }
            lastError[id] = "none";
            uint i2cBase = isI2c1 ? I2C1_BASE : I2C2_BASE;
            Log(id, "I2C", "ARM", count, isTx ? m0 : par, isTx ? par : m0);
            RecordBusDMA(busName, id, isTx ? "I2C_TX_ARM" : "I2C_RX_ARM", count, count, -1, isTx ? "tx_arm" : "rx_arm");
            EnsureTimer(id, 2UL, () => TickI2C(id, i2cBase, busName));
            timers[id].Enabled = true;
        }

        private void TickI2C(int id, uint i2cBase, string busName)
        {
            uint cr = managed[id];
            if((cr & 1u) == 0) return;
            var bus = machine.SystemBus;
            uint i2cCr2 = bus.ReadDoubleWord(i2cBase + 4u);
            if((i2cCr2 & 0x800u) == 0) return; // I2C_CR2.DMAEN (bit 11)
            bool lastBit = (i2cCr2 & 0x1000u) != 0; // I2C_CR2.LAST (bit 12)
            uint sr1 = bus.ReadDoubleWord(i2cBase + 0x14u);
            long b = Base(id);
            uint left = dma.ReadDoubleWord(b+4) & 0xffffu;
            uint m0 = dma.ReadDoubleWord(b+12);
            bool isTx = (cr & 0xc0u) == 0x40u;
            if((sr1 & 0x400u) != 0) // AF (NACK)
            {
                FailWith(id, "I2C", "i2c_nack", isTx ? m0 : i2cBase + 0x10u, isTx ? i2cBase + 0x10u : m0);
                return;
            }
            if(left == 0 || left > capacity[id])
            { FailWith(id, "I2C", "zero_ndtr", m0, i2cBase + 0x10u); return; }
            uint step = capacity[id] - left;
            uint memAddr = (cr & 1024u) != 0 ? m0 + step : m0;
            if(isTx)
            {
                if((sr1 & 0x84u) == 0) return; // TXE (bit7) or BTF (bit2)
                if(!ValidRead(memAddr, 1u)) { FailWith(id, "I2C", "out_of_bounds", memAddr, i2cBase + 0x10u); return; }
                byte val = bus.ReadByte(memAddr);
                bus.WriteDoubleWord(i2cBase + 0x10u, val);
                moved[id]++;
                left--;
                dma.WriteDoubleWord(b+4, left);
                if(step == 0)
                {
                    RecordBusDMA(busName, id, "REG_PTR", 1, left, val, "reg_ptr");
                }
                if(left == 0)
                {
                    timers[id].Enabled = false;
                    managed[id] &= ~1u;
                    if(!tcFiredForArm[id])
                    {
                        tcFiredForArm[id] = true;
                        tcCount[id]++;
                        Log(id, "I2C", "TC", 0, memAddr, i2cBase + 0x10u);
                        RecordBusDMA(busName, id, "I2C_TX_TC", capacity[id], 0, val, "tx_done");
                        Flag(id, 32);
                    }
                }
                else if(capacity[id] >= 2 && left == capacity[id] / 2)
                {
                    htCount[id]++;
                    Log(id, "I2C", "HT", left, memAddr, i2cBase + 0x10u);
                    Flag(id, 16);
                }
            }
            else
            {
                if((sr1 & 0x40u) == 0) return; // RXNE (bit6)
                if(!Valid(memAddr, 1u)) { FailWith(id, "I2C", "out_of_bounds", i2cBase + 0x10u, memAddr); return; }
                if(left == 1 && lastBit)
                {
                    uint i2cCr1 = bus.ReadDoubleWord(i2cBase);
                    bus.WriteDoubleWord(i2cBase, i2cCr1 & ~0x400u); // Clear ACK for tail NACK
                    RecordBusDMA(busName, id, "TAIL_NACK", capacity[id], 1, -1, "last_nack");
                }
                byte val = (byte)(bus.ReadDoubleWord(i2cBase + 0x10u) & 0xffu);
                bus.WriteByte(memAddr, val);
                trace.RecordRAMWrite(controller, id, m0, memAddr, 1);
                moved[id]++;
                left--;
                dma.WriteDoubleWord(b+4, left);
                if(left == 0)
                {
                    timers[id].Enabled = false;
                    managed[id] &= ~1u;
                    if(!tcFiredForArm[id])
                    {
                        tcFiredForArm[id] = true;
                        tcCount[id]++;
                        Log(id, "I2C", "TC", 0, i2cBase + 0x10u, memAddr);
                        RecordBusDMA(busName, id, "I2C_RX_TC", capacity[id], 0, val, lastBit ? "last_nack" : "rx_done");
                        Flag(id, 32);
                    }
                }
                else if(capacity[id] >= 2 && left == capacity[id] / 2)
                {
                    htCount[id]++;
                    Log(id, "I2C", "HT", left, i2cBase + 0x10u, memAddr);
                    Flag(id, 16);
                }
            }
        }

        private void StartTimed(int id, bool send)
        {
            long b=Base(id);
            uint cr=managed[id], count=dma.ReadDoubleWord(b+4) & 0xffffu, par=dma.ReadDoubleWord(b+8), m0=dma.ReadDoubleWord(b+12);
            uint m1=other[id];
            int psizeCode=(int)((cr>>11)&3), msizeCode=(int)((cr>>13)&3);
            uint width=msizeCode<3 ? (1u<<msizeCode) : 8u;
            bool dbm=(cr & DBM)!=0;
            uint src=send ? m0 : par, dst=send ? dr : m0;
            string mode=send ? "TX" : "COPY";
            capacity[id]=count;
            pathMode[id]=send ? "managed_tx" : "managed_copy";
            streamBus[id]=send ? UartBusName() : "MEM2MEM";
            tcFiredForArm[id]=false;
            if(send && id==tx)
            {
                lock(txPreview)
                {
                    if(txState!="none")
                    {
                        if(txHistory.Count==31) txHistory.Dequeue();
                        txHistory.Enqueue(Attempt());
                    }
                    txSequence++;
                    txBegin=trace.MediaTime();
                    txFirst=txEnd=-1;
                    txPreview.Clear();
                    txState="active";
                    txTotal=count;
                    txMoved=0;
                    txOrigin=m0;
                    txControl=cr;
                }
            }
            string err="none";
            if(!send && controller!=2) err="dma1_m2m_unsupported";
            else if(count==0) err="zero_ndtr";
            else if(psizeCode>=3 || msizeCode>=3 || psizeCode!=msizeCode) err="width_mismatch";
            else if(send && (id!=tx || ((cr>>25)&7)!=4)) err="invalid_channel";
            else if(send && ((cr & (DBM|256))!=0 || width!=1 || (cr & 512)!=0)) err="width_mismatch";
            else if(m0%width!=0 || (!send && par%width!=0) || (!send && dbm && m1%width!=0)) err="misaligned";
            else if(send ? !ValidRead(m0,(cr&1024)!=0 ? width*count : width) : !Valid(m0,(cr&1024)!=0 ? width*count : width)) err="out_of_bounds";
            else if(!send && !ValidRead(par,(cr&512)!=0 ? width*count : width)) err="out_of_bounds";
            else if(!send && dbm && !Valid(m1,(cr&1024)!=0 ? width*count : width)) err="out_of_bounds";
            if(err!="none") { FailWith(id,mode,err,src,dst); return; }
            lastError[id]="none";
            EnsureTimer(id, send ? CharacterTime() : 2UL, () => Tick(id));
            Log(id,mode,"ARM",count,src,dst);
            if(send) RecordBusDMA(UartBusName(), id, "TX_ARM", count, count, -1, "tx_req");
            timers[id].Enabled=true;
        }

        private ulong CharacterTime()
        {
            ulong baud=uart.BaudRate;
            return baud==0 ? 100UL : (10000000UL+baud-1)/baud;
        }

        private void Tick(int id)
        {
            uint cr=managed[id];
            if((cr&1)==0) return;
            bool send=(cr&0xc0)==0x40;
            if(send)
            {
                ulong delay=CharacterTime();
                if(timers[id].Limit!=delay) timers[id].Limit=delay;
                if(dmat==0 || uart.BaudRate==0 || (uart.ReadDoubleWord(12)&0x2008)!=0x2008) return;
            }
            long b=Base(id);
            uint left=dma.ReadDoubleWord(b+4) & 0xffffu, width=1u<<(int)((cr>>13)&3);
            bool dbm=!send && (cr & DBM)!=0;
            bool circ=!send && (dbm || (cr & 256u)!=0);
            bool second=dbm && (cr & CT)!=0;
            uint m0=dma.ReadDoubleWord(b+12);
            uint memBase=second ? other[id] : m0;
            uint source=send ? m0 : dma.ReadDoubleWord(b+8);
            uint target=send ? dr : memBase;
            uint step=(capacity[id]-left)*width;
            if((cr & (send ? 1024u : 512u))!=0) source+=step;
            if(!send && (cr&1024)!=0) target+=step;
            string mode=send ? "TX" : "COPY";
            if(left==0 || left>capacity[id])
            { FailWith(id,mode,"zero_ndtr",source,target); return; }
            if((send && !ValidRead(source,width)) || (!send && (!ValidRead(source,width) || !Valid(target,width))))
            { FailWith(id,mode,"out_of_bounds",source,target); return; }
            if(left==capacity[id]) Log(id,mode,"REQUEST",left,source,target);
            var bus=machine.SystemBus;
            byte sentByte = 0;
            if(send)
            {
                sentByte=bus.ReadByte(source);
                uart.WriteDoubleWord(4,sentByte);
                lock(txPreview)
                {
                    if(txPreview.Count<256) txPreview.Add(sentByte);
                    if(txMoved==0) txFirst=trace.MediaTime();
                    txMoved++;
                    if(left==1) { txState="done"; txEnd=trace.MediaTime(); }
                }
            }
            else if(width==1) bus.WriteByte(target,bus.ReadByte(source));
            else if(width==2) bus.WriteWord(target,bus.ReadWord(source));
            else bus.WriteDoubleWord(target,bus.ReadDoubleWord(source));
            if(!send) trace.RecordRAMWrite(controller, id, memBase, target, width);
            moved[id]++;
            dma.WriteDoubleWord(b+4,--left);
            if(left==0)
            {
                if(!tcFiredForArm[id])
                {
                    if(!circ) tcFiredForArm[id]=true;
                    tcCount[id]++;
                    Log(id,mode,"TC",0,source,target);
                    if(send)
                    {
                        RecordBusDMA(UartBusName(), id, "TX_TC", capacity[id], 0, sentByte, "dma_tx_done");
                        RecordBusDMA(UartBusName(), id, "LINE_TC", capacity[id], 0, sentByte, "uart_line_tc");
                    }
                    Flag(id,32);
                }
                if(circ)
                {
                    dma.WriteDoubleWord(b+4,capacity[id]);
                    wraps[id]++;
                    if(dbm)
                    {
                        managed[id]^=CT;
                        tags[id]^=CT;
                        switchCount[id]++;
                        Log(id,mode,"SWITCH",capacity[id],source,second ? m0 : other[id]);
                    }
                }
                else
                {
                    timers[id].Enabled=false;
                    managed[id] &= ~1u;
                }
            }
            else if(capacity[id]>=2 && left==capacity[id]/2)
            {
                htCount[id]++;
                Log(id,mode,"HT",left,source,target);
                Flag(id,16);
            }
        }

        private int Selected()
        {
            int selected = streams[0];
            foreach(int id in streams)
            {
                if(dma.ReadDoubleWord(Base(id)+8) != dr) continue;
                selected = id;
                if((Control(id) & 1) != 0) break;
            }
            return selected;
        }
        private bool Valid(uint memory, uint length) =>
            length > 0 && memory >= 0x20000000u && (ulong)memory + length <= 0x20020000u;
        private bool ValidRead(uint memory, uint length) =>
            Valid(memory, length)
            || (length > 0 && memory >= 0x08000000u && (ulong)memory + length <= 0x08100000u);

        // Validate each successful move, including the tail beyond the preview.
        // Store one compact descriptor only if it explains the entire burst.
        private void ObserveDestination(uint m0, uint m1, uint length, bool second, uint index)
        {
            if(pending==0)
            {
                origin0=m0;
                origin1=m1;
                span=length;
                initial=index + (second ? length : 0);
                contiguous=m1==0 || Math.Abs((long)m1-m0)>=length;
                return;
            }
            if(!contiguous) return;
            long position=(pending+initial) % (span*(origin1==0 ? 1u : 2u));
            contiguous=m0==origin0 && m1==origin1 && length==span
                && second==(position>=span) && index==position%span;
        }

        private uint origin0, origin1, span, initial;
        private bool contiguous;

        private uint ObserveRead(uint value, long offset)
        {
            if(offset==20) return value | dmat;
            if(offset == 4 || (offset == 0 && (value & 16)==0)) idleSeen = false;
            if(offset != 0 || (value & 16)==0 || idleSeen) return value;
            idleSeen = true;
            lock(gate)
            {
                // CPU-only RX also clears IDLE via SR/DR. Keep genuine pending
                // DMA bytes even if a handler has turned DMAR off already.
                if(pending==0 && rejected==rejectedAtIdle && (uart.ReadDoubleWord(20)&64)==0) return value;
                int id = Selected();
                long stamp = trace.MediaTime();
                if(frames.Count == 32) frames.Dequeue();
                uint left = dma.ReadDoubleWord(Base(id)+4);
                // Observe the firmware's SR read, never poll SR or DR from the inspector.
                long end = pending>0 ? trace.RecordIdle(stamp,controller,id,left,(tags[id] & CT)!=0 ? 1 : 0) : -1;
                // Do not assign a mixed-stream burst to the stream selected at SR read.
                bool linked = end>=0 && burstStream==id && firstEvent>=0;
                string layout = linked && contiguous && rejected==rejectedAtIdle
                    ? FormattableString.Invariant($"{origin0},{origin1},{span},{initial}") : "-";
                int lastRx = preview.Count > 0 ? preview[preview.Count - 1] : -1;
                if(pending > 0)
                {
                    RecordBusDMA(UartBusName(), id, "IDLE_FRAME", (uint)pending, left, lastRx, "idle_frame");
                }
                frames.Enqueue((++sequence)+" "+stamp+" "+id+" "+left
                    +" "+pending+" "+((uart.ReadDoubleWord(12)>>4)&1)+" "+
                    (preview.Count==0 ? "-" : Convert.ToHexString(preview.ToArray()))+" "+(pending>0 ? lastByteTime : -1)
                    +" "+(rejected-rejectedAtIdle)+" "+(linked ? firstEvent : -1)+" "+(linked ? end : -1)+" "+layout);
                firstEvent = -1;
                rejectedAtIdle = rejected;
                pending = 0;
                preview.Clear();
            }
            return value;
        }

        public void OnGPIO(int number, bool high)
        {
            if(number>=0 && number<8)
            {
                native[number]=high;
                UpdateIRQ(number);
                return;
            }
            if(!high || number!=8) return;
            lock(gate)
            {
                int id = Selected();
                long b = Base(id);
                uint cr = Control(id), left = dma.ReadDoubleWord(b+4), mem = dma.ReadDoubleWord(b+12);
                uint count = capacity[id];
                bool dbm=(cr&DBM)!=0, second=dbm && (cr&CT)!=0;
                uint target = second ? other[id] : mem;
                if(firstEvent<0)
                {
                    firstEvent = trace.NextFlowSequence();
                    burstStream = id;
                }
                else if(burstStream!=id) burstStream = -1;
                if((cr & 1)==0 || ((cr>>25)&7)!=4 || (cr & 0x7ec0)!=0x400
                    || (dma.ReadDoubleWord(b+20)&4)!=0 || dma.ReadDoubleWord(b+8)!=dr
                    || !Valid(mem,count) || (dbm && !Valid(other[id],count)) || left==0 || left>count)
                {
                    rejected++;
                    teCount[id]++;
                    lastError[id]=((cr>>25)&7)!=4 ? "invalid_channel" : "out_of_bounds";
                    Log(id,"RX","ERROR",left,dr,target);
                    RecordBusDMA(UartBusName(), id, "ERROR", 0, left, -1, lastError[id]);
                    return;
                }
                // Renode retains its internal offset if firmware stops mid-transfer
                // and reprograms NDTR. Point the next copy at the new buffer cursor.
                uint index = count-left;
                if(index==0)
                {
                    Log(id,"RX","REQUEST",left,dr,target);
                    RecordBusDMA(UartBusName(), id, "RX_REQ", count, left, -1, "rx_req");
                }
                uint corrected = target + index - nativeOffset[id];
                if(corrected!=mem) dma.WriteDoubleWord(b+12,corrected);
                try { dma.OnGPIO(id,true); }
                finally { if(corrected!=mem) dma.WriteDoubleWord(b+12,mem); }
                if(dma.ReadDoubleWord(b+4)!=left-1)
                {
                    rejected++;
                    teCount[id]++;
                    lastError[id]="out_of_bounds";
                    Log(id,"RX","ERROR",left,dr,target+index);
                    return;
                }
                trace.RecordRAMWrite(controller, id, target, target+index, 1);
                nativeOffset[id] = left==1 ? 0u : nativeOffset[id]+1;
                idleSeen = false;
                ObserveDestination(mem,dbm ? other[id] : 0u,count,second,index);
                moved[id]++;
                lastByteTime = trace.MediaTime();
                pending++;
                byte rxByte = machine.SystemBus.ReadByte(target+index);
                if(preview.Count<256) preview.Add(rxByte);
                if(left>1 && left-1==count/2)
                {
                    htCount[id]++;
                    Log(id,"RX","HT",left-1,dr,target+index);
                    Flag(id,16);
                }
                if(left!=1) return;
                if(!tcFiredForArm[id])
                {
                    if((cr & 256)==0) tcFiredForArm[id]=true;
                    tcCount[id]++;
                    Log(id,"RX","TC",0,dr,target+index);
                    RecordBusDMA(UartBusName(), id, "RX_TC", count, 0, rxByte, "rx_done");
                }
                if(dbm)
                {
                    tags[id]^=CT;
                    switchCount[id]++;
                    Log(id,"RX","SWITCH",count,dr,second ? mem : other[id]);
                }
                if((cr & 256)!=0)
                {
                    dma.WriteDoubleWord(b+4,count);
                    wraps[id]++;
                }
                else dma.WriteDoubleWord(b,cr & ~(Extra | 1u));
            }
        }

        private string RequestSourceLabel(int id, uint cr, uint par)
        {
            uint dir = (cr >> 6) & 3u;
            uint ch = (cr >> 25) & 7u;
            if(dir == 2u) return "MEM2MEM";
            if(controller == 2 && (id == 0 || id == 4) && par == 0x4001204cu)
                return ch == 0u ? "ADC1" : "ADC1(CH"+ch+"!)";
            if(controller == 2 && (id == 3 || id == 6) && par == 0x40012c80u)
                return ch == 4u ? "SDIO" : "SDIO(CH"+ch+"!)";
            if(controller == 2 && par == 0x40011004u)
            {
                if(dir == 1u && id == 7) return ch == 4u ? "USART1_TX" : "USART1_TX(CH"+ch+"!)";
                if(dir == 0u && (id == 2 || id == 5)) return ch == 4u ? "USART1_RX" : "USART1_RX(CH"+ch+"!)";
            }
            if(controller == 2 && par == SPI1_DR)
            {
                if(dir == 1u && (id == 3 || id == 5)) return ch == 3u ? "SPI1_TX" : "SPI1_TX(CH"+ch+"!)";
                if(dir == 0u && (id == 0 || id == 2)) return ch == 3u ? "SPI1_RX" : "SPI1_RX(CH"+ch+"!)";
            }
            if(controller == 1 && par == 0x40004404u)
            {
                if(dir == 1u && id == 6) return ch == 4u ? "USART2_TX" : "USART2_TX(CH"+ch+"!)";
                if(dir == 0u && id == 5) return ch == 4u ? "USART2_RX" : "USART2_RX(CH"+ch+"!)";
            }
            if(controller == 1 && par == I2C1_DR)
            {
                if(dir == 1u && (id == 6 || id == 7)) return ch == 1u ? "I2C1_TX" : "I2C1_TX(CH"+ch+"!)";
                if(dir == 0u && (id == 0 || id == 5)) return ch == 1u ? "I2C1_RX" : "I2C1_RX(CH"+ch+"!)";
            }
            if(controller == 1 && par == I2C2_DR)
            {
                if(dir == 1u && id == 7) return ch == 7u ? "I2C2_TX" : "I2C2_TX(CH"+ch+"!)";
                if(dir == 0u && (id == 2 || id == 3)) return ch == 7u ? "I2C2_RX" : "I2C2_RX(CH"+ch+"!)";
            }
            return "CH"+ch;
        }

        public string StreamInventory()
        {
            var items = new string[8];
            for(int id=0; id<8; id++)
            {
                long b = Base(id);
                uint cr = Control(id);
                uint par = dma.ReadDoubleWord(b+8);
                uint m0 = dma.ReadDoubleWord(b+12);
                uint m1 = other[id];
                uint rem = dma.ReadDoubleWord(b+4) & 0xffffu;
                uint ch = (cr >> 25) & 7u;
                uint pl = (cr >> 16) & 3u;
                uint dir = (cr >> 6) & 3u;
                int psize = (int)((cr >> 11) & 3u);
                int msize = (int)((cr >> 13) & 3u);
                int pbits = 8 << (psize < 3 ? psize : 2);
                int mbits = 8 << (msize < 3 ? msize : 2);
                int pinc = (cr & 512u) != 0 ? 1 : 0;
                int minc = (cr & 1024u) != 0 ? 1 : 0;
                int en = (cr & 1u) != 0 ? 1 : 0;
                string mode = (cr & DBM) != 0 ? "double_buffer" : ((cr & 256u) != 0 ? "circular" : "normal");
                uint srOffset = id < 4 ? 0u : 4u;
                uint status = (AfterRead(dma.ReadDoubleWord(srOffset), srOffset) >> Shift(id)) & 0x3du;
                string src = RequestSourceLabel(id, cr, par);
                items[id] = FormattableString.Invariant(
                    $"{id},{pathMode[id]},{src},{ch},{pl},{dir},{mode},{en},{pbits},{mbits},{pinc},{minc},{par:X8},{m0:X8},{m1:X8},{capacity[id]},{rem},{status:X2},{htCount[id]},{tcCount[id]},{teCount[id]},{switchCount[id]},{abortCount[id]},{lastError[id]}");
            }
            return FormattableString.Invariant($"DMAINV_{controller}|{string.Join(";", items)}");
        }

        // Keep the last actual DR writes separate from live configuration. A
        // firmware ISR may already have repurposed M0 or cleared the TC flag.
        private readonly List<byte> txPreview = new List<byte>();
        private string txState = "none";
        private uint txTotal, txMoved, txOrigin, txControl;

        private readonly Queue<string> txHistory = new Queue<string>();
        private long txSequence, txBegin, txFirst, txEnd;

        private string Attempt()
        {
            string data = txPreview.Count==0 ? "-" : Convert.ToHexString(txPreview.ToArray());
            return FormattableString.Invariant($"{txSequence} {txState} {txTotal} {txMoved} {txOrigin} {txControl} {txBegin} {txFirst} {txEnd} {data}");
        }

        // History is requested on demand. The regular refresh only returns one preview.
        public string TransmitHistory()
        {
            lock(txPreview)
            {
                if(txState=="none") return "TXLOG_-";
                return "TXLOG_"+(txHistory.Count==0 ? "" : string.Join("|",txHistory)+"|")+Attempt();
            }
        }

        public string TransmitSnapshot()
        {
            long b = Base(tx);
            uint cr = Control(tx), left = dma.ReadDoubleWord(b+4), par = dma.ReadDoubleWord(b+8);
            uint m0 = dma.ReadDoubleWord(b+12), cr1 = uart.ReadDoubleWord(12);
            uint status = (AfterRead(dma.ReadDoubleWord(4),4)>>Shift(tx)) & 0x3du;
            lock(txPreview)
            {
                string data = txPreview.Count==0 ? "-" : Convert.ToHexString(txPreview.ToArray());
                return FormattableString.Invariant($"TXDMA_{cr} {left} {par} {m0} {cr1} {dmat} {status} {txState} {txTotal} {txMoved} {txOrigin} {txControl} {data}");
            }
        }

        // The inspector must not consume DR or participate in the SR/DR clear sequence.
        public string LineSettings()
        {
            uint brr = uart.ReadDoubleWord(8) & 65535u;
            uint cr1 = uart.ReadDoubleWord(12);
            uint cr2 = uart.ReadDoubleWord(16);
            ulong baud = (brr & 0xfff0u)==0 ? 0UL : uart.BaudRate;
            return FormattableString.Invariant($"LINE_{brr} {cr1} {cr2} {baud}");
        }

        public string Snapshot()
        {
            lock(gate)
            {
                int id = Selected();
                long b = Base(id);
                uint left = dma.ReadDoubleWord(b+4), mem = dma.ReadDoubleWord(b+12), count = capacity[id];
                uint first = count>=left && count-left>=64 ? Math.Min((count-left)/64*64,(count-1)/64*64) : 0;
                string data = "-";
                if(Valid(mem,count) && dma.ReadDoubleWord(b+8)==dr)
                    data = Convert.ToHexString(machine.SystemBus.ReadBytes(mem+first,(int)Math.Min(64u,count-first)));
                string data1 = "-";
                if((Control(id)&DBM)!=0 && Valid(other[id],count) && dma.ReadDoubleWord(b+8)==dr)
                    data1 = Convert.ToHexString(machine.SystemBus.ReadBytes(other[id]+first,(int)Math.Min(64u,count-first)));
                return "RXDMA_"+id+" "+Control(id)+" "+count+" "+left+" "+dma.ReadDoubleWord(b+8)+" "+mem
                    +" "+dma.ReadDoubleWord(b+20)+" "+uart.ReadDoubleWord(12)+" "+(uart.ReadDoubleWord(20) | dmat)
                    +" "+moved[id]+" "+wraps[id]+" "+rejected+" "+pending+" "+first+" "+data+" "+other[id]+" "+data1
                    +(frames.Count==0 ? "" : "|"+string.Join("|",frames));
            }
        }
        public void Reset()
        {
            lock(gate)
            {
                dmat=0;
                lock(busJournal)
                {
                    busSeq=0;
                    busJournal.Clear();
                }
                lock(txPreview)
                {
                    txState="none";
                    txHistory.Clear();
                    txSequence=0;
                    txTotal=txMoved=txOrigin=txControl=0;
                    txPreview.Clear();
                }
                for(int id=0;id<8;id++)
                {
                    if(timers[id]!=null) timers[id].Enabled=false;
                    native[id]=false;
                    tcFiredForArm[id]=false;
                    Connections[id].Unset();
                    other[id]=flags[id]=managed[id]=0;
                    tags[id]=capacity[id]=nativeOffset[id]=0;
                    moved[id]=wraps[id]=0;
                    htCount[id]=tcCount[id]=teCount[id]=switchCount[id]=abortCount[id]=0;
                    pathMode[id]="idle";
                    lastError[id]="none";
                    streamBus[id]="MEM2MEM";
                }
                pending=rejected=rejectedAtIdle=sequence=0;
                firstEvent = -1;
                idleSeen=false;
                frames.Clear();
                preview.Clear();
            }
        }
        private readonly IMachine machine;
        private readonly STM32DMA dma;
        private readonly STM32_UART uart;
        private readonly XYDTrace trace;
        private readonly object gate = new object();
        private readonly int[] streams;
        private readonly uint dr;
        private readonly uint[] tags=new uint[8], capacity=new uint[8], nativeOffset=new uint[8];
        private readonly long[] moved=new long[8], wraps=new long[8];
        private long firstEvent = -1;
        private int burstStream;
        private long pending, rejected, rejectedAtIdle, sequence, lastByteTime;
        private bool idleSeen;
        private readonly Queue<string> frames = new Queue<string>();
        private readonly List<byte> preview = new List<byte>();
    }
}
