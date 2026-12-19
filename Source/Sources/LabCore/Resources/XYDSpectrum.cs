using System;
using System.Collections.Generic;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    /// <summary>
    /// Virtual FFT Spectrum Analyzer for Audio (I2S / INMP441 / WM8978) and Vibration (Accelerometer) signal analysis.
    /// Executes real radix-2 Cooley-Tukey FFT with Hann/Hamming/Blackman/Rectangular windowing, peak hold,
    /// THD/SNR/centroid metering, 3-band energy breakdown, and 64-bar display spectrum.
    /// </summary>
    public class XYDSpectrumAnalyzer : IPeripheral
    {
        private readonly object sync = new object();
        private XYDI2SController linkedI2S;

        private string analyzerName = "FFT-Spectrum-0";
        private string source = "audio_i2s";
        private int bus = 3;
        private int fftSize = 512;
        private string windowName = "hann";
        private int sampleRateHz = 48000;
        private double primaryFreqHz = 1000.0;
        private double secondaryFreqHz = 3000.0;
        private int harmonicRatioPermille = 250;
        private double noiseFloorDb = -80.0;
        private bool peakHoldEnabled = true;

        private int analyzedFrames = 0;
        private double dominantFreqHz = 0.0;
        private double peakDb = -120.0;
        private double thdPercent = 0.0;
        private double snrDb = 0.0;
        private double centroidHz = 0.0;
        private double lowBandDb = -120.0;
        private double midBandDb = -120.0;
        private double highBandDb = -120.0;

        private readonly double[] barsDb = new double[64];
        private readonly double[] peakHoldBarsDb = new double[64];
        private readonly List<(double freqHz, double db)> topPeaks = new List<(double, double)>();
        private readonly List<(int seq, string type, string detail)> eventLog = new List<(int, string, string)>();
        private int eventSeq = 0;
        private ulong prngState = 0x51A7E1239B4D2026UL;

        public XYDSpectrumAnalyzer()
        {
            ClearBars();
        }

        public void Reset()
        {
            lock (sync)
            {
                analyzedFrames = 0;
                dominantFreqHz = 0.0;
                peakDb = -120.0;
                thdPercent = 0.0;
                snrDb = 0.0;
                centroidHz = 0.0;
                lowBandDb = -120.0;
                midBandDb = -120.0;
                highBandDb = -120.0;
                ClearBars();
                topPeaks.Clear();
                eventLog.Clear();
                eventSeq = 0;
                AppendEvent("RESET", $"{source}_{fftSize}pt");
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
            string srcName,
            int busIndex,
            int size,
            string winName,
            int rateHz,
            int primaryDeciHz,
            int secondaryDeciHz,
            int harmonicPermille,
            int noiseDb,
            bool peakHold)
        {
            lock (sync)
            {
                analyzerName = string.IsNullOrWhiteSpace(name) ? "FFT-Spectrum-0" : name.Replace(",", "_").Replace("|", "_").Replace(";", "_");
                source = NormalizeSource(srcName);
                bus = (busIndex == 2) ? 2 : 3;
                fftSize = NormalizeFFTSize(size);
                windowName = NormalizeWindow(winName);
                sampleRateHz = Math.Max(100, Math.Min(96000, rateHz));
                primaryFreqHz = Math.Max(1.0, Math.Min(sampleRateHz / 2.0, primaryDeciHz / 10.0));
                secondaryFreqHz = Math.Max(0.0, Math.Min(sampleRateHz / 2.0, secondaryDeciHz / 10.0));
                harmonicRatioPermille = Math.Max(0, Math.Min(1000, harmonicPermille));
                noiseFloorDb = Math.Max(-120.0, Math.Min(-20.0, noiseDb));
                peakHoldEnabled = peakHold;
                ClearBars();
                AppendEvent("CONFIG", $"{source}_{fftSize}pt_{sampleRateHz}Hz");
            }
        }

        public string SetSource(string srcName, int rateHz)
        {
            lock (sync)
            {
                source = NormalizeSource(srcName);
                sampleRateHz = Math.Max(100, Math.Min(96000, rateHz));
                if (primaryFreqHz > sampleRateHz / 2.0) primaryFreqHz = Math.Max(1.0, sampleRateHz / 8.0);
                if (secondaryFreqHz > sampleRateHz / 2.0) secondaryFreqHz = 0.0;
                ClearPeakHoldInternal();
                AppendEvent("SRC", $"{source}_{sampleRateHz}Hz");
                return "SPECACT_OK";
            }
        }

        public string SetFFTConfig(int size, string winName, bool peakHold)
        {
            lock (sync)
            {
                fftSize = NormalizeFFTSize(size);
                windowName = NormalizeWindow(winName);
                peakHoldEnabled = peakHold;
                ClearPeakHoldInternal();
                AppendEvent("FFT_CFG", $"{fftSize}pt_{windowName}");
                return "SPECACT_OK";
            }
        }

        public string SetTestSignal(int primaryDeciHz, int secondaryDeciHz, int harmonicPermille, int noiseDb)
        {
            lock (sync)
            {
                primaryFreqHz = Math.Max(1.0, Math.Min(sampleRateHz / 2.0, primaryDeciHz / 10.0));
                secondaryFreqHz = Math.Max(0.0, Math.Min(sampleRateHz / 2.0, secondaryDeciHz / 10.0));
                harmonicRatioPermille = Math.Max(0, Math.Min(1000, harmonicPermille));
                noiseFloorDb = Math.Max(-120.0, Math.Min(-20.0, noiseDb));
                AppendEvent("SIG", $"{primaryFreqHz:F1}Hz+{secondaryFreqHz:F1}Hz");
                return "SPECACT_OK";
            }
        }

        public string AnalyzeFrame()
        {
            lock (sync)
            {
                int sr = (source == "audio_i2s" && linkedI2S != null) ? linkedI2S.GetSampleRate() : sampleRateHz;
                sampleRateHz = Math.Max(100, Math.Min(96000, sr));
                var samples = new double[fftSize];
                string originTag = "SYNTH";

                if (source == "audio_i2s" && linkedI2S != null)
                {
                    var drained = linkedI2S.DrainExternalTxSamples(fftSize);
                    if (drained != null && drained.Length >= 32)
                    {
                        int frames = Math.Min(fftSize, drained.Length / 2);
                        for (int i = 0; i < frames; i++)
                        {
                            samples[i] = drained[i * 2] / 32768.0;
                        }
                        originTag = $"I2S{bus}";
                    }
                    else
                    {
                        SynthesizeInto(samples, sampleRateHz);
                    }
                }
                else
                {
                    SynthesizeInto(samples, sampleRateHz);
                    originTag = (source == "vibration_accel") ? "VIB" : "SYNTH";
                }

                RunFFTAnalysis(samples, sampleRateHz, originTag);
                return "SPECACT_OK";
            }
        }

        public string AnalyzeCustomHex(string hexInt16Samples)
        {
            lock (sync)
            {
                var bytes = ParseHex(hexInt16Samples);
                if (bytes == null || bytes.Length < 32 || (bytes.Length % 2) != 0)
                {
                    return "SPECACT_ERR_HEX";
                }
                int count = bytes.Length / 2;
                var samples = new double[fftSize];
                int take = Math.Min(fftSize, count);
                for (int i = 0; i < take; i++)
                {
                    short s = (short)(bytes[i * 2] | (bytes[i * 2 + 1] << 8));
                    samples[i] = s / 32768.0;
                }
                RunFFTAnalysis(samples, sampleRateHz, "HEX");
                return "SPECACT_OK";
            }
        }

        public void ClearPeakHold()
        {
            lock (sync)
            {
                ClearPeakHoldInternal();
                AppendEvent("CLR_PEAK", "PEAK_HOLD");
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
                var header = string.Join(",",
                    analyzerName,
                    source,
                    bus,
                    linkedI2S != null ? 1 : 0,
                    fftSize,
                    windowName,
                    sampleRateHz,
                    peakHoldEnabled ? 1 : 0,
                    analyzedFrames,
                    (int)Math.Round(dominantFreqHz * 10.0),
                    (int)Math.Round(peakDb * 10.0),
                    (int)Math.Round(thdPercent * 100.0),
                    (int)Math.Round(snrDb * 10.0),
                    (int)Math.Round(centroidHz * 10.0),
                    (int)Math.Round(lowBandDb * 10.0),
                    (int)Math.Round(midBandDb * 10.0),
                    (int)Math.Round(highBandDb * 10.0),
                    (int)Math.Round(primaryFreqHz * 10.0),
                    (int)Math.Round(secondaryFreqHz * 10.0)
                );

                string barsText = EncodeBars(barsDb);
                string peakText = EncodeBars(peakHoldBarsDb);

                var pkSb = new StringBuilder();
                for (int i = 0; i < topPeaks.Count; i++)
                {
                    if (i > 0) pkSb.Append(';');
                    pkSb.Append((int)Math.Round(topPeaks[i].freqHz * 10.0))
                        .Append(':')
                        .Append((int)Math.Round(topPeaks[i].db * 10.0));
                }
                string topText = pkSb.Length > 0 ? pkSb.ToString() : "-";

                var evSb = new StringBuilder();
                for (int i = 0; i < eventLog.Count; i++)
                {
                    if (i > 0) evSb.Append(';');
                    var e = eventLog[i];
                    evSb.Append(e.seq).Append(',').Append(e.type).Append(',').Append(e.detail);
                }
                string evText = evSb.Length > 0 ? evSb.ToString() : "-";

                return $"SPEC_{header}|{barsText}|{peakText}|{topText}|{evText}";
            }
        }

        private void RunFFTAnalysis(double[] samples, int sr, string originTag)
        {
            int n = fftSize;
            var real = new double[n];
            var imag = new double[n];
            double wSum = 0.0;
            for (int i = 0; i < n; i++)
            {
                double w = WindowWeight(windowName, i, n);
                wSum += w;
                real[i] = (i < samples.Length ? samples[i] : 0.0) * w;
            }
            double coherentGain = Math.Max(1e-9, wSum / n);
            Radix2FFT(real, imag);

            int half = n / 2;
            double binHz = (double)sr / n;
            var mags = new double[half];
            var magsDb = new double[half];

            for (int k = 0; k < half; k++)
            {
                double scale = (k == 0) ? 1.0 : 2.0;
                double amp = (Math.Sqrt(real[k] * real[k] + imag[k] * imag[k]) / (n * coherentGain)) * scale;
                mags[k] = amp;
                magsDb[k] = Math.Max(-120.0, 20.0 * Math.Log10(Math.Max(amp, 1e-6)));
            }

            int peakIdx = 1;
            for (int k = 2; k < half; k++)
            {
                if (mags[k] > mags[peakIdx]) peakIdx = k;
            }
            double refined = peakIdx * binHz;
            if (peakIdx > 1 && peakIdx + 1 < half)
            {
                double a = magsDb[peakIdx - 1];
                double b = magsDb[peakIdx];
                double c = magsDb[peakIdx + 1];
                double denom = a - 2.0 * b + c;
                if (Math.Abs(denom) > 1e-9)
                {
                    double delta = Math.Max(-0.5, Math.Min(0.5, 0.5 * (a - c) / denom));
                    refined = (peakIdx + delta) * binHz;
                }
            }
            dominantFreqHz = refined;
            peakDb = magsDb[peakIdx];

            // Downsample to 64 display bars (max-pooling per bar)
            for (int b = 0; b < 64; b++)
            {
                int start = 1 + (int)Math.Floor((double)b * (half - 1) / 64.0);
                int end = 1 + (int)Math.Floor((double)(b + 1) * (half - 1) / 64.0);
                if (end <= start) end = Math.Min(half, start + 1);
                double maxDb = -120.0;
                for (int k = start; k < end && k < half; k++)
                {
                    if (magsDb[k] > maxDb) maxDb = magsDb[k];
                }
                barsDb[b] = maxDb;
                if (peakHoldEnabled)
                {
                    if (maxDb > peakHoldBarsDb[b]) peakHoldBarsDb[b] = maxDb;
                }
                else
                {
                    peakHoldBarsDb[b] = maxDb;
                }
            }

            // Top 5 local peaks
            var candidates = new List<(int idx, double db)>();
            for (int k = 1; k < half - 1; k++)
            {
                if (magsDb[k] >= magsDb[k - 1] && magsDb[k] >= magsDb[k + 1] && magsDb[k] > -115.0)
                {
                    candidates.Add((k, magsDb[k]));
                }
            }
            candidates.Sort((x, y) => y.db.CompareTo(x.db));
            topPeaks.Clear();
            for (int i = 0; i < candidates.Count && i < 5; i++)
            {
                topPeaks.Add((candidates[i].idx * binHz, candidates[i].db));
            }

            // THD & SNR & Centroid
            double fundPower = Math.Max(1e-12, mags[peakIdx] * mags[peakIdx]);
            double harmonicPower = 0.0;
            var signalBins = new HashSet<int> { Math.Max(1, peakIdx - 1), peakIdx, Math.Min(half - 1, peakIdx + 1) };
            for (int h = 2; h <= 5; h++)
            {
                int hBin = peakIdx * h;
                if (hBin >= 2 && hBin < half)
                {
                    double best = mags[hBin];
                    for (int off = -1; off <= 1; off++)
                    {
                        int idx = hBin + off;
                        if (idx >= 1 && idx < half)
                        {
                            if (mags[idx] > best) best = mags[idx];
                            signalBins.Add(idx);
                        }
                    }
                    harmonicPower += best * best;
                }
            }
            thdPercent = Math.Min(100.0, Math.Sqrt(harmonicPower / fundPower) * 100.0);

            double noisePower = 0.0;
            double cNum = 0.0, cDen = 0.0;
            for (int k = 1; k < half; k++)
            {
                double p = mags[k] * mags[k];
                if (!signalBins.Contains(k)) noisePower += p;
                cNum += (k * binHz) * mags[k];
                cDen += mags[k];
            }
            snrDb = Math.Max(-20.0, Math.Min(110.0, 10.0 * Math.Log10(fundPower / Math.Max(noisePower, 1e-12))));
            centroidHz = cDen > 1e-9 ? (cNum / cDen) : 0.0;

            bool isVib = (source == "vibration_accel");
            double lowMax = isVib ? 30.0 : 250.0;
            double midMax = isVib ? 150.0 : 4000.0;
            double lowMin = isVib ? 1.0 : 20.0;
            lowBandDb = ComputeBandDb(mags, binHz, lowMin, lowMax);
            midBandDb = ComputeBandDb(mags, binHz, lowMax, midMax);
            highBandDb = ComputeBandDb(mags, binHz, midMax, sr / 2.0);

            analyzedFrames++;
            AppendEvent("FFT", $"{originTag}_{dominantFreqHz:F1}Hz_{peakDb:F1}dB");
        }

        private void SynthesizeInto(double[] samples, int sr)
        {
            double ratio = harmonicRatioPermille / 1000.0;
            double norm = 1.0 + ratio;
            double amp1 = 0.85 / norm;
            double amp2 = 0.85 * ratio / norm;
            double noiseAmp = noiseFloorDb <= -115.0 ? 0.0 : Math.Pow(10.0, noiseFloorDb / 20.0);
            for (int i = 0; i < samples.Length; i++)
            {
                double t = (double)i / sr;
                double v = amp1 * Math.Sin(2.0 * Math.PI * primaryFreqHz * t);
                if (secondaryFreqHz > 0.0 && amp2 > 0.0)
                {
                    v += amp2 * Math.Sin(2.0 * Math.PI * secondaryFreqHz * t);
                }
                if (noiseAmp > 0.0)
                {
                    prngState = prngState * 6364136223846793005UL + 1442695040888963407UL;
                    double u = ((prngState >> 33) & 0x7FFFFFFFUL) / (double)0x7FFFFFFFUL;
                    v += (u * 2.0 - 1.0) * noiseAmp;
                }
                samples[i] = Math.Max(-1.0, Math.Min(1.0, v));
            }
        }

        private static double ComputeBandDb(double[] mags, double binHz, double minHz, double maxHz)
        {
            double sumSq = 0.0;
            for (int k = 1; k < mags.Length; k++)
            {
                double f = k * binHz;
                if (f >= minHz && f <= maxHz) sumSq += mags[k] * mags[k];
            }
            return Math.Max(-120.0, 10.0 * Math.Log10(Math.Max(sumSq, 1e-12)));
        }

        private static double WindowWeight(string win, int i, int n)
        {
            if (n <= 1 || win == "rectangular") return 1.0;
            double x = (double)i / (n - 1);
            if (win == "hamming") return 0.54 - 0.46 * Math.Cos(2.0 * Math.PI * x);
            if (win == "blackman") return 0.42 - 0.5 * Math.Cos(2.0 * Math.PI * x) + 0.08 * Math.Cos(4.0 * Math.PI * x);
            return 0.5 * (1.0 - Math.Cos(2.0 * Math.PI * x)); // hann
        }

        private static void Radix2FFT(double[] real, double[] imag)
        {
            int n = real.Length;
            int j = 0;
            for (int i = 1; i < n; i++)
            {
                int bit = n >> 1;
                while ((j & bit) != 0)
                {
                    j ^= bit;
                    bit >>= 1;
                }
                j ^= bit;
                if (i < j)
                {
                    double tr = real[i]; real[i] = real[j]; real[j] = tr;
                    double ti = imag[i]; imag[i] = imag[j]; imag[j] = ti;
                }
            }
            for (int len = 2; len <= n; len <<= 1)
            {
                int half = len >> 1;
                double angle = -2.0 * Math.PI / len;
                double wLenRe = Math.Cos(angle);
                double wLenIm = Math.Sin(angle);
                for (int start = 0; start < n; start += len)
                {
                    double wRe = 1.0, wIm = 0.0;
                    for (int k = 0; k < half; k++)
                    {
                        int u = start + k;
                        int v = u + half;
                        double uRe = real[u], uIm = imag[u];
                        double vRe = real[v] * wRe - imag[v] * wIm;
                        double vIm = real[v] * wIm + imag[v] * wRe;
                        real[u] = uRe + vRe;
                        imag[u] = uIm + vIm;
                        real[v] = uRe - vRe;
                        imag[v] = uIm - vIm;
                        double nextRe = wRe * wLenRe - wIm * wLenIm;
                        double nextIm = wRe * wLenIm + wIm * wLenRe;
                        wRe = nextRe;
                        wIm = nextIm;
                    }
                }
            }
        }

        private void ClearBars()
        {
            for (int i = 0; i < 64; i++)
            {
                barsDb[i] = -120.0;
                peakHoldBarsDb[i] = -120.0;
            }
        }

        private void ClearPeakHoldInternal()
        {
            for (int i = 0; i < 64; i++) peakHoldBarsDb[i] = barsDb[i];
        }

        private static string EncodeBars(double[] arr)
        {
            var sb = new StringBuilder();
            for (int i = 0; i < arr.Length; i++)
            {
                if (i > 0) sb.Append(';');
                sb.Append((int)Math.Round(arr[i] * 10.0));
            }
            return sb.ToString();
        }

        private static string NormalizeSource(string s)
        {
            if (s == "vibration_accel" || s == "test_synth") return s;
            return "audio_i2s";
        }

        private static int NormalizeFFTSize(int n)
        {
            if (n == 256 || n == 512 || n == 1024 || n == 2048) return n;
            return 512;
        }

        private static string NormalizeWindow(string w)
        {
            if (w == "hamming" || w == "blackman" || w == "rectangular") return w;
            return "hann";
        }

        private static byte[] ParseHex(string hex)
        {
            if (string.IsNullOrWhiteSpace(hex) || hex == "-") return null;
            string clean = hex.Replace(" ", "").Trim();
            if ((clean.Length % 2) != 0) return null;
            var data = new byte[clean.Length / 2];
            for (int i = 0; i < data.Length; i++)
            {
                if (!byte.TryParse(clean.Substring(i * 2, 2), System.Globalization.NumberStyles.HexNumber, null, out data[i]))
                {
                    return null;
                }
            }
            return data;
        }

        private void AppendEvent(string type, string detail)
        {
            eventSeq++;
            string clean = (detail ?? "-").Replace(",", "_").Replace(";", "_").Replace("|", "_");
            eventLog.Add((eventSeq, type, clean));
            if (eventLog.Count > 64) eventLog.RemoveAt(0);
        }
    }
}
