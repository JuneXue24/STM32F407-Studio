using System;
using System.Globalization;
using System.Collections.Generic;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.GPIOPort;
using Antmicro.Renode.Core;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Keep the native port's register and access semantics. Read back only
    // MODER and AFRL after writes, without driving any pins.
    [AllowedTranslations(AllowedTranslation.WordToDoubleWord)]
    public sealed class XYDSmartPortB : STM32_GPIOPort, IDoubleWordPeripheral
    {
        public XYDSmartPortB(IMachine machine, XYDSmartActivity observer, uint modeResetValue, uint numberOfAFs)
            : base(machine, modeResetValue, 0, 0, numberOfAFs, null)
        {
            this.observer = observer;
            Report();
        }

        public new void WriteDoubleWord(long offset, uint value)
        {
            base.WriteDoubleWord(offset, value);
            if(offset == 0 || offset == 0x20) Report();
        }

        public override void Reset()
        {
            base.Reset();
            Report();
        }

        private void Report() => observer?.ObservePort(base.ReadDoubleWord(0), base.ReadDoubleWord(0x20));
        private readonly XYDSmartActivity observer;
    }

    // Passive timing only. No GPIO routing or external load.
    public sealed class XYDSmartActivity : IPeripheral, IGPIOReceiver
    {
        public XYDSmartActivity(IMachine machine)
        {
            this.machine = machine;
            Reset();
        }

        public void Reset()
        {
            lock(gate)
            {
                // Resetting the observer alone must not change the input levels.
                start = last = Now;
                overlap = changes = 0;
                history.Clear();
                Array.Clear(matched, 0, 2);
                Array.Clear(matchedHigh, 0, 2);
                Array.Clear(highTime, 0, 2);
                Array.Clear(edges, 0, 2);
            }
        }

        public void OnGPIO(int number, bool value)
        {
            if(number < 0 || number > 1) throw new ArgumentOutOfRangeException(nameof(number));
            lock(gate)
            {
                if(level[number] == value) return;
                Accumulate(Now);
                level[number] = value;
                edges[number]++;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                Accumulate(Now);
                return string.Format(CultureInfo.InvariantCulture,
                    "IOACT_{0} {1} {2} {3} {4} {5} {6} {7}",
                    last - start, overlap, edges[0], highTime[0], level[0] ? 1 : 0,
                    edges[1], highTime[1], level[1] ? 1 : 0);
            }
        }

        internal void ObservePort(uint moder, uint afrl)
        {
            // Pack PB4 above PB3, excluding all unrelated fields.
            var nextMode = (moder >> 6) & 15;
            var nextAF = (afrl >> 12) & 255;
            lock(gate)
            {
                if(mode == nextMode && af == nextAF) return;
                Accumulate(Now);
                mode = nextMode;
                af = nextAF;
                changes++;
                if(history.Count == 32) history.Dequeue();
                history.Enqueue(string.Format(CultureInfo.InvariantCulture, "{0},{1},{2}", last - start, mode, af));
            }
        }

        public string MuxSnapshot()
        {
            lock(gate)
            {
                Accumulate(Now);
                var header = string.Format(CultureInfo.InvariantCulture,
                    "MUX_{0} {1} {2} {3} {4} {5}", last - start, changes,
                    matched[0], matchedHigh[0], matched[1], matchedHigh[1]);
                return history.Count == 0 ? header : header + ";" + string.Join(";", history);
            }
        }

        private void Accumulate(ulong now)
        {
            if(now < last) throw new InvalidOperationException("Virtual time moved backwards");
            var delta = now - last;
            if(level[0]) highTime[0] += delta;
            if(level[1]) highTime[1] += delta;
            if(level[0] && level[1]) overlap += delta;
            if((mode >> 2) == 2 && (af >> 4) == 2)
            {
                matched[0] += delta;
                if(level[0]) matchedHigh[0] += delta;
            }
            if((mode & 3) == 2 && (af & 15) == 1)
            {
                matched[1] += delta;
                if(level[1]) matchedHigh[1] += delta;
            }
            last = now;
        }

        private ulong Now => machine.ClockSource.CurrentValue.TotalNanoseconds;
        private readonly IMachine machine;
        private readonly object gate = new object();
        private readonly bool[] level = new bool[2];
        private readonly ulong[] highTime = new ulong[2];
        private readonly ulong[] edges = new ulong[2];
        private readonly Queue<string> history = new Queue<string>();
        private readonly ulong[] matched = new ulong[2];
        private readonly ulong[] matchedHigh = new ulong[2];
        private uint mode = 10, af; // SmartLockF401.repl resets both pins to AF0.
        private ulong start, last, overlap, changes;
    }
}
