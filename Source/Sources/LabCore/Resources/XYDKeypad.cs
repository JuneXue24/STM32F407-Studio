using System;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // F401-only polling master + U13. Only a pointer write and a one/two-byte read.
    public sealed class XYDKeypad : IDoubleWordPeripheral, IWordPeripheral, IBytePeripheral, IKnownSize, IGPIOReceiver
    {
        public XYDKeypad(IMachine machine, string scenario)
        {
            this.machine = machine;
            this.scenario = scenario;
            Reset();
        }

        public long Size => 0x400;
        public void Reset()
        {
            // The initial low GPIO sample is not a falling edge from firmware.
            released = false;
            pointer = 0;
            origin = null;
            reads = nacks = resets = guidedMask = heldReads = 0;
            ClearMaster();
        }

        private void ClearMaster()
        {
            Array.Clear(regs, 0, regs.Length);
            sr1 = sr2 = pending = 0;
            sawAddr = false;
        }

        public void OnGPIO(int number, bool value)
        {
            if(number != 0) return;
            if(!value && released)
            {
                resets++;
                pointer = 0;
                origin = null;
            }
            released = value;
        }

        private uint guidedMask, heldReads;

        public void SetPracticeMask(int mask)
        {
            if(scenario != "guided" || mask < 0 || mask > 4095 ||
                (mask != 0x801 && (mask & (mask - 1)) != 0))
                throw new InvalidOperationException("Invalid teaching input.");
            guidedMask = (uint)mask;
        }

        // A single virtual-time sequence begins at the first status read.
        // A repeated read while held must not advance to the next key.
        private uint Buttons()
        {
            if(scenario == "guided") return guidedMask;
            ulong now = (ulong)machine.ClockSource.CurrentValue.TotalMicroseconds;
            if(!origin.HasValue) origin = now;
            ulong elapsed = now - origin.Value;
            if(scenario == "lesson")
            {
                // Hold 2 for 520 ms, then alternate release/press every 20 ms.
                if(elapsed < 520000) return 1u << 4;
                ulong phase = (elapsed - 520000) / 20000;
                return phase < (ulong)lesson.Length ? lesson[phase] : 0;
            }
            if(elapsed % 10000 >= 5000) return 0;
            ulong slot = elapsed / 10000;
            if(scenario == "combo") return slot == 0 ? 0x801u : 0;
            return slot < (ulong)channels.Length ? 1u << channels[slot] : 0;
        }

        public byte ReadByte(long offset) => (byte)ReadDoubleWord(offset);
        public ushort ReadWord(long offset) => (ushort)ReadDoubleWord(offset);
        public void WriteByte(long offset, byte value) => WriteDoubleWord(offset, value);
        public void WriteWord(long offset, ushort value) => WriteDoubleWord(offset, value);

        public uint ReadDoubleWord(long offset)
        {
            switch(offset)
            {
                case 0x10:
                    if(pending == 0) return 0;
                    uint result = pointer == 0xAA ? buttons & 255 : pointer == 0xAB ? buttons >> 8 : 0;
                    pointer++;
                    pending--;
                    sr1 = pending == 0 ? 0 : RXNE;
                    if(pending == 0)
                    {
                        reads++;
                        if(scenario == "guided" && buttons != 0) heldReads++;
                    }
                    return result;
                case 0x14:
                    sawAddr = (sr1 & ADDR) != 0;
                    return sr1;
                case 0x18:
                    if(sawAddr)
                    {
                        sawAddr = false;
                        if((sr2 & TRA) != 0) sr1 = TXE;
                        else
                        {
                            buttons = Buttons();
                            pending = pointer == 0xAA ? 2u : 1u;
                            sr1 = RXNE | (pending == 2 ? BTF : 0);
                        }
                    }
                    return sr2;
                default: return offset < 0x28 ? regs[offset / 4] : 0;
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            switch(offset)
            {
                case 0:
                    if((value & 0x8000) != 0) { ClearMaster(); return; }
                    regs[0] = value & ~0x300u;
                    if((value & 1) == 0) { sr1 = sr2 = pending = 0; sawAddr = false; }
                    else if((value & 0x100) != 0)
                    {
                        sawAddr = false;
                        pending = 0;
                        sr1 = SB;
                        sr2 = 3; // BUSY, MSL
                    }
                    else if((value & 0x200) != 0)
                    {
                        // Two-byte F4 reads set STOP before draining DR twice.
                        sr2 = 0;
                        sawAddr = false;
                        if(pending == 0) sr1 &= AF;
                    }
                    break;
                case 0x10:
                    if((sr1 & SB) != 0)
                    {
                        if(!released || scenario == "absent" || (value >> 1) != 0x37
                            || ((value & 1) != 0 && pointer != 0xAA && pointer != 0xAB))
                        {
                            nacks++;
                            sr1 = AF;
                            return;
                        }
                        sr2 = 3 | ((value & 1) == 0 ? TRA : 0);
                        sr1 = ADDR;
                    }
                    else if((sr1 & TXE) != 0)
                    {
                        // Do not silently treat configuration writes as a new pointer.
                        if((sr1 & BTF) != 0 || (value != 0xAA && value != 0xAB))
                        {
                            nacks++;
                            sr1 = AF;
                            return;
                        }
                        pointer = (byte)value;
                        sr1 = TXE | BTF;
                    }
                    break;
                case 0x14: sr1 &= value | ~AF; break;
                default: if(offset < 0x28) regs[offset / 4] = value; break;
            }
        }

        public void Snapshot()
        {
            using(var w = new BinaryWriter(File.Create(Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), "keypad.bin"))))
            {
                w.Write(scenario == "guided" ? 2u : 1u);
                w.Write(reads);
                w.Write(nacks);
                w.Write(resets);
                if(scenario == "guided") w.Write(heldReads);
            }
        }

        private const uint SB = 1, ADDR = 2, BTF = 4, RXNE = 64, TXE = 128, AF = 1024, TRA = 4;
        private readonly IMachine machine;
        private readonly string scenario;
        private readonly uint[] regs = new uint[10];
        // 1 2 3 / 4 5 6 / 7 8 9 / * 0 #
        private static readonly int[] channels = {3,4,8,2,5,9,0,7,11,1,6,10};
        // Release, 5, *, 5, 8, 0, #, then a two-key input to reject.
        private static readonly uint[] lesson = {0,32,0,2,0,32,0,128,0,64,0,1024,0,0x801,0};
        private bool sawAddr, released;
        private ulong? origin;
        private uint sr1, sr2, pending, buttons, reads, nacks, resets;
        private byte pointer;
    }
}
