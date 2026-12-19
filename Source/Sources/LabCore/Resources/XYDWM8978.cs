using System;
using System.Collections.Generic;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;
using Antmicro.Renode.Peripherals.I2C;

namespace Antmicro.Renode.Peripherals.Lab
{
    /// <summary>
    /// Wolfson / Cirrus Logic WM8978 Stereo Audio Codec (I2C2 @ 0x1A + I2S full-duplex DAC/ADC).
    /// Implements 58 9-bit control registers (R0..R57), 2-byte I2C write decoding,
    /// headphone/speaker output amps, input PGA, 5-band EQ, 3D surround, and I2S audio stream bridge.
    /// </summary>
    public class XYDWM8978 : II2CPeripheral
    {
        private readonly object sync = new object();
        private readonly ushort[] regs = new ushort[58];

        private XYDI2SController linkedI2S;
        private string codecName = "WM8978-Codec";
        private int bus = 3;
        private int i2cAddress = 0x1A;
        private string inputSource = "mic";
        private bool loopbackEnabled = false;
        private int lastRegister = 0;

        private int i2cWrites = 0;
        private int playedFrames = 0;
        private int recordedFrames = 0;
        private int dacPeakLeft = 0;
        private int dacPeakRight = 0;
        private int adcPeakLeft = 0;
        private int adcPeakRight = 0;

        private double phase = 0.0;
        private readonly List<(int seq, string type, string detail)> eventLog = new List<(int, string, string)>();
        private int eventSeq = 0;

        private static readonly int[] KeyRegisterIndices = new int[] { 0, 1, 2, 3, 4, 6, 10, 11, 14, 15, 18, 41, 45, 52, 54 };

        public XYDWM8978()
        {
            LoadPowerOnDefaults();
        }

        public void Reset()
        {
            lock (sync)
            {
                LoadPowerOnDefaults();
                i2cWrites = 0;
                playedFrames = 0;
                recordedFrames = 0;
                dacPeakLeft = 0;
                dacPeakRight = 0;
                adcPeakLeft = 0;
                adcPeakRight = 0;
                phase = 0.0;
                eventLog.Clear();
                eventSeq = 0;
                AppendEvent("RESET", "WM8978_DEFAULT");
            }
        }

        public void AttachI2S(XYDI2SController controller)
        {
            lock (sync)
            {
                linkedI2S = controller;
                AppendEvent("LINK", controller != null ? $"I2S{bus}" : "UNLINKED");
            }
        }

