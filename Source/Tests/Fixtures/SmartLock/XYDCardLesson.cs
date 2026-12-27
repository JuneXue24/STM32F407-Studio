using System;
using System.Collections.Generic;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SPI;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Fixture only. Pass through each transfer once. Never record FIFO contents.
    public sealed class XYDCardLesson : ISPIPeripheral, IGPIOReceiver
    {
        public XYDCardLesson(IMachine machine)
        {
            this.machine = machine;
            reader = new XYDMFRC522(machine, "lesson");
        }

        public void Reset()
        {
            selected = false;
            address = -1;
            trace.Clear();
            reader.Reset();
        }

        public void Place(int slot)
        {
            reader.SetLessonCard(slot);
            Log(5, slot);
        }

        public void OnGPIO(int number, bool value)
        {
            reader.OnGPIO(number, value);
            if(number != 0 || selected == !value) return;
            selected = !value;
            address = -1;
            Log(selected ? 0 : 1, 0);
        }

        public byte Transmit(byte value)
        {
            if(!selected) throw new InvalidOperationException("Unexpected transfer outside CS.");
            if(address < 0)
            {
                address = value;
                Log(2, (address >> 1) & 63);
            }
            else
            {
                Log((address & 128) == 0 ? 4 : 3, (address >> 1) & 63);
            }
            return reader.Transmit(value);
        }

        public void FinishTransmission()
        {
            reader.FinishTransmission();
        }

        private void Log(int kind, int info)
        {
            if(trace.Count >= 65536 * 6) throw new InvalidOperationException("SPI lesson trace full.");
            uint t = (uint)machine.ClockSource.CurrentValue.TotalMicroseconds;
            for(int i = 0; i < 4; i++) trace.Add((byte)(t >> (8 * i)));
            trace.Add((byte)kind);
            trace.Add((byte)info);
        }

        public void Save()
        {
            reader.Snapshot();
            File.WriteAllBytes(Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"),
                "spi-lesson.bin"), trace.ToArray());
        }

        private readonly IMachine machine;
        private readonly XYDMFRC522 reader;
        private readonly List<byte> trace = new List<byte>();
        private bool selected;
        private int address = -1;
    }
}
