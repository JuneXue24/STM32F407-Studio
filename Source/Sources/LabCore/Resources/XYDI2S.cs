using System;
using System.Collections.Generic;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Logging;
using Antmicro.Renode.Peripherals;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Renode 单独编译每个外设文件。控制器只依赖音频源接口，麦克风随后注册。
    public interface IXYDAudioSource
    {
        short[] GenerateStreamFrames(int frames, int sampleRateHz);
    }

    public class XYDI2SController : IDoubleWordPeripheral, IKnownSize
    {
        private readonly IMachine machine;
        private readonly object sync = new object();
        private readonly LimitTimer dmaTimer;

        // STM32F407 DMA1 Stream 0 (SPI3_RX / I2S3_RX) registers
        private const uint DMA1_S0CR = 0x40026010u;
        private const uint DMA1_S0NDTR = 0x40026014u;
        private const uint DMA1_S0PAR = 0x40026018u;
        private const uint DMA1_S0M0AR = 0x4002601Cu;
        private const uint DMA1_S0M1AR = 0x40026020u;
        private const uint SPI3_DR_ADDR = 0x40003C0Cu;

        // STM32F407 SPI/I2S register offsets
        private const long REG_CR1 = 0x00;
        private const long REG_CR2 = 0x04;
        private const long REG_SR = 0x08;
        private const long REG_DR = 0x0C;
        private const long REG_I2SCFGR = 0x1C;
        private const long REG_I2SPR = 0x20;

        public long Size => 0x400;
        public GPIO IRQ { get; } = new GPIO();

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

        // Firmware MMIO & real DMA/IRQ telemetry state
        private uint regCr1 = 0;
        private uint regCr2 = 0;
        private ushort? customI2spr = null;
        private bool firmwareConfigured = false;
        private bool srRxneFlag = false;
        private bool srUdrFlag = false;
        private bool srOvrFlag = false;
        private bool srChside = false;
        private bool drReadForOvrClear = false;
        private bool dmaDoubleBufferActive = false;
        private bool dmaCircularActive = true;
        private uint dmaM0Address = 0x20004000u;
        private uint dmaM1Address = 0x20004400u;
        private int dmaNdtrHalfWords = 512;
        private int mmioReads = 0;
        private int mmioWrites = 0;
        private int irqCount = 0;
        private int timerTicks = 0;

        private readonly Queue<short> rxFifo = new Queue<short>();
        private readonly Queue<short> txFifo = new Queue<short>();
        private readonly Queue<short> spectrumTap = new Queue<short>();
        private readonly List<IXYDAudioSource> linkedMics = new List<IXYDAudioSource>();
        private readonly List<(short left, short right)> previewSamples = new List<(short, short)>();
        private readonly List<(int seq, string type, int frames, string detail)> eventLog = new List<(int, string, int, string)>();
        private int eventSeq = 0;
        private double phaseAccumulator = 0.0;

        public XYDI2SController(IMachine machine)
        {
            this.machine = machine;
            dmaTimer = new LimitTimer(
                machine.ClockSource,
                1000000,
                this,
                "i2s-dma-timer",
                limit: 8000,
                direction: Direction.Ascending,
                enabled: false,
                workMode: WorkMode.Periodic,
                eventEnabled: true);
            dmaTimer.LimitReached += OnDmaTimerTick;
        }

        public void Reset()
        {
            lock (sync)
            {
                dmaTimer.Enabled = false;
                IRQ.Unset();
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
                regCr1 = 0;
                regCr2 = 0;
                customI2spr = null;
                firmwareConfigured = false;
                srRxneFlag = false;
                srUdrFlag = false;
                srOvrFlag = false;
                srChside = false;
                drReadForOvrClear = false;
                dmaDoubleBufferActive = false;
                dmaCircularActive = true;
                dmaM0Address = dmaBufferAddress;
                dmaM1Address = dmaBufferAddress + (uint)(dmaBufferFrames * 2);
                dmaNdtrHalfWords = dmaBufferFrames * 2;
                mmioReads = 0;
                mmioWrites = 0;
                irqCount = 0;
                timerTicks = 0;
                rxFifo.Clear();
                txFifo.Clear();
                spectrumTap.Clear();
                previewSamples.Clear();
                eventLog.Clear();
                eventSeq = 0;
                phaseAccumulator = 0.0;
                AppendEvent("RESET", 0, "I2S" + bus);
            }
        }

        public void RegisterMicSource(IXYDAudioSource mic)
        {
            if (mic == null) return;
            lock (sync)
            {
                if (!linkedMics.Contains(mic))
                {
                    linkedMics.Add(mic);
                }
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            lock (sync)
            {
                mmioReads++;
                switch (offset)
                {
                    case REG_CR1:
                        return regCr1;
                    case REG_CR2:
                        return regCr2;
                    case REG_SR:
                    {
                        uint sr = 0;
                        if (rxFifo.Count > 0 || srRxneFlag) sr |= 1u << 0; // RXNE
                        if (txFifo.Count < 16384) sr |= 1u << 1;           // TXE
                        if (srChside) sr |= 1u << 2;                       // CHSIDE
                        if (srUdrFlag) sr |= 1u << 3;                      // UDR
                        if (srOvrFlag) sr |= 1u << 6;                      // OVR
                        if (streaming) sr |= 1u << 7;                      // BSY

                        // STM32F407 RM0090: reading SR clears UDR; reading DR then SR clears OVR.
                        srUdrFlag = false;
                        if (drReadForOvrClear)
                        {
                            srOvrFlag = false;
                            drReadForOvrClear = false;
                        }
                        if (rxFifo.Count == 0)
                        {
                            srRxneFlag = false;
                        }
                        UpdateIrqLineLocked();
                        return sr;
                    }
                    case REG_DR:
                    {
                        drReadForOvrClear = true;
                        srChside = !srChside;
                        if (rxFifo.Count > 0)
                        {
                            ushort sample = (ushort)rxFifo.Dequeue();
                            if (rxFifo.Count == 0) srRxneFlag = false;
                            UpdateIrqLineLocked();
                            return sample;
                        }
                        srRxneFlag = false;
                        UpdateIrqLineLocked();
                        return 0u;
                    }
                    case REG_I2SCFGR:
                        return EncodeI2SCFGR();
                    case REG_I2SPR:
                        return customI2spr ?? EncodeI2SPR();
                    default:
                        return 0u;
                }
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            lock (sync)
            {
                mmioWrites++;
                switch (offset)
                {
                    case REG_CR1:
                        regCr1 = value & 0xFFFFu;
                        break;
                    case REG_CR2:
                        regCr2 = value & 0xFFu;
                        dmaEnabled = (regCr2 & 0x03u) != 0;
                        firmwareConfigured = true;
                        UpdateDmaTimerStateLocked();
                        UpdateIrqLineLocked();
                        break;
                    case REG_DR:
                    {
                        short s = (short)(value & 0xFFFFu);
                        if (txFifo.Count >= 16384) txFifo.Dequeue();
                        txFifo.Enqueue(s);
                        srChside = !srChside;
                        if (!srChside) txFrames++;
                        break;
                    }
                    case REG_I2SCFGR:
                    {
                        firmwareConfigured = true;
                        bool i2sMod = (value & (1u << 11)) != 0;
                        bool i2sEnable = (value & (1u << 10)) != 0;
                        uint cfgBits = (value >> 8) & 0x3u;
                        if (cfgBits == 0) mode = "slave_tx";
                        else if (cfgBits == 1) mode = "slave_rx";
                        else if (cfgBits == 2) mode = "master_tx";
                        else mode = "master_rx";

                        uint stdBits = (value >> 4) & 0x3u;
                        bool pcmSync = (value & (1u << 7)) != 0;
                        if (stdBits == 0) standard = "philips";
                        else if (stdBits == 1) standard = "msb";
                        else if (stdBits == 2) standard = "lsb";
                        else standard = pcmSync ? "pcm_long" : "pcm_short";

                        uint datLen = (value >> 1) & 0x3u;
                        bool chLen = (value & 1u) != 0;
                        if (datLen == 0) dataFormat = chLen ? 17 : 16;
                        else if (datLen == 1) dataFormat = 24;
                        else dataFormat = 32;

                        bool wasStreaming = streaming;
                        streaming = i2sMod && i2sEnable;
                        if (streaming && !wasStreaming)
                        {
                            dmaCurrentHalf = 0;
                            AppendEvent("FW_START", 0, $"{sampleRate}Hz_{mode}");
                        }
                        else if (!streaming && wasStreaming)
                        {
                            srRxneFlag = false;
                            AppendEvent("FW_STOP", 0, "I2SE_0");
                        }
                        UpdateDmaTimerStateLocked();
                        UpdateIrqLineLocked();
                        break;
                    }
                    case REG_I2SPR:
                    {
                        firmwareConfigured = true;
                        customI2spr = (ushort)(value & 0x03FFu);
                        mckEnabled = (value & 0x0200u) != 0;
                        int div = (int)(value & 0xFFu);
                        int odd = (int)((value >> 8) & 1u);
                        if (div >= 2)
                        {
                            int channelBits = (dataFormat == 16) ? 16 : 32;
                            int factor = mckEnabled ? 256 : (channelBits * 2);
                            double rawRate = 86000000.0 / (factor * (2.0 * div + odd));
                            sampleRate = SnapStandardSampleRate(rawRate);
                        }
                        UpdateDmaTimerStateLocked();
                        break;
                    }
                    default:
                        break;
                }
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
                dmaM0Address = dmaBufferAddress;
                dmaM1Address = dmaBufferAddress + (uint)(dmaBufferFrames * 2);
                dmaNdtrHalfWords = dmaBufferFrames * 2;
                streaming = autoStart;
                dmaCurrentHalf = 0;
                customI2spr = null;
                AppendEvent(autoStart ? "START" : "CONFIG", 0, $"{sampleRate}Hz_{mode}");
            }
        }

        public string StartStream()
        {
            lock (sync)
            {
                streaming = true;
                UpdateDmaTimerStateLocked();
                AppendEvent("START", 0, $"{sampleRate}Hz");
                return "I2SACT_OK";
            }
        }

        public string StopStream()
        {
            lock (sync)
            {
                streaming = false;
                dmaTimer.Enabled = false;
                srRxneFlag = false;
                UpdateIrqLineLocked();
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
                customI2spr = null;
                UpdateDmaTimerStateLocked();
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
                UpdateDmaTimerStateLocked();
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
                    PushSpectrumTapLocked(samples);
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
                    srUdrFlag = true;
                    AppendEvent("UDR", 0, "TX_UNDERRUN");
                    if ((regCr2 & (1u << 5)) != 0) // ERRIE
                    {
                        irqCount++;
                        UpdateIrqLineLocked();
                    }
                    return "I2SACT_OK";
                }
                if (faultType == "overrun")
                {
                    overrunCount++;
                    srOvrFlag = true;
                    AppendEvent("OVR", 0, "RX_OVERRUN");
                    if ((regCr2 & (1u << 5)) != 0) // ERRIE
                    {
                        irqCount++;
                        UpdateIrqLineLocked();
                    }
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
                        srOvrFlag = true;
                        rxFifo.Dequeue();
                    }
                    rxFifo.Enqueue(s);
                }
                rxFrames += frames;
                PushSpectrumTapLocked(interleavedStereo);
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
                int needHalfWords = Math.Max(0, maxFrames) * 2;
                short[] sourceArr = (rxFifo.Count >= needHalfWords) ? rxFifo.ToArray() : spectrumTap.ToArray();
                if (sourceArr.Length == 0) sourceArr = rxFifo.ToArray();
                var count = Math.Min(Math.Max(0, maxFrames), sourceArr.Length / 2) * 2;
                var samples = new short[count];
                Array.Copy(sourceArr, sourceArr.Length - count, samples, 0, count);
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

        public string FirmwareDiagnostics()
        {
            lock (sync)
            {
                uint s0cr = 0;
                if (firmwareConfigured)
                {
                    s0cr = SafeReadDmaWord(DMA1_S0CR);
                }
                int dmaStreamEn = ((s0cr & 1u) != 0) ? 1 : 0;
                uint sr = 0;
                if (rxFifo.Count > 0 || srRxneFlag) sr |= 1u << 0;
                if (txFifo.Count < 16384) sr |= 1u << 1;
                if (srChside) sr |= 1u << 2;
                if (srUdrFlag) sr |= 1u << 3;
                if (srOvrFlag) sr |= 1u << 6;
                if (streaming) sr |= 1u << 7;

                return string.Format(
                    "I2SFW_{0},{1},{2:X4},{3:X4},{4:X4},{5:X4},{6},{7},{8},{9:X8},{10:X8},{11},{12},{13},{14},{15},{16},{17},{18}",
                    mmioReads,
                    mmioWrites,
                    EncodeI2SCFGR(),
                    customI2spr ?? EncodeI2SPR(),
                    regCr2 & 0xFFFFu,
                    sr & 0xFFFFu,
                    dmaStreamEn,
                    dmaDoubleBufferActive ? 1 : 0,
                    dmaCircularActive ? 1 : 0,
                    dmaM0Address,
                    dmaM1Address,
                    dmaNdtrHalfWords,
                    dmaHalfCount,
                    dmaCompleteCount,
                    irqCount,
                    underrunCount,
                    overrunCount,
                    timerTicks,
                    streaming ? 1 : 0);
            }
        }

        public string Snapshot()
        {
            lock (sync)
            {
                ushort cfgr = EncodeI2SCFGR();
                ushort pr = customI2spr ?? EncodeI2SPR();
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

        private void OnDmaTimerTick()
        {
            lock (sync)
            {
                if (!firmwareConfigured || !streaming || (regCr2 & 0x03u) == 0)
                {
                    dmaTimer.Enabled = false;
                    return;
                }

                uint s0cr = SafeReadDmaWord(DMA1_S0CR);
                uint s0ndtr = SafeReadDmaWord(DMA1_S0NDTR);
                uint s0par = SafeReadDmaWord(DMA1_S0PAR);
                uint s0m0ar = SafeReadDmaWord(DMA1_S0M0AR);
                uint s0m1ar = SafeReadDmaWord(DMA1_S0M1AR);

                bool isRxMode = (mode == "master_rx" || mode == "slave_rx");
                bool rxDmaEn = (regCr2 & 0x01u) != 0;
                bool txDmaEn = (regCr2 & 0x02u) != 0;

                if (isRxMode && rxDmaEn)
                {
                    if ((s0cr & 1u) == 0)
                    {
                        // Firmware disabled DMA1 Stream0: do not write SRAM autonomously.
                        dmaTimer.Enabled = false;
                        return;
                    }

                    bool validDma = (s0par == SPI3_DR_ADDR && s0ndtr >= 32 && s0ndtr <= 8192);
                    bool dbm = validDma && ((s0cr & (1u << 18)) != 0);
                    bool circ = validDma ? ((s0cr & (1u << 8)) != 0) : (dmaMode == "circular");
                    dmaDoubleBufferActive = dbm;
                    dmaCircularActive = circ || dbm;

                    int transferFrames;
                    uint targetAddr;
                    if (validDma && dbm)
                    {
                        dmaM0Address = s0m0ar;
                        dmaM1Address = s0m1ar;
                        dmaNdtrHalfWords = (int)s0ndtr;
                        dmaBufferAddress = s0m0ar;
                        transferFrames = Math.Max(16, Math.Min(2048, (int)(s0ndtr / 2)));
                        dmaBufferFrames = transferFrames * 2;
                        targetAddr = (dmaCurrentHalf == 0) ? s0m0ar : s0m1ar;
                    }
                    else if (validDma)
                    {
                        dmaM0Address = s0m0ar;
                        dmaM1Address = s0m0ar + (uint)((s0ndtr / 2) * 2);
                        dmaNdtrHalfWords = (int)s0ndtr;
                        dmaBufferAddress = s0m0ar;
                        transferFrames = Math.Max(16, Math.Min(2048, (int)(s0ndtr / 4)));
                        dmaBufferFrames = transferFrames * 2;
                        targetAddr = s0m0ar + (uint)(dmaCurrentHalf == 0 ? 0 : transferFrames * 4);
                    }
                    else
                    {
                        transferFrames = Math.Max(16, dmaBufferFrames / 2);
                        targetAddr = dmaBufferAddress + (uint)(dmaCurrentHalf == 0 ? 0 : transferFrames * 4);
                    }

                    short[] samples = PullRxFramesLocked(transferFrames);
                    int byteLen = samples.Length * 2;
                    if (IsValidSramRange(targetAddr, byteLen))
                    {
                        machine.SystemBus.WriteBytes(EncodeLE16(samples), targetAddr);
                    }

                    timerTicks++;
                    rxFrames += transferFrames;
                    PushSpectrumTapLocked(samples);
                    UpdateMetersAndPreview(samples);

                    if (dmaCurrentHalf == 0)
                    {
                        dmaHalfCount++;
                        dmaCurrentHalf = 1;
                        AppendEvent("DMA_HT", transferFrames, $"0x{targetAddr:X8}");
                    }
                    else
                    {
                        dmaCompleteCount++;
                        dmaCurrentHalf = 0;
                        AppendEvent("DMA_TC", transferFrames, $"0x{targetAddr:X8}");
                        if (!dmaCircularActive)
                        {
                            streaming = false;
                            dmaTimer.Enabled = false;
                            AppendEvent("STOP", 0, "NORMAL_DONE");
                        }
                    }

                    srRxneFlag = true;
                    if ((regCr2 & (1u << 6)) != 0) // RXNEIE
                    {
                        irqCount++;
                    }
                    UpdateIrqLineLocked();
                }
                else if (!isRxMode && txDmaEn)
                {
                    if (txFifo.Count == 0)
                    {
                        underrunCount++;
                        srUdrFlag = true;
                        AppendEvent("UDR", 0, "TX_EMPTY");
                        if ((regCr2 & (1u << 5)) != 0)
                        {
                            irqCount++;
                        }
                        UpdateIrqLineLocked();
                    }
                }
            }
        }

        private short[] PullRxFramesLocked(int frames)
        {
            int needHalfWords = frames * 2;
            if (rxFifo.Count >= needHalfWords)
            {
                var fromFifo = new short[needHalfWords];
                for (int i = 0; i < needHalfWords; i++) fromFifo[i] = rxFifo.Dequeue();
                return fromFifo;
            }

            if (linkedMics.Count > 0)
            {
                var mixed = new int[needHalfWords];
                foreach (var mic in linkedMics)
                {
                    var micSamples = mic.GenerateStreamFrames(frames, sampleRate);
                    if (micSamples == null) continue;
                    int len = Math.Min(mixed.Length, micSamples.Length);
                    for (int i = 0; i < len; i++)
                    {
                        mixed[i] += micSamples[i];
                    }
                }
                var outSamples = new short[needHalfWords];
                for (int i = 0; i < needHalfWords; i++)
                {
                    int v = mixed[i];
                    if (v > 32767) v = 32767;
                    else if (v < -32768) v = -32768;
                    outSamples[i] = (short)v;
                }
                return outSamples;
            }

            return new short[needHalfWords];
        }

        private void UpdateDmaTimerStateLocked()
        {
            bool shouldRun = firmwareConfigured && streaming && ((regCr2 & 0x03u) != 0);
            if (!shouldRun)
            {
                dmaTimer.Enabled = false;
                return;
            }

            int framesPerTick = Math.Max(16, dmaBufferFrames / 2);
            uint s0par = SafeReadDmaWord(DMA1_S0PAR);
            uint s0ndtr = SafeReadDmaWord(DMA1_S0NDTR);
            uint s0cr = SafeReadDmaWord(DMA1_S0CR);
            if (s0par == SPI3_DR_ADDR && s0ndtr >= 32 && s0ndtr <= 8192)
            {
                bool dbm = (s0cr & (1u << 18)) != 0;
                // 固件启动后即可读取缓冲配置，无需等首个半缓冲回调。
                dmaDoubleBufferActive = dbm;
                dmaCircularActive = dbm || (s0cr & (1u << 8)) != 0;
                dmaM0Address = SafeReadDmaWord(DMA1_S0M0AR);
                dmaM1Address = dbm ? SafeReadDmaWord(DMA1_S0M1AR) : dmaM0Address + (s0ndtr / 2) * 2;
                dmaNdtrHalfWords = (int)s0ndtr;
                framesPerTick = dbm ? (int)(s0ndtr / 2) : Math.Max(16, (int)(s0ndtr / 4));
            }

            // Virtual-time half-buffer period in microseconds (e.g. 256 frames @ 16 kHz = 16000 us)
            ulong periodUs = (ulong)Math.Max(1000, Math.Min(100000, (long)framesPerTick * 1000000L / Math.Max(8000, sampleRate)));
            dmaTimer.Limit = periodUs;
            dmaTimer.Value = 0;
            dmaTimer.Enabled = true;
        }

        private void UpdateIrqLineLocked()
        {
            bool rxneIrq = ((regCr2 & (1u << 6)) != 0) && (rxFifo.Count > 0 || srRxneFlag);
            bool errIrq = ((regCr2 & (1u << 5)) != 0) && (srUdrFlag || srOvrFlag);
            IRQ.Set(rxneIrq || errIrq);
        }

        private uint SafeReadDmaWord(uint address)
        {
            try
            {
                return machine.SystemBus.ReadDoubleWord(address);
            }
            catch
            {
                return 0u;
            }
        }

        private void PushSpectrumTapLocked(short[] interleavedStereo)
        {
            if (interleavedStereo == null) return;
            foreach (var s in interleavedStereo)
            {
                if (spectrumTap.Count >= 8192) spectrumTap.Dequeue();
                spectrumTap.Enqueue(s);
            }
        }

        private static int SnapStandardSampleRate(double rawRate)
        {
            int[] standards = { 8000, 16000, 22050, 32000, 44100, 48000, 96000 };
            foreach (int std in standards)
            {
                if (Math.Abs(rawRate - std) / std <= 0.03) return std;
            }
            return Math.Max(8000, Math.Min(96000, (int)Math.Round(rawRate)));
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
