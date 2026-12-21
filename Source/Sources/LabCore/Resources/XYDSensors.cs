using System;
using System.Collections.Generic;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.Analog;
using Antmicro.Renode.Peripherals.I2C;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F1_I2C 可将一次连读拆成多次 Read(1)，且读完不一定调用 FinishTransmission。
    // 下一次 START 是明确的读边界。仅重置从机字节偏移，保留各自的寄存器指针。
    public sealed class XYDSensorTransactions : IPeripheral
    {
        public XYDSensorTransactions(IMachine machine, STM32F1_I2C controller)
        {
            this.machine = machine;
            this.controller = controller;
        }

        public void Attach()
        {
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(controller, Observe);
            machine.SystemBus.SetHookBeforePeripheralWrite<ushort>(controller,
                (value, offset) => (ushort)Observe(value, offset));
        }

        public void Track(II2CPeripheral sensor) { devices.Add(sensor); }

        private uint Observe(uint value, long offset)
        {
            if(offset == 0 && (value & 0x100) != 0) Reset();
            return value;
        }

        public void Reset()
        {
            foreach(var device in devices) device.FinishTransmission();
        }

        private readonly IMachine machine;
        private readonly STM32F1_I2C controller;
        private readonly List<II2CPeripheral> devices = new List<II2CPeripheral>();
    }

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

        private int readOffset;
        private ushort readWord;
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
                readOffset = 0;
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
                // Renode 可能逐字节回调。整个读事务锁存一次，低字节不能重新采样。
                if(readOffset == 0)
                {
                    readCount++;
                    readWord = 0;
                    switch(pointer)
                    {
                        case 0x00: readWord = EncodeTemp(tempDeciC, ExtendedModeLocked); break;
                        case 0x01: readWord = configReg; break;
                        case 0x02: readWord = EncodeTemp(tLowDeciC, ExtendedModeLocked); break;
                        case 0x03: readWord = EncodeTemp(tHighDeciC, ExtendedModeLocked); break;
                    }

                    if(InterruptModeLocked && alertActive)
                    {
                        alertActive = false;
                        EvaluateAlertLocked();
                    }
                }
                for(int i = 0; i < n; i++)
                {
                    result[i] = readOffset == 0 ? (byte)(readWord >> 8)
                              : readOffset == 1 ? (byte)readWord : (byte)0xFF;
                    if(readOffset < 2) readOffset++;
                }
            }
            return result;
        }

        public void FinishTransmission()
        {
            lock(gate) { readOffset = 0; }
        }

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
                readOffset = 0;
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

        private int readOffset;
        private ushort readWord;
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
                readOffset = 0;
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
                // Renode 可能逐字节回调。整个读事务锁存一次，低字节不能重新采样。
                if(readOffset == 0)
                {
                    readCount++;
                    ComputeRegistersLocked(out short shuntReg, out ushort busReg, out short curReg, out ushort pwrReg, out _);
                    readWord = 0;
                    switch(pointer)
                    {
                        case 0x00: readWord = configReg; break;
                        case 0x01: readWord = unchecked((ushort)shuntReg); break;
                        case 0x02: readWord = busReg; break;
                        case 0x03: readWord = pwrReg; break;
                        case 0x04: readWord = unchecked((ushort)curReg); break;
                        case 0x05: readWord = calReg; break;
                    }
                }
                for(int i = 0; i < n; i++)
                {
                    result[i] = readOffset == 0 ? (byte)(readWord >> 8)
                              : readOffset == 1 ? (byte)readWord : (byte)0xFF;
                    if(readOffset < 2) readOffset++;
                }
            }
            return result;
        }

        public void FinishTransmission()
        {
            lock(gate) { readOffset = 0; }
        }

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
                readOffset = 0;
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

    // Analog Devices ADXL345 3-Axis Digital Accelerometer over I2C2 (0x53 / 0x1D).
    // Supports DEVID (0xE5), ±2/4/8/16g & FULL_RES, 32-slot FIFO (Bypass/FIFO/Stream/Trigger) with Watermark & Overrun,
    // periodic sinusoidal vibration simulation, 6-byte DATAX0..DATAZ1 burst read, and INT1 GPIO output.
    public sealed class XYDADXL345 : II2CPeripheral
    {
        private struct Sample
        {
            public int X, Y, Z;
        }

        public XYDADXL345(IMachine machine, int rangeG = 4, bool fullResolution = true,
            int fifoMode = 2, int watermark = 16, int axMG = 0, int ayMG = 0, int azMG = 1000,
            int vibrationAmplitudeMG = 0, int vibrationFreqHz = 25, int vibrationAxis = 0)
        {
            Int1 = new GPIO();
            this.initialRangeBits = (byte)(rangeG == 2 ? 0 : rangeG == 4 ? 1 : rangeG == 8 ? 2 : 3);
            this.initialFullRes = fullResolution;
            this.initialFifoMode = (byte)Math.Max(0, Math.Min(3, fifoMode));
            this.initialWatermark = (byte)Math.Max(1, Math.Min(31, watermark));
            this.initialAxMG = ClampAccel(axMG);
            this.initialAyMG = ClampAccel(ayMG);
            this.initialAzMG = ClampAccel(azMG);
            this.initialVibAmpMG = Math.Max(0, Math.Min(16000, vibrationAmplitudeMG));
            this.initialVibFreqHz = Math.Max(1, Math.Min(400, vibrationFreqHz));
            this.initialVibAxis = Math.Max(0, Math.Min(3, vibrationAxis));

            sampleTimer = new LimitTimer(machine.ClockSource, 1000, this, "ADXL345Sample",
                10, Direction.Ascending, enabled: true, workMode: WorkMode.Periodic, eventEnabled: true);
            sampleTimer.LimitReached += OnSampleTick;

            Reset();
        }

        public GPIO Int1 { get; }

        private readonly byte initialRangeBits;
        private readonly bool initialFullRes;
        private readonly byte initialFifoMode;
        private readonly byte initialWatermark;
        private readonly int initialAxMG, initialAyMG, initialAzMG;
        private readonly int initialVibAmpMG, initialVibFreqHz, initialVibAxis;
        private readonly LimitTimer sampleTimer;
        private readonly Queue<Sample> fifo = new Queue<Sample>(32);
        private readonly object gate = new object();

        private int readOffset;
        private Sample activeSample;
        private bool sampleLoaded;
        private byte pointer;
        private sbyte ofsX, ofsY, ofsZ;
        private byte bwRate;
        private byte powerCtl;
        private byte intEnable;
        private byte intMap;
        private byte intSource;
        private byte dataFormat;
        private byte fifoCtl;
        private int baseAxMG, baseAyMG, baseAzMG;
        private int curAxMG, curAyMG, curAzMG;
        private int vibAmpMG, vibFreqHz, vibAxis;
        private long sampleIndex, readCount, writeCount, overrunCount;

        private static int ClampAccel(int mg) => Math.Max(-16000, Math.Min(16000, mg));

        private int RangeGLocked()
        {
            int bits = dataFormat & 0x03;
            return bits == 0 ? 2 : bits == 1 ? 4 : bits == 2 ? 8 : 16;
        }

        private bool FullResLocked => (dataFormat & 0x08) != 0;
        private bool MeasuringLocked => (powerCtl & 0x08) != 0;
        private int FifoModeLocked => (fifoCtl >> 6) & 0x03;
        private int WatermarkLocked => Math.Max(1, fifoCtl & 0x1F);

        private short EncodeAxisLocked(int mg)
        {
            int r = RangeGLocked();
            int maxMG = r * 1000;
            int clamped = Math.Max(-maxMG, Math.Min(maxMG, mg));
            bool full = FullResLocked;
            double lsbPerG = full ? 256.0 : (r == 2 ? 256.0 : r == 4 ? 128.0 : r == 8 ? 64.0 : 32.0);
            int raw = (int)Math.Round(clamped * lsbPerG / 1000.0, MidpointRounding.AwayFromZero);
            int maxLim = full ? (r * 256 - 1) : 511;
            int minLim = full ? -(r * 256) : -512;
            return (short)Math.Max(minLim, Math.Min(maxLim, raw));
        }

        private void UpdateInterruptsLocked()
        {
            if(fifo.Count > 0 || MeasuringLocked) intSource |= 0x80; // DATA_READY
            else intSource &= 0x7F;

            if(FifoModeLocked != 0 && fifo.Count >= WatermarkLocked) intSource |= 0x02; // Watermark
            else intSource &= 0xFD;

            bool int1Active = ((intSource & intEnable) & ~intMap) != 0;
            Int1.Set(int1Active);
        }

        private void PushSampleLocked()
        {
            sampleIndex++;
            int dx = 0, dy = 0, dz = 0;
            if(vibAmpMG > 0)
            {
                double t = sampleIndex * 0.01; // 100 Hz nominal sampling step
                double wave = Math.Sin(2.0 * Math.PI * vibFreqHz * t);
                int delta = (int)Math.Round(vibAmpMG * wave, MidpointRounding.AwayFromZero);
                if(vibAxis == 0) dz = delta;
                else if(vibAxis == 1) dx = delta;
                else if(vibAxis == 2) dy = delta;
                else
                {
                    dx = delta;
                    dy = (int)Math.Round(vibAmpMG * Math.Cos(2.0 * Math.PI * vibFreqHz * t), MidpointRounding.AwayFromZero);
                    dz = delta;
                }
            }
            int ox = (int)Math.Round(ofsX * 15.6);
            int oy = (int)Math.Round(ofsY * 15.6);
            int oz = (int)Math.Round(ofsZ * 15.6);
            curAxMG = ClampAccel(baseAxMG + ox + dx);
            curAyMG = ClampAccel(baseAyMG + oy + dy);
            curAzMG = ClampAccel(baseAzMG + oz + dz);
            var s = new Sample { X = curAxMG, Y = curAyMG, Z = curAzMG };

            int mode = FifoModeLocked;
            if(mode == 0)
            {
                fifo.Clear();
                fifo.Enqueue(s);
            }
            else if(mode == 1)
            {
                if(fifo.Count < 32) fifo.Enqueue(s);
                else
                {
                    overrunCount++;
                    intSource |= 0x01;
                }
            }
            else
            {
                if(fifo.Count >= 32)
                {
                    fifo.Dequeue();
                    overrunCount++;
                    intSource |= 0x01;
                }
                fifo.Enqueue(s);
            }
            UpdateInterruptsLocked();
        }

        private void OnSampleTick()
        {
            lock(gate)
            {
                if(!MeasuringLocked) return;
                PushSampleLocked();
            }
        }

        public void SetAccelerationMG(int ax, int ay, int az)
        {
            lock(gate)
            {
                baseAxMG = ClampAccel(ax);
                baseAyMG = ClampAccel(ay);
                baseAzMG = ClampAccel(az);
                curAxMG = baseAxMG;
                curAyMG = baseAyMG;
                curAzMG = baseAzMG;
                if(MeasuringLocked) PushSampleLocked();
            }
        }

        public void SetVibration(int amplitudeMG, int freqHz, int axis)
        {
            lock(gate)
            {
                vibAmpMG = Math.Max(0, Math.Min(16000, amplitudeMG));
                vibFreqHz = Math.Max(1, Math.Min(400, freqHz));
                vibAxis = Math.Max(0, Math.Min(3, axis));
                if(MeasuringLocked) PushSampleLocked();
            }
        }

        public void StepSamples(int count)
        {
            int n = Math.Max(1, Math.Min(64, count));
            lock(gate)
            {
                for(int i = 0; i < n; i++) PushSampleLocked();
            }
        }

        public void Write(byte[] data)
        {
            if(data == null || data.Length == 0) return;
            lock(gate)
            {
                readOffset = 0; sampleLoaded = false;
                pointer = data[0];
                for(int i = 1; i < data.Length; i++)
                {
                    byte reg = (byte)(pointer + i - 1);
                    byte val = data[i];
                    writeCount++;
                    switch(reg)
                    {
                        case 0x1E: ofsX = unchecked((sbyte)val); break;
                        case 0x1F: ofsY = unchecked((sbyte)val); break;
                        case 0x20: ofsZ = unchecked((sbyte)val); break;
                        case 0x2C: bwRate = (byte)(val & 0x1F); break;
                        case 0x2D: powerCtl = (byte)(val & 0x3F); UpdateInterruptsLocked(); break;
                        case 0x2E: intEnable = val; UpdateInterruptsLocked(); break;
                        case 0x2F: intMap = val; UpdateInterruptsLocked(); break;
                        case 0x31: dataFormat = val; break;
                        case 0x38:
                            fifoCtl = val;
                            if(((fifoCtl >> 6) & 0x03) == 0) fifo.Clear();
                            UpdateInterruptsLocked();
                            break;
                    }
                }
            }
        }

        private byte ReadRegisterLocked(byte reg, ref Sample activeSample, ref bool sampleLoaded, ref bool consumedFifo)
        {
            switch(reg)
            {
                case 0x00: return 0xE5; // DEVID
                case 0x1E: return unchecked((byte)ofsX);
                case 0x1F: return unchecked((byte)ofsY);
                case 0x20: return unchecked((byte)ofsZ);
                case 0x2C: return bwRate;
                case 0x2D: return powerCtl;
                case 0x2E: return intEnable;
                case 0x2F: return intMap;
                case 0x30:
                    byte src = intSource;
                    intSource &= 0xFE; // Clear Overrun on read
                    UpdateInterruptsLocked();
                    return src;
                case 0x31: return dataFormat;
                case 0x32:
                case 0x33:
                case 0x34:
                case 0x35:
                case 0x36:
                case 0x37:
                    if(!sampleLoaded)
                    {
                        if(fifo.Count > 0)
                        {
                            activeSample = FifoModeLocked == 0 ? fifo.Peek() : fifo.Dequeue();
                            if(FifoModeLocked != 0) consumedFifo = true;
                        }
                        else
                        {
                            activeSample = new Sample { X = curAxMG, Y = curAyMG, Z = curAzMG };
                        }
                        sampleLoaded = true;
                    }
                    short rx = EncodeAxisLocked(activeSample.X);
                    short ry = EncodeAxisLocked(activeSample.Y);
                    short rz = EncodeAxisLocked(activeSample.Z);
                    switch(reg)
                    {
                        case 0x32: return (byte)(rx & 0xFF);
                        case 0x33: return (byte)((rx >> 8) & 0xFF);
                        case 0x34: return (byte)(ry & 0xFF);
                        case 0x35: return (byte)((ry >> 8) & 0xFF);
                        case 0x36: return (byte)(rz & 0xFF);
                        default: return (byte)((rz >> 8) & 0xFF);
                    }
                case 0x38: return fifoCtl;
                case 0x39: return (byte)(fifo.Count & 0x3F);
                default: return 0;
            }
        }

        public byte[] Read(int count = 1)
        {
            int n = Math.Max(1, count);
            var result = new byte[n];
            lock(gate)
            {
                // DATAX0 到 DATAZ1 的六次 DR 读取只能取出一个 FIFO 样本。
                if(readOffset == 0) readCount++;
                bool consumedFifo = false;
                for(int i = 0; i < n; i++)
                {
                    byte reg = (byte)(pointer + readOffset++);
                    result[i] = ReadRegisterLocked(reg, ref activeSample, ref sampleLoaded, ref consumedFifo);
                }
                if(consumedFifo) UpdateInterruptsLocked();
            }
            return result;
        }

        public void FinishTransmission()
        {
            lock(gate) { readOffset = 0; sampleLoaded = false; }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                bool int1High = ((intSource & intEnable) & ~intMap) != 0;
                return FormattableString.Invariant(
                    $"ADXL345_{curAxMG} {curAyMG} {curAzMG} {RangeGLocked()} {(FullResLocked ? 1 : 0)} {(MeasuringLocked ? 1 : 0)} {FifoModeLocked} {fifo.Count} {WatermarkLocked} {intSource:X2} {(int1High ? 1 : 0)} {vibAmpMG} {vibFreqHz} {vibAxis} {readCount} {writeCount} {overrunCount}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                readOffset = 0; sampleLoaded = false;
                pointer = 0;
                ofsX = ofsY = ofsZ = 0;
                bwRate = 0x0A;    // 100 Hz
                powerCtl = 0x08;  // Measure enabled
                intEnable = 0x82; // DATA_READY | Watermark
                intMap = 0x00;    // INT1
                intSource = 0x80; // DATA_READY
                dataFormat = (byte)((initialFullRes ? 0x08 : 0x00) | (initialRangeBits & 0x03));
                fifoCtl = (byte)((initialFifoMode << 6) | (initialWatermark & 0x1F));
                baseAxMG = curAxMG = initialAxMG;
                baseAyMG = curAyMG = initialAyMG;
                baseAzMG = curAzMG = initialAzMG;
                vibAmpMG = initialVibAmpMG;
                vibFreqHz = initialVibFreqHz;
                vibAxis = initialVibAxis;
                fifo.Clear();
                sampleIndex = readCount = writeCount = overrunCount = 0;
                UpdateInterruptsLocked();
            }
        }
    }

    // InvenSense MPU-6050 6-Axis MotionTracking Device over I2C2 (0x68 / 0x69).
    // Supports WHO_AM_I (0x75=0x68), PWR_MGMT_1 (sleep/reset), GYRO_CONFIG / ACCEL_CONFIG full-scale ranges,
    // 14-byte big-endian burst read (0x3B..0x48: ACCEL XYZ + TEMP + GYRO XYZ), attitude-driven gravity projection,
    // gyro angular integration, MOT_THR motion detection, and INT_ENABLE / INT_STATUS / INT GPIO interrupt.
    public sealed class XYDMPU6050 : II2CPeripheral
    {
        public XYDMPU6050(IMachine machine, int accelRangeG = 2, int gyroRangeDPS = 250,
            int pitchDeg = 0, int rollDeg = 0, int yawDeg = 0,
            int gxDeciDPS = 0, int gyDeciDPS = 0, int gzDeciDPS = 0,
            int temperatureDeciC = 250, int motionThresholdMG = 200)
        {
            Int = new GPIO();
            this.initialAccelFs = (byte)(accelRangeG == 2 ? 0 : accelRangeG == 4 ? 1 : accelRangeG == 8 ? 2 : 3);
            this.initialGyroFs = (byte)(gyroRangeDPS == 250 ? 0 : gyroRangeDPS == 500 ? 1 : gyroRangeDPS == 1000 ? 2 : 3);
            this.initialPitchDeg = ClampPitch(pitchDeg);
            this.initialRollDeg = ClampAngle(rollDeg);
            this.initialYawDeg = ClampAngle(yawDeg);
            this.initialGx = ClampGyro(gxDeciDPS);
            this.initialGy = ClampGyro(gyDeciDPS);
            this.initialGz = ClampGyro(gzDeciDPS);
            this.initialTempDeciC = ClampTemp(temperatureDeciC);
            this.initialMotThr = (byte)Math.Max(0, Math.Min(255, (int)Math.Round(motionThresholdMG / 32.0)));

            sampleTimer = new LimitTimer(machine.ClockSource, 1000, this, "MPU6050Sample",
                10, Direction.Ascending, enabled: true, workMode: WorkMode.Periodic, eventEnabled: true);
            sampleTimer.LimitReached += OnSampleTick;

            Reset();
        }

        public GPIO Int { get; }

        private readonly byte initialAccelFs, initialGyroFs, initialMotThr;
        private readonly int initialPitchDeg, initialRollDeg, initialYawDeg;
        private readonly int initialGx, initialGy, initialGz, initialTempDeciC;
        private readonly LimitTimer sampleTimer;
        private readonly object gate = new object();

        private int readOffset;
        private short readAX, readAY, readAZ, readTemp, readGX, readGY, readGZ;
        private byte pointer;
        private byte smplrtDiv;
        private byte dlpfConfig;
        private byte gyroConfig;
        private byte accelConfig;
        private byte motThr;
        private byte intPinCfg;
        private byte intEnable;
        private byte intStatus;
        private byte pwrMgmt1;

        private double pitchDeg, rollDeg, yawDeg;
        private int axMG, ayMG, azMG;
        private int shockDeltaMG;
        private int gxDeciDPS, gyDeciDPS, gzDeciDPS;
        private int tempDeciC;
        private long readCount, writeCount, intCount;

        private static int ClampPitch(int deg) => Math.Max(-90, Math.Min(90, deg));
        private static int ClampAngle(int deg)
        {
            while(deg > 180) deg -= 360;
            while(deg < -180) deg += 360;
            return deg;
        }
        private static int ClampGyro(int d) => Math.Max(-20000, Math.Min(20000, d));
        private static int ClampTemp(int d) => Math.Max(-400, Math.Min(850, d));

        private bool AwakeLocked => (pwrMgmt1 & 0x40) == 0;

        private int AccelRangeGLocked()
        {
            int fs = (accelConfig >> 3) & 0x03;
            return fs == 0 ? 2 : fs == 1 ? 4 : fs == 2 ? 8 : 16;
        }

        private int GyroRangeDPSLocked()
        {
            int fs = (gyroConfig >> 3) & 0x03;
            return fs == 0 ? 250 : fs == 1 ? 500 : fs == 2 ? 1000 : 2000;
        }

        private void RecomputeGravityLocked()
        {
            double p = pitchDeg * Math.PI / 180.0;
            double r = rollDeg * Math.PI / 180.0;
            axMG = (int)Math.Round(-Math.Sin(p) * 1000.0, MidpointRounding.AwayFromZero);
            ayMG = (int)Math.Round(Math.Sin(r) * Math.Cos(p) * 1000.0, MidpointRounding.AwayFromZero);
            azMG = (int)Math.Round(Math.Cos(r) * Math.Cos(p) * 1000.0, MidpointRounding.AwayFromZero) + shockDeltaMG;
        }

        private void UpdateInterruptPinLocked(bool countTransition = true)
        {
            bool active = AwakeLocked && ((intStatus & intEnable) != 0);
            bool activeLow = (intPinCfg & 0x80) != 0;
            bool pinHigh = activeLow ? !active : active;
            Int.Set(pinHigh);
            if(countTransition && active) intCount++;
        }

        private void OnSampleTick()
        {
            lock(gate)
            {
                if(!AwakeLocked) return;
                if(gxDeciDPS != 0 || gyDeciDPS != 0 || gzDeciDPS != 0)
                {
                    // 10 ms integration step (0.01 s)
                    rollDeg = ClampAngle((int)Math.Round(rollDeg + (gxDeciDPS / 10.0) * 0.01));
                    pitchDeg = ClampPitch((int)Math.Round(pitchDeg + (gyDeciDPS / 10.0) * 0.01));
                    yawDeg = ClampAngle((int)Math.Round(yawDeg + (gzDeciDPS / 10.0) * 0.01));
                }
                RecomputeGravityLocked();
                bool wasActive = (intStatus & intEnable) != 0;
                intStatus |= 0x01; // DATA_RDY_INT
                double mag = Math.Sqrt((double)axMG * axMG + (double)ayMG * ayMG + (double)azMG * azMG);
                int dynMG = (int)Math.Abs(mag - 1000.0);
                int thrMG = motThr * 32;
                if(thrMG > 0 && (dynMG >= thrMG || Math.Abs(gxDeciDPS) >= 500 || Math.Abs(gyDeciDPS) >= 500 || Math.Abs(gzDeciDPS) >= 500))
                {
                    intStatus |= 0x40; // MOT_INT
                }
                shockDeltaMG = 0;
                UpdateInterruptPinLocked(!wasActive);
            }
        }

        public void SetAttitudeDeg(int pitch, int roll, int yaw)
        {
            lock(gate)
            {
                pitchDeg = ClampPitch(pitch);
                rollDeg = ClampAngle(roll);
                yawDeg = ClampAngle(yaw);
                RecomputeGravityLocked();
                intStatus |= 0x01;
                UpdateInterruptPinLocked();
            }
        }

        public void SetGyroDeciDPS(int gx, int gy, int gz)
        {
            lock(gate)
            {
                gxDeciDPS = ClampGyro(gx);
                gyDeciDPS = ClampGyro(gy);
                gzDeciDPS = ClampGyro(gz);
                intStatus |= 0x01;
                if(Math.Abs(gxDeciDPS) >= 500 || Math.Abs(gyDeciDPS) >= 500 || Math.Abs(gzDeciDPS) >= 500)
                {
                    intStatus |= 0x40;
                }
                UpdateInterruptPinLocked();
            }
        }

        public void SetTemperatureDeciC(int deciC)
        {
            lock(gate) { tempDeciC = ClampTemp(deciC); }
        }

        public void TriggerMotionShock(int impulseMG)
        {
            lock(gate)
            {
                shockDeltaMG = Math.Max(-16000, Math.Min(16000, impulseMG));
                RecomputeGravityLocked();
                intStatus |= 0x41; // MOT_INT | DATA_RDY_INT
                UpdateInterruptPinLocked();
            }
        }

        public void ClearInterrupt()
        {
            lock(gate)
            {
                intStatus = 0;
                shockDeltaMG = 0;
                RecomputeGravityLocked();
                UpdateInterruptPinLocked(countTransition: false);
            }
        }

        private short EncodeAccelLocked(int mg)
        {
            int r = AccelRangeGLocked();
            double lsb = r == 2 ? 16384.0 : r == 4 ? 8192.0 : r == 8 ? 4096.0 : 2048.0;
            int raw = (int)Math.Round(mg * lsb / 1000.0, MidpointRounding.AwayFromZero);
            return (short)Math.Max(short.MinValue, Math.Min(short.MaxValue, raw));
        }

        private short EncodeGyroLocked(int deciDPS)
        {
            int r = GyroRangeDPSLocked();
            double lsb = r == 250 ? 131.0 : r == 500 ? 65.5 : r == 1000 ? 32.8 : 16.4;
            int raw = (int)Math.Round((deciDPS / 10.0) * lsb, MidpointRounding.AwayFromZero);
            return (short)Math.Max(short.MinValue, Math.Min(short.MaxValue, raw));
        }

        private short EncodeTempLocked()
        {
            int raw = (int)Math.Round((tempDeciC / 10.0 - 36.53) * 340.0, MidpointRounding.AwayFromZero);
            return (short)Math.Max(short.MinValue, Math.Min(short.MaxValue, raw));
        }

        public void Write(byte[] data)
        {
            if(data == null || data.Length == 0) return;
            lock(gate)
            {
                readOffset = 0;
                pointer = data[0];
                for(int i = 1; i < data.Length; i++)
                {
                    byte reg = (byte)(pointer + i - 1);
                    byte val = data[i];
                    writeCount++;
                    switch(reg)
                    {
                        case 0x19: smplrtDiv = val; break;
                        case 0x1A: dlpfConfig = (byte)(val & 0x3F); break;
                        case 0x1B: gyroConfig = (byte)(val & 0xF8); break;
                        case 0x1C: accelConfig = (byte)(val & 0xF8); break;
                        case 0x1F: motThr = val; break;
                        case 0x37: intPinCfg = val; UpdateInterruptPinLocked(false); break;
                        case 0x38: intEnable = val; UpdateInterruptPinLocked(false); break;
                        case 0x6B:
                            if((val & 0x80) != 0) SoftResetFromRegisterLocked();
                            else { pwrMgmt1 = (byte)(val & 0x7F); UpdateInterruptPinLocked(false); }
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
                if(readOffset == 0)
                {
                    readCount++;
                    readAX = EncodeAccelLocked(axMG); readAY = EncodeAccelLocked(ayMG); readAZ = EncodeAccelLocked(azMG);
                    readTemp = EncodeTempLocked();
                    readGX = EncodeGyroLocked(gxDeciDPS); readGY = EncodeGyroLocked(gyDeciDPS); readGZ = EncodeGyroLocked(gzDeciDPS);
                }
                bool clearInt = false;
                for(int i = 0; i < n; i++)
                {
                    byte reg = (byte)(pointer + readOffset++);
                    switch(reg)
                    {
                        case 0x19: result[i] = smplrtDiv; break;
                        case 0x1A: result[i] = dlpfConfig; break;
                        case 0x1B: result[i] = gyroConfig; break;
                        case 0x1C: result[i] = accelConfig; break;
                        case 0x1F: result[i] = motThr; break;
                        case 0x37: result[i] = intPinCfg; break;
                        case 0x38: result[i] = intEnable; break;
                        case 0x3A: result[i] = intStatus; clearInt = true; break;
                        case 0x3B: result[i] = (byte)((readAX >> 8) & 0xFF); break;
                        case 0x3C: result[i] = (byte)(readAX & 0xFF); break;
                        case 0x3D: result[i] = (byte)((readAY >> 8) & 0xFF); break;
                        case 0x3E: result[i] = (byte)(readAY & 0xFF); break;
                        case 0x3F: result[i] = (byte)((readAZ >> 8) & 0xFF); break;
                        case 0x40: result[i] = (byte)(readAZ & 0xFF); break;
                        case 0x41: result[i] = (byte)((readTemp >> 8) & 0xFF); break;
                        case 0x42: result[i] = (byte)(readTemp & 0xFF); break;
                        case 0x43: result[i] = (byte)((readGX >> 8) & 0xFF); break;
                        case 0x44: result[i] = (byte)(readGX & 0xFF); break;
                        case 0x45: result[i] = (byte)((readGY >> 8) & 0xFF); break;
                        case 0x46: result[i] = (byte)(readGY & 0xFF); break;
                        case 0x47: result[i] = (byte)((readGZ >> 8) & 0xFF); break;
                        case 0x48: result[i] = (byte)(readGZ & 0xFF); break;
                        case 0x6B: result[i] = pwrMgmt1; break;
                        case 0x75: result[i] = 0x68; break; // WHO_AM_I
                        default: result[i] = 0; break;
                    }
                }
                if(clearInt || (intPinCfg & 0x10) != 0)
                {
                    intStatus = 0;
                    UpdateInterruptPinLocked(false);
                }
            }
            return result;
        }

        public void FinishTransmission()
        {
            lock(gate) { readOffset = 0; }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                bool active = AwakeLocked && ((intStatus & intEnable) != 0);
                bool activeLow = (intPinCfg & 0x80) != 0;
                bool pinHigh = activeLow ? !active : active;
                return FormattableString.Invariant(
                    $"MPU6050_{axMG} {ayMG} {azMG} {gxDeciDPS} {gyDeciDPS} {gzDeciDPS} {tempDeciC} {(int)Math.Round(pitchDeg)} {(int)Math.Round(rollDeg)} {(int)Math.Round(yawDeg)} {AccelRangeGLocked()} {GyroRangeDPSLocked()} {(AwakeLocked ? 1 : 0)} {intStatus:X2} {(pinHigh ? 1 : 0)} {readCount} {writeCount} {intCount}");
            }
        }

        // I2C 写入 PWR_MGMT_1.DEVICE_RESET (bit7) 时按手册复位寄存器并进入 SLEEP (0x40)，
        // 保留总线访问计数与外部物理姿态/温度激励，不影响面板侧 Reset()。
        private void SoftResetFromRegisterLocked()
        {
            readOffset = 0;
            pointer = 0;
            smplrtDiv = 0x00;
            dlpfConfig = 0x00;
            gyroConfig = 0x00;
            accelConfig = 0x00;
            motThr = 0x00;
            intPinCfg = 0x00;
            intEnable = 0x00;
            intStatus = 0x00;
            pwrMgmt1 = 0x40;
            UpdateInterruptPinLocked(false);
        }

        private void ResetInternalLocked()
        {
            readOffset = 0;
            pointer = 0;
            smplrtDiv = 0x07;
            dlpfConfig = 0x00;
            gyroConfig = (byte)(initialGyroFs << 3);
            accelConfig = (byte)(initialAccelFs << 3);
            motThr = initialMotThr;
            intPinCfg = 0x20; // LATCH_INT_EN
            intEnable = 0x41; // MOT_EN | DATA_RDY_EN
            intStatus = 0x01; // DATA_RDY_INT
            pwrMgmt1 = 0x00;  // Awake
            pitchDeg = initialPitchDeg;
            rollDeg = initialRollDeg;
            yawDeg = initialYawDeg;
            gxDeciDPS = initialGx;
            gyDeciDPS = initialGy;
            gzDeciDPS = initialGz;
            tempDeciC = initialTempDeciC;
            shockDeltaMG = 0;
            readCount = writeCount = intCount = 0;
            RecomputeGravityLocked();
            UpdateInterruptPinLocked(false);
        }

        public void Reset()
        {
            lock(gate)
            {
                ResetInternalLocked();
            }
        }
    }

    // Resistive Voltage Divider Module feeding STM32 ADC1 + XYDTrace analog scope.
    // Computes V_out = clamp(V_in * R2 / (R1 + R2), 0, V_ref), 12-bit ADC sample, branch current (uA),
    // and Thevenin equivalent output impedance (Ohm).
    public sealed class XYDVoltageDivider : IPeripheral
    {
        public XYDVoltageDivider(STM32_ADC adc, XYDTrace trace, int channel, int tracePin,
            int r1Ohm = 30000, int r2Ohm = 7500, int inputVoltageMV = 12000, int vrefMV = 3300)
        {
            this.adc = adc;
            this.trace = trace;
            this.channel = (uint)channel;
            this.tracePin = tracePin;
            this.initialR1Ohm = ClampResistor(r1Ohm);
            this.initialR2Ohm = ClampResistor(r2Ohm);
            this.initialInputMV = ClampInputMV(inputVoltageMV);
            this.vrefMV = Math.Max(1800, Math.Min(3300, vrefMV));
            Reset();
        }

        private readonly STM32_ADC adc;
        private readonly XYDTrace trace;
        private readonly uint channel;
        private readonly int tracePin;
        private readonly int initialR1Ohm;
        private readonly int initialR2Ohm;
        private readonly int initialInputMV;
        private readonly int vrefMV;
        private readonly object gate = new object();

        private int r1Ohm;
        private int r2Ohm;
        private int inputMV;
        private int outputMV;
        private uint adcRaw;
        private long currentUA;
        private int theveninOhm;
        private bool overVoltage;
        private long updates;

        private static int ClampResistor(int ohm) => Math.Max(100, Math.Min(10000000, ohm));
        private static int ClampInputMV(int mv) => Math.Max(0, Math.Min(100000, mv));

        private void ApplyLocked()
        {
            double total = (double)r1Ohm + (double)r2Ohm;
            double idealMV = (double)inputMV * (double)r2Ohm / total;
            overVoltage = idealMV >= vrefMV;
            outputMV = (int)Math.Round(Math.Max(0.0, Math.Min(vrefMV, idealMV)), MidpointRounding.AwayFromZero);
            adcRaw = (uint)Math.Max(0, Math.Min(4095, (int)Math.Round(outputMV * 4095.0 / vrefMV, MidpointRounding.AwayFromZero)));
            currentUA = ((long)inputMV * 1000L) / ((long)r1Ohm + (long)r2Ohm);
            theveninOhm = (int)Math.Round(((double)r1Ohm * (double)r2Ohm) / total, MidpointRounding.AwayFromZero);
            adc.FeedSample(adcRaw, channel, -1);
            trace.Analog(tracePin, outputMV);
        }

        public void SetInputVoltageMV(int mv)
        {
            lock(gate)
            {
                inputMV = ClampInputMV(mv);
                updates++;
                ApplyLocked();
            }
        }

        public void SetResistorsOhm(int r1, int r2)
        {
            lock(gate)
            {
                r1Ohm = ClampResistor(r1);
                r2Ohm = ClampResistor(r2);
                updates++;
                ApplyLocked();
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                return FormattableString.Invariant(
                    $"VDIV_{inputMV} {r1Ohm} {r2Ohm} {vrefMV} {outputMV} {adcRaw} {currentUA} {theveninOhm} {(overVoltage ? 1 : 0)} {updates}");
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                r1Ohm = initialR1Ohm;
                r2Ohm = initialR2Ohm;
                inputMV = initialInputMV;
                updates = 0;
                ApplyLocked();
            }
        }
    }
}