        public void ConfigureDefaults(
            string name,
            int busIndex,
            string formatName,
            int wordLengthBits,
            bool dacOn,
            bool adcOn,
            bool hpOn,
            bool spkOn,
            int hpVol,
            int spkVol,
            int micGainStep,
            string srcName,
            bool loopback,
            bool muted,
            int depth3d,
            int eq0,
            int eq1,
            int eq2,
            int eq3,
            int eq4)
        {
            lock (sync)
            {
                LoadPowerOnDefaults();
                codecName = string.IsNullOrWhiteSpace(name) ? "WM8978-Codec" : name.Replace(",", "_").Replace("|", "_");
                bus = (busIndex == 2) ? 2 : 3;
                inputSource = string.IsNullOrWhiteSpace(srcName) ? "mic" : srcName;
                loopbackEnabled = loopback;

                // R1: VMIDSEL=11, BIASEN=1, BUFIOEN=1, MICBEN=1
                regs[1] = 0x01B;
                // R2: LOUT1/ROUT1 + BOOST + INPGA + ADC
                ushort r2 = 0;
                if (hpOn) r2 |= 0x180;
                if (adcOn) r2 |= 0x03F;
                regs[2] = r2;
                // R3: LOUT2/ROUT2 + RMIX/LMIX + DAC
                ushort r3 = 0;
                if (spkOn) r3 |= 0x060;
                if (dacOn) r3 |= 0x00F;
                regs[3] = r3;

                // R4: Audio interface format + word length
                ushort fmtBits = 2;
                if (formatName == "lsb") fmtBits = 0;
                else if (formatName == "msb") fmtBits = 1;
                else if (formatName == "pcm") fmtBits = 3;
                ushort wlBits = 0;
                if (wordLengthBits == 20) wlBits = 1;
                else if (wordLengthBits == 24) wlBits = 2;
                else if (wordLengthBits == 32) wlBits = 3;
                regs[4] = (ushort)((wlBits << 5) | (fmtBits << 3));

                // R10: DAC soft mute
                regs[10] = (ushort)(muted ? 0x048 : 0x008);
                // R11/R12: DAC digital volume 0 dB
                regs[11] = 0x1FF;
                regs[12] = 0x1FF;
                // R14: ADC HPF + OSR128
                regs[14] = 0x108;
                // R15/R16: ADC digital volume 0 dB
                regs[15] = 0x1FF;
                regs[16] = 0x1FF;

                ApplyEqBandInternal(0, eq0);
                ApplyEqBandInternal(1, eq1);
                ApplyEqBandInternal(2, eq2);
                ApplyEqBandInternal(3, eq3);
                ApplyEqBandInternal(4, eq4);

                regs[41] = (ushort)(Math.Max(0, Math.Min(15, depth3d)) & 0x0F);

                int mg = Math.Max(0, Math.Min(63, micGainStep));
                regs[45] = (ushort)(0x100 | mg);
                regs[46] = (ushort)(0x100 | mg);

                int hv = Math.Max(0, Math.Min(63, hpVol));
                ushort hpMuteBit = (ushort)(muted ? 0x040 : 0x000);
                regs[52] = (ushort)(0x100 | hpMuteBit | hv);
                regs[53] = (ushort)(0x100 | hpMuteBit | hv);

                int sv = Math.Max(0, Math.Min(63, spkVol));
                ushort spkMuteBit = (ushort)(muted ? 0x040 : 0x000);
                regs[54] = (ushort)(0x100 | spkMuteBit | sv);
                regs[55] = (ushort)(0x100 | spkMuteBit | sv);

                AppendEvent("CONFIG", $"I2S{bus}_HP{hv}_SPK{sv}");
            }
        }

        // II2CPeripheral implementation: WM8978 2-byte I2C writes carry (reg << 1 | bit8, low8)
        public void Write(byte[] data)
        {
            if (data == null || data.Length < 2) return;
            lock (sync)
            {
                for (int i = 0; i + 1 < data.Length; i += 2)
                {
                    int reg = (data[i] >> 1) & 0x7F;
                    ushort val = (ushort)(((data[i] & 0x01) << 8) | data[i + 1]);
                    WriteRegisterInternal(reg, val, "I2C_WR");
                }
            }
        }

        public byte[] Read(int count)
        {
            lock (sync)
            {
                var result = new byte[Math.Max(1, count)];
                ushort val = (lastRegister >= 0 && lastRegister < regs.Length) ? regs[lastRegister] : (ushort)0;
                if (result.Length >= 2)
                {
                    result[0] = (byte)(((lastRegister & 0x7F) << 1) | ((val >> 8) & 1));
                    result[1] = (byte)(val & 0xFF);
                }
                else
                {
                    result[0] = (byte)(val & 0xFF);
                }
                return result;
            }
        }

        public void FinishTransmission()
        {
        }

        public string WriteRegister(int reg, int value)
        {
            lock (sync)
            {
                if (reg < 0 || reg >= regs.Length) return "WM8978ACT_ERR_REG";
                WriteRegisterInternal(reg, (ushort)(value & 0x1FF), "REG_WR");
                return "WM8978ACT_OK";
            }
        }

        public string ReadRegister(int reg)
        {
            lock (sync)
            {
                if (reg < 0 || reg >= regs.Length) return "WM8978REG_ERR";
                return $"WM8978REG_{regs[reg]:X3}";
            }
        }

        public string SetVolumes(int hpVol, int spkVol, int micGainStep, bool muted)
        {
            lock (sync)
            {
                int hv = Math.Max(0, Math.Min(63, hpVol));
                int sv = Math.Max(0, Math.Min(63, spkVol));
                int mg = Math.Max(0, Math.Min(63, micGainStep));
                ushort muteBit = (ushort)(muted ? 0x040 : 0x000);
                regs[10] = (ushort)((regs[10] & ~0x040) | (muted ? 0x040 : 0x000));
                regs[45] = (ushort)(0x100 | mg);
                regs[46] = (ushort)(0x100 | mg);
                regs[52] = (ushort)(0x100 | muteBit | hv);
                regs[53] = (ushort)(0x100 | muteBit | hv);
                regs[54] = (ushort)(0x100 | muteBit | sv);
                regs[55] = (ushort)(0x100 | muteBit | sv);
                AppendEvent("VOL", $"HP={hv}_SPK={sv}_MIC={mg}_MUTE={(muted ? 1 : 0)}");
                return "WM8978ACT_OK";
            }
        }

