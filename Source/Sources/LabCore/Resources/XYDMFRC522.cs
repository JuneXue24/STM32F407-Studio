using System;
using System.Collections.Generic;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SPI;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Isolated SPI3 teaching model. One synthetic four-byte Type A identifier in the field at a time.
    // Only discovery, selection and halt. No memory, authentication or key handling.
    public sealed class XYDMFRC522 : ISPIPeripheral, IGPIOReceiver
    {
        public XYDMFRC522(IMachine machine, string scenario)
        {
            this.machine = machine;
            this.scenario = scenario;
            Reset();
        }

        public void Reset()
        {
            released = selected = overflow = false;
            reads = writes = ignored = 0;
            events.Clear();
            card = scenario == "absent" || scenario == "lesson" ? 0 : 1;
            ResetChip();
        }

        // Only the isolated multi-card fixture uses this scenario. No arbitrary IDs.
        public void SetLessonCard(int slot)
        {
            if(scenario != "lesson" || slot < 0 || slot >= Deck.Length || selected)
                throw new InvalidOperationException("Card changes require an idle lesson reader.");
            if(card == slot) return;
            card = slot;
            state = State.Idle;
        }

        public void GuidedCard(bool present)
        {
            SetLessonCard(present ? 1 : 0);
            Log(present ? 19 : 20);
        }

        private void ResetChip()
        {
            Array.Clear(reg, 0, reg.Length);
            reg[0x37] = 0x92;
            reg[0x11] = 0x3F;
            reg[0x0E] = 0x80;
            fifo.Clear();
            state = State.Idle;
            address = -1;
        }

        public void OnGPIO(int number, bool value)
        {
            if(number == 0)
            {
                selected = !value;
                address = -1;
            }
            if(number == 1 && released != value)
            {
                released = value;
                if(!value) { ResetChip(); Log(1); }
                else Log(2);
            }
        }

        // GPIO PA15 delimits a transaction. SPI controller byte boundaries do not.
        public void FinishTransmission() {}
        public byte Transmit(byte value)
        {
            if(!selected || !released) { ignored++; return 0; }
            if(address < 0)
            {
                if((value & 1) != 0) { address = 0x100; Log(15); }
                else address = value;
                return 0;
            }
            if(address == 0x100) return 0;
            int index = (address >> 1) & 63;
            if((address & 128) != 0)
            {
                reads++;
                address = (value & 0x81) == 0x80 ? value : 0x100;
                if(index == 9) return fifo.Count == 0 ? (byte)0 : fifo.Dequeue();
                if(index == 10) return (byte)fifo.Count;
                return reg[index];
            }
            writes++;
            Write(index, value);
            return 0;
        }

        private void Write(int index, byte value)
        {
            switch(index)
            {
                case 1:
                    reg[1] = (byte)(value & 15);
                    if(reg[1] == 15) { ResetChip(); Log(3); }
                    else if(reg[1] == 3)
                    {
                        var input = fifo.ToArray();
                        fifo.Clear();
                        if((reg[0x11] & 3) != 1) { Fail(); return; }
                        ushort crc = CrcA(input, input.Length);
                        reg[0x21] = (byte)(crc >> 8);
                        reg[0x22] = (byte)crc;
                        reg[5] |= 4;
                        Log(10);
                    }
                    else if(reg[1] != 0 && reg[1] != 12) { fifo.Clear(); Fail(); }
                    return;
                case 4: case 5:
                    reg[index] = (byte)(((value & 128) != 0 ? reg[index] | value : reg[index] & ~value) & 127);
                    return;
                case 6: case 0x21: case 0x22: case 0x37: return;
                case 9:
                    if(fifo.Count < 64) fifo.Enqueue(value);
                    else { reg[6] |= 0x10; reg[4] |= 2; Log(16); }
                    return;
                case 10:
                    if((value & 128) != 0) { fifo.Clear(); reg[6] &= 0xEF; }
                    return;
                case 12: reg[12] = (byte)(value & 0x38); return;
                case 13:
                    reg[13] = (byte)(value & 0x77);
                    if((value & 128) != 0 && reg[1] == 12) Exchange();
                    return;
                case 0x14:
                    bool wasOn = (reg[index] & 3) == 3;
                    bool on = (value & 3) == 3;
                    if(!on) state = State.Idle;
                    if(on != wasOn) Log(on ? 4 : 5);
                    break;
            }
            reg[index] = value;
        }

        private static ushort CrcA(byte[] bytes, int count)
        {
            int crc = 0x6363;
            for(int i = 0; i < count; i++)
            {
                crc ^= bytes[i];
                for(int j = 0; j < 8; j++)
                    crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0x8408 : 0);
            }
            return (ushort)crc;
        }

        private void Fail()
        {
            reg[6] |= 1;
            reg[4] |= 0x12;
            Log(15);
        }

        private void NoReply()
        {
            // Immediate timer indication for the course's automatic timer configuration.
            if((reg[0x2A] & 0x80) != 0) { reg[4] |= 1; Log(12); }
            else Log(13);
        }

        private void Reply(params byte[] data)
        {
            foreach(var b in data) fifo.Enqueue(b);
            reg[4] |= 0x20;
        }

        private void Exchange()
        {
            byte[] f = fifo.ToArray();
            fifo.Clear();
            reg[6] &= 0x10;
            if(reg[6] != 0) { Fail(); return; }
            if((reg[0x14] & 3) != 3) { Log(17); NoReply(); return; }
            if(f.Length == 1 && (f[0] == 0x26 || f[0] == 0x52) && reg[13] == 7)
            {
                Log(f[0] == 0x26 ? 6 : 7);
                if(scenario == "timeout") { Log(13); return; }
                if(card == 0 || (state == State.Halt && f[0] == 0x26)) { NoReply(); return; }
                state = State.Ready;
                Reply(4, 0);
                Log(8);
                return;
            }
            if(reg[13] != 0) { Fail(); return; }
            byte[] uid = Deck[card];
            byte bcc = (byte)(uid[0] ^ uid[1] ^ uid[2] ^ uid[3]);
            if(state == State.Ready && f.Length == 2 && f[0] == 0x93 && f[1] == 0x20)
            {
                bool bad = scenario == "bcc";
                Reply(uid[0], uid[1], uid[2], uid[3], (byte)(bad ? bcc ^ 1 : bcc));
                Log(bad ? 14 : 9);
                return;
            }
            if(f.Length >= 4 && CrcA(f, f.Length - 2) == (f[f.Length-2] | (f[f.Length-1] << 8)))
            {
                if(state == State.Ready && f.Length == 9 && f[0] == 0x93 && f[1] == 0x70 &&
                    f[2] == uid[0] && f[3] == uid[1] && f[4] == uid[2] && f[5] == uid[3] && f[6] == bcc)
                {
                    state = State.Active;
                    Reply(8, 0xB6, 0xDD);
                    Log(11);
                    return;
                }
                if(state == State.Active && f.Length == 4 && f[0] == 0x50 && f[1] == 0)
                {
                    state = State.Halt;
                    Log(18);
                    NoReply();
                    return;
                }
            }
            Fail();
        }

        private void Log(int tag)
        {
            if(events.Count >= 5 * 8192) { overflow = true; return; }
            uint t = (uint)machine.ClockSource.CurrentValue.TotalMicroseconds;
            for(int i = 0; i < 4; i++) events.Add((byte)(t >> (i * 8)));
            events.Add((byte)tag);
        }

        public void Snapshot()
        {
            using(var w = new BinaryWriter(File.Create(Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), "rfid.bin"))))
            {
                w.Write((byte)1);
                w.Write(overflow);
                w.Write(released);
                w.Write((byte)(reg[0x14] & 3));
                w.Write(reads);
                w.Write(writes);
                w.Write(ignored);
                w.Write(events.ToArray());
            }
        }

        private static readonly byte[][] Deck = {
            new byte[4],
            new byte[] { 0x12, 0x34, 0x56, 0x78 },
            new byte[] { 0x20, 0x26, 0x12, 0x28 },
            new byte[] { 0x40, 0x71, 0x18, 0x89 }
        };
        private int card;
        private enum State { Idle, Ready, Active, Halt }
        private State state;
        private readonly IMachine machine;
        private readonly string scenario;
        private readonly Queue<byte> fifo = new Queue<byte>();
        private readonly byte[] reg = new byte[64];
        private readonly List<byte> events = new List<byte>();
        private bool selected, released, overflow;
        private int address;
        private uint reads, writes, ignored;
    }
}
