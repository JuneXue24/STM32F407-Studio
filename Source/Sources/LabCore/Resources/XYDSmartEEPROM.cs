using System;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.GPIOPort;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // SmartLock U4. One software I2C master on PA8/PC9, address straps low.
    public sealed class XYDSmartEEPROM : IPeripheral, IGPIOReceiver
    {
        public XYDSmartEEPROM(IMachine machine, STM32_GPIOPort port, string scenario)
        {
            this.machine = machine;
            this.port = port;
            this.scenario = scenario;
            cells = new byte[scenario == "c02" || scenario == "protected-c02" ? 256 : 512];
            pageMask = cells.Length == 256 ? 7 : 15;
            Array.Fill(cells, (byte)0xFF);
            timer = new LimitTimer(machine.ClockSource, 1000000, this, "smart-eeprom-write",
                                   workMode: WorkMode.Periodic, eventEnabled: true);
            timer.Enabled = false;
            timer.LimitReached += Complete;
            Reset();
        }

        // Keep the master's PC9 latch independent of the slave pulling SDA low.
        // The stock F4 GPIO tags OT9 but doesn't implement its open-drain state.
        public void Attach()
        {
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(port, WritePort);
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(port, ReadPort);
            machine.SystemBus.SetHookAfterPeripheralRead<ushort>(port,
                (v, o) => (ushort)ReadPort(v, o));
        }

        private uint WritePort(uint value, long offset)
        {
            if(offset != 4) return value;
            openDrain = value & SDA;
            return value & ~SDA;
        }

        private uint ReadPort(uint value, long offset)
        {
            if(offset == 4) return (value & ~SDA) | openDrain;
            if(offset != 0x10 || openDrain == 0) return value;
            return data && !pullLow ? value | SDA : value & ~SDA;
        }

        public void Reset()
        {
            state = State.Idle;
            clock = data = pullLow = false;
            dirty = pointer = 0;
            // Reset clears the serial interface. An accepted page write belongs
            // to the external chip and survives an MCU reset while powered.
            openDrain = reads = writes = busy = rejected = blocked = 0;
        }

        public void OnGPIO(int number, bool high)
        {
            if(number == 1)
            {
                if(clock && high != data && !pullLow)
                {
                    if(high) Stop();
                    else
                    {
                        // A repeated START preserves the word pointer, not a pending page write.
                        dirty = bits = shift = 0;
                        state = State.Address;
                    }
                }
                data = high;
                return;
            }
            if(number != 0 || high == clock) return;
            clock = high;
            if(high) Rising();
            else Falling();
        }

        private void Rising()
        {
            switch(state)
            {
                case State.Idle: return;
                case State.Ack:
                    ackClock = true;
                    return;
                case State.Read:
                    if(++bits == 8)
                    {
                        reads++;
                        pointer = (pointer + 1) & (cells.Length - 1);
                    }
                    return;
                case State.MasterAck:
                    state = data ? State.Idle : State.Read;
                    bits = 0;
                    return;
            }

            shift = (shift << 1) | (data ? 1 : 0);
            if(++bits != 8) return;
            if(state == State.Address)
            {
                next = State.Idle;
                if(scenario == "absent" || (shift >> 1) < 0x50 || (shift >> 1) >= 0x50 + cells.Length / 256)
                    rejected++;
                else if(pendingMask != 0) busy++;
                else
                {
                    bank = (shift & 2) << 7;
                    next = (shift & 1) != 0 ? State.Read : State.Pointer;
                }
            }
            else if(state == State.Pointer)
            {
                pointer = bank | shift;
                next = State.Write;
            }
            else
            {
                int slot = pointer & pageMask;
                page[slot] = (byte)shift;
                dirty |= 1 << slot;
                pointer = (pointer & ~pageMask) | ((slot + 1) & pageMask);
                next = State.Write;
            }
            state = State.Ack;
            ackClock = false;
            bits = shift = 0;
        }

        private void Falling()
        {
            if(state == State.Ack)
            {
                if(!ackClock) { pullLow = next != State.Idle; return; }
                state = next;
            }
            if(state == State.Read && bits == 8) state = State.MasterAck;
            pullLow = state == State.Read && (cells[pointer] & (128 >> bits)) == 0;
        }

        private void Stop()
        {
            if(dirty != 0)
            {
                if(scenario == "protected" || scenario == "protected-c02") blocked++;
                else
                {
                    // Latch independently of pointer, the next START and ACK polling.
                    Array.Copy(page, pending, page.Length);
                    pendingMask = dirty;
                    pendingBase = pointer & ~pageMask;
                    timer.Limit = 5000;
                    timer.ResetValue();
                    timer.Enabled = true;
                }
            }
            dirty = 0;
            state = State.Idle;
            pullLow = false;
        }

        private void Complete()
        {
            timer.Enabled = false;
            if(pendingMask == 0) return;
            for(int i = 0; i <= pageMask; i++)
                if((pendingMask & (1 << i)) != 0) cells[pendingBase | i] = pending[i];
            pendingMask = 0;
            writes++;
        }

        // Called only at the end of a stopped teaching run. The deterministic
        // cut discards an unfinished page, without claiming physical tear behavior.
        public string PowerCut()
        {
            var result = pendingMask != 0 ? "EE_CUT_PENDING" :
                         dirty != 0 ? "EE_CUT_BUFFERED" : "EE_CUT_IDLE";
            timer.Enabled = false;
            pendingMask = dirty = 0;
            state = State.Idle;
            pullLow = false;
            return result;
        }

        // Explicit simulation snapshots only. Host paths never enter the monitor.
        private static string SessionFile(string name) =>
            Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), name);

        public void RestoreImage()
        {
            if(scenario == "absent") throw new InvalidOperationException("No EEPROM");
            var bytes = File.ReadAllBytes(SessionFile("eeprom-seed.bin"));
            if(bytes.Length != cells.Length) throw new InvalidDataException("EEPROM size mismatch");
            Array.Copy(bytes, cells, cells.Length);
        }

        public void SaveImage()
        {
            if(scenario == "absent") throw new InvalidOperationException("No EEPROM");
            File.WriteAllBytes(SessionFile("eeprom-result.bin"), cells);
        }

        // The ordinary report always contains counters only.
        public void Snapshot()
        {
            using(var w = new BinaryWriter(File.Create(SessionFile("eeprom.bin"))))
            {
                w.Write(1u);
                w.Write(reads);
                w.Write(writes);
                w.Write(busy);
                w.Write(rejected);
                w.Write(blocked);
            }
        }

        private enum State { Idle, Address, Pointer, Write, Ack, Read, MasterAck }
        private const uint SDA = 1 << 9;
        private readonly IMachine machine;
        private readonly STM32_GPIOPort port;
        private readonly string scenario;
        private readonly byte[] cells, page = new byte[16];
        private readonly int pageMask;
        private State state, next;
        private bool clock, data, pullLow, ackClock;
        private int bank, pointer, dirty, shift, bits;
        private uint openDrain, reads, writes, busy, rejected, blocked;
        private readonly LimitTimer timer;
        private readonly byte[] pending = new byte[16];
        private int pendingMask, pendingBase;
    }
}
