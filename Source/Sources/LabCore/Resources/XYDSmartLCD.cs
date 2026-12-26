using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SPI;

namespace Antmicro.Renode.Peripherals.Lab
{
    // SPI2 wire capture. PB12, not the SPI controller's byte boundary, selects the LCD.
    public sealed class XYDSmartLCD : ISPIPeripheral, IGPIOReceiver
    {
        private bool selected, data, released;
        private readonly List<byte> events = new List<byte>();
        private bool overflow;
        public void Reset()
        {
            selected = data = released = overflow = false;
            events.Clear();
        }
        private void Record(byte kind, byte value)
        {
            if(events.Count >= 4 * 1024 * 1024) { overflow = true; return; }
            events.Add(kind);
            events.Add(value);
        }
        public void OnGPIO(int number, bool value)
        {
            switch(number)
            {
                case 0: selected = !value; break;
                case 1: data = value; break;
                case 2:
                    if(released && !value) Record(2, 0);
                    released = value;
                    break;
            }
        }
        public byte Transmit(byte value)
        {
            if(selected && released) Record((byte)(data ? 1 : 0), value);
            return 0;
        }
        public void FinishTransmission() {}
        public void Snapshot()
        {
            if(overflow) throw new InvalidOperationException("LCD capture overflow");
            File.WriteAllBytes(Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), "lcd.bin"), events.ToArray());
            events.Clear();
        }
    }
}