        public string SetPaths(bool dacOn, bool adcOn, bool hpOn, bool spkOn, string srcName, bool loopback)
        {
            lock (sync)
            {
                ushort r2 = (ushort)(regs[2] & ~0x1BF);
                if (hpOn) r2 |= 0x180;
                if (adcOn) r2 |= 0x03F;
                regs[2] = r2;

                ushort r3 = (ushort)(regs[3] & ~0x06F);
                if (spkOn) r3 |= 0x060;
                if (dacOn) r3 |= 0x00F;
                regs[3] = r3;

                if (!string.IsNullOrWhiteSpace(srcName)) inputSource = srcName;
                loopbackEnabled = loopback;
                AppendEvent("PATH", $"DAC={(dacOn ? 1 : 0)}_ADC={(adcOn ? 1 : 0)}_LOOP={(loopback ? 1 : 0)}");
                return "WM8978ACT_OK";
            }
        }

        public string SetEffects(int eq0, int eq1, int eq2, int eq3, int eq4, int depth3d)
        {
            lock (sync)
            {
                ApplyEqBandInternal(0, eq0);
                ApplyEqBandInternal(1, eq1);
                ApplyEqBandInternal(2, eq2);
                ApplyEqBandInternal(3, eq3);
                ApplyEqBandInternal(4, eq4);
                regs[41] = (ushort)(Math.Max(0, Math.Min(15, depth3d)) & 0x0F);
                AppendEvent("FX", $"EQ={eq0}/{eq1}/{eq2}/{eq3}/{eq4}_3D={regs[41]}");
                return "WM8978ACT_OK";
            }
        }

        /// <summary>
        /// Drain pending TX samples from linked I2S controller (or synthesize a test tone if TX FIFO is empty)
        /// and apply WM8978 DAC/headphone/speaker gain, mute, EQ average boost, and optional loopback to ADC/RX.
        /// </summary>
        public string ProcessPlayback(int frames, int fallbackFreqHz)
        {
            lock (sync)
            {
                if (!IsDacEnabled()) return "WM8978ACT_ERR_DAC_OFF";
                int count = Math.Max(1, Math.Min(4096, frames));
                int sr = linkedI2S != null ? linkedI2S.GetSampleRate() : 48000;

                short[] stereo = null;
                if (linkedI2S != null)
                {
                    var drained = linkedI2S.DrainExternalTxSamples(count);
                    if (drained != null && drained.Length >= 2) stereo = drained;
                }
                if (stereo == null)
                {
                    stereo = SynthesizeStereoTone(count, Math.Max(60, Math.Min(18000, fallbackFreqHz)), sr, 0.5);
                }

                double gainLinear = ComputeOutputGainLinear();
                int pL = 0, pR = 0;
                var processed = new short[stereo.Length];
                for (int i = 0; i + 1 < stereo.Length; i += 2)
                {
                    int l = Clamp16((int)Math.Round(stereo[i] * gainLinear));
                    int r = Clamp16((int)Math.Round(stereo[i + 1] * gainLinear));
                    processed[i] = (short)l;
                    processed[i + 1] = (short)r;
                    int al = Math.Abs(l);
                    int ar = Math.Abs(r);
                    if (al > pL) pL = al;
                    if (ar > pR) pR = ar;
                }

                int actualFrames = processed.Length / 2;
                playedFrames += actualFrames;
                dacPeakLeft = pL;
                dacPeakRight = pR;
                AppendEvent("DAC_PLAY", $"{actualFrames}f_PK={pL}/{pR}");

                if ((loopbackEnabled || inputSource == "dac_loopback") && IsAdcEnabled() && linkedI2S != null)
                {
                    linkedI2S.FeedExternalRxSamples(processed);
                    recordedFrames += actualFrames;
                    adcPeakLeft = pL;
                    adcPeakRight = pR;
                    AppendEvent("LOOP_RX", $"{actualFrames}f");
                }
                return "WM8978ACT_OK";
            }
        }

