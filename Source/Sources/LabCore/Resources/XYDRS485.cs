using System;
using System.Collections.Generic;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.UART;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Half-duplex RS485 transceiver model (MAX3485 / SP3485) with DE and /RE
    // direction gating, early-DE-drop truncation detection, local echo and bus collision tracking.
    public sealed class XYDRS485Transceiver : IPeripheral, IGPIOReceiver
    {
        public XYDRS485Transceiver(IMachine machine, STM32_UART uart, XYDTrace trace,
            int port, bool sharedRe, int turnaroundUS, string chip)
        {
            this.machine = machine;
            this.uart = uart;
            this.trace = trace;
            this.port = port;
            this.sharedRe = sharedRe;
            this.turnaroundUS = Math.Max(0, turnaroundUS);
            this.chip = string.IsNullOrWhiteSpace(chip) ? "MAX3485" : chip;
            uart.CharReceived += OnUartTx;
            Reset();
        }

        private readonly IMachine machine;
        private readonly STM32_UART uart;
        private readonly XYDTrace trace;
        private readonly int port;
        private readonly bool sharedRe;
        private readonly int turnaroundUS;
        private readonly string chip;
        private readonly object gate = new object();
        private readonly Queue<byte> busPreview = new Queue<byte>();
        private readonly Queue<string> events = new Queue<string>();

        private bool deHigh;
        private bool reEnabled;
        private long txBytes, rxBytes, droppedNoDE, truncatedDE, echoBytes, collisions, maskedRx;
        private long txBusyUntilNS;
        private long sequence;

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        private string DirectionCode()
        {
            if(deHigh && reEnabled) return "LOOPBACK";
            if(deHigh) return "TX";
            if(reEnabled) return "RX";
            return "HIGHZ";
        }

        private void Record(long stampNS, string kind, int payload)
        {
            if(events.Count == 64) events.Dequeue();
            events.Enqueue(FormattableString.Invariant($"{++sequence} {stampNS} {kind} {payload}"));
        }

        public void OnGPIO(int number, bool value)
        {
            lock(gate)
            {
                long now = NowNS();
                if(number == 0)
                {
                    if(deHigh == value) return;
                    if(deHigh && !value && now < txBusyUntilNS)
                    {
                        truncatedDE++;
                        int remUS = (int)Math.Min(int.MaxValue, (txBusyUntilNS - now + 999) / 1000);
                        Record(now, "TRUNCATE_DE", remUS);
                    }
                    deHigh = value;
                    if(sharedRe) reEnabled = !value;
                    Record(now, "DIR_" + DirectionCode(), value ? 1 : 0);
                }
                else if(number == 1 && !sharedRe)
                {
                    bool nextRe = !value;
                    if(reEnabled == nextRe) return;
                    reEnabled = nextRe;
                    Record(now, "DIR_" + DirectionCode(), value ? 1 : 0);
                }
            }
        }

        private void OnUartTx(byte value)
        {
            bool echo = false;
            lock(gate)
            {
                long now = NowNS();
                ulong baud = uart.BaudRate;
                long charNS = baud > 0 ? (long)((10_000_000_000UL + baud - 1UL) / baud) : 86_806L;
                if(!deHigh)
                {
                    droppedNoDE++;
                    Record(now, "DROP_NO_DE", value);
                    return;
                }
                txBytes++;
                if(busPreview.Count == 256) busPreview.Dequeue();
                busPreview.Enqueue(value);
                txBusyUntilNS = Math.Max(txBusyUntilNS, now) + charNS + (long)turnaroundUS * 1000L;
                Record(now, "TX", value);
                if(reEnabled)
                {
                    echoBytes++;
                    Record(now, "ECHO", value);
                    echo = true;
                }
            }
            if(echo)
            {
                uart.WriteChar(value);
            }
        }

        public void InjectBus(string hex)
        {
            var bytes = Convert.FromHexString(hex);
            var deliverable = new List<byte>(bytes.Length);
            lock(gate)
            {
                long now = NowNS();
                foreach(var b in bytes)
                {
                    if(deHigh)
                    {
                        collisions++;
                        Record(now, "COLLISION", b);
                    }
                    else if(!reEnabled)
                    {
                        maskedRx++;
                        Record(now, "RX_MASKED", b);
                    }
                    else
                    {
                        rxBytes++;
                        Record(now, "RX", b);
                        deliverable.Add(b);
                    }
                }
            }
            int rxSource = port == 1 ? 257 : 259;
            foreach(var b in deliverable)
            {
                trace?.Bus(rxSource, b);
                uart.WriteChar(b);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string busHex = busPreview.Count == 0 ? "-" : Convert.ToHexString(busPreview.ToArray());
                string header = FormattableString.Invariant(
                    $"RS485_{(deHigh ? 1 : 0)} {(reEnabled ? 1 : 0)} {txBytes} {rxBytes} {droppedNoDE} {truncatedDE} {echoBytes} {collisions} {maskedRx} {busHex}");
                return events.Count == 0 ? header : header + "|" + string.Join("|", events);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                deHigh = false;
                reEnabled = true;
                txBytes = rxBytes = droppedNoDE = truncatedDE = echoBytes = collisions = maskedRx = 0;
                txBusyUntilNS = 0;
                sequence = 0;
                busPreview.Clear();
                events.Clear();
            }
        }
    }
}
