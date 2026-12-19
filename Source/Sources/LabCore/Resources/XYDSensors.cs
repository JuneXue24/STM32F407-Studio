using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Analog;
using Antmicro.Renode.Peripherals.I2C;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Texas Instruments TMP102 I2C Digital Temperature Sensor (addresses 0x48–0x4B on I2C2).
    // Supports 12-bit / 13-bit extended temperature encoding, T_LOW/T_HIGH comparator & interrupt alert modes,
    // configurable ALERT polarity, and hardware GPIO Alert pin output.
    public sealed class XYDTMP102 : II2CPeripheral
    {
        public XYDTMP102(int temperatureDeciC = 250, int lowThresholdDeciC = 750, int highThresholdDeciC = 800,
            bool extendedMode = false, bool alertActiveHigh = false)
        {
            Alert = new GPIO();
            this.initialTempDeciC = ClampTemp(temperatureDeciC);
            this.initialLowDeciC = ClampTemp(lowThresholdDeciC);
            this.initialHighDeciC = ClampTemp(highThresholdDeciC);
            this.initialExtended = extendedMode;
            this.initialAlertActiveHigh = alertActiveHigh;
            Reset();
        }

        public GPIO Alert { get; }

        private readonly int initialTempDeciC;
        private readonly int initialLowDeciC;
        private readonly int initialHighDeciC;
        private readonly bool initialExtended;
        private readonly bool initialAlertActiveHigh;
        private readonly object gate = new object();

        private byte pointer;
        private int tempDeciC;
        private int tLowDeciC;
        private int tHighDeciC;
        private ushort configReg; // default 0x60A0 (R1=1, R0=1, CR1=1, AL=1)
        private bool alertActive;
        private long readCount, writeCount, alertTransitions;

        private static int ClampTemp(int deciC) => Math.Max(-550, Math.Min(1500, deciC));

        private bool ExtendedModeLocked => (configReg & 0x0010) != 0;
        private bool InterruptModeLocked => (configReg & 0x0200) != 0;
        private bool AlertActiveHighLocked => (configReg & 0x0400) != 0;

        private static ushort EncodeTemp(int deciC, bool extended)
        {
            double tempC = deciC / 10.0;
            int counts = (int)Math.Round(tempC / 0.0625);
            if(extended)
            {
                counts = Math.Max(-4096, Math.Min(4095, counts));
                return (ushort)(((counts & 0x1FFF) << 3) | 0x0001);
            }
            counts = Math.Max(-2048, Math.Min(2047, counts));
            return (ushort)((counts & 0x0FFF) << 4);
        }

        private static int DecodeTempDeciC(ushort raw, bool extended)
        {
            int signed;
            if(extended)
            {
                signed = (raw >> 3) & 0x1FFF;
                if((signed & 0x1000) != 0) signed -= 0x2000;
            }
            else
            {
                signed = (raw >> 4) & 0x0FFF;
                if((signed & 0x0800) != 0) signed -= 0x1000;
            }
            return ClampTemp((int)Math.Round(signed * 0.625));
        }

        private void EvaluateAlertLocked()
        {
            bool prev = alertActive;
            if(tempDeciC >= tHighDeciC)
            {
                alertActive = true;
            }
            else if(tempDeciC <= tLowDeciC)
            {
                if(!InterruptModeLocked) alertActive = false;
                else if(prev) alertActive = true;
            }
            if(alertActive != prev) alertTransitions++;

            // AL bit (bit 5 of configReg): in active-low mode (POL=0), AL=1 means no alert, AL=0 means alert.
            bool pol = AlertActiveHighLocked;
            bool alBit = pol ? alertActive : !alertActive;
            if(alBit) configReg |= 0x0020;
            else configReg &= unchecked((ushort)~0x0020);

            bool pinHigh = pol ? alertActive : !alertActive;
            Alert.Set(pinHigh);
        }

        public void SetTemperatureDeciC(int deciC)
        {
            lock(gate)
            {
                tempDeciC = ClampTemp(deciC);
                EvaluateAlertLocked();
            }
        }

        public void SetThresholdsDeciC(int lowDeciC, int highDeciC)
        {
            lock(gate)
            {
                int lo = ClampTemp(lowDeciC);
                int hi = ClampTemp(highDeciC);
                if(lo >= hi) return;
                tLowDeciC = lo;
                tHighDeciC = hi;
                EvaluateAlertLocked();
            }
        }

        public void Write(byte[] data)
        {
            if(data == null || data.Length == 0) return;
            lock(gate)
            {
                pointer = (byte)(data[0] & 0x03);
                if(data.Length >= 3)
                {
                    writeCount++;
                    ushort word = (ushort)((data[1] << 8) | data[2]);
                    switch(pointer)
                    {
                        case 0x01:
                            // Preserve read-only bits R1:R0 (0x6000) and AL (0x0020)
                            configReg = (ushort)((word & ~0x6020) | 0x6000 | (configReg & 0x0020));
                            EvaluateAlertLocked();
                            break;
                        case 0x02:
                            tLowDeciC = DecodeTempDeciC(word, ExtendedModeLocked);
                            EvaluateAlertLocked();
                            break;
                        case 0x03:
                            tHighDeciC = DecodeTempDeciC(word, ExtendedModeLocked);
                            EvaluateAlertLocked();
                            break;
                    }
                }
            }
        }

        public byte[] Read(int count = 1)
        {
            int n = Math.Max(1, count);
            var result = new byte[n];
            lock(gate)
            {
                readCount++;
                ushort word = 0;
                switch(pointer)
                {
                    case 0x00: word = EncodeTemp(tempDeciC, ExtendedModeLocked); break;
                    case 0x01: word = configReg; break;
                    case 0x02: word = EncodeTemp(tLowDeciC, ExtendedModeLocked); break;
                    case 0x03: word = EncodeTemp(tHighDeciC, ExtendedModeLocked); break;
                }
                result[0] = (byte)(word >> 8);
                if(n > 1) result[1] = (byte)(word & 0xFF);
                for(int i = 2; i < n; i++) result[i] = 0xFF;

                if(InterruptModeLocked && alertActive)
                {
                    alertActive = false;
                    EvaluateAlertLocked();
                }
            }
            return result;
        }

        public void FinishTransmission() {}

        public string Snapshot()
        {
            lock(gate)
            {
                bool pinHigh = AlertActiveHighLocked ? alertActive : !alertActive;
                return FormattableString.Invariant(
                    $"TMP102_{tempDeciC} {tLowDeciC} {tHighDeciC} {configReg:X4} {(alertActive ? 1 : 0)} {(pinHigh ? 1 : 0)} {(ExtendedModeLocked ? 1 : 0)} {(InterruptModeLocked ? 1 : 0)} {readCount} {writeCount} {alertTransitions}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                pointer = 0;
                tempDeciC = initialTempDeciC;
                tLowDeciC = initialLowDeciC;
                tHighDeciC = initialHighDeciC;
                configReg = 0x60A0;
                if(initialExtended) configReg |= 0x0010;
                if(initialAlertActiveHigh) configReg |= 0x0400;
                alertActive = false;
                readCount = writeCount = alertTransitions = 0;
                EvaluateAlertLocked();
            }
        }
    }

    // Texas Instruments INA180 High- or Low-Side Current-Sense Amplifier (A1=20, A2=50, A3=100, A4=200 V/V).
    // Computes V_out = clamp(I_load * R_shunt * Gain, 0, V_ref) and directly feeds STM32 ADC1 + XYDTrace scope.
    public sealed class XYDINA180 : IPeripheral
    {
        public XYDINA180(STM32_ADC adc, XYDTrace trace, int channel, int tracePin,
            int gain = 20, int shuntMilliOhm = 100, int currentMA = 500, int vrefMV = 3300)
        {
            this.adc = adc;
            this.trace = trace;
            this.channel = (uint)channel;
            this.tracePin = tracePin;
            this.initialGain = NormalizeGain(gain);
            this.initialShuntMilliOhm = ClampShunt(shuntMilliOhm);
            this.initialCurrentMA = ClampCurrent(currentMA);
            this.vrefMV = Math.Max(1800, Math.Min(3300, vrefMV));
            Reset();
        }

        private readonly STM32_ADC adc;
        private readonly XYDTrace trace;
        private readonly uint channel;
        private readonly int tracePin;
        private readonly int initialGain;
        private readonly int initialShuntMilliOhm;
        private readonly int initialCurrentMA;
        private readonly int vrefMV;
        private readonly object gate = new object();

        private int gain;
        private int shuntMilliOhm;
        private int currentMA;
        private long shuntUV;
        private int outputMV;
        private uint adcRaw;
        private bool saturated;
        private long updates;

        private static int NormalizeGain(int g) => (g == 20 || g == 50 || g == 100 || g == 200) ? g : 20;
        private static int ClampShunt(int mOhm) => Math.Max(1, Math.Min(10000, mOhm));
        private static int ClampCurrent(int mA) => Math.Max(0, Math.Min(50000, mA));

        private void ApplyLocked()
        {
            shuntUV = (long)currentMA * shuntMilliOhm;
            double idealMV = shuntUV * (double)gain / 1000.0;
            saturated = idealMV >= vrefMV;
            outputMV = (int)Math.Round(Math.Max(0.0, Math.Min(vrefMV, idealMV)), MidpointRounding.AwayFromZero);
            adcRaw = (uint)Math.Max(0, Math.Min(4095, (int)Math.Round(outputMV * 4095.0 / vrefMV, MidpointRounding.AwayFromZero)));
            adc.FeedSample(adcRaw, channel, -1);
            trace.Analog(tracePin, outputMV);
        }

        public void SetCurrentMA(int mA)
        {
            lock(gate)
            {
                currentMA = ClampCurrent(mA);
                updates++;
                ApplyLocked();
            }
        }

        public void SetGain(int newGain)
        {
            lock(gate)
            {
                gain = NormalizeGain(newGain);
                updates++;
                ApplyLocked();
            }
        }

        public void SetShuntMilliOhm(int mOhm)
        {
            lock(gate)
            {
                shuntMilliOhm = ClampShunt(mOhm);
                updates++;
                ApplyLocked();
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return FormattableString.Invariant(
                    $"INA180_{currentMA} {gain} {shuntMilliOhm} {vrefMV} {shuntUV} {outputMV} {adcRaw} {(saturated ? 1 : 0)} {updates}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                gain = initialGain;
                shuntMilliOhm = initialShuntMilliOhm;
                currentMA = initialCurrentMA;
                updates = 0;
                ApplyLocked();
            }
        }
    }

    // Texas Instruments INA219 Bidirectional Current / Bus Voltage / Power Monitor over I2C2 (0x40–0x4F).
    // Registers: 0x00 Config (default 0x399F), 0x01 Shunt (10uV/LSB), 0x02 Bus (4mV/LSB << 3 | CNVR | OVF),
    // 0x03 Power, 0x04 Current, 0x05 Calibration (bit0 forced 0).
    public sealed class XYDINA219 : II2CPeripheral
    {
        public XYDINA219(int busVoltageMV = 12000, int currentMA = 500, int shuntMilliOhm = 100, int calibration = 4096)
        {
            this.initialBusMV = ClampBusMV(busVoltageMV);
            this.initialCurrentMA = ClampCurrentMA(currentMA);
            this.initialShuntMilliOhm = ClampShunt(shuntMilliOhm);
            this.initialCalibration = (ushort)(Math.Max(0, Math.Min(0xFFFE, calibration)) & 0xFFFE);
            Reset();
        }

        private readonly int initialBusMV;
        private readonly int initialCurrentMA;
        private readonly int initialShuntMilliOhm;
        private readonly ushort initialCalibration;
        private readonly object gate = new object();

        private byte pointer;
        private int busMV;
        private int currentMA;
        private int shuntMilliOhm;
        private ushort configReg;
        private ushort calReg;
        private long readCount, writeCount;

        private static int ClampBusMV(int mv) => Math.Max(0, Math.Min(32000, mv));
        private static int ClampCurrentMA(int mA) => Math.Max(-32000, Math.Min(32000, mA));
        private static int ClampShunt(int mOhm) => Math.Max(1, Math.Min(10000, mOhm));

        private int PgaMaxStepsLocked()
        {
            int pg = (configReg >> 11) & 0x03;
            return pg == 0 ? 4000 : pg == 1 ? 8000 : pg == 2 ? 16000 : 32000;
        }

        private int BusMaxCountsLocked() => ((configReg & 0x2000) != 0) ? 8000 : 4000;

        private short ComputeShuntRegLocked()
        {
            long uv = (long)currentMA * shuntMilliOhm;
            long steps = (long)Math.Round(uv / 10.0, MidpointRounding.AwayFromZero);
            int limit = PgaMaxStepsLocked();
            if(steps > limit) steps = limit;
            if(steps < -limit) steps = -limit;
            return (short)steps;
        }

        private void ComputeRegistersLocked(out short shuntReg, out ushort busReg, out short curReg, out ushort pwrReg, out bool overflow)
        {
            shuntReg = ComputeShuntRegLocked();
            int busCounts = Math.Min(BusMaxCountsLocked(), (int)Math.Round(busMV / 4.0, MidpointRounding.AwayFromZero));
            overflow = false;
            if(calReg == 0)
            {
                curReg = 0;
                pwrReg = 0;
            }
            else
            {
                long curLong = ((long)shuntReg * calReg) / 4096L;
                if(curLong > short.MaxValue || curLong < short.MinValue)
                {
                    overflow = true;
                    curLong = Math.Max(short.MinValue, Math.Min(short.MaxValue, curLong));
                }
                curReg = (short)curLong;
                long pwrLong = (Math.Abs((long)curReg) * busCounts) / 5000L;
                if(pwrLong > ushort.MaxValue)
                {
                    overflow = true;
                    pwrLong = ushort.MaxValue;
                }
                pwrReg = (ushort)pwrLong;
            }
            bool active = (configReg & 0x0007) != 0;
            busReg = (ushort)((busCounts << 3) | (active ? 0x0002 : 0x0000) | (overflow ? 0x0001 : 0x0000));
        }

        public void SetBusVoltageMV(int mv)
        {
            lock(gate) { busMV = ClampBusMV(mv); }
        }

        public void SetCurrentMA(int mA)
        {
            lock(gate) { currentMA = ClampCurrentMA(mA); }
        }

        public void SetShuntMilliOhm(int mOhm)
        {
            lock(gate) { shuntMilliOhm = ClampShunt(mOhm); }
        }

        public void SetCalibration(int cal)
        {
            lock(gate) { calReg = (ushort)(Math.Max(0, Math.Min(0xFFFE, cal)) & 0xFFFE); }
        }

        public void Write(byte[] data)
        {
            if(data == null || data.Length == 0) return;
            lock(gate)
            {
                pointer = (byte)(data[0] & 0x07);
                if(data.Length >= 3)
                {
                    writeCount++;
                    ushort word = (ushort)((data[1] << 8) | data[2]);
                    if(pointer == 0x00)
                    {
                        if((word & 0x8000) != 0)
                        {
                            configReg = 0x399F;
                            calReg = 0;
                        }
                        else
                        {
                            configReg = (ushort)(word & 0x7FFF);
                        }
                    }
                    else if(pointer == 0x05)
                    {
                        calReg = (ushort)(word & 0xFFFE);
                    }
                }
            }
        }

        public byte[] Read(int count = 1)
        {
            int n = Math.Max(1, count);
            var result = new byte[n];
            lock(gate)
            {
                readCount++;
                ComputeRegistersLocked(out short shuntReg, out ushort busReg, out short curReg, out ushort pwrReg, out _);
                ushort word = 0;
                switch(pointer)
                {
                    case 0x00: word = configReg; break;
                    case 0x01: word = unchecked((ushort)shuntReg); break;
                    case 0x02: word = busReg; break;
                    case 0x03: word = pwrReg; break;
                    case 0x04: word = unchecked((ushort)curReg); break;
                    case 0x05: word = calReg; break;
                }
                result[0] = (byte)(word >> 8);
                if(n > 1) result[1] = (byte)(word & 0xFF);
                for(int i = 2; i < n; i++) result[i] = 0xFF;
            }
            return result;
        }

        public void FinishTransmission() {}

        public string Snapshot()
        {
            lock(gate)
            {
                ComputeRegistersLocked(out short shuntReg, out ushort busReg, out short curReg, out ushort pwrReg, out bool overflow);
                return FormattableString.Invariant(
                    $"INA219_{busMV} {currentMA} {shuntMilliOhm} {configReg:X4} {calReg:X4} {shuntReg} {busReg:X4} {curReg} {pwrReg} {(overflow ? 1 : 0)} {readCount} {writeCount}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                pointer = 0;
                busMV = initialBusMV;
                currentMA = initialCurrentMA;
                shuntMilliOhm = initialShuntMilliOhm;
                configReg = 0x399F;
                calReg = initialCalibration;
                readCount = writeCount = 0;
            }
        }
    }
}