        /// <summary>
        /// Synthesize ADC capture frames from the selected input source (mic/line_in/aux/dac_loopback)
        /// with input PGA gain applied and push directly to the linked I2S controller RX FIFO.
        /// </summary>
        public string CaptureAdcFrames(int frames, int freqHz)
        {
            lock (sync)
            {
                if (!IsAdcEnabled()) return "WM8978ACT_ERR_ADC_OFF";
                int count = Math.Max(1, Math.Min(4096, frames));
                int sr = linkedI2S != null ? linkedI2S.GetSampleRate() : 48000;
                double micDb = -12.0 + (regs[45] & 0x3F) * 0.75;
                // Normalize nominal mic input around -26 dBFS + PGA gain
                double amp = Math.Min(0.98, Math.Pow(10.0, (-26.0 + micDb) / 20.0));
                var stereo = SynthesizeStereoTone(count, Math.Max(60, Math.Min(18000, freqHz)), sr, amp);

                int pL = 0, pR = 0;
                for (int i = 0; i + 1 < stereo.Length; i += 2)
                {
                    int al = Math.Abs((int)stereo[i]);
                    int ar = Math.Abs((int)stereo[i + 1]);
                    if (al > pL) pL = al;
                    if (ar > pR) pR = ar;
                }

                recordedFrames += count;
                adcPeakLeft = pL;
                adcPeakRight = pR;
                if (linkedI2S != null)
                {
                    linkedI2S.FeedExternalRxSamples(stereo);
                }
                AppendEvent("ADC_REC", $"{count}f_{inputSource}_PK={pL}");
                return "WM8978ACT_OK";
            }
        }

        public void ClearLog()
        {
            lock (sync)
            {
                eventLog.Clear();
            }
        }

        public string Snapshot()
        {
            lock (sync)
            {
                int sr = linkedI2S != null ? linkedI2S.GetSampleRate() : 48000;
                string eqSummary = $"{GetEqBandDb(0)}/{GetEqBandDb(1)}/{GetEqBandDb(2)}/{GetEqBandDb(3)}/{GetEqBandDb(4)}";
                var header = string.Join(",",
                    codecName,
                    bus,
                    i2cAddress,
                    linkedI2S != null ? 1 : 0,
                    sr,
                    IsDacEnabled() ? 1 : 0,
                    IsAdcEnabled() ? 1 : 0,
                    IsHeadphoneEnabled() ? 1 : 0,
                    IsSpeakerEnabled() ? 1 : 0,
                    regs[52] & 0x3F,
                    regs[54] & 0x3F,
                    regs[45] & 0x3F,
                    inputSource,
                    loopbackEnabled ? 1 : 0,
                    IsMuted() ? 1 : 0,
                    regs[41] & 0x0F,
                    eqSummary,
                    i2cWrites,
                    playedFrames,
                    recordedFrames,
                    dacPeakLeft,
                    dacPeakRight,
                    adcPeakLeft,
                    adcPeakRight
                );

                var regSb = new StringBuilder();
                for (int i = 0; i < KeyRegisterIndices.Length; i++)
                {
                    if (i > 0) regSb.Append(';');
                    int idx = KeyRegisterIndices[i];
                    regSb.Append('R').Append(idx).Append('=').Append(regs[idx].ToString("X3"));
                }

                var evSb = new StringBuilder();
                for (int i = 0; i < eventLog.Count; i++)
                {
                    if (i > 0) evSb.Append(';');
                    var e = eventLog[i];
                    evSb.Append(e.seq).Append(',').Append(e.type).Append(',').Append(e.detail);
                }
                string evText = evSb.Length > 0 ? evSb.ToString() : "-";

                return $"WM8978_{header}|{regSb}|{evText}";
            }
        }

        private void WriteRegisterInternal(int reg, ushort val, string sourceTag)
        {
            if (reg < 0 || reg >= regs.Length) return;
            lastRegister = reg;
            i2cWrites++;
            if (reg == 0)
            {
                LoadPowerOnDefaults();
                AppendEvent("SW_RESET", "R0");
                return;
            }
            regs[reg] = (ushort)(val & 0x1FF);
            AppendEvent(sourceTag, $"R{reg}=0x{regs[reg]:X3}");
        }

