using System;
using System.Globalization;
using Antmicro.Renode.Core;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Passive F401 timer outputs only. No GPIO AFs, pin routing or external load.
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
                overlap = 0;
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

        private void Accumulate(ulong now)
        {
            if(now < last) throw new InvalidOperationException("Virtual time moved backwards");
            var delta = now - last;
            if(level[0]) highTime[0] += delta;
            if(level[1]) highTime[1] += delta;
            if(level[0] && level[1]) overlap += delta;
            last = now;
        }

        private ulong Now => machine.ClockSource.CurrentValue.TotalNanoseconds;
        private readonly IMachine machine;
        private readonly object gate = new object();
        private readonly bool[] level = new bool[2];
        private readonly ulong[] highTime = new ulong[2];
        private readonly ulong[] edges = new ulong[2];
        private ulong start, last, overlap;
    }
}
