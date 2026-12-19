using System;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    public sealed class XYDExternalSRAM : IBytePeripheral, IWordPeripheral, IDoubleWordPeripheral, IKnownSize
    {
        private readonly IMachine machine;
        private readonly int bank;
        private readonly byte[] memory;
        private readonly string defaultPattern;
        private readonly bool defaultStrictFsmc;
        private readonly bool defaultWriteProtect;

        private bool strictFsmc;
        private bool writeProtect;
        private long readOps;
        private long writeOps;
        private long byteOps;
        private long halfwordOps;
        private long wordOps;
        private long rejectedOps;
        private int nonZeroBytes;
        private string lastOp = "none";
        private uint lastOffset;
        private uint lastValue;

        public XYDExternalSRAM(
            IMachine machine,
            int bank = 3,
            int sizeBytes = 1024 * 1024,
            bool strictFsmc = false,
            bool writeProtect = false,
            string initPattern = "zero")
        {
            this.machine = machine;
            this.bank = (bank >= 2 && bank <= 4) ? bank : 3;
            int clampedSize = Math.Max(64 * 1024, Math.Min(16 * 1024 * 1024, sizeBytes));
            this.memory = new byte[clampedSize];
            this.defaultStrictFsmc = strictFsmc;
            this.defaultWriteProtect = writeProtect;
            this.defaultPattern = string.IsNullOrEmpty(initPattern) ? "zero" : initPattern.ToLowerInvariant();
            Reset();
        }

        public long Size => memory.Length;

        public void Reset()
        {
            strictFsmc = defaultStrictFsmc;
            writeProtect = defaultWriteProtect;
            readOps = 0;
            writeOps = 0;
            byteOps = 0;
            halfwordOps = 0;
            wordOps = 0;
            rejectedOps = 0;
            lastOp = "none";
            lastOffset = 0;
            lastValue = 0;
            ApplyPattern(defaultPattern);
        }

        public void Clear()
        {
            ApplyPattern("zero");
        }

        public void FillPattern(string pattern)
        {
            ApplyPattern(string.IsNullOrEmpty(pattern) ? "zero" : pattern.ToLowerInvariant());
        }

        public void SetWriteProtect(bool enabled)
        {
            writeProtect = enabled;
        }

        public void SetStrictFSMC(bool enabled)
        {
            strictFsmc = enabled;
        }

        public byte ReadByte(long offset)
        {
            byteOps++;
            if (!CanRead(offset, 1))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = 0xFF;
                return 0xFF;
            }
            byte value = memory[offset];
            readOps++;
            lastOp = "read";
            lastOffset = (uint)offset;
            lastValue = value;
            return value;
        }

        public void WriteByte(long offset, byte value)
        {
            byteOps++;
            if (!CanWrite(offset, 1))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = value;
                return;
            }
            SetRawByte((int)offset, value);
            writeOps++;
            lastOp = "write";
            lastOffset = (uint)offset;
            lastValue = value;
        }

        public ushort ReadWord(long offset)
        {
            halfwordOps++;
            if (!CanRead(offset, 2))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = 0xFFFF;
                return 0xFFFF;
            }
            int idx = (int)offset;
            ushort value = (ushort)(memory[idx] | (memory[idx + 1] << 8));
            readOps++;
            lastOp = "read";
            lastOffset = (uint)idx;
            lastValue = value;
            return value;
        }

        public void WriteWord(long offset, ushort value)
        {
            halfwordOps++;
            if (!CanWrite(offset, 2))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = value;
                return;
            }
            int idx = (int)offset;
            SetRawByte(idx, (byte)(value & 0xFF));
            SetRawByte(idx + 1, (byte)((value >> 8) & 0xFF));
            writeOps++;
            lastOp = "write";
            lastOffset = (uint)idx;
            lastValue = value;
        }

        public uint ReadDoubleWord(long offset)
        {
            wordOps++;
            if (!CanRead(offset, 4))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = 0xFFFFFFFF;
                return 0xFFFFFFFF;
            }
            int idx = (int)offset;
            uint value = (uint)(memory[idx]
                | (memory[idx + 1] << 8)
                | (memory[idx + 2] << 16)
                | (memory[idx + 3] << 24));
            readOps++;
            lastOp = "read";
            lastOffset = (uint)idx;
            lastValue = value;
            return value;
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            wordOps++;
            if (!CanWrite(offset, 4))
            {
                rejectedOps++;
                lastOp = "rejected";
                lastOffset = (uint)Math.Max(0, offset);
                lastValue = value;
                return;
            }
            int idx = (int)offset;
            SetRawByte(idx, (byte)(value & 0xFF));
            SetRawByte(idx + 1, (byte)((value >> 8) & 0xFF));
            SetRawByte(idx + 2, (byte)((value >> 16) & 0xFF));
            SetRawByte(idx + 3, (byte)((value >> 24) & 0xFF));
            writeOps++;
            lastOp = "write";
            lastOffset = (uint)idx;
            lastValue = value;
        }

        public string Inspect(int offset, int count)
        {
            int safeCount = Math.Max(1, Math.Min(256, count));
            if (offset < 0 || offset + safeCount > memory.Length)
            {
                return "HEX_";
            }
            var sb = new StringBuilder(4 + safeCount * 2);
            sb.Append("HEX_");
            for (int i = 0; i < safeCount; i++)
            {
                sb.Append(memory[offset + i].ToString("X2", CultureInfo.InvariantCulture));
            }
            return sb.ToString();
        }

        public void Poke(int offset, string hex)
        {
            if (offset < 0 || string.IsNullOrEmpty(hex)) return;
            string cleaned = hex.Replace(" ", "").Trim();
            if (cleaned.Length == 0 || (cleaned.Length & 1) != 0) return;
            int count = cleaned.Length / 2;
            if (offset + count > memory.Length) return;
            for (int i = 0; i < count; i++)
            {
                if (byte.TryParse(cleaned.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out byte b))
                {
                    SetRawByte(offset + i, b);
                }
            }
        }

        public string Snapshot()
        {
            ReadFsmcRegisters(out uint bcr, out uint btr);
            int mbken = (int)(bcr & 0x1);
            int mwid = (int)((bcr >> 4) & 0x3);
            int wren = (int)((bcr >> 12) & 0x1);
            int addset = (int)(btr & 0xF);
            int datast = (int)((btr >> 8) & 0xFF);
            return string.Format(
                CultureInfo.InvariantCulture,
                "EXSRAM_{0} {1} {2} {3} {4} {5} {6} {7} {8} {9} {10} {11} {12} {13} {14} {15} {16} {17:X6} {18:X8}",
                bank,
                memory.Length,
                mbken,
                wren,
                mwid,
                addset,
                datast,
                readOps,
                writeOps,
                byteOps,
                halfwordOps,
                wordOps,
                rejectedOps,
                nonZeroBytes,
                writeProtect ? 1 : 0,
                strictFsmc ? 1 : 0,
                lastOp,
                lastOffset,
                lastValue);
        }

        private void ReadFsmcRegisters(out uint bcr, out uint btr)
        {
            ulong baseReg = 0xA0000000UL + (ulong)(bank - 1) * 8UL;
            bcr = machine.SystemBus.ReadDoubleWord(baseReg);
            btr = machine.SystemBus.ReadDoubleWord(baseReg + 4UL);
        }

        private bool CanRead(long offset, int width)
        {
            if (offset < 0 || offset + width > memory.Length) return false;
            if (!strictFsmc) return true;
            ReadFsmcRegisters(out uint bcr, out _);
            return (bcr & 0x1U) != 0;
        }

        private bool CanWrite(long offset, int width)
        {
            if (offset < 0 || offset + width > memory.Length) return false;
            if (writeProtect) return false;
            if (!strictFsmc) return true;
            ReadFsmcRegisters(out uint bcr, out _);
            return (bcr & 0x1U) != 0 && (bcr & (1U << 12)) != 0;
        }

        private void SetRawByte(int index, byte value)
        {
            byte prev = memory[index];
            if (prev == value) return;
            if (prev == 0 && value != 0) nonZeroBytes++;
            else if (prev != 0 && value == 0) nonZeroBytes--;
            memory[index] = value;
        }

        private void ApplyPattern(string pattern)
        {
            nonZeroBytes = 0;
            if (pattern == "zero")
            {
                Array.Clear(memory, 0, memory.Length);
                return;
            }
            if (pattern == "ff")
            {
                for (int i = 0; i < memory.Length; i++) memory[i] = 0xFF;
                nonZeroBytes = memory.Length;
                return;
            }
            if (pattern == "aa55")
            {
                for (int i = 0; i < memory.Length; i++)
                {
                    memory[i] = (i & 1) == 0 ? (byte)0x55 : (byte)0xAA;
                }
                nonZeroBytes = memory.Length;
                return;
            }
            if (pattern == "ramp" || pattern == "addressramp")
            {
                for (int i = 0; i < memory.Length; i++)
                {
                    byte b = (byte)(i & 0xFF);
                    memory[i] = b;
                    if (b != 0) nonZeroBytes++;
                }
                return;
            }
            Array.Clear(memory, 0, memory.Length);
        }
    }
}
