using System;
using System.Collections.Generic;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    public class XYDINMP441 : IPeripheral, IXYDAudioSource
    {
        private readonly IMachine machine;
        private readonly object sync = new object();

        private XYDI2SController linkedI2S = null;

        private string micName = "INMP441-L";
        private int bus = 3;
        private string channel = "left";
        private string source = "sine";
        private int splDeciDb = 940;
        private int frequencyHz = 1000;
        private int secondaryFrequencyHz = 2500;
        private int digitalGainDeciDb = 0;
        private bool noiseFloorEnabled = true;
        private bool highPassEnabled = true;
        private bool muted = false;

        private int capturedFrames = 0;
        private int clippedSamples = 0;
        private int peak24Bit = 0;
        private int rms24Bit = 0;
        private int dbfsDeci = -960;
        private int estimatedSplDeci = 240;
        private uint lastWord = 0;

        private double phaseAcc = 0.0;
        private double phaseAcc2 = 0.0;
        private double speechEnvPhase = 0.0;
        private uint rngState = 0x12345678u;

        private readonly List<short> previewSamples = new List<short>();
        private readonly List<(int seq, string type, int frames, string detail)> eventLog = new List<(int, string, int, string)>();
        private int eventSeq = 0;

        public XYDINMP441(IMachine machine)
        {
            this.machine = machine;
        }

        public void Reset()
        {
            lock (sync)
            {
                capturedFrames = 0;
                clippedSamples = 0;
                peak24Bit = 0;
                rms24Bit = 0;
                dbfsDeci = -960;
                estimatedSplDeci = 240;
                lastWord = 0;
                phaseAcc = 0.0;
                phaseAcc2 = 0.0;
                speechEnvPhase = 0.0;
                rngState = 0x12345678u;
                previewSamples.Clear();
                eventLog.Clear();
                eventSeq = 0;
                AppendEvent("RESET", 0, $"I2S{bus}_{channel}");
            }
        }

        public void AttachI2S(XYDI2SController controller)
        {
            lock (sync)
            {
                linkedI2S = controller;
                if (controller != null)
                {
                    controller.RegisterMicSource(this);
                    AppendEvent("LINK", 0, $"I2S{bus}_{channel.ToUpperInvariant()}");
                }
            }
        }

        /// <summary>
        /// Called by XYDI2SController during active firmware-driven I2S RX DMA streaming
        /// to pull continuous stereo PCM16 frames without bypassing I2S/DMA state.
        /// </summary>
        public short[] GenerateStreamFrames(int frames, int sampleRateHz)
        {
            lock (sync)
            {
                int safeFrames = Math.Max(16, Math.Min(2048, frames));
                return SynthesizeFramesInternal(source, safeFrames, sampleRateHz, "DMA_PULL", pushToI2S: false);
            }
        }

        public void ConfigureDefaults(
            string name,
            int busIndex,
            string channelName,
            string sourceName,
            int splDeci,
            int freqHz,
            int secFreqHz,
            int gainDeci,
            bool noiseFloor,
            bool highPass,
            bool mute)
        {
            lock (sync)
            {
                micName = string.IsNullOrWhiteSpace(name) ? "INMP441-L" : name.Replace(",", "_").Replace("|", "_");
                bus = (busIndex == 2) ? 2 : 3;
                channel = (channelName == "right") ? "right" : "left";
                source = NormalizeSource(sourceName);
                splDeciDb = Math.Max(300, Math.Min(1250, splDeci));
                frequencyHz = Math.Max(60, Math.Min(15000, freqHz));
                secondaryFrequencyHz = Math.Max(60, Math.Min(15000, secFreqHz));
                digitalGainDeciDb = Math.Max(-120, Math.Min(240, gainDeci));
                noiseFloorEnabled = noiseFloor;
                highPassEnabled = highPass;
                muted = mute;
                AppendEvent("CONFIG", 0, $"{source}_{splDeciDb / 10.0:F1}dB");
            }
        }

        public string SetSource(string sourceName)
        {
            lock (sync)
            {
                source = NormalizeSource(sourceName);
                AppendEvent("SRC", 0, source);
                return "INMP441ACT_OK";
            }
        }

        public string SetAcousticParams(int splDeci, int freqHz, int secFreqHz, int gainDeci)
        {
            lock (sync)
            {
                if (splDeci < 300 || splDeci > 1250) return "INMP441ACT_ERR_SPL";
                if (freqHz < 60 || freqHz > 15000) return "INMP441ACT_ERR_FREQ";
                if (secFreqHz < 60 || secFreqHz > 15000) return "INMP441ACT_ERR_FREQ";
                if (gainDeci < -120 || gainDeci > 240) return "INMP441ACT_ERR_GAIN";
                splDeciDb = splDeci;
                frequencyHz = freqHz;
                secondaryFrequencyHz = secFreqHz;
                digitalGainDeciDb = gainDeci;
                AppendEvent("PARAM", 0, $"{splDeciDb / 10.0:F1}dB_{frequencyHz}Hz");
                return "INMP441ACT_OK";
            }
        }

        public string SetMuted(bool mute)
        {
            lock (sync)
            {
                muted = mute;
                AppendEvent(mute ? "MUTE" : "UNMUTE", 0, channel.ToUpperInvariant());
                return "INMP441ACT_OK";
            }
        }

        public string SetNoiseFloor(bool enabled, bool hpf)
        {
            lock (sync)
            {
                noiseFloorEnabled = enabled;
                highPassEnabled = hpf;
                AppendEvent("FILTER", 0, $"NF={(enabled ? 1 : 0)}_HPF={(hpf ? 1 : 0)}");
                return "INMP441ACT_OK";
            }
        }

        public string CaptureFrames(int frames)
        {
            lock (sync)
            {
                int safeFrames = Math.Max(16, Math.Min(2048, frames));
                int sr = (linkedI2S != null) ? linkedI2S.GetSampleRate() : 16000;
                return SynthesizeAndFeed(source, safeFrames, sr, "CAPTURE");
            }
        }

        public string InjectClap(int frames)
        {
            lock (sync)
            {
                int safeFrames = Math.Max(32, Math.Min(1024, frames));
                int sr = (linkedI2S != null) ? linkedI2S.GetSampleRate() : 16000;
                return SynthesizeAndFeed("impulse", safeFrames, sr, "CLAP");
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
                int sr = (linkedI2S != null) ? linkedI2S.GetSampleRate() : 16000;
                var header = string.Join(",",
                    micName,
                    bus,
                    channel,
                    source,
                    splDeciDb,
                    frequencyHz,
                    secondaryFrequencyHz,
                    digitalGainDeciDb,
                    noiseFloorEnabled ? 1 : 0,
                    highPassEnabled ? 1 : 0,
                    muted ? 1 : 0,
                    linkedI2S != null ? 1 : 0,
                    sr,
                    capturedFrames,
                    clippedSamples,
                    peak24Bit,
                    rms24Bit,
                    dbfsDeci,
                    estimatedSplDeci,
                    lastWord.ToString("X8")
                );

                var prevSb = new StringBuilder();
                for (int i = 0; i < previewSamples.Count; i++)
                {
                    if (i > 0) prevSb.Append(';');
                    prevSb.Append(previewSamples[i]);
                }
                string prevText = prevSb.Length > 0 ? prevSb.ToString() : "-";

                var evSb = new StringBuilder();
                for (int i = 0; i < eventLog.Count; i++)
                {
                    if (i > 0) evSb.Append(';');
                    var e = eventLog[i];
                    evSb.Append(e.seq).Append(',').Append(e.type).Append(',').Append(e.frames).Append(',').Append(e.detail);
                }
                string evText = evSb.Length > 0 ? evSb.ToString() : "-";

                return $"INMP441_{header}|{prevText}|{evText}";
            }
        }

        private string SynthesizeAndFeed(string activeSource, int frames, int sampleRateHz, string eventTag)
        {
            SynthesizeFramesInternal(activeSource, frames, sampleRateHz, eventTag, pushToI2S: true);
            return "INMP441ACT_OK";
        }

        private short[] SynthesizeFramesInternal(string activeSource, int frames, int sampleRateHz, string eventTag, bool pushToI2S)
        {
            double sr = Math.Max(8000, sampleRateHz);
            double spl = splDeciDb / 10.0;
            double gain = digitalGainDeciDb / 10.0;
            // INMP441 sensitivity: -26 dBFS @ 94 dB SPL, AOP = 120 dB SPL
            double rawDbfs = -26.0 + (spl - 94.0) + gain;
            double clampedDbfs = Math.Max(-96.0, Math.Min(6.0, rawDbfs));
            double peakLinear = Math.Pow(10.0, clampedDbfs / 20.0) * Math.Sqrt(2.0);
            double noiseLinear = Math.Pow(10.0, -87.0 / 20.0);
            const double max24 = 8388607.0;

            var stereo = new short[frames * 2];
            double sumSq = 0.0;
            int localPeak = 0;
            int localClips = 0;

            previewSamples.Clear();
            int stride = Math.Max(1, frames / 32);

            for (int i = 0; i < frames; i++)
            {
                double v = 0.0;
                if (!muted)
                {
                    if (activeSource == "sine")
                    {
                        v = Math.Sin(2.0 * Math.PI * phaseAcc) * peakLinear;
                    }
                    else if (activeSource == "dual_tone")
                    {
                        v = 0.5 * (Math.Sin(2.0 * Math.PI * phaseAcc) + Math.Sin(2.0 * Math.PI * phaseAcc2)) * peakLinear;
                    }
                    else if (activeSource == "chirp")
                    {
                        double prog = (double)i / Math.Max(1, frames - 1);
                        double instFreq = frequencyHz + (secondaryFrequencyHz - frequencyHz) * prog;
                        phaseAcc = (phaseAcc + instFreq / sr) % 1.0;
                        v = Math.Sin(2.0 * Math.PI * phaseAcc) * peakLinear;
                    }
                    else if (activeSource == "speech")
                    {
                        double env = 0.5 + 0.5 * Math.Sin(2.0 * Math.PI * speechEnvPhase);
                        v = env * (0.55 * Math.Sin(2.0 * Math.PI * phaseAcc)
                                 + 0.30 * Math.Sin(2.0 * Math.PI * ((phaseAcc * 2.5) % 1.0))
                                 + 0.15 * Math.Sin(2.0 * Math.PI * ((phaseAcc * 4.0) % 1.0))) * peakLinear;
                    }
                    else if (activeSource == "white_noise")
                    {
                        v = NextNoiseUnit() * peakLinear;
                    }
                    else if (activeSource == "impulse")
                    {
                        v = (i == 0) ? peakLinear : (i < 16 ? peakLinear * Math.Exp(-i * 0.4) : 0.0);
                    }
                }

                if (activeSource != "chirp")
                {
                    phaseAcc = (phaseAcc + frequencyHz / sr) % 1.0;
                    phaseAcc2 = (phaseAcc2 + secondaryFrequencyHz / sr) % 1.0;
                }
                speechEnvPhase = (speechEnvPhase + 4.0 / sr) % 1.0;

                if (noiseFloorEnabled)
                {
                    v += NextNoiseUnit() * noiseLinear;
                }
                if (!highPassEnabled)
                {
                    v += 0.004; // slight DC bias when HPF disabled
                }

                bool clippedHere = (v > 1.0 || v < -1.0);
                if (clippedHere) localClips++;
                double clamped = Math.Max(-1.0, Math.Min(1.0, v));
                int s24 = (int)Math.Round(clamped * max24);
                s24 = Math.Max(-8388608, Math.Min(8388607, s24));
                lastWord = ((uint)s24) << 8;

                int absS24 = Math.Abs(s24);
                if (absS24 > localPeak) localPeak = absS24;
                double norm = s24 / 8388608.0;
                sumSq += norm * norm;

                short s16 = (short)Math.Max(-32768, Math.Min(32767, s24 >> 8));
                if (channel == "right")
                {
                    stereo[i * 2] = 0;
                    stereo[i * 2 + 1] = s16;
                }
                else
                {
                    stereo[i * 2] = s16;
                    stereo[i * 2 + 1] = 0;
                }

                if ((i % stride) == 0 && previewSamples.Count < 32)
                {
                    previewSamples.Add(s16);
                }
            }

            capturedFrames += frames;
            clippedSamples += localClips;
            peak24Bit = localPeak;
            double rmsNorm = Math.Sqrt(sumSq / frames);
            rms24Bit = (int)Math.Round(rmsNorm * 8388608.0);
            double measuredDbfs = (rmsNorm > 1e-5) ? Math.Max(-96.0, 20.0 * Math.Log10(rmsNorm)) : -96.0;
            dbfsDeci = (int)Math.Round(measuredDbfs * 10.0);
            estimatedSplDeci = (int)Math.Round((94.0 + (measuredDbfs + 26.0 - gain)) * 10.0);

            if (pushToI2S && linkedI2S != null)
            {
                linkedI2S.FeedExternalRxSamples(stereo);
            }

            AppendEvent(localClips > 0 ? "AOP_CLIP" : eventTag, frames, $"{measuredDbfs:F1}dBFS");
            return stereo;
        }

        private double NextNoiseUnit()
        {
            rngState = rngState * 1664525u + 1013904223u;
            return ((int)rngState) / (double)int.MaxValue;
        }

        private static string NormalizeSource(string s)
        {
            if (s == "dual_tone" || s == "chirp" || s == "speech" || s == "white_noise" || s == "impulse" || s == "silence")
            {
                return s;
            }
            return "sine";
        }

        private void AppendEvent(string type, int frames, string detail)
        {
            eventSeq++;
            string clean = (detail ?? "-").Replace(",", "_").Replace(";", "_").Replace("|", "_");
            eventLog.Add((eventSeq, type, frames, clean));
            if (eventLog.Count > 64) eventLog.RemoveAt(0);
        }
    }
}
