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
