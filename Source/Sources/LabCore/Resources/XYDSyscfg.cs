using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32DMA does not model CHSEL. Forward each ADC conversion once, only
    // to an enabled peripheral-to-memory stream pointing at ADC1_DR.
    public sealed class XYDADCRequest : IPeripheral, IGPIOReceiver
    {
        public XYDADCRequest(IMachine machine) { this.machine = machine; }
        private readonly IMachine machine;
        public GPIO Stream0 { get; } = new GPIO();
        public GPIO Stream4 { get; } = new GPIO();
        public void Reset() { Stream0.Unset(); Stream4.Unset(); }
        private bool Ready(uint address)
        {
            var bus = machine.SystemBus;
            return (bus.ReadDoubleWord(address) & 0xc1) == 1
                && bus.ReadDoubleWord(address + 8) == 0x4001204c
                && (bus.ReadDoubleWord(address + 4) & 0xffff) != 0;
        }
        public void OnGPIO(int number, bool value)
        {
            if(!value) return;
            if(Ready(0x40026410)) Stream0.Blink();
            else if(Ready(0x40026470)) Stream4.Blink();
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
    using Antmicro.Renode.Peripherals.UART;

    // Preserve the native DMA engine (including its TC flag/IRQ). Only bridge
    // USART RX requests for the STM32F407 byte-wide direct mode mappings.
    public sealed class XYDSerialDMA : IPeripheral, IGPIOReceiver
    {
        public XYDSerialDMA(IMachine machine, STM32DMA dma, STM32_UART uart, XYDTrace trace, int port)
        {
            this.machine = machine;
            this.dma = dma;
            this.uart = uart;
            this.trace = trace;
            streams = port == 1 ? new[] { 2, 5 } : new[] { 5 };
            dr = port == 1 ? 0x40011004u : 0x40004404u;
        }

        public void Attach()
        {
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(dma, BeforeWrite);
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(dma, AfterRead);
            // Observe firmware reads only. The monitor never polls USART_SR or USART_DR.
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(uart, ObserveRead);
        }

        private static long Base(int id) => 16 + 24 * id;
        private const uint Extra = (7u<<25) | (1u<<18) | (1u<<8);
        private uint BeforeWrite(uint value, long offset)
        {
            foreach(int id in streams)
            {
                if(offset == Base(id))
                {
                    tags[id] = value & Extra;
                    return value & ~Extra;
                }
                if(offset == Base(id)+4) capacity[id] = value & 65535;
            }
            return value;
        }
        private uint AfterRead(uint value, long offset)
        {
            foreach(int id in streams) if(offset == Base(id)) return value | tags[id];
            return value;
        }
        private uint Control(int id) => dma.ReadDoubleWord(Base(id)) | tags[id];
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

        private uint ObserveRead(uint value, long offset)
        {
            if(offset == 4 || (offset == 0 && (value & 16)==0)) idleSeen = false;
            if(offset != 0 || (value & 16)==0 || idleSeen) return value;
            idleSeen = true;
            lock(gate)
            {
                int id = Selected();
                long stamp = trace.MediaTime();
                if(frames.Count == 32) frames.Dequeue();
                frames.Enqueue((++sequence)+" "+stamp+" "+id+" "+dma.ReadDoubleWord(Base(id)+4)
                    +" "+pending+" "+((uart.ReadDoubleWord(12)>>4)&1)+" "+
                    (preview.Count==0 ? "-" : Convert.ToHexString(preview.ToArray())));
                pending = 0;
                preview.Clear();
            }
            return value;
        }

        public void OnGPIO(int number, bool high)
        {
            if(!high || number != 0) return;
            lock(gate)
            {
                int id = Selected();
                long b = Base(id);
                uint cr = Control(id), left = dma.ReadDoubleWord(b+4), mem = dma.ReadDoubleWord(b+12);
                uint count = capacity[id];
                if((cr & 1)==0 || ((cr>>25)&7)!=4 || (cr & 0x47ec0)!=0x400
                    || (dma.ReadDoubleWord(b+20)&4)!=0 || dma.ReadDoubleWord(b+8)!=dr
                    || !Valid(mem,count) || left==0 || left>count)
                {
                    rejected++;
                    return;
                }
                // Renode retains its internal offset if firmware stops mid-transfer
                // and reprograms NDTR. Point the next copy at the new buffer cursor.
                uint index = count-left;
                uint corrected = mem + index - nativeOffset[id];
                if(corrected!=mem) dma.WriteDoubleWord(b+12,corrected);
                try { dma.OnGPIO(id,true); }
                finally { if(corrected!=mem) dma.WriteDoubleWord(b+12,mem); }
                if(dma.ReadDoubleWord(b+4)!=left-1) { rejected++; return; }
                nativeOffset[id] = left==1 ? 0u : nativeOffset[id]+1;
                idleSeen = false;
                moved[id]++;
                pending++;
                if(preview.Count<128) preview.Add(machine.SystemBus.ReadByte(mem+index));
                if(left!=1) return;
                if((cr & 256)!=0)
                {
                    dma.WriteDoubleWord(b+4,count);
                    wraps[id]++;
                }
                else dma.WriteDoubleWord(b,cr & ~(Extra | 1u));
            }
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
                return "RXDMA_"+id+" "+Control(id)+" "+count+" "+left+" "+dma.ReadDoubleWord(b+8)+" "+mem
                    +" "+dma.ReadDoubleWord(b+20)+" "+uart.ReadDoubleWord(12)+" "+uart.ReadDoubleWord(20)
                    +" "+moved[id]+" "+wraps[id]+" "+rejected+" "+pending+" "+first+" "+data
                    +(frames.Count==0 ? "" : "|"+string.Join("|",frames));
            }
        }
        public void Reset()
        {
            lock(gate)
            {
                foreach(int id in streams)
                {
                    tags[id]=capacity[id]=nativeOffset[id]=0;
                    moved[id]=wraps[id]=0;
                }
                pending=rejected=sequence=0;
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
        private long pending, rejected, sequence;
        private bool idleSeen;
        private readonly Queue<string> frames = new Queue<string>();
        private readonly List<byte> preview = new List<byte>();
    }
}
