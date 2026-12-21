using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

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

        internal void SetExternalSupplyMV(int mv)
        {
            lock(gate)
            {
                supplyMV = Math.Max(0, Math.Min(15000, mv));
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

        internal void QueryChannelState(int channel, out string mode, out int effectiveMV, out int currentSupplyMV)
        {
            lock(gate)
            {
                currentSupplyMV = supplyMV;
                bool stbyHigh = stbyOverride >= 0 ? (stbyOverride == 1) : ReadPinHighLocked(stbyPort, stbyPin);
                if(channel == 0)
                {
                    EvaluateChannelLocked(stbyHigh, pwmaPort, pwmaPin, ain1Port, ain1Pin, ain2Port, ain2Pin,
                        ref pwmA, overrideModeA, overrideDutyA,
                        out mode, out _, out _, out effectiveMV, out _);
                }
                else
                {
                    EvaluateChannelLocked(stbyHigh, pwmbPort, pwmbPin, bin1Port, bin1Pin, bin2Port, bin2Pin,
                        ref pwmB, overrideModeB, overrideDutyB,
                        out mode, out _, out _, out effectiveMV, out _);
                }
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

    // DC Geared Motor coupled to a TB6612FNG channel (A or B).
    // Simulates first-order rotational inertia, startup inrush current, back-EMF, load droop, dynamic braking, coasting, and stall.
    public sealed class XYDDCGearedMotor : IPeripheral
    {
        public XYDDCGearedMotor(IMachine machine, XYDTB6612FNG driver, int channel = 0,
            int ratedVoltageMV = 12000, int noLoadRPM = 330, int gearRatio = 30,
            int armatureResistanceMilliOhm = 4000, int noLoadCurrentMA = 80,
            int stallTorqueMilliNm = 500, int timeConstantMS = 120,
            int loadTorqueMilliNm = 50, bool stalled = false)
        {
            this.driver = driver;
            this.channel = channel == 1 ? 1 : 0;
            this.ratedVoltageMV = Math.Max(3000, Math.Min(24000, ratedVoltageMV));
            this.noLoadRPM = Math.Max(10, Math.Min(3000, noLoadRPM));
            this.gearRatio = Math.Max(1, Math.Min(1000, gearRatio));
            this.armatureResistanceMilliOhm = Math.Max(500, Math.Min(50000, armatureResistanceMilliOhm));
            this.noLoadCurrentMA = Math.Max(10, Math.Min(1000, noLoadCurrentMA));
            this.stallTorqueMilliNm = Math.Max(10, Math.Min(10000, stallTorqueMilliNm));
            this.timeConstantMS = Math.Max(10, Math.Min(5000, timeConstantMS));
            this.initialLoadTorqueMilliNm = Math.Max(0, Math.Min(10000, loadTorqueMilliNm));
            this.initialStalled = stalled;

            timer = new LimitTimer(machine.ClockSource, 1000, this, "dc-motor-tick", 10, Direction.Ascending, true, WorkMode.Periodic, true);
            timer.LimitReached += () => StepInternal(10.0, false);
            Reset();
        }

        private readonly XYDTB6612FNG driver;
        private readonly int channel, ratedVoltageMV, noLoadRPM, gearRatio;
        private readonly int armatureResistanceMilliOhm, noLoadCurrentMA, stallTorqueMilliNm, timeConstantMS;
        private readonly int initialLoadTorqueMilliNm;
        private readonly bool initialStalled;
        private readonly LimitTimer timer;
        private readonly object gate = new object();

        private double outputRPM;
        private double revolutions;
        private int loadTorqueMilliNm;
        private bool stalled;
        private string lastDriverMode = "stop";
        private int lastAppliedMV;
        private int lastBackEmfMV;
        private int lastCurrentMA;
        private int peakInrushMA;
        private string lastPhase = "idle";
        private long updates;

        private void StepInternal(double dtMS, bool countUpdate)
        {
            driver.QueryChannelState(channel, out string mode, out int effMV, out _);
            lock(gate)
            {
                lastDriverMode = mode;
                lastAppliedMV = effMV;

                double ke = (double)ratedVoltageMV / noLoadRPM;
                bool powered = (mode == "cw" || mode == "ccw") && effMV != 0;
                double targetRPM = 0.0;
                double tau = timeConstantMS;

                if(stalled)
                {
                    outputRPM = 0.0;
                    targetRPM = 0.0;
                }
                else if(powered)
                {
                    double sign = effMV >= 0 ? 1.0 : -1.0;
                    double vRatio = Math.Abs(effMV) / (double)ratedVoltageMV;
                    double availStall = stallTorqueMilliNm * vRatio;
                    double loadRatio = availStall > 0 ? loadTorqueMilliNm / availStall : 1.0;
                    targetRPM = loadRatio >= 1.0 ? 0.0 : sign * vRatio * noLoadRPM * (1.0 - loadRatio);
                    tau = timeConstantMS;
                }
                else if(mode == "brake")
                {
                    targetRPM = 0.0;
                    tau = Math.Max(15.0, timeConstantMS / 4.0);
                }
                else
                {
                    targetRPM = 0.0;
                    double loadFactor = 1.0 + 2.0 * (loadTorqueMilliNm / (double)Math.Max(1, stallTorqueMilliNm));
                    tau = Math.Max(20.0, (timeConstantMS * 2.5) / loadFactor);
                }

                // Sample instantaneous inrush current before inertia advances
                int preEmf = (int)Math.Round(ke * outputRPM, MidpointRounding.AwayFromZero);
                int preCurrent = 0;
                if(powered) preCurrent = (int)Math.Round((effMV - preEmf) * 1000.0 / armatureResistanceMilliOhm, MidpointRounding.AwayFromZero);
                else if(mode == "brake") preCurrent = (int)Math.Round((-preEmf) * 1000.0 / armatureResistanceMilliOhm, MidpointRounding.AwayFromZero);
                if(Math.Abs(preCurrent) > peakInrushMA) peakInrushMA = Math.Abs(preCurrent);

                if(!stalled && dtMS > 0)
                {
                    double alpha = 1.0 - Math.Exp(-dtMS / Math.Max(1.0, tau));
                    outputRPM = outputRPM + (targetRPM - outputRPM) * alpha;
                    if(Math.Abs(outputRPM) < 0.05 && targetRPM == 0.0) outputRPM = 0.0;
                    revolutions += (outputRPM / 60.0) * (dtMS / 1000.0);
                }

                lastBackEmfMV = (int)Math.Round(ke * outputRPM, MidpointRounding.AwayFromZero);
                if(powered)
                {
                    int ia = (int)Math.Round((effMV - lastBackEmfMV) * 1000.0 / armatureResistanceMilliOhm, MidpointRounding.AwayFromZero);
                    if(Math.Abs(ia) < noLoadCurrentMA && Math.Abs(outputRPM) > 0.5)
                    {
                        ia = (effMV >= 0 ? 1 : -1) * noLoadCurrentMA;
                    }
                    lastCurrentMA = ia;
                }
                else if(mode == "brake")
                {
                    lastCurrentMA = (int)Math.Round((-lastBackEmfMV) * 1000.0 / armatureResistanceMilliOhm, MidpointRounding.AwayFromZero);
                }
                else
                {
                    lastCurrentMA = 0;
                }
                if(Math.Abs(lastCurrentMA) > peakInrushMA) peakInrushMA = Math.Abs(lastCurrentMA);

                if(stalled || (powered && Math.Abs(targetRPM) < 0.1))
                {
                    lastPhase = "stalled";
                }
                else if(powered)
                {
                    lastPhase = Math.Abs(outputRPM - targetRPM) > Math.Max(5.0, Math.Abs(targetRPM) * 0.08) ? "starting" : "running";
                }
                else if(Math.Abs(outputRPM) >= 0.5)
                {
                    lastPhase = mode == "brake" ? "braking" : "coasting";
                }
                else
                {
                    lastPhase = "idle";
                }

                if(countUpdate) updates++;
            }
        }

        public void SetLoadTorqueMilliNm(int load)
        {
            lock(gate)
            {
                loadTorqueMilliNm = Math.Max(0, Math.Min(10000, load));
                updates++;
            }
            StepInternal(0, false);
        }

        public void SetStalled(bool value)
        {
            lock(gate)
            {
                stalled = value;
                if(stalled) outputRPM = 0.0;
                updates++;
            }
            StepInternal(0, false);
        }

        public void StepMS(int milliseconds)
        {
            int clamped = Math.Max(1, Math.Min(10000, milliseconds));
            int remaining = clamped;
            while(remaining > 0)
            {
                int chunk = Math.Min(10, remaining);
                StepInternal(chunk, false);
                remaining -= chunk;
            }
            lock(gate) { updates++; }
        }

        public string Snapshot()
        {
            StepInternal(0, false);
            lock(gate)
            {
                int outDeci = (int)Math.Round(outputRPM * 10.0, MidpointRounding.AwayFromZero);
                int rotorRPM = (int)Math.Round(outputRPM * gearRatio, MidpointRounding.AwayFromZero);
                double omega = Math.Abs(outputRPM) * 2.0 * Math.PI / 60.0;
                int pMechMW = (int)Math.Round(loadTorqueMilliNm * omega, MidpointRounding.AwayFromZero);
                int pElecMW = (int)Math.Round(Math.Abs((double)lastAppliedMV * lastCurrentMA) / 1000.0, MidpointRounding.AwayFromZero);
                int revMilli = (int)Math.Round(revolutions * 1000.0, MidpointRounding.AwayFromZero);
                return FormattableString.Invariant(
                    $"DCMOTOR_{channel} {lastDriverMode} {lastAppliedMV} {lastBackEmfMV} {outDeci} {rotorRPM} {lastCurrentMA} {peakInrushMA} {loadTorqueMilliNm} {pMechMW} {pElecMW} {(stalled ? 1 : 0)} {lastPhase} {revMilli} {updates}");
            }
        }

        internal void QueryMotionState(out double curOutputRPM, out double curRevolutions, out int curGearRatio, out bool curStalled)
        {
            lock(gate)
            {
                curOutputRPM = outputRPM;
                curRevolutions = revolutions;
                curGearRatio = gearRatio;
                curStalled = stalled;
            }
        }

        internal int QueryCurrentDrawMA()
        {
            lock(gate)
            {
                return Math.Abs(lastCurrentMA);
            }
        }

        internal int QueryAppliedMV()
        {
            lock(gate)
            {
                return Math.Abs(lastAppliedMV);
            }
        }

        internal void StepPhysics(double dtMS)
        {
            StepInternal(dtMS, false);
        }

        public void Reset()
        {
            lock(gate)
            {
                outputRPM = 0.0;
                revolutions = 0.0;
                loadTorqueMilliNm = initialLoadTorqueMilliNm;
                stalled = initialStalled;
                lastDriverMode = "stop";
                lastAppliedMV = 0;
                lastBackEmfMV = 0;
                lastCurrentMA = 0;
                peakInrushMA = 0;
                lastPhase = stalled ? "stalled" : "idle";
                updates = 0;
            }
        }
    }

    // AB-Phase Quadrature Encoder & Single-Channel Hall Speed Sensor coupled to XYDDCGearedMotor.
    // Automatically synthesizes Gray-code A/B quadrature edges (00->10->11->01) or Hall pulses on MCU GPIO pins,
    // tracks signed 4x counts, Z-index crossings, pulse frequency, M-method speed, and rotation direction.
    public sealed class XYDMotorEncoder : IPeripheral
    {
        public GPIO PinA { get; } = new GPIO();
        public GPIO PinB { get; } = new GPIO();
        public GPIO PinZ { get; } = new GPIO();

        public XYDMotorEncoder(IMachine machine, XYDDCGearedMotor motor, int channel = 0,
            string sensorKind = "abQuadrature", int pulsesPerRev = 11,
            bool mountedOnRotor = true, bool invertDirection = false,
            XYDTimer encoderTimer = null, int encoderChannelA = 0, int encoderChannelB = 1)
        {
            this.motor = motor;
            this.channel = channel == 1 ? 1 : 0;
            this.sensorKind = sensorKind == "hallSingle" ? "hallSingle" : "abQuadrature";
            this.pulsesPerRev = Math.Max(1, Math.Min(2048, pulsesPerRev));
            this.mountedOnRotor = mountedOnRotor;
            this.invertDirection = invertDirection;
            this.encoderTimer = encoderTimer;
            this.encoderChannelA = encoderChannelA == 1 ? 1 : 0;
            this.encoderChannelB = encoderChannelB == 0 ? 0 : 1;

            timer = new LimitTimer(machine.ClockSource, 1000, this, "motor-encoder-tick", 10, Direction.Ascending, true, WorkMode.Periodic, true);
            timer.LimitReached += () =>
            {
                lock(gate)
                {
                    SyncFromMotorLocked();
                }
            };
            Reset();
        }

        private readonly XYDDCGearedMotor motor;
        private readonly int channel;
        private readonly string sensorKind;
        private readonly int pulsesPerRev;
        private readonly bool mountedOnRotor;
        private readonly bool invertDirection;
        private readonly XYDTimer encoderTimer;
        private readonly int encoderChannelA;
        private readonly int encoderChannelB;
        private readonly LimitTimer timer;
        private readonly object gate = new object();

        private bool isQuadrature => sensorKind == "abQuadrature";
        private int phase;
        private bool aHigh, bHigh, zHigh;
        private string direction = "stopped";
        private long signedCount;
        private long indexCount;
        private int frequencyHz;
        private int measuredRPMDeci;
        private int effectivePPR = 11;
        private int motorRPMDeci;
        private double lastRevolutions;
        private double fractionalCounts;
        private long lastWholeRev;
        private bool wasMoving;
        private long updates;

        private void ApplyPhaseLocked(int newPhase, bool emitGpio = true)
        {
            phase = ((newPhase % 4) + 4) % 4;
            switch(phase)
            {
                case 0: aHigh = false; bHigh = false; break;
                case 1: aHigh = true; bHigh = false; break;
                case 2: aHigh = true; bHigh = true; break;
                default: aHigh = false; bHigh = true; break;
            }
            if(encoderTimer != null)
            {
                encoderTimer.OnGPIO(encoderChannelA, aHigh);
                encoderTimer.OnGPIO(encoderChannelB, bHigh);
            }
            if(emitGpio)
            {
                PinA.Set(aHigh);
                PinB.Set(bHigh);
            }
        }

        private void SyncFromMotorLocked()
        {
            motor.QueryMotionState(out double curRPM, out double curRev, out int gearRatio, out bool curStalled);
            effectivePPR = mountedOnRotor ? pulsesPerRev * Math.Max(1, gearRatio) : pulsesPerRev;
            int countsPerRev = isQuadrature ? effectivePPR * 4 : effectivePPR;
            motorRPMDeci = (int)Math.Round(curRPM * 10.0, MidpointRounding.AwayFromZero);

            double deltaRev = curRev - lastRevolutions;
            lastRevolutions = curRev;

            bool moving = !curStalled && (Math.Abs(curRPM) >= 0.05 || Math.Abs(deltaRev) > 1e-9);
            if(moving)
            {
                wasMoving = true;
                double dirSign = invertDirection ? -1.0 : 1.0;
                double signedDelta = deltaRev * countsPerRev * dirSign;
                fractionalCounts += signedDelta;
                int wholeSteps = (int)Math.Truncate(fractionalCounts);
                if(wholeSteps != 0)
                {
                    fractionalCounts -= wholeSteps;
                    if(isQuadrature)
                    {
                        signedCount += wholeSteps;
                        int stepDir = wholeSteps > 0 ? 1 : -1;
                        int absSteps = Math.Abs(wholeSteps);
                        // 硬件编码器定时器接收全部格雷码步进以防高转速丢脉冲；GPIO 引脚翻转按 128 步封顶避免大步长刷爆波形追踪。
                        int gpioSkip = Math.Max(0, absSteps - 128);
                        for(int i = 0; i < absSteps; i++)
                        {
                            ApplyPhaseLocked(phase + stepDir, emitGpio: i >= gpioSkip);
                        }
                    }
                    else
                    {
                        signedCount += Math.Abs(wholeSteps);
                        aHigh = !aHigh;
                        bHigh = false;
                        PinA.Set(aHigh);
                        PinB.Set(false);
                    }
                }

                long curWholeRev = (long)Math.Floor(curRev);
                if(curWholeRev != lastWholeRev)
                {
                    indexCount += Math.Abs(curWholeRev - lastWholeRev);
                    lastWholeRev = curWholeRev;
                    zHigh = true;
                    PinZ.Set(true);
                }
                else if(zHigh)
                {
                    zHigh = false;
                    PinZ.Set(false);
                }

                frequencyHz = (int)Math.Round(Math.Abs(curRPM) / 60.0 * effectivePPR, MidpointRounding.AwayFromZero);
                if(isQuadrature)
                {
                    double effRPM = curRPM * dirSign;
                    measuredRPMDeci = (int)Math.Round(effRPM * 10.0, MidpointRounding.AwayFromZero);
                    direction = effRPM > 0 ? "cw" : effRPM < 0 ? "ccw" : "stopped";
                }
                else
                {
                    measuredRPMDeci = (int)Math.Round(Math.Abs(curRPM) * 10.0, MidpointRounding.AwayFromZero);
                    direction = "unknown";
                }
            }
            else
            {
                frequencyHz = 0;
                measuredRPMDeci = 0;
                if(zHigh)
                {
                    zHigh = false;
                    PinZ.Set(false);
                }
                if(wasMoving)
                {
                    direction = "stopped";
                    wasMoving = false;
                }
            }
        }

        public void PulseSteps(int steps)
        {
            if(steps == 0) return;
            int clamped = Math.Max(-200, Math.Min(200, steps));
            lock(gate)
            {
                int eff = invertDirection ? -clamped : clamped;
                // 手动步进覆盖刚结束的运动状态，下一次静止采样应保留脉冲方向。
                wasMoving = false;
                int countsPerRev = isQuadrature ? effectivePPR * 4 : effectivePPR;
                long prevTurn = signedCount / Math.Max(1, countsPerRev);
                if(isQuadrature)
                {
                    int stepDir = eff > 0 ? 1 : -1;
                    int count = Math.Abs(eff);
                    for(int i = 0; i < count; i++)
                    {
                        ApplyPhaseLocked(phase + stepDir);
                    }
                    signedCount += eff;
                    direction = eff > 0 ? "cw" : "ccw";
                }
                else
                {
                    int count = Math.Abs(eff);
                    for(int i = 0; i < count; i++)
                    {
                        aHigh = !aHigh;
                        PinA.Set(aHigh);
                    }
                    bHigh = false;
                    PinB.Set(false);
                    signedCount += count;
                    direction = "unknown";
                }
                long nextTurn = signedCount / Math.Max(1, countsPerRev);
                if(nextTurn != prevTurn)
                {
                    indexCount += Math.Abs(nextTurn - prevTurn);
                    zHigh = true;
                    PinZ.Set(true);
                }
                else
                {
                    zHigh = false;
                    PinZ.Set(false);
                }
                updates++;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                SyncFromMotorLocked();
                return FormattableString.Invariant(
                    $"MENC_{channel} {sensorKind} {(aHigh ? 1 : 0)} {(bHigh ? 1 : 0)} {(zHigh ? 1 : 0)} {direction} {signedCount} {indexCount} {frequencyHz} {measuredRPMDeci} {effectivePPR} {motorRPMDeci} {updates}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                motor.QueryMotionState(out _, out double curRev, out int gearRatio, out _);
                effectivePPR = mountedOnRotor ? pulsesPerRev * Math.Max(1, gearRatio) : pulsesPerRev;
                lastRevolutions = curRev;
                lastWholeRev = (long)Math.Floor(curRev);
                fractionalCounts = 0.0;
                phase = 0;
                aHigh = false;
                bHigh = false;
                zHigh = false;
                PinA.Set(false);
                PinB.Set(false);
                PinZ.Set(false);
                if(encoderTimer != null)
                {
                    encoderTimer.OnGPIO(encoderChannelA, false);
                    encoderTimer.OnGPIO(encoderChannelB, false);
                }
                direction = "stopped";
                signedCount = 0;
                indexCount = 0;
                frequencyHz = 0;
                measuredRPMDeci = 0;
                motorRPMDeci = 0;
                wasMoving = false;
                updates = 0;
            }
        }
    }

    // Programmable Bench DC Power Supply (0-30V, 50-5000mA).
    // Supports CV (Constant Voltage), CC (Constant Current foldback), OCP (Over-Current Protection latch),
    // live power/peak/energy (mWh) tracking, and automatic coupling to TB6612FNG + DC Geared Motors.
    public sealed class XYDDCPowerSupply : IPeripheral
    {
        public XYDDCPowerSupply(IMachine machine,
            int setVoltageMV = 12000, int currentLimitMA = 2000,
            bool outputEnabled = true, bool ocpEnabled = false, int benchLoadMA = 0,
            XYDTB6612FNG driver = null, XYDDCGearedMotor motorA = null, XYDDCGearedMotor motorB = null)
        {
            this.initialVoltageMV = Math.Max(0, Math.Min(30000, setVoltageMV));
            this.initialLimitMA = Math.Max(50, Math.Min(5000, currentLimitMA));
            this.initialOutputEnabled = outputEnabled;
            this.initialOcpEnabled = ocpEnabled;
            this.initialBenchLoadMA = Math.Max(0, Math.Min(10000, benchLoadMA));
            this.driver = driver;
            this.motorA = motorA;
            this.motorB = motorB;

            timer = new LimitTimer(machine.ClockSource, 1000, this, "dc-psu-tick", 10, Direction.Ascending, true, WorkMode.Periodic, true);
            timer.LimitReached += () => StepInternal(10.0);
            Reset();
        }

        private readonly int initialVoltageMV, initialLimitMA, initialBenchLoadMA;
        private readonly bool initialOutputEnabled, initialOcpEnabled;
        private readonly XYDTB6612FNG driver;
        private readonly XYDDCGearedMotor motorA, motorB;
        private readonly LimitTimer timer;
        private readonly object gate = new object();

        private int setVoltageMV, actualVoltageMV, currentLimitMA, actualCurrentMA;
        private int motorCurrentMA, benchLoadMA, powerMW, peakCurrentMA, peakPowerMW;
        private double energyMicroWh;
        private bool outputEnabled, ocpEnabled, ocpTripped;
        private string mode = "cv";
        private long updates;

        private void EvaluateLocked(double dtMS)
        {
            int motDraw = (motorA != null ? motorA.QueryCurrentDrawMA() : 0)
                        + (motorB != null ? motorB.QueryCurrentDrawMA() : 0);
            motorCurrentMA = motDraw;

            if(!outputEnabled)
            {
                mode = "off";
                actualVoltageMV = 0;
                actualCurrentMA = 0;
                powerMW = 0;
            }
            else if(ocpTripped)
            {
                mode = "ocp";
                actualVoltageMV = 0;
                actualCurrentMA = 0;
                powerMW = 0;
            }
            else
            {
                int demandMA = motorCurrentMA + benchLoadMA;
                if(demandMA > currentLimitMA)
                {
                    if(ocpEnabled)
                    {
                        ocpTripped = true;
                        mode = "ocp";
                        actualVoltageMV = 0;
                        actualCurrentMA = 0;
                        powerMW = 0;
                    }
                    else
                    {
                        mode = "cc";
                        actualCurrentMA = currentLimitMA;
                        actualVoltageMV = (int)Math.Round((double)setVoltageMV * currentLimitMA / demandMA, MidpointRounding.AwayFromZero);
                        powerMW = (int)Math.Round((double)actualVoltageMV * actualCurrentMA / 1000.0, MidpointRounding.AwayFromZero);
                    }
                }
                else
                {
                    mode = "cv";
                    actualVoltageMV = setVoltageMV;
                    actualCurrentMA = demandMA;
                    powerMW = (int)Math.Round((double)actualVoltageMV * actualCurrentMA / 1000.0, MidpointRounding.AwayFromZero);
                }
            }

            if(actualCurrentMA > peakCurrentMA) peakCurrentMA = actualCurrentMA;
            if(powerMW > peakPowerMW) peakPowerMW = powerMW;
            if(dtMS > 0 && powerMW > 0)
            {
                energyMicroWh += powerMW * (dtMS / 3600.0);
            }
            if(driver != null)
            {
                driver.SetExternalSupplyMV(actualVoltageMV);
            }
        }

        private void StepInternal(double dtMS)
        {
            lock(gate)
            {
                EvaluateLocked(dtMS);
            }
        }

        public void SetVoltageMV(int mv)
        {
            lock(gate)
            {
                setVoltageMV = Math.Max(0, Math.Min(30000, mv));
                updates++;
                EvaluateLocked(0);
            }
        }

        public void SetCurrentLimitMA(int ma)
        {
            lock(gate)
            {
                currentLimitMA = Math.Max(50, Math.Min(5000, ma));
                updates++;
                EvaluateLocked(0);
            }
        }

        public void SetOutputEnabled(bool enabled)
        {
            lock(gate)
            {
                outputEnabled = enabled;
                if(enabled) ocpTripped = false;
                updates++;
                EvaluateLocked(0);
            }
        }

        public void SetOCPEnabled(bool enabled)
        {
            lock(gate)
            {
                ocpEnabled = enabled;
                if(!enabled) ocpTripped = false;
                updates++;
                EvaluateLocked(0);
            }
        }

        public void ClearOCP()
        {
            lock(gate)
            {
                ocpTripped = false;
                updates++;
                EvaluateLocked(0);
            }
        }

        public void SetBenchLoadMA(int ma)
        {
            lock(gate)
            {
                benchLoadMA = Math.Max(0, Math.Min(10000, ma));
                updates++;
                EvaluateLocked(0);
            }
        }

        public void StepMS(int milliseconds)
        {
            int clamped = Math.Max(1, Math.Min(10000, milliseconds));
            int remaining = clamped;
            while(remaining > 0)
            {
                int chunk = Math.Min(10, remaining);
                StepInternal(chunk);
                remaining -= chunk;
            }
            lock(gate) { updates++; }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                EvaluateLocked(0);
                int energyDeciMWh = (int)Math.Round(energyMicroWh / 100.0, MidpointRounding.AwayFromZero);
                return FormattableString.Invariant(
                    $"PSU_{setVoltageMV} {actualVoltageMV} {currentLimitMA} {actualCurrentMA} {motorCurrentMA} {benchLoadMA} {powerMW} {peakCurrentMA} {peakPowerMW} {energyDeciMWh} {mode} {(outputEnabled ? 1 : 0)} {(ocpEnabled ? 1 : 0)} {updates}");
            }
        }

        internal int QueryActualVoltageMV()
        {
            lock(gate)
            {
                return actualVoltageMV;
            }
        }

        internal void StepPhysics(double dtMS)
        {
            StepInternal(dtMS);
        }

        public void Reset()
        {
            lock(gate)
            {
                setVoltageMV = initialVoltageMV;
                currentLimitMA = initialLimitMA;
                outputEnabled = initialOutputEnabled;
                ocpEnabled = initialOcpEnabled;
                benchLoadMA = initialBenchLoadMA;
                ocpTripped = false;
                peakCurrentMA = 0;
                peakPowerMW = 0;
                energyMicroWh = 0.0;
                updates = 0;
                EvaluateLocked(0);
            }
        }
    }

    // Comprehensive Motor Test Bench (v0.15.4 Build 78).
    // Coordinates closed-loop PID speed control, first-order motor thermal rise, overcurrent/overtemp latch protection,
    // and mechanical vibration with optional Phase-2 sensors (TMP102, INA180, INA219, ADXL345) and DC Power Supply.
    public sealed class XYDMotorBench : IPeripheral
    {
        public XYDMotorBench(IMachine machine, XYDTB6612FNG driver, XYDDCGearedMotor motor, int channel = 0,
            bool pidEnabled = true, int targetRPM = 200, int kpMilli = 4000, int kiMilli = 8000, int kdMilli = 50,
            int overcurrentThresholdMA = 1800, int overtempThresholdDeciC = 750, int ambientDeciC = 250,
            int thermalResistanceDeciCPerW = 120, int thermalTauSec = 15,
            int vibrationGainMG = 400, int vibrationThresholdMG = 800, bool autoCutoffOnFault = true,
            XYDDCPowerSupply psu = null, XYDTMP102 tmp102 = null, XYDINA180 ina180 = null,
            XYDINA219 ina219 = null, XYDADXL345 adxl345 = null)
        {
            this.driver = driver;
            this.motor = motor;
            this.channel = channel == 1 ? 1 : 0;
            this.initialPidEnabled = pidEnabled;
            this.initialTargetRPM = Math.Max(-500, Math.Min(500, targetRPM));
            this.kpMilli = Math.Max(0, Math.Min(50000, kpMilli));
            this.kiMilli = Math.Max(0, Math.Min(50000, kiMilli));
            this.kdMilli = Math.Max(0, Math.Min(10000, kdMilli));
            this.overcurrentThresholdMA = Math.Max(200, Math.Min(10000, overcurrentThresholdMA));
            this.overtempThresholdDeciC = Math.Max(300, Math.Min(1500, overtempThresholdDeciC));
            this.ambientDeciC = Math.Max(-200, Math.Min(600, ambientDeciC));
            this.thermalResistanceDeciCPerW = Math.Max(10, Math.Min(500, thermalResistanceDeciCPerW));
            this.thermalTauSec = Math.Max(1, Math.Min(300, thermalTauSec));
            this.vibrationGainMG = Math.Max(0, Math.Min(4000, vibrationGainMG));
            this.vibrationThresholdMG = Math.Max(100, Math.Min(12000, vibrationThresholdMG));
            this.autoCutoffOnFault = autoCutoffOnFault;
            this.psu = psu;
            this.tmp102 = tmp102;
            this.ina180 = ina180;
            this.ina219 = ina219;
            this.adxl345 = adxl345;

            timer = new LimitTimer(machine.ClockSource, 1000, this, "motor-bench-tick", 10, Direction.Ascending, true, WorkMode.Periodic, true);
            timer.LimitReached += () => StepInternal(10.0, false);
            Reset();
        }

        private readonly XYDTB6612FNG driver;
        private readonly XYDDCGearedMotor motor;
        private readonly int channel;
        private readonly bool initialPidEnabled, autoCutoffOnFault;
        private readonly int initialTargetRPM, kpMilli, kiMilli, kdMilli;
        private readonly int overcurrentThresholdMA, overtempThresholdDeciC, ambientDeciC;
        private readonly int thermalResistanceDeciCPerW, thermalTauSec;
        private readonly int vibrationGainMG, vibrationThresholdMG;
        private readonly XYDDCPowerSupply psu;
        private readonly XYDTMP102 tmp102;
        private readonly XYDINA180 ina180;
        private readonly XYDINA219 ina219;
        private readonly XYDADXL345 adxl345;
        private readonly LimitTimer timer;
        private readonly object gate = new object();

        private bool pidEnabled, imbalanceFault, faultLatched;
        private bool overcurrentActive, overtempActive, highVibrationActive;
        private string faultReason = "none";
        private double targetRPM, measuredRPM, tempC, pidIntegral, pidLastError;
        private int pidOutputPermille, currentMA, vibAmpMG, vibFreqHz;
        private long updates;

        private void PushSensorsLocked(int busMV, int tempDeciC)
        {
            if(tmp102 != null)
            {
                tmp102.SetTemperatureDeciC(Math.Max(-550, Math.Min(1500, tempDeciC)));
            }
            if(ina180 != null)
            {
                ina180.SetCurrentMA(Math.Max(0, Math.Min(50000, currentMA)));
            }
            if(ina219 != null)
            {
                ina219.SetBusVoltageMV(Math.Max(0, Math.Min(32000, busMV)));
                ina219.SetCurrentMA(Math.Max(-32000, Math.Min(32000, currentMA)));
            }
            if(adxl345 != null)
            {
                adxl345.SetVibration(Math.Max(0, Math.Min(16000, vibAmpMG)), Math.Max(1, Math.Min(400, vibFreqHz)), 2);
            }
        }

        private void StepInternal(double dtMS, bool stepCoupled)
        {
            double dtSec = dtMS / 1000.0;
            int drivePermille = 0;
            bool applyDrive = false;
            bool applyBrakeCutoff = false;

            lock(gate)
            {
                motor.QueryMotionState(out double curRPM, out _, out _, out _);
                measuredRPM = curRPM;
                currentMA = motor.QueryCurrentDrawMA();

                if(dtSec > 0)
                {
                    double iAmp = Math.Abs(currentMA) / 1000.0;
                    double heatW = iAmp * iAmp * 4.0 + (Math.Abs(measuredRPM) / 330.0) * 0.4;
                    double rTh = Math.Max(0.5, thermalResistanceDeciCPerW / 10.0);
                    double eqC = (ambientDeciC / 10.0) + heatW * rTh;
                    double alpha = 1.0 - Math.Exp(-dtSec / Math.Max(1.0, (double)thermalTauSec));
                    tempC = tempC + (eqC - tempC) * alpha;
                }

                double speed = Math.Abs(measuredRPM);
                if(speed >= 1.0)
                {
                    double ratio = speed / 300.0;
                    double factor = imbalanceFault ? 2.5 : 1.0;
                    vibAmpMG = (int)Math.Round(Math.Min(12000.0, vibrationGainMG * ratio * ratio * factor), MidpointRounding.AwayFromZero);
                    vibFreqHz = Math.Max(5, Math.Min(250, (int)Math.Round(speed / 6.0, MidpointRounding.AwayFromZero)));
                }
                else
                {
                    vibAmpMG = 0;
                    vibFreqHz = 1;
                }

                int tempDeciC = (int)Math.Round(tempC * 10.0, MidpointRounding.AwayFromZero);
                overcurrentActive = currentMA >= overcurrentThresholdMA;
                overtempActive = tempDeciC >= overtempThresholdDeciC;
                highVibrationActive = vibAmpMG >= vibrationThresholdMG;

                if(!faultLatched && autoCutoffOnFault && (overcurrentActive || overtempActive))
                {
                    faultLatched = true;
                    faultReason = overcurrentActive ? "overcurrent" : "overtemp";
                    pidOutputPermille = 0;
                    pidIntegral = 0.0;
                    applyBrakeCutoff = true;
                }
                else if(!faultLatched)
                {
                    faultReason = overcurrentActive ? "overcurrent" : overtempActive ? "overtemp" : highVibrationActive ? "vibration" : "none";
                    if(pidEnabled && dtSec > 0)
                    {
                        double kp = kpMilli / 1000.0;
                        double ki = kiMilli / 1000.0;
                        double kd = kdMilli / 1000.0;
                        double err = targetRPM - measuredRPM;
                        double nextIntegral = pidIntegral + err * dtSec;
                        double maxIntegral = ki > 1e-6 ? 1000.0 / ki : 0.0;
                        pidIntegral = Math.Min(maxIntegral, Math.Max(-maxIntegral, nextIntegral));
                        double deriv = (err - pidLastError) / dtSec;
                        pidLastError = err;
                        double raw = kp * err + ki * pidIntegral + kd * deriv;
                        // 对执行器做软启动，限制每毫秒 4‰ 的占空比变化。保护仍按实测电流立即动作。
                        int requested = (int)Math.Round(Math.Min(1000.0, Math.Max(-1000.0, raw)), MidpointRounding.AwayFromZero);
                        int maxStep = Math.Max(1, (int)(4 * dtMS));
                        pidOutputPermille += Math.Max(-maxStep, Math.Min(maxStep, requested - pidOutputPermille));
                        drivePermille = pidOutputPermille;
                        applyDrive = true;
                    }
                }
                else if(autoCutoffOnFault)
                {
                    pidOutputPermille = 0;
                    applyBrakeCutoff = true;
                }

                int busMV = psu != null ? psu.QueryActualVoltageMV() : motor.QueryAppliedMV();
                PushSensorsLocked(busMV, tempDeciC);
            }

            if(applyBrakeCutoff)
            {
                driver.SetStandbyOverride(1);
                driver.SetChannelOverride(channel, "brake", 0);
            }
            else if(applyDrive)
            {
                driver.SetStandbyOverride(1);
                string mode = drivePermille > 0 ? "cw" : drivePermille < 0 ? "ccw" : "brake";
                driver.SetChannelOverride(channel, mode, Math.Abs(drivePermille));
            }

            if(stepCoupled && dtMS > 0)
            {
                motor.StepPhysics(dtMS);
                if(psu != null) psu.StepPhysics(dtMS);
            }
        }

        public void SetPIDEnabled(bool enabled)
        {
            lock(gate)
            {
                pidEnabled = enabled;
                if(!enabled)
                {
                    pidOutputPermille = 0;
                    pidIntegral = 0.0;
                    pidLastError = 0.0;
                }
                updates++;
            }
            if(!enabled)
            {
                driver.SetChannelOverride(channel, "", 0);
                driver.SetStandbyOverride(-1);
            }
        }

        public void SetTargetRPM(int rpm)
        {
            lock(gate)
            {
                targetRPM = Math.Max(-500, Math.Min(500, rpm));
                updates++;
            }
        }

        public void SetImbalanceFault(bool enabled)
        {
            lock(gate)
            {
                imbalanceFault = enabled;
                updates++;
            }
            StepInternal(0, false);
        }

        public void ClearFault()
        {
            lock(gate)
            {
                faultLatched = false;
                faultReason = "none";
                pidIntegral = 0.0;
                pidLastError = 0.0;
                if(tempC >= (overtempThresholdDeciC / 10.0))
                {
                    tempC = Math.Max(ambientDeciC / 10.0, (overtempThresholdDeciC / 10.0) - 5.0);
                }
                updates++;
            }
            StepInternal(0, false);
        }

        public void StepMS(int milliseconds)
        {
            int clamped = Math.Max(1, Math.Min(10000, milliseconds));
            int remaining = clamped;
            while(remaining > 0)
            {
                int chunk = Math.Min(10, remaining);
                StepInternal(chunk, true);
                remaining -= chunk;
            }
            StepInternal(0, false);
            lock(gate) { updates++; }
        }

        public string Snapshot()
        {
            StepInternal(0, false);
            lock(gate)
            {
                int tgtDeci = (int)Math.Round(targetRPM * 10.0, MidpointRounding.AwayFromZero);
                int measDeci = (int)Math.Round(measuredRPM * 10.0, MidpointRounding.AwayFromZero);
                int tempDeci = (int)Math.Round(tempC * 10.0, MidpointRounding.AwayFromZero);
                return FormattableString.Invariant(
                    $"MBENCH_{channel} {(pidEnabled ? 1 : 0)} {tgtDeci} {measDeci} {pidOutputPermille} {currentMA} {tempDeci} {vibAmpMG} {vibFreqHz} {(overcurrentActive ? 1 : 0)} {(overtempActive ? 1 : 0)} {(highVibrationActive ? 1 : 0)} {(faultLatched ? 1 : 0)} {faultReason} {updates}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                pidEnabled = initialPidEnabled;
                targetRPM = initialTargetRPM;
                measuredRPM = 0.0;
                tempC = ambientDeciC / 10.0;
                pidIntegral = 0.0;
                pidLastError = 0.0;
                pidOutputPermille = 0;
                currentMA = 0;
                vibAmpMG = 0;
                vibFreqHz = 1;
                imbalanceFault = false;
                overcurrentActive = false;
                overtempActive = false;
                highVibrationActive = false;
                faultLatched = false;
                faultReason = "none";
                updates = 0;
                PushSensorsLocked(psu != null ? psu.QueryActualVoltageMV() : 0, ambientDeciC);
            }
        }
    }
}
