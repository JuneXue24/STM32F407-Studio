using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Toshiba TB6612FNG Dual H-Bridge DC Motor Driver.
    // Decodes live STM32 hardware timer AF PWM (TIM1..TIM8) or GPIO edge/DC PWM on PWMA/PWMB
    // together with AIN1/AIN2/BIN1/BIN2/STBY pins, and supports host manual override for bench testing.
    public sealed class XYDTB6612FNG : IPeripheral, IGPIOReceiver
    {
        private struct PwmTracker
        {
            public bool Level, SawRise, HasFall;
            public double Rise, HighTime, Period, CompletedHigh, Edge;
            public void Reset()
            {
                Level = SawRise = HasFall = false;
                Rise = HighTime = Period = CompletedHigh = Edge = 0;
            }
        }

        public XYDTB6612FNG(IMachine machine,
            int pwmaPort, int pwmaPin, int ain1Port, int ain1Pin, int ain2Port, int ain2Pin,
            int pwmbPort, int pwmbPin, int bin1Port, int bin1Pin, int bin2Port, int bin2Pin,
            int stbyPort = -1, int stbyPin = -1,
            int supplyMV = 12000, int apb1MHz = 84, int apb2MHz = 168)
        {
            this.machine = machine;
            this.pwmaPort = pwmaPort; this.pwmaPin = pwmaPin;
            this.ain1Port = ain1Port; this.ain1Pin = ain1Pin;
            this.ain2Port = ain2Port; this.ain2Pin = ain2Pin;
            this.pwmbPort = pwmbPort; this.pwmbPin = pwmbPin;
            this.bin1Port = bin1Port; this.bin1Pin = bin1Pin;
            this.bin2Port = bin2Port; this.bin2Pin = bin2Pin;
            this.stbyPort = stbyPort; this.stbyPin = stbyPin;
            this.initialSupplyMV = ClampSupply(supplyMV);
            this.apb1MHz = Math.Max(1, apb1MHz);
            this.apb2MHz = Math.Max(1, apb2MHz);
            Reset();
        }

        private readonly IMachine machine;
        private readonly int pwmaPort, pwmaPin, ain1Port, ain1Pin, ain2Port, ain2Pin;
        private readonly int pwmbPort, pwmbPin, bin1Port, bin1Pin, bin2Port, bin2Pin;
        private readonly int stbyPort, stbyPin;
        private readonly int initialSupplyMV, apb1MHz, apb2MHz;
        private readonly object gate = new object();

        private PwmTracker pwmA, pwmB;
        private int supplyMV;
        private int stbyOverride; // -1 = auto (pin/always high), 0 = force standby, 1 = force active
        private string overrideModeA, overrideModeB; // null = auto (MCU driven)
        private int overrideDutyA, overrideDutyB;
        private long updates;

        private static int ClampSupply(int mv) => Math.Max(2500, Math.Min(15000, mv));

        private double NowUS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return machine.ClockSource.CurrentValue.TotalMicroseconds;
        }

        private uint ReadWord(uint address) => machine.SystemBus.ReadDoubleWord(address);

        public void OnGPIO(int number, bool value)
        {
            lock(gate)
            {
                if(number == 0) TrackEdge(ref pwmA, value);
                else if(number == 3) TrackEdge(ref pwmB, value);
            }
        }

        private void TrackEdge(ref PwmTracker t, bool value)
        {
            if(value == t.Level) return;
            double now = NowUS();
            t.Level = value;
            t.Edge = now;
            if(value)
            {
                if(t.SawRise && t.HasFall && now > t.Rise)
                {
                    t.Period = now - t.Rise;
                    t.CompletedHigh = t.HighTime;
                }
                t.Rise = now;
                t.SawRise = true;
                t.HasFall = false;
            }
            else if(t.SawRise)
            {
                t.HighTime = now - t.Rise;
                t.HasFall = true;
            }
        }

        private bool ReadPinHighLocked(int port, int pin)
        {
            if(port < 0 || pin < 0) return true;
            uint gpio = 0x40020000u + (uint)port * 0x400u;
            uint mode = (ReadWord(gpio) >> (2 * pin)) & 3u;
            uint reg = mode == 1 ? ReadWord(gpio + 0x14u) : ReadWord(gpio + 0x10u);
            return (reg & (1u << pin)) != 0;
        }

        private int TimerChannel(int port, int pin, int af, out int tim)
        {
            int key = port * 16 + pin;
            int route = 0;
            if(af == 1)
            {
                switch(key)
                {
                    case 0: case 5: case 15: route = 21; break;
                    case 1: case 19: route = 22; break;
                    case 2: case 26: route = 23; break;
                    case 3: case 27: route = 24; break;
                    case 8: case 73: route = 11; break;
                    case 9: case 75: route = 12; break;
                    case 10: case 77: route = 13; break;
                    case 11: case 78: route = 14; break;
                }
            }
            else if(af == 2)
            {
                switch(key)
                {
                    case 0: case 1: case 2: case 3: route = 51 + key; break;
                    case 6: case 20: case 38: route = 31; break;
                    case 7: case 21: case 39: route = 32; break;
                    case 16: case 40: route = 33; break;
                    case 17: case 41: route = 34; break;
                    case 22: case 23: case 24: case 25: route = 41 + key - 22; break;
                    case 60: case 61: case 62: case 63: route = 41 + key - 60; break;
                }
            }
            else if(af == 3 && key >= 38 && key <= 41)
            {
                route = 81 + key - 38;
            }
            tim = route / 10;
            return route % 10;
        }

        private void ReadPwmLocked(int port, int pin, ref PwmTracker tracker, out int dutyPermille, out int freqHz)
        {
            dutyPermille = 0;
            freqHz = 0;
            uint gpio = 0x40020000u + (uint)port * 0x400u;
            uint mode = (ReadWord(gpio) >> (2 * pin)) & 3u;
            if(mode == 2)
            {
                int af = (int)((ReadWord(gpio + (pin < 8 ? 0x20u : 0x24u)) >> (4 * (pin % 8))) & 0xFu);
                int ch = TimerChannel(port, pin, af, out int tim);
                if(ch != 0)
                {
                    bool advanced = tim == 1 || tim == 8;
                    uint baseAddr = tim == 1 ? 0x40010000u : tim == 8 ? 0x40010400u : 0x40000000u + (uint)(tim - 2) * 0x400u;
                    uint cr = ReadWord(baseAddr);
                    uint ccer = (ReadWord(baseAddr + 0x20u) >> (4 * (ch - 1))) & 0xFu;
                    uint ctrl = (ReadWord(baseAddr + (ch <= 2 ? 0x18u : 0x1Cu)) >> (8 * ((ch - 1) % 2))) & 0xFFu;
                    if((cr & 1) != 0 && (ccer & 1) != 0 && (ctrl & 3) == 0 && (!advanced || (ReadWord(baseAddr + 0x44u) & 0x8000) != 0))
                    {
                        uint ocMode = (ctrl >> 4) & 7u;
                        if(ocMode == 6 || ocMode == 7)
                        {
                            double arr = ReadWord(baseAddr + 0x2Cu);
                            double ccr = ReadWord(baseAddr + 0x34u + (uint)(ch - 1) * 4u);
                            bool center = (cr & 0x60) != 0;
                            bool down = (cr & 0x10) != 0;
                            double counts = center ? 2.0 * arr : arr + 1.0;
                            double clock = (advanced ? apb2MHz : apb1MHz) * 1000000.0;
                            if(arr > 0 && clock > 0)
                            {
                                double cycleUS = counts * (ReadWord(baseAddr + 0x28u) + 1.0) * 1000000.0 / clock;
                                double duty = Math.Min(1.0, Math.Max(0.0, center ? ccr / arr : (ccr + (down ? 1.0 : 0.0)) / (arr + 1.0)));
                                if((ocMode == 7) ^ ((ccer & 2) != 0)) duty = 1.0 - duty;
                                dutyPermille = (int)Math.Round(duty * 1000.0, MidpointRounding.AwayFromZero);
                                freqHz = cycleUS > 0 ? (int)Math.Round(1000000.0 / cycleUS, MidpointRounding.AwayFromZero) : 0;
                                return;
                            }
                        }
                    }
                }
                return;
            }
            if(mode != 1) return;
            double age = NowUS() - tracker.Edge;
            if(tracker.Period > 0 && age < Math.Max(3.0 * tracker.Period, 1000.0))
            {
                dutyPermille = (int)Math.Round(Math.Min(1.0, Math.Max(0.0, tracker.CompletedHigh / tracker.Period)) * 1000.0);
                freqHz = (int)Math.Round(1000000.0 / tracker.Period);
            }
            else
            {
                dutyPermille = (ReadWord(gpio + 0x14u) & (1u << pin)) != 0 ? 1000 : 0;
                freqHz = 0;
            }
        }

        private void EvaluateChannelLocked(bool stbyHigh, int pwmPort, int pwmPin, int in1Port, int in1Pin, int in2Port, int in2Pin,
            ref PwmTracker tracker, string overrideMode, int overrideDuty,
            out string mode, out int dutyPermille, out int freqHz, out int effMV, out bool overridden)
        {
            if(overrideMode != null)
            {
                overridden = true;
                dutyPermille = overrideDuty;
                freqHz = overrideDuty > 0 && overrideDuty < 1000 ? 20000 : 0;
                if(!stbyHigh) mode = "standby";
                else if((overrideMode == "cw" || overrideMode == "ccw") && dutyPermille == 0) mode = "brake";
                else mode = overrideMode;
            }
            else
            {
                overridden = false;
                ReadPwmLocked(pwmPort, pwmPin, ref tracker, out dutyPermille, out freqHz);
                if(!stbyHigh)
                {
                    mode = "standby";
                }
                else
                {
                    bool in1 = ReadPinHighLocked(in1Port, in1Pin);
                    bool in2 = ReadPinHighLocked(in2Port, in2Pin);
                    if(in1 && in2) mode = "brake";
                    else if(!in1 && !in2) mode = "stop";
                    else if(in1 && !in2) mode = dutyPermille > 0 ? "cw" : "brake";
                    else mode = dutyPermille > 0 ? "ccw" : "brake";
                }
            }
            int mag = (int)Math.Round(supplyMV * (dutyPermille / 1000.0), MidpointRounding.AwayFromZero);
            effMV = mode == "cw" ? mag : mode == "ccw" ? -mag : 0;
        }

        public void SetSupplyMV(int mv)
        {
            lock(gate)
            {
                supplyMV = ClampSupply(mv);
                updates++;
            }
        }

        public void SetStandbyOverride(int state)
        {
            lock(gate)
            {
                stbyOverride = state < 0 ? -1 : state == 0 ? 0 : 1;
                updates++;
            }
        }

        public void SetChannelOverride(int channel, string mode, int dutyPermille)
        {
            lock(gate)
            {
                int duty = Math.Max(0, Math.Min(1000, dutyPermille));
                string normalized = (mode == "cw" || mode == "ccw" || mode == "brake" || mode == "stop" || mode == "standby") ? mode : null;
                if(channel == 0)
                {
                    overrideModeA = normalized;
                    overrideDutyA = duty;
                }
                else
                {
                    overrideModeB = normalized;
                    overrideDutyB = duty;
                }
                updates++;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                bool stbyHigh = stbyOverride >= 0 ? (stbyOverride == 1) : ReadPinHighLocked(stbyPort, stbyPin);
                EvaluateChannelLocked(stbyHigh, pwmaPort, pwmaPin, ain1Port, ain1Pin, ain2Port, ain2Pin,
                    ref pwmA, overrideModeA, overrideDutyA,
                    out string aMode, out int aDuty, out int aFreq, out int aEff, out bool aOvr);
                EvaluateChannelLocked(stbyHigh, pwmbPort, pwmbPin, bin1Port, bin1Pin, bin2Port, bin2Pin,
                    ref pwmB, overrideModeB, overrideDutyB,
                    out string bMode, out int bDuty, out int bFreq, out int bEff, out bool bOvr);
                return FormattableString.Invariant(
                    $"TB6612_{supplyMV} {(stbyHigh ? 1 : 0)} {aMode} {aDuty} {aFreq} {aEff} {(aOvr ? 1 : 0)} {bMode} {bDuty} {bFreq} {bEff} {(bOvr ? 1 : 0)} {updates}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                pwmA.Reset();
                pwmB.Reset();
                supplyMV = initialSupplyMV;
                stbyOverride = -1;
                overrideModeA = null;
                overrideModeB = null;
                overrideDutyA = 0;
                overrideDutyB = 0;
                updates = 0;
            }
        }
    }
}
