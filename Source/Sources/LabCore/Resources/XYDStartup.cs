using System;
using System.Collections.Generic;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;

namespace Antmicro.Renode.Peripherals.Lab
{
    // F401 only. The host attaches while paused and requests one final snapshot.
    // No memory, register or clock writes, and no guest-supplied code or names.
    public sealed class XYDStartup : IPeripheral
    {
        public XYDStartup(IMachine machine)
        {
            this.machine = machine;
        }

        public void Reset()
        {
            if(cpu != null) cpu.RemoveHooks(Enter);
            first.Clear();
        }

        public void Watch(uint address)
        {
            if(address < 0x08000008 || address >= 0x08080000 || (address & 1) != 0
                || first.Count >= 6 || first.ContainsKey(address))
                throw new ArgumentException("Invalid F401 startup address");
            if(cpu == null)
            {
                foreach(var candidate in machine.SystemBus.GetCPUs())
                    if(candidate is ICPUWithHooks hookable) { cpu = hookable; break; }
                if(cpu == null) throw new InvalidOperationException("No hookable CPU");
            }
            first.Add(address, -1);
            cpu.AddHook(address, Enter);
        }

        private void Enter(ICpuSupportingGdb source, ulong pc)
        {
            if(first.TryGetValue(pc, out var time) && time < 0)
                first[pc] = (long)machine.ClockSource.CurrentValue.TotalNanoseconds;
        }

        public string Snapshot()
        {
            var rows = new List<string>();
            foreach(var pair in first)
                rows.Add(string.Format(CultureInfo.InvariantCulture, "ENTRY_{0:X8}_{1}", pair.Key, pair.Value));
            return string.Join("\n", rows);
        }

        private readonly IMachine machine;
        private ICPUWithHooks cpu;
        private readonly Dictionary<ulong, long> first = new Dictionary<ulong, long>();
    }
}
