using System;
using System.Collections.Generic;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Logging;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    public class XYDI2SController : IPeripheral
    {
        private readonly IMachine machine;
        private readonly object sync = new object();

        private string controllerName = "I2S3-Audio";
        private int bus = 3;
        private string mode = "master_tx";
        private string standard = "philips";
        private int dataFormat = 16;
        private int sampleRate = 48000;
        private bool mckEnabled = true;
        private bool streaming = true;
        private bool dmaEnabled = true;
        private string dmaMode = "circular";
        private uint dmaBufferAddress = 0x20004000;
        private int dmaBufferFrames = 256;
        private int dmaCurrentHalf = 0;

        private int txFrames = 0;
        private int rxFrames = 0;
        private int dmaHalfCount = 0;
        private int dmaCompleteCount = 0;
        private int underrunCount = 0;
        private int overrunCount = 0;
        private int peakLeft = 0;
        private int peakRight = 0;
        private int rmsLeft = 0;
        private int rmsRight = 0;

        private readonly Queue<short> rxFifo = new Queue<short>();
        private readonly Queue<short> txFifo = new Queue<short>();
        private readonly List<(short left, short right)> previewSamples = new List<(short, short)>();
        private readonly List<(int seq, string type, int frames, string detail)> eventLog = new List<(int, string, int, string)>();
        private int eventSeq = 0;
        private double phaseAccumulator = 0.0;

        public XYDI2SController(IMachine machine)
        {
            this.machine = machine;
        }

        public void Reset()
        {
            lock (sync)
            {
                streaming = false;
                dmaCurrentHalf = 0;
                txFrames = 0;
                rxFrames = 0;
                dmaHalfCount = 0;
                dmaCompleteCount = 0;
                underrunCount = 0;
                overrunCount = 0;
                peakLeft = 0;
                peakRight = 0;
                rmsLeft = 0;
                rmsRight = 0;
                rxFifo.Clear();
                txFifo.Clear();
                previewSamples.Clear();
                eventLog.Clear();
                eventSeq = 0;
                phaseAccumulator = 0.0;
                AppendEvent("RESET", 0, "I2S" + bus);
            }
        }

        public void ConfigureDefaults(
            string name,
            int busIndex,
            string modeName,
            string standardName,
            int formatBits,
            int rateHz,
            bool mck,
            bool dmaOn,
            string dmaModeName,
            uint bufferAddr,
            int bufferFrames,
            bool autoStart)
        {
            lock (sync)
            {
                controllerName = string.IsNullOrWhiteSpace(name) ? "I2S3-Audio" : name.Replace(",", "_").Replace("|", "_");
                bus = (busIndex == 2) ? 2 : 3;
                mode = string.IsNullOrWhiteSpace(modeName) ? "master_tx" : modeName;
                standard = string.IsNullOrWhiteSpace(standardName) ? "philips" : standardName;
                dataFormat = (formatBits == 16 || formatBits == 17 || formatBits == 24 || formatBits == 32) ? formatBits : 16;
                sampleRate = Math.Max(8000, Math.Min(96000, rateHz));
                mckEnabled = mck;
                dmaEnabled = dmaOn;
                dmaMode = (dmaModeName == "normal") ? "normal" : "circular";
                dmaBufferAddress = bufferAddr;
                dmaBufferFrames = Math.Max(16, Math.Min(4096, bufferFrames & ~1));
                streaming = autoStart;
                dmaCurrentHalf = 0;
                AppendEvent(autoStart ? "START" : "CONFIG", 0, $"{sampleRate}Hz_{mode}");
            }
        }

        public string StartStream()
        {
            lock (sync)
            {
                streaming = true;
                AppendEvent("START", 0, $"{sampleRate}Hz");
                return "I2SACT_OK";
            }
        }

        public string StopStream()
        {
            lock (sync)
            {
                streaming = false;
                AppendEvent("STOP", 0, "IDLE");
                return "I2SACT_OK";
            }
        }

        public string SetSampleRate(int rateHz)
        {
            lock (sync)
            {
                if (rateHz < 8000 || rateHz > 96000) return "I2SACT_ERR_RATE";
                sampleRate = rateHz;
                AppendEvent("RATE", 0, $"{sampleRate}Hz");
                return "I2SACT_OK";
            }
        }

        public string SetDMAEnabled(bool enabled, string modeName)
        {
            lock (sync)
            {
                dmaEnabled = enabled;
                dmaMode = (modeName == "normal") ? "normal" : "circular";
                AppendEvent("DMA_CFG", 0, enabled ? dmaMode.ToUpperInvariant() : "OFF");
                return "I2SACT_OK";
            }
        }

        /// <summary>
        /// Execute one DMA half-buffer transfer (half of dmaBufferFrames stereo frames).
        /// For RX, writes real PCM16 interleaved samples into STM32F407 SRAM at dmaBufferAddress (+ half offset).
        /// For TX, generates/streams PCM16 stereo frames and mirrors into SRAM when tone != "sram".
        /// </summary>
        public string TransferDMAHalf(bool isRx, string tone, int freqHz, int amplitudePermille)
        {
            lock (sync)
            {
                if (!streaming) return "I2SACT_ERR_STOPPED";
                if (!dmaEnabled) return "I2SACT_ERR_DMA_OFF";

                int halfFrames = Math.Max(8, dmaBufferFrames / 2);
                int halfBytes = halfFrames * 4;
                uint targetAddr = dmaBufferAddress + (uint)(dmaCurrentHalf == 0 ? 0 : halfBytes);
                short[] samples;

                if (isRx && rxFifo.Count >= halfFrames * 2)
                {
                    samples = new short[halfFrames * 2];
                    for (int i = 0; i < samples.Length; i++) samples[i] = rxFifo.Dequeue();
                }
                else if (!isRx && tone == "sram" && IsValidSramRange(targetAddr, halfBytes))
                {
                    var raw = machine.SystemBus.ReadBytes(targetAddr, halfBytes);
                    samples = DecodeLE16(raw);
                }
                else
                {
                    samples = GenerateTone(tone, freqHz, halfFrames, amplitudePermille);
                }

                if (IsValidSramRange(targetAddr, halfBytes))
                {
                    if (isRx || tone != "sram")
                    {
                        var bytes = EncodeLE16(samples);
                        machine.SystemBus.WriteBytes(bytes, targetAddr);
                    }
                }

                if (isRx)
                {
                    rxFrames += halfFrames;
                }
                else
                {
                    txFrames += halfFrames;
                    EnqueueTxFifo(samples);
                }
                UpdateMetersAndPreview(samples);

                bool wasFirstHalf = (dmaCurrentHalf == 0);
                if (wasFirstHalf)
                {
                    dmaHalfCount++;
                    dmaCurrentHalf = 1;
                    AppendEvent("DMA_HT", halfFrames, $"0x{targetAddr:X8}");
                }
                else
                {
                    dmaCompleteCount++;
                    dmaCurrentHalf = 0;
                    AppendEvent("DMA_TC", halfFrames, $"0x{targetAddr:X8}");
                    if (dmaMode == "normal")
                    {
                        streaming = false;
                        AppendEvent("STOP", 0, "NORMAL_DONE");
                    }
                }
                return "I2SACT_OK";
            }
        }

        public string PushTxTone(string tone, int freqHz, int frames, int amplitudePermille)
        {
            lock (sync)
            {
                int safeFrames = Math.Max(1, Math.Min(4096, frames));
                var samples = GenerateTone(tone, freqHz, safeFrames, amplitudePermille);
                txFrames += safeFrames;
                EnqueueTxFifo(samples);
                UpdateMetersAndPreview(samples);
                AppendEvent("TX_TONE", safeFrames, $"{tone}_{freqHz}Hz");
                return "I2SACT_OK";
            }
        }

        public string InjectRxSamples(string hexSamples)
        {
            lock (sync)
            {
                var bytes = ParseHex(hexSamples);
                if (bytes == null || bytes.Length < 4 || (bytes.Length % 4) != 0)
                {
                    return "I2SACT_ERR_HEX";
                }
                var samples = DecodeLE16(bytes);
                int frames = samples.Length / 2;
                FeedExternalRxSamples(samples);
                if (dmaEnabled && IsValidSramRange(dmaBufferAddress, Math.Min(bytes.Length, dmaBufferFrames * 4)))
                {
                    int writeLen = Math.Min(bytes.Length, dmaBufferFrames * 4);
                    var slice = new byte[writeLen];
                    Array.Copy(bytes, 0, slice, 0, writeLen);
                    machine.SystemBus.WriteBytes(slice, dmaBufferAddress);
                }
                AppendEvent("RX_INJECT", frames, $"{bytes.Length}B");
                return "I2SACT_OK";
            }
        }

        public string InjectFault(string faultType)
        {
            lock (sync)
            {
                if (faultType == "underrun")
                {
                    underrunCount++;
                    AppendEvent("UDR", 0, "TX_UNDERRUN");
                    return "I2SACT_OK";
                }
                if (faultType == "overrun")
                {
                    overrunCount++;
                    AppendEvent("OVR", 0, "RX_OVERRUN");
                    return "I2SACT_OK";
                }
                return "I2SACT_ERR_FAULT";
            }
        }

        public void ClearLog()
        {
            lock (sync)
            {
                eventLog.Clear();
            }
        }

        /// <summary>
        /// Public C# hook for Phase 6 audio peripherals (INMP441 / WM8978) to feed RX PCM16 stereo frames.
        /// </summary>
        public void FeedExternalRxSamples(short[] interleavedStereo)
        {
            if (interleavedStereo == null || interleavedStereo.Length < 2) return;
            lock (sync)
            {
                int frames = interleavedStereo.Length / 2;
                foreach (var s in interleavedStereo)
                {
                    if (rxFifo.Count >= 16384)
                    {
                        overrunCount++;
                        rxFifo.Dequeue();
                    }
                    rxFifo.Enqueue(s);
                }
                rxFrames += frames;
                UpdateMetersAndPreview(interleavedStereo);
            }
        }

        /// <summary>
        /// Public C# hook for Phase 6 audio peripherals (WM8978 / Spectrum Analyzer) to drain TX PCM16 stereo frames.
        /// </summary>
        public short[] DrainExternalTxSamples(int maxFrames)
        {
            lock (sync)
            {
                int availFrames = txFifo.Count / 2;
                int takeFrames = Math.Min(Math.Max(0, maxFrames), availFrames);
                var result = new short[takeFrames * 2];
                for (int i = 0; i < result.Length; i++) result[i] = txFifo.Dequeue();
                return result;
            }
        }

        // 频谱仪只观察接收缓冲区最新一段，不能提前取走 DMA 将要读取的数据。
        public short[] ReadSpectrumSamples(int maxFrames)
        {
            lock (sync)
            {
                if (mode != "master_rx" && mode != "slave_rx") return DrainExternalTxSamples(maxFrames);
                var all = rxFifo.ToArray();
                var count = Math.Min(Math.Max(0, maxFrames), all.Length / 2) * 2;
                var samples = new short[count];
                Array.Copy(all, all.Length - count, samples, 0, count);
                return samples;
            }
        }

        public int GetSampleRate()
        {
            lock (sync) { return sampleRate; }
        }

        public bool IsStreaming()
        {
            lock (sync) { return streaming; }
        }

        public string Snapshot()
        {
            lock (sync)
            {
                ushort cfgr = EncodeI2SCFGR();
                ushort pr = EncodeI2SPR();
                var header = string.Join(",",
                    controllerName,
                    bus,
                    mode,
                    standard,
                    dataFormat,
                    sampleRate,
                    mckEnabled ? 1 : 0,
                    streaming ? 1 : 0,
                    dmaEnabled ? 1 : 0,
                    dmaMode,
                    dmaBufferAddress.ToString("X8"),
                    dmaBufferFrames,
                    dmaCurrentHalf,
                    cfgr.ToString("X4"),
                    pr.ToString("X4"),
                    txFrames,
                    rxFrames,
                    dmaHalfCount,
                    dmaCompleteCount,
                    underrunCount,
                    overrunCount,
                    peakLeft,
                    peakRight,
                    rmsLeft,
                    rmsRight
                );

                var previewSb = new StringBuilder();
                for (int i = 0; i < previewSamples.Count; i++)
                {
                    if (i > 0) previewSb.Append(';');
                    previewSb.Append(previewSamples[i].left).Append(':').Append(previewSamples[i].right);
                }
                string previewText = previewSb.Length > 0 ? previewSb.ToString() : "-";

                var evSb = new StringBuilder();
                for (int i = 0; i < eventLog.Count; i++)
                {
                    if (i > 0) evSb.Append(';');
                    var e = eventLog[i];
                    evSb.Append(e.seq).Append(',').Append(e.type).Append(',').Append(e.frames).Append(',').Append(e.detail);
                }
                string evText = evSb.Length > 0 ? evSb.ToString() : "-";

                return $"I2S_{header}|{previewText}|{evText}";
            }
        }

        private ushort EncodeI2SCFGR()
        {
            ushort reg = 1 << 11; // I2SMOD = 1
            if (streaming) reg |= (1 << 10); // I2SE
            ushort cfgBits = 2;
            if (mode == "slave_tx") cfgBits = 0;
            else if (mode == "slave_rx") cfgBits = 1;
            else if (mode == "master_rx") cfgBits = 3;
            reg |= (ushort)(cfgBits << 8);

            ushort stdBits = 0;
            if (standard == "msb") stdBits = 1;
            else if (standard == "lsb") stdBits = 2;
            else if (standard == "pcm_short") stdBits = 3;
            else if (standard == "pcm_long") { stdBits = 3; reg |= (1 << 7); }
            reg |= (ushort)(stdBits << 4);

            if (dataFormat == 17) reg |= 1;
            else if (dataFormat == 24) reg |= (1 << 1) | 1;
            else if (dataFormat == 32) reg |= (2 << 1) | 1;
            return reg;
        }

        private ushort EncodeI2SPR()
        {
            int channelBits = (dataFormat == 16) ? 16 : 32;
            int factor = mckEnabled ? 256 : (channelBits * 2);
            int rawDiv = (int)Math.Round(86000000.0 / (factor * Math.Max(1000, sampleRate)));
            int clamped = Math.Max(4, Math.Min(511, rawDiv));
            int i2sdiv = clamped / 2;
            bool odd = (clamped % 2) != 0;
            return (ushort)((mckEnabled ? 0x0200 : 0) | (odd ? 0x0100 : 0) | (i2sdiv & 0xFF));
        }

        private short[] GenerateTone(string tone, int freqHz, int frames, int amplitudePermille)
        {
            int freq = Math.Max(1, Math.Min(sampleRate / 2, freqHz));
            double amp = Math.Max(0, Math.Min(1000, amplitudePermille)) / 1000.0 * 32767.0;
            double step = (double)freq / Math.Max(1000, sampleRate);
            var samples = new short[frames * 2];
            for (int i = 0; i < frames; i++)
            {
                double p = phaseAccumulator;
                double val = 0.0;
                if (tone == "sine") val = Math.Sin(2.0 * Math.PI * p) * amp;
                else if (tone == "square") val = (p < 0.5 ? 1.0 : -1.0) * amp;
                else if (tone == "sawtooth") val = (2.0 * p - 1.0) * amp;
                else if (tone == "impulse") val = (i == 0) ? amp : 0.0;
                short s = (short)Math.Max(-32768, Math.Min(32767, (int)Math.Round(val)));
                samples[i * 2] = s;
                samples[i * 2 + 1] = s;
                phaseAccumulator = (phaseAccumulator + step) % 1.0;
            }
            return samples;
        }

        private void EnqueueTxFifo(short[] samples)
        {
            foreach (var s in samples)
            {
                if (txFifo.Count >= 16384) txFifo.Dequeue();
                txFifo.Enqueue(s);
            }
        }

        private void UpdateMetersAndPreview(short[] samples)
        {
            int frames = samples.Length / 2;
            if (frames <= 0) return;
            double sumL = 0, sumR = 0;
            int pL = 0, pR = 0;
            for (int i = 0; i < frames; i++)
            {
                int l = samples[i * 2];
                int r = samples[i * 2 + 1];
                sumL += (double)l * l;
                sumR += (double)r * r;
                int al = Math.Abs(l);
                int ar = Math.Abs(r);
                if (al > pL) pL = al;
                if (ar > pR) pR = ar;
            }
            peakLeft = pL;
            peakRight = pR;
            rmsLeft = (int)Math.Round(Math.Sqrt(sumL / frames));
            rmsRight = (int)Math.Round(Math.Sqrt(sumR / frames));

            previewSamples.Clear();
            int stride = Math.Max(1, frames / 32);
            for (int i = 0; i < frames && previewSamples.Count < 32; i += stride)
            {
                previewSamples.Add((samples[i * 2], samples[i * 2 + 1]));
            }
        }

        private void AppendEvent(string type, int frames, string detail)
        {
            eventSeq++;
            string clean = (detail ?? "-").Replace(",", "_").Replace(";", "_").Replace("|", "_");
            eventLog.Add((eventSeq, type, frames, clean));
            if (eventLog.Count > 64) eventLog.RemoveAt(0);
        }

        private static bool IsValidSramRange(uint addr, int len)
        {
            if (len <= 0) return false;
            ulong end = (ulong)addr + (ulong)len;
            return addr >= 0x20000000u && end <= 0x20020000u;
        }

        private static byte[] EncodeLE16(short[] samples)
        {
            var bytes = new byte[samples.Length * 2];
            for (int i = 0; i < samples.Length; i++)
            {
                ushort u = (ushort)samples[i];
                bytes[i * 2] = (byte)(u & 0xFF);
                bytes[i * 2 + 1] = (byte)((u >> 8) & 0xFF);
            }
            return bytes;
        }

        private static short[] DecodeLE16(byte[] bytes)
        {
            int count = bytes.Length / 2;
            var samples = new short[count];
            for (int i = 0; i < count; i++)
            {
                ushort u = (ushort)(bytes[i * 2] | (bytes[i * 2 + 1] << 8));
                samples[i] = (short)u;
            }
            return samples;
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
    }
}