        private void LoadPowerOnDefaults()
        {
            Array.Clear(regs, 0, regs.Length);
            regs[4] = 0x050; // 24-bit I2S default per datasheet
            regs[6] = 0x140;
            regs[11] = 0x0FF;
            regs[12] = 0x0FF;
            regs[14] = 0x100;
            regs[15] = 0x0FF;
            regs[16] = 0x0FF;
            regs[18] = 0x12C; // EQ1 0 dB
            regs[19] = 0x02C; // EQ2 0 dB
            regs[20] = 0x02C; // EQ3 0 dB
            regs[21] = 0x02C; // EQ4 0 dB
            regs[22] = 0x02C; // EQ5 0 dB
            regs[45] = 0x010;
            regs[46] = 0x010;
            regs[52] = 0x039; // 0 dB
            regs[53] = 0x039;
            regs[54] = 0x039;
            regs[55] = 0x039;
        }

        private void ApplyEqBandInternal(int band, int db)
        {
            int clamped = Math.Max(-12, Math.Min(12, db));
            int regField = 12 - clamped; // 0=+12dB, 12=0dB, 24=-12dB
            int regIdx = 18 + band;
            ushort baseBits = (ushort)(band == 0 ? 0x120 : 0x020);
            regs[regIdx] = (ushort)(baseBits | (regField & 0x1F));
        }

        private int GetEqBandDb(int band)
        {
            int field = regs[18 + band] & 0x1F;
            if (field > 24) field = 24;
            return 12 - field;
        }

        private bool IsDacEnabled() => (regs[3] & 0x003) != 0;
        private bool IsAdcEnabled() => (regs[2] & 0x003) != 0;
        private bool IsHeadphoneEnabled() => (regs[2] & 0x180) != 0;
        private bool IsSpeakerEnabled() => (regs[3] & 0x060) != 0;
        private bool IsMuted() => (regs[10] & 0x040) != 0 || ((regs[52] & 0x040) != 0 && (regs[54] & 0x040) != 0);

        private double ComputeOutputGainLinear()
        {
            if (IsMuted()) return 0.0;
            if (!IsHeadphoneEnabled() && !IsSpeakerEnabled()) return 0.0;
            int activeStep = IsHeadphoneEnabled() ? (regs[52] & 0x3F) : (regs[54] & 0x3F);
            if (IsHeadphoneEnabled() && IsSpeakerEnabled())
            {
                activeStep = Math.Max(regs[52] & 0x3F, regs[54] & 0x3F);
            }
            double volDb = activeStep - 57.0; // -57..+6 dB
            double eqAvgDb = (GetEqBandDb(0) + GetEqBandDb(1) + GetEqBandDb(2) + GetEqBandDb(3) + GetEqBandDb(4)) / 5.0;
            double totalDb = Math.Max(-60.0, Math.Min(12.0, volDb + eqAvgDb * 0.5));
            return Math.Pow(10.0, totalDb / 20.0);
        }

        private short[] SynthesizeStereoTone(int frames, int freqHz, int sr, double amplitude)
        {
            var stereo = new short[frames * 2];
            double step = (double)freqHz / Math.Max(8000, sr);
            double scale = Math.Max(0.0, Math.Min(1.0, amplitude)) * 32767.0;
            for (int i = 0; i < frames; i++)
            {
                short s = (short)Clamp16((int)Math.Round(Math.Sin(2.0 * Math.PI * phase) * scale));
                stereo[i * 2] = s;
                stereo[i * 2 + 1] = s;
                phase = (phase + step) % 1.0;
            }
            return stereo;
        }

        private static int Clamp16(int v) => Math.Max(-32768, Math.Min(32767, v));

        private void AppendEvent(string type, string detail)
        {
            eventSeq++;
            string clean = (detail ?? "-").Replace(",", "_").Replace(";", "_").Replace("|", "_");
            eventLog.Add((eventSeq, type, clean));
            if (eventLog.Count > 64) eventLog.RemoveAt(0);
        }
    }
}
