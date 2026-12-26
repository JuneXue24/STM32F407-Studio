using System;
using System.Collections.Generic;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Isolated PC5 one-wire receiver. Playback is a synthetic busy interval only.
    public sealed class XYDNV400F : IPeripheral, IGPIOReceiver
    {
        public XYDNV400F(IMachine machine, string scenario)
        {
            this.machine = machine;
            this.scenario = scenario;
            if(scenario != "normal" && scenario != "inverted" && scenario != "stuck" && scenario != "silent")
                throw new ArgumentException("Unknown NV400F scenario");
            playback = new LimitTimer(machine.ClockSource, 1000000, this, "nv-playback",
                workMode: WorkMode.OneShot, eventEnabled: true);
            playback.LimitReached += Finish;
            Reset();
        }

        public GPIO Busy { get; } = new GPIO();

        public void Reset()
        {
            playback.Enabled = false;
            playing = level = false;
            Busy.Set(scenario == "inverted");
            lastEdge = -1;
            bits = -1;
            history.Clear();
            overflow = false;
        }

        private long Now => (long)machine.ClockSource.CurrentValue.TotalNanoseconds;

        // Same inclusive windows as SmartLockVoice.decode. A new lead also
        // resynchronizes after any partial frame. Only accept on the last rise.
        public void OnGPIO(int number, bool high)
        {
            // After a peripheral-only reset PC5 may still be high. The first
            // callback establishes the level even when it is a falling edge.
            if(number != 0 || (lastEdge >= 0 && high == level)) return;
            var now = Now;
            var width = now - lastEdge;
            var known = lastEdge >= 0;
            level = high;
            lastEdge = now;
            if(!known) return;
            if(high && width >= 4000000 && width <= 25000000)
            {
                bits = command = 0;
                return;
            }
            if(bits < 0) return;
            var isShort = width >= 300000 && width <= 500000;
            var isLong = width >= 900000 && width <= 1500000;
            if(!isShort && !isLong) { bits = -1; return; }
            if(!high) { longHigh = isLong; return; }
            if(longHigh == isLong) { bits = -1; return; }
            if(longHigh) command |= 1 << bits;
            if(++bits != 8) return;
            bits = -1;
            if(playing || scenario == "silent")
            {
                Record((byte)(playing ? 2 : 3), command);
                return;
            }
            current = command;
            playing = true;
            Busy.Set(scenario != "inverted");
            Record(0, current);
            if(scenario == "stuck") return;
            playback.Limit = 80000;
            playback.ResetValue();
            playback.Enabled = true;
        }

        private void Finish()
        {
            if(!playing) return;
            playing = false;
            Busy.Set(scenario == "inverted");
            Record(1, current);
        }

        private void Record(byte kind, int value)
        {
            if(history.Count >= 1024) { overflow = true; return; }
            history.Add(new Entry { Time = Now, Kind = kind, Value = (byte)value });
        }

        public void Snapshot()
        {
            var path = Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), "voice.bin");
            using(var output = new BinaryWriter(File.Create(path)))
            {
                output.Write((byte)1);
                output.Write(Busy.IsSet);
                output.Write(overflow);
                foreach(var item in history)
                {
                    output.Write(item.Time);
                    output.Write(item.Kind);
                    output.Write(item.Value);
                }
            }
        }

        private struct Entry { public long Time; public byte Kind, Value; }
        private readonly List<Entry> history = new List<Entry>();
        private readonly IMachine machine;
        private readonly string scenario;
        private readonly LimitTimer playback;
        private long lastEdge;
        private bool level, playing, longHigh, overflow;
        private int command, current, bits;
    }
}
