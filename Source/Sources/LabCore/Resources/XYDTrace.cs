using System;
using System.Globalization;
using System.IO;
using Antmicro.Renode.Peripherals.Analog;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Sources 0–127 are GPIO, 128–255 are analog model inputs, 256+ are bus events.
    public sealed class XYDTrace : IPeripheral, IGPIOReceiver
    {
        public XYDTrace(IMachine machine)
        {
            this.machine = machine;
            outputPath = Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT")
                ?? throw new InvalidOperationException("Trace requires a private session directory."), "trace.bin");
            Array.Fill(levels, Unknown, 128, levels.Length - 128);
        }

        // Single-core Cortex-M. Only attach/detach while paused. The watchpoint
        // owns no guest memory and is independent of IRQ and instrument hooks.
        private readonly System.Collections.Generic.Queue<string> taskChanges =
            new System.Collections.Generic.Queue<string>();
        private uint taskPointer, taskTick, lastTask;
        private long taskStart, taskEnd, taskLost, taskIgnored, taskSame;

        private static bool TaskRAM(uint address)
        {
            return (address & 3) == 0 && ((address >= 0x20000000 && address < 0x20020000)
                || (address >= 0x10000000 && address < 0x10010000));
        }

        public string StartTaskWatch(uint pointer, uint tick)
        {
            if(taskPointer != 0 || !TaskRAM(pointer) || (tick != 0 && !TaskRAM(tick)) || pointer == tick)
                throw new InvalidOperationException("Invalid task watch");
            var initial = machine.SystemBus.ReadDoubleWord(pointer);
            if(!TaskRAM(initial)) throw new InvalidOperationException("No active task");
            machine.SystemBus.AddWatchpointHook(pointer, Antmicro.Renode.Peripherals.Bus.SysbusAccessWidth.DoubleWord,
                Antmicro.Renode.Peripherals.Bus.Access.Write, TaskWrite);
            taskPointer = pointer;
            taskTick = tick;
            lastTask = initial;
            taskStart = taskEnd = Now(false);
            taskLost = taskIgnored = taskSame = 0;
            taskChanges.Clear();
            return "TASK_ON";
        }

        public string StopTaskWatch()
        {
            if(taskPointer != 0)
            {
                machine.SystemBus.RemoveWatchpointHook(taskPointer, TaskWrite);
                taskPointer = 0;
                taskEnd = Now(false);
            }
            return "TASK_OFF";
        }

        private void TaskWrite(ICpuSupportingGdb source, ulong address,
            Antmicro.Renode.Peripherals.Bus.SysbusAccessWidth width, ulong value)
        {
            if(taskPointer == 0 || address != taskPointer) return;
            uint previous = lastTask;
            lastTask = (uint)value;
            if(!(source is ICPU cpu) || !TaskRAM(previous) || !TaskRAM(lastTask)
                || (machine.SystemBus.ReadDoubleWord(0xE000ED04, cpu) & 511) != 14)
            {
                // A non-PendSV write can change the baseline but is not a switch.
                taskIgnored++;
                return;
            }
            if(previous == lastTask) { taskSame++; return; }
            uint pc = (uint)cpu.PC;
            long tick = taskTick == 0 ? -1L : machine.SystemBus.ReadDoubleWord(taskTick, cpu);
            long stamp = Now(true);
            if(taskChanges.Count == 128) { taskChanges.Dequeue(); taskLost++; }
            taskChanges.Enqueue(FormattableString.Invariant($"{stamp},{tick},{previous},{lastTask},{pc}"));
        }

        public string TaskSnapshot()
        {
            int recordingTasks = taskPointer == 0 ? 0 : 1;
            long end = taskPointer == 0 ? taskEnd : Now(false);
            var rows = new string[taskChanges.Count + 1];
            rows[0] = FormattableString.Invariant($"TS1,{recordingTasks},{taskLost},{taskIgnored},{taskSame},{taskStart},{end}");
            taskChanges.CopyTo(rows, 1);
            File.WriteAllLines(Path.ChangeExtension(outputPath, "tasks"), rows);
            return "TASK_OK";
        }

        // On Cortex-M the generic interrupt-begin index is a CPU exception category,
        // not an NVIC vector. Match first instruction addresses with VECTACTIVE instead.
        private ICPUWithHooks irqCpu;
        private readonly uint[] handlers = new uint[98];
        private readonly System.Collections.Generic.Stack<(int vector, long start)> frames =
            new System.Collections.Generic.Stack<(int, long)>();
        private readonly System.Collections.Generic.Queue<string> events =
            new System.Collections.Generic.Queue<string>();
        private readonly object irqGate = new object();
        private volatile bool recording;
        private bool requestHooksInstalled;
        private long dropped;

        private static readonly uint[] IsprAddresses = new uint[] { 0xE000E200u, 0xE000E204u, 0xE000E208u };
        private const uint StirAddress = 0xE000EF00u;

        // Called only with the machine paused. Keep the single return callback
        // for the CPU lifetime, removing only this recorder's address hooks.
        public void ConfigureIRQ(bool enable)
        {
            recording = false;
            if(irqCpu == null)
            {
                foreach(var candidate in machine.SystemBus.GetCPUs())
                    if(candidate is ICPUWithHooks cpu) { irqCpu = cpu; break; }
                if(irqCpu == null) throw new InvalidOperationException("No hookable CPU");
                irqCpu.AddHookAtInterruptEnd(LeaveIRQ);
            }
            irqCpu.RemoveHooks(EnterIRQ);
            RemoveIRQRequestHooks();
            frames.Clear();
            if(!enable) return;
            var table = machine.SystemBus.ReadDoubleWord(0xE000ED08, irqCpu);
            if(!SafeAddress(table, 392)) throw new InvalidOperationException("Unsupported VTOR");
            var installed = new System.Collections.Generic.HashSet<uint>();
            for(var i = 2; i < handlers.Length; i++)
            {
                var pointer = machine.SystemBus.ReadDoubleWord(table + 4u * (uint)i, irqCpu);
                handlers[i] = pointer & ~1u;
                if((pointer & 1) != 0 && SafeAddress(handlers[i], 2) && installed.Add(handlers[i]))
                    irqCpu.AddHook(handlers[i], EnterIRQ);
            }
            InstallIRQRequestHooks();
            lock(irqGate) { events.Clear(); dropped = 0; recording = true; }
        }

        private void InstallIRQRequestHooks()
        {
            if(requestHooksInstalled) return;
            foreach(var addr in IsprAddresses)
            {
                machine.SystemBus.AddWatchpointHook(addr,
                    Antmicro.Renode.Peripherals.Bus.SysbusAccessWidth.DoubleWord,
                    Antmicro.Renode.Peripherals.Bus.Access.Write, OnIRQRequestWrite);
            }
            machine.SystemBus.AddWatchpointHook(StirAddress,
                Antmicro.Renode.Peripherals.Bus.SysbusAccessWidth.DoubleWord,
                Antmicro.Renode.Peripherals.Bus.Access.Write, OnIRQRequestWrite);
            requestHooksInstalled = true;
        }

        private void RemoveIRQRequestHooks()
        {
            if(!requestHooksInstalled) return;
            foreach(var addr in IsprAddresses)
            {
                machine.SystemBus.RemoveWatchpointHook(addr, OnIRQRequestWrite);
            }
            machine.SystemBus.RemoveWatchpointHook(StirAddress, OnIRQRequestWrite);
            requestHooksInstalled = false;
        }

        private void OnIRQRequestWrite(ICpuSupportingGdb source, ulong address,
            Antmicro.Renode.Peripherals.Bus.SysbusAccessWidth width, ulong value)
        {
            if(!recording) return;
            var time = Now(true);
            uint word = (uint)value;
            if(address == StirAddress)
            {
                int irq = (int)(word & 0x1FFu);
                if(irq >= 0 && irq <= 81)
                {
                    PushIRQEvent(time, 16 + irq, frames.Count, -1, "REQ");
                    PushIRQEvent(time, 16 + irq, frames.Count, -1, "PEND");
                }
                return;
            }
            int bank = (int)((address - 0xE000E200u) / 4u);
            if(bank < 0 || bank > 2 || word == 0) return;
            for(int bit = 0; bit < 32; bit++)
            {
                if((word & (1u << bit)) == 0) continue;
                int irq = bank * 32 + bit;
                if(irq > 81) break;
                int vector = 16 + irq;
                PushIRQEvent(time, vector, frames.Count, -1, "REQ");
                PushIRQEvent(time, vector, frames.Count, -1, "PEND");
            }
        }

        private static bool SafeAddress(uint address, uint size)
        {
            return (address >= 0x08000000 && address <= 0x08100000 - size)
                || (address >= 0x20000000 && address <= 0x20020000 - size)
                || (address >= 0x1fff0000 && address <= 0x1fff7800 - size)
                || address <= 0x100000 - size;
        }

        private void EnterIRQ(ICpuSupportingGdb cpu, ulong pc)
        {
            if(!recording) return;
            int vector = (int)(machine.SystemBus.ReadDoubleWord(0xE000ED04, irqCpu) & 511);
            if(vector < 2 || vector >= handlers.Length || handlers[vector] != pc
                || (frames.Count != 0 && frames.Peek().vector == vector)) return;
            var time = Now(true);
            frames.Push((vector, time));
            PushIRQ(time, vector, -1);
        }

        private void LeaveIRQ(ulong ignored)
        {
            if(!recording || frames.Count == 0) return;
            var time = Now(true);
            var frame = frames.Peek();
            PushIRQ(time, frame.vector, time - frame.start);
            frames.Pop();
        }

        private void PushIRQ(long time, int vector, long elapsed)
        {
            int irq = vector-16;
            int stream = irq>=11 && irq<=17 ? irq-11 : irq==47 ? 7 :
                irq>=56 && irq<=60 ? irq-56 : irq>=68 && irq<=70 ? irq-63 : -1;
            if(stream>=0) AddFlow(time,irq<56 ? 1 : 2,stream,"IRQ",elapsed<0 ? "ENTER" : "EXIT",0,0,0,0);
            PushIRQEvent(time, vector, frames.Count, elapsed, elapsed < 0 ? "ENTER" : "EXIT");
        }

        private void PushIRQEvent(long time, int vector, int depth, long elapsed, string kind)
        {
            lock(irqGate)
            {
                if(events.Count == 256) { events.Dequeue(); dropped++; }
                events.Enqueue(FormattableString.Invariant($"{time},{vector},{depth},{elapsed},{kind}"));
            }
        }

        private int ReadCoreMaskRegister(string propertyName)
        {
            if(irqCpu == null) return -1;
            try
            {
                var prop = irqCpu.GetType().GetProperty(propertyName);
                if(prop == null) return -1;
                var val = prop.GetValue(irqCpu);
                if(val == null) return -1;
                return Convert.ToInt32(val, CultureInfo.InvariantCulture);
            }
            catch
            {
                return -1;
            }
        }

        private readonly System.Collections.Generic.Queue<string> flow = new System.Collections.Generic.Queue<string>();
        private long flowLost;
        // 只登记已确认的 RAM 写入。独立于请求时间轴，避免逐字搬运挤掉 HT/TC 等事件。
        private readonly System.Collections.Generic.Queue<WriteSample> writes = new System.Collections.Generic.Queue<WriteSample>(64);
        private long writesLost;

        private struct WriteSample
        {
            public long Time;
            public int Controller, Stream;
            public uint Origin, Address, Width;
        }

        public void RecordRAMWrite(int controller, int stream, uint origin, uint address, uint width)
        {
            var sample = new WriteSample { Time = Now(false), Controller = controller, Stream = stream,
                                           Origin = origin, Address = address, Width = width };
            lock(writes)
            {
                if(writes.Count == 64) { writes.Dequeue(); writesLost++; }
                writes.Enqueue(sample);
            }
        }

        public string RAMWriteSnapshot()
        {
            string[] rows;
            lock(writes)
            {
                rows = new string[writes.Count + 1];
                rows[0] = writesLost.ToString(CultureInfo.InvariantCulture);
                int i = 1;
                foreach(var w in writes)
                {
                    rows[i++] = FormattableString.Invariant($"{w.Time},{w.Controller},{w.Stream},{w.Origin},{w.Address},{w.Width}");
                }
            }
            File.WriteAllLines(Path.ChangeExtension(outputPath, "writes"), rows);
            return "WRITES_OK";
        }

        public void DMAEvent(int controller, int stream, string mode, string action, uint left, int bank, uint source, uint target)
        {
            AddFlow(Now(false),controller,stream,mode,action,left,bank,source,target);
        }
        // The next global sequence is also the lower bound when a short RX burst
        // starts mid-buffer and never generates a REQUEST, HT or TC event.
        public long NextFlowSequence()
        {
            lock(flow) { return flowLost + flow.Count; }
        }

        public long RecordIdle(long stamp, int controller, int stream, uint left, int bank)
        {
            return AddFlow(stamp,controller,stream,"RX","IDLE",left,bank,0,0);
        }

        private long AddFlow(long time, int controller, int stream, string mode, string action, uint left, int bank, uint source, uint target)
        {
            lock(flow)
            {
                if(flow.Count == 256) { flow.Dequeue(); flowLost++; }
                flow.Enqueue(FormattableString.Invariant($"{time},{controller},{stream},{mode},{action},{left},{bank},{source},{target}"));
                return flowLost + flow.Count - 1;
            }
        }
        public string DMASnapshot()
        {
            string[] rows;
            lock(flow)
            {
                rows = new string[flow.Count + 1];
                rows[0] = (recording ? "1," : "0,") + flowLost.ToString(CultureInfo.InvariantCulture);
                flow.CopyTo(rows,1);
            }
            File.WriteAllLines(Path.ChangeExtension(outputPath, "dma"),rows);
            return "FLOW_OK";
        }

        public string IRQSnapshot()
        {
            int prigroup = 0;
            int activeVector = 0;
            int pendingVector = 0;
            try
            {
                uint aircr = irqCpu != null ? machine.SystemBus.ReadDoubleWord(0xE000ED0C, irqCpu) : machine.SystemBus.ReadDoubleWord(0xE000ED0C);
                uint icsr = irqCpu != null ? machine.SystemBus.ReadDoubleWord(0xE000ED04, irqCpu) : machine.SystemBus.ReadDoubleWord(0xE000ED04);
                prigroup = (int)((aircr >> 8) & 7u);
                activeVector = (int)(icsr & 0x1FFu);
                pendingVector = (int)((icsr >> 12) & 0x1FFu);
            }
            catch { }
            int primask = ReadCoreMaskRegister("PRIMASK");
            int basepri = ReadCoreMaskRegister("BASEPRI");
            int faultmask = ReadCoreMaskRegister("FAULTMASK");
            string[] rows;
            lock(irqGate)
            {
                rows = new string[events.Count + 1];
                rows[0] = FormattableString.Invariant(
                    $"{(recording ? 1 : 0)},{dropped},{prigroup},{primask},{basepri},{faultmask},{activeVector},{pendingVector}");
                events.CopyTo(rows, 1);
            }
            File.WriteAllLines(Path.ChangeExtension(outputPath, "irq"), rows);
            return "IRQ_OK";
        }

        public void OnGPIO(int number, bool value) => Record(number, value ? 1 : 0);
        public void Analog(int pin, int millivolts) => Record(128 + pin, millivolts);
        public void Bus(int source, int value) => Record(source, value);

        // All acquisition settings travel in one Monitor command and take effect together.
        public void Arm(string settings)
        {
            var fields = settings.Split(':');
            var sources = Array.ConvertAll(fields[0].Split(','), int.Parse);
            var requested = int.Parse(fields[1]);
            var mask = new bool[levels.Length];
            foreach(var source in sources) mask[source] = true;
            var now = Now(false);
            lock(gate)
            {
                if(ring.Length != requested) ring = new TraceEvent[requested];
                Array.Copy(levels, baseline, levels.Length);
                enabled = mask;
                mode = int.Parse(fields[2]);
                kind = int.Parse(fields[3]);
                triggerSource = int.Parse(fields[4]);
                threshold = int.Parse(fields[5]);
                secondary = int.Parse(fields[6]);
                window = long.Parse(fields[7]);
                pre = window * int.Parse(fields[8]) / 100;
                first = count = 0;
                overwritten = 0;
                triggered = pulseStart = -1;
                armedAt = availableFrom = lastTime = now;
                state = Armed;
            }
        }

        public void Rearm()
        {
            var now = Now(false);
            lock(gate)
            {
                if(state != Complete || mode == 2) return;
                Array.Copy(levels, baseline, levels.Length);
                first = count = 0;
                overwritten = 0;
                triggered = pulseStart = -1;
                armedAt = availableFrom = lastTime = now;
                state = Armed;
            }
        }

        public void Stop()
        {
            var now = Now(false);
            lock(gate)
            {
                if(state != Idle && state != Complete)
                {
                    stopTime = Math.Max(now, lastTime);
                    state = Complete;
                }
            }
        }

        public void Reset()
        {
            StopTaskWatch();
            RemoveIRQRequestHooks();
            recording = false;
            frames.Clear();
            lock(irqGate) { events.Clear(); dropped = 0; }
            taskChanges.Clear();
            taskStart = taskEnd = taskLost = taskIgnored = taskSame = 0;
            lock(flow) { flow.Clear(); flowLost=0; }
            lock(writes) { writes.Clear(); writesLost=0; }
            lock(gate)
            {
                state = Idle;
                first = count = 0;
                Array.Clear(levels, 0, 128);
                Array.Fill(levels, Unknown, 128, levels.Length - 128);
            }
        }

        // Write packed batches to the session directory instead of printing edges into the Monitor transcript.
        // A zero limit exports the complete time window after Stop/Single has frozen it.
        public string Snapshot(int limit)
        {
            var now = Now(false);
            lock(gate)
            {
                if(state == Idle) return "TRACE_IDLE";
                now = Math.Max(now, lastTime);
                FinishIfDue(now);
                if(limit == 0 && state != Complete) return "TRACE_BUSY";
                var end = state == Complete ? stopTime : now;
                var start = Math.Max(armedAt, triggered < 0 ? end - window : triggered - pre);
                var lower = LowerBound(start);
                var upper = LowerBound(end + 1);
                var missing = Math.Max(0, upper - lower - limit);
                if(limit > 0 && missing > 0)
                {
                    // Keep the trigger in view when possible and report the clipped display.
                    lower = triggered < 0 ? upper - limit : Math.Max(lower, LowerBound(triggered) - limit / 2);
                    upper = Math.Min(upper, lower + limit);
                    start = At(lower).Time;
                    end = At(upper - 1).Time;
                }
                var initial = (int[])baseline.Clone();
                var found = new bool[baseline.Length];
                var outstanding = 0;
                for(var i = 0; i < enabled.Length; i++) if(enabled[i] && i < 256) outstanding++;
                for(var i = lower - 1; i >= 0 && outstanding > 0; i--)
                {
                    var item = At(i);
                    if(item.Source >= 256 || found[item.Source]) continue;
                    initial[item.Source] = item.Value;
                    found[item.Source] = true;
                    outstanding--;
                }

                using(var stream = new FileStream(outputPath, FileMode.Create, FileAccess.Write))
                using(var writer = new BinaryWriter(stream))
                {
                    writer.Write(1);
                    writer.Write(state);
                    writer.Write(start);
                    writer.Write(end);
                    writer.Write(triggered);
                    writer.Write(overwritten);
                    writer.Write(availableFrom);
                    writer.Write(limit == 0 ? 0 : missing);
                    writer.Write(upper - lower);
                    foreach(var value in initial) writer.Write(value);
                    for(var i = lower; i < upper; i++)
                    {
                        var item = At(i);
                        writer.Write(item.Time);
                        writer.Write(item.Source);
                        writer.Write(item.Value);
                    }
                }
                return "TRACE_READY";
            }
        }

        internal void Record(int source, int value, bool synchronize = true)
        {
            // Sample the CPU clock before taking the lock because synchronization can dispatch another edge.
            if(source == 261) LastSpiTime = -1;
            var capturing = state == Armed || state == Triggered;
            var now = capturing && enabled[source] ? Now(synchronize) : -1;
            lock(gate)
            {
                var previous = levels[source];
                if(source < 256)
                {
                    if(previous == value) return;
                    levels[source] = value;
                }
                if(state == Idle || state == Complete || !enabled[source]) return;
                // An edge can arrive as a new capture is armed. Its baseline is ordered by this lock.
                if(now < 0) now = Now(false);
                now = Math.Max(now, lastTime);
                FinishIfDue(now);
                if(state == Complete) return;
                lastTime = now;
                if(count == ring.Length)
                {
                    var oldest = ring[first];
                    baseline[oldest.Source] = oldest.Value;
                    availableFrom = oldest.Time;
                    overwritten++;
                    first = (first + 1) % ring.Length;
                    count--;
                }
                if(source == 261) LastSpiTime = now;
                ring[(first + count++) % ring.Length] = new TraceEvent(now, source, value);
                if(state == Armed && Match(source, previous, value, now))
                {
                    triggered = now;
                    state = Triggered;
                }
            }
        }

        private bool Match(int source, int previous, int value, long now)
        {
            if(kind == 6)
            {
                if(source != triggerSource && source != secondary) return false;
                var mask = (levels[triggerSource] << 1) | levels[secondary];
                var before = source == triggerSource ? (previous << 1) | levels[secondary] : (levels[triggerSource] << 1) | previous;
                return mask == threshold && before != mask;
            }
            if(source != triggerSource) return false;
            switch(kind)
            {
                case 1: return previous == 0 && value == 1;
                case 2: return previous == 1 && value == 0;
                case 3: return previous != Unknown && previous != value;
                case 4: return previous != Unknown && (previous < threshold) != (value < threshold);
                case 5:
                    if(value == 1) { pulseStart = now; return false; }
                    var matches = pulseStart >= 0 && now - pulseStart >= threshold;
                    pulseStart = -1;
                    return matches;
                case 7:
                    if(source == 260 && (value & 0x100) != 0) return ((value & 0xff) >> 1) == threshold;
                    if(source == 261) return (value & 0x400) != 0 && ((value >> 12) & 0xff) == threshold;
                    return (value & 0xff) == threshold;
                default: return false;
            }
        }

        private void FinishIfDue(long now)
        {
            if(state == Triggered && now > triggered + window - pre)
            {
                stopTime = triggered + window - pre;
                state = Complete;
            }
        }

        public long LastSpiTime { get; private set; } = -1;
        // Only paused SRAM/CCM. Never sample a peripheral register through this path.
        public string CaptureRAM(uint address, int length)
        {
            ulong end = (ulong)address + (uint)length;
            if(length <= 0 || !((address >= 0x20000000 && end <= 0x20020000)
                || (address >= 0x10000000 && end <= 0x10010000)))
                return "RAM_INVALID";
            var bytes = new byte[length];
            uint word = 0;
            for(int i=0; i<length; i++)
            {
                uint current = address + (uint)i;
                if(i==0 || (current & 3)==0) word = machine.SystemBus.ReadDoubleWord(current & ~3u);
                bytes[i] = (byte)(word >> (8 * (int)(current & 3)));
            }
            File.WriteAllBytes(Path.ChangeExtension(outputPath, "ram"), bytes);
            return "RAM_" + length;
        }

        public long WireTime() { return Now(true); }
        public string ObservationTime() => "OBS_US_" + (Now(false) / 1000);
        public long MediaTime() { return Now(false); }
        private long Now(bool synchronize)
        {
            if(synchronize && !syncing && machine.SystemBus.TryGetCurrentCPU(out ICPU cpu))
            {
                syncing = true;
                try { cpu.SyncTime(); }
                finally { syncing = false; }
            }
            return (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
        }

        private TraceEvent At(int offset) => ring[(first + offset) % ring.Length];

        private int LowerBound(long time)
        {
            var low = 0;
            var high = count;
            while(low < high)
            {
                var middle = low + (high - low) / 2;
                if(At(middle).Time < time) low = middle + 1;
                else high = middle;
            }
            return low;
        }

        private readonly struct TraceEvent
        {
            public TraceEvent(long time, int source, int value) { Time = time; Source = source; Value = value; }
            public readonly long Time;
            public readonly int Source, Value;
        }

        private const int Unknown = int.MinValue;
        private const int Idle = 0, Armed = 1, Triggered = 2, Complete = 3;
        private readonly IMachine machine;
        private readonly string outputPath;
        private readonly object gate = new object();
        private readonly int[] levels = new int[264], baseline = new int[264];
        private volatile bool[] enabled = new bool[264];
        private TraceEvent[] ring = Array.Empty<TraceEvent>();
        private volatile int state;
        private int first, count, mode, kind, triggerSource, secondary, threshold;
        private long overwritten, lastTime, stopTime, armedAt, availableFrom, triggered, window, pre, pulseStart;
        [ThreadStatic] private static bool syncing;
    }

    // One generator per AO. Both the ADC input and the scope use the same sample.
    public sealed class XYDWave : IPeripheral
    {
        private enum Mode { Legacy = 0, Extended = 1, Sweep = 2, CustomCSV = 3 }

        public XYDWave(IMachine machine, STM32_ADC adc, XYDTrace trace, int channel, int pin)
        {
            this.machine = machine;
            this.adc = adc;
            this.trace = trace;
            this.channel = (uint)channel;
            this.pin = pin;
            timer = new LimitTimer(machine.ClockSource, 3200000, this, "wave",
                                   workMode: WorkMode.Periodic, eventEnabled: true);
            timer.Enabled = false;
            timer.LimitReached += Tick;
        }

        public void Reset()
        {
            timer.Enabled = false;
            phase = 0;
            mode = Mode.Legacy;
            burstCycles = 0;
            customTimesNS = Array.Empty<long>();
            customMillivolts = Array.Empty<int>();
            customLoop = false;
        }

        // Called with the machine paused. 100 phase steps for duty control, 32 for the other shapes.
        public void Configure(int shape, int low, int high, int frequency, int duty)
        {
            int steps = shape == 3 ? 100 : 32;
            if(shape < 0 || shape > 4 || duty < 1 || duty > 99 || low < 0 || high > 3300 || high < low ||
               frequency < 1 || frequency > 1000 || 3200000 % (steps * frequency) != 0)
                throw new ArgumentException("Invalid waveform");
            Reset();
            this.mode = Mode.Legacy;
            this.shape = shape;
            minimum = low;
            span = high - low;
            this.duty = duty;
            this.steps = steps;
            timer.Limit = (ulong)(3200000 / (steps * frequency));
            timer.ResetValue();
            Tick();
            timer.Enabled = shape != 0;
        }

        // Extended virtual-time mode: phase offset, arbitrary frequency (up to 50 kHz), and finite burst cycles.
        public void ConfigureExtended(int shape, int low, int high, int frequency, int duty, double phaseDegrees, int burstCycles)
        {
            if(shape < 0 || shape > 4 || low < 0 || high > 3300 || high < low ||
               duty < 1 || duty > 99 || frequency < 1 || frequency > 50000 ||
               double.IsNaN(phaseDegrees) || double.IsInfinity(phaseDegrees) || burstCycles < 0)
                throw new ArgumentException("Invalid extended waveform");
            Reset();
            this.mode = Mode.Extended;
            this.shape = shape;
            minimum = low;
            span = high - low;
            this.duty = duty;
            this.extFrequencyHz = frequency;
            this.phaseOffsetCycles = phaseDegrees / 360.0;
            this.burstCycles = burstCycles;
            this.startTimeNS = (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
            double sampleRate = Math.Min(100000.0, Math.Max(640.0, frequency * 32.0));
            timer.Limit = (ulong)Math.Max(32L, (long)Math.Round(3200000.0 / sampleRate));
            timer.ResetValue();
            Tick();
            timer.Enabled = shape != 0;
        }

        // Virtual-time continuous-phase linear/logarithmic frequency sweep.
        public void ConfigureSweep(int shape, int low, int high, double startHz, double endHz,
            long durationUS, int logMode, double phaseDegrees, int repeatSweep)
        {
            if(shape < 1 || shape > 4 || low < 0 || high > 3300 || high < low ||
               double.IsNaN(startHz) || double.IsInfinity(startHz) || startHz <= 0 || startHz > 50000 ||
               double.IsNaN(endHz) || double.IsInfinity(endHz) || endHz <= 0 || endHz > 50000 ||
               durationUS <= 0 || double.IsNaN(phaseDegrees) || double.IsInfinity(phaseDegrees))
                throw new ArgumentException("Invalid sweep waveform");
            Reset();
            this.mode = Mode.Sweep;
            this.shape = shape;
            minimum = low;
            span = high - low;
            this.duty = 50;
            this.sweepStartHz = startHz;
            this.sweepEndHz = endHz;
            this.sweepDurationNS = durationUS * 1000L;
            this.sweepLogarithmic = logMode != 0;
            this.sweepRepeat = repeatSweep != 0;
            this.phaseOffsetCycles = phaseDegrees / 360.0;
            this.startTimeNS = (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
            double peakHz = Math.Max(startHz, endHz);
            double sampleRate = Math.Min(100000.0, Math.Max(640.0, peakHz * 32.0));
            timer.Limit = (ulong)Math.Max(32L, (long)Math.Round(3200000.0 / sampleRate));
            timer.ResetValue();
            Tick();
            timer.Enabled = true;
        }

        // Virtual-time CSV arbitrary waveform playback (nanosecond timestamps + millivolt samples).
        public void LoadCustomSamples(string filePath, int loop)
        {
            if(string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath))
                throw new ArgumentException("CSV sample file not found");
            var lines = File.ReadAllLines(filePath);
            var times = new System.Collections.Generic.List<long>();
            var values = new System.Collections.Generic.List<int>();
            long prevTime = -1;
            foreach(var raw in lines)
            {
                var trimmed = raw.Trim();
                if(trimmed.Length == 0) continue;
                var parts = trimmed.Split(',');
                if(parts.Length < 2 ||
                   !long.TryParse(parts[0].Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out long tNS) ||
                   !int.TryParse(parts[1].Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out int mv))
                    throw new ArgumentException("Malformed custom CSV row");
                if(tNS < 0 || (prevTime >= 0 && tNS <= prevTime) || mv < 0 || mv > 3300)
                    throw new ArgumentException("Invalid custom CSV timestamp or voltage");
                times.Add(tNS);
                values.Add(mv);
                prevTime = tNS;
                if(times.Count > 65536) throw new ArgumentException("Custom CSV point limit exceeded");
            }
            if(times.Count == 0) throw new ArgumentException("Custom CSV is empty");
            Reset();
            this.mode = Mode.CustomCSV;
            this.customTimesNS = times.ToArray();
            this.customMillivolts = values.ToArray();
            this.customLoop = loop != 0;
            this.startTimeNS = (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
            timer.Limit = 64; // 50 kHz virtual-time playback grid (20 us step)
            timer.ResetValue();
            Tick();
            timer.Enabled = times.Count > 1;
        }

        private void EmitMillivolts(int mv)
        {
            int clamped = Math.Max(0, Math.Min(3300, mv));
            adc.FeedSample((uint)((clamped * 4095 + 1650) / 3300), channel, -1);
            trace.Record(128 + pin, clamped, false);
        }

        private double EvaluateUnitWave(double cycles)
        {
            double frac = cycles - Math.Floor(cycles);
            if(frac < 0) frac += 1.0;
            switch(shape)
            {
                case 1: return 0.5 + 0.5 * Math.Sin(2.0 * Math.PI * frac);
                case 2: return 1.0 - Math.Abs(2.0 * frac - 1.0);
                case 3: return frac < (duty / 100.0) ? 1.0 : 0.0;
                case 4: return frac;
                default: return 0.0;
            }
        }

        private void Tick()
        {
            if(mode == Mode.Legacy)
            {
                double t = phase / 32.0;
                double fraction = shape == 1 ? 0.5 + 0.5 * Math.Sin(2 * Math.PI * t)
                    : shape == 2 ? 1 - Math.Abs(2 * t - 1)
                    : shape == 4 ? phase / 31.0 : shape == 3 && phase < duty ? 1 : 0;
                int mv = minimum + (int)Math.Round(span * fraction, MidpointRounding.AwayFromZero);
                EmitMillivolts(mv);
                phase = (phase + 1) % steps;
                return;
            }

            long elapsedNS = Math.Max(0L, (long)machine.ClockSource.CurrentValue.TotalNanoseconds - startTimeNS);
            if(mode == Mode.Extended)
            {
                if(shape == 0) { EmitMillivolts(minimum); return; }
                double elapsedCycles = (elapsedNS / 1_000_000_000.0) * extFrequencyHz;
                if(burstCycles > 0 && elapsedCycles >= burstCycles)
                {
                    timer.Enabled = false;
                    return;
                }
                double frac = EvaluateUnitWave(elapsedCycles + phaseOffsetCycles);
                EmitMillivolts(minimum + (int)Math.Round(span * frac, MidpointRounding.AwayFromZero));
                return;
            }

            if(mode == Mode.Sweep)
            {
                if(!sweepRepeat && elapsedNS > sweepDurationNS)
                {
                    timer.Enabled = false;
                    return;
                }
                long clampedNS = sweepRepeat && sweepDurationNS > 0 ? (elapsedNS % sweepDurationNS) : Math.Min(elapsedNS, sweepDurationNS);
                double t = clampedNS / 1_000_000_000.0;
                double T = sweepDurationNS / 1_000_000_000.0;
                double cycles;
                if(!sweepLogarithmic || Math.Abs(sweepEndHz - sweepStartHz) < 1e-9)
                {
                    double slope = (sweepEndHz - sweepStartHz) / T;
                    cycles = sweepStartHz * t + 0.5 * slope * t * t;
                }
                else
                {
                    double ratio = sweepEndHz / sweepStartHz;
                    cycles = sweepStartHz * T * (Math.Pow(ratio, t / T) - 1.0) / Math.Log(ratio);
                }
                double frac = EvaluateUnitWave(cycles + phaseOffsetCycles);
                EmitMillivolts(minimum + (int)Math.Round(span * frac, MidpointRounding.AwayFromZero));
                return;
            }

            if(mode == Mode.CustomCSV && customTimesNS.Length > 0)
            {
                long firstT = customTimesNS[0];
                long lastT = customTimesNS[customTimesNS.Length - 1];
                long spanT = lastT - firstT;
                long queryNS = firstT + elapsedNS;
                if(!customLoop && queryNS > lastT)
                {
                    EmitMillivolts(customMillivolts[customMillivolts.Length - 1]);
                    timer.Enabled = false;
                    return;
                }
                if(customLoop && spanT > 0) queryNS = firstT + (elapsedNS % spanT);
                int lo = 0, hi = customTimesNS.Length - 1;
                while(lo < hi)
                {
                    int mid = (lo + hi + 1) / 2;
                    if(customTimesNS[mid] <= queryNS) lo = mid; else hi = mid - 1;
                }
                int mv = customMillivolts[lo];
                if(lo + 1 < customTimesNS.Length)
                {
                    long dt = customTimesNS[lo + 1] - customTimesNS[lo];
                    if(dt > 0)
                    {
                        double alpha = (double)(queryNS - customTimesNS[lo]) / dt;
                        mv = (int)Math.Round(customMillivolts[lo] + (customMillivolts[lo + 1] - customMillivolts[lo]) * alpha, MidpointRounding.AwayFromZero);
                    }
                }
                EmitMillivolts(mv);
            }
        }

        private readonly IMachine machine;
        private readonly LimitTimer timer;
        private readonly STM32_ADC adc;
        private readonly XYDTrace trace;
        private readonly uint channel;
        private readonly int pin;
        private Mode mode = Mode.Legacy;
        private int phase, shape, minimum, span, steps, duty;
        private double extFrequencyHz, phaseOffsetCycles, sweepStartHz, sweepEndHz;
        private int burstCycles;
        private long startTimeNS, sweepDurationNS;
        private bool sweepLogarithmic, sweepRepeat, customLoop;
        private long[] customTimesNS = Array.Empty<long>();
        private int[] customMillivolts = Array.Empty<int>();
    }
}
