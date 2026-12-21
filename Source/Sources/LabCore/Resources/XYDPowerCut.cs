using System;
using System.IO;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    public class XYDPowerCutController : IPeripheral
    {
        private const int ShadowSize = 4096;

        private readonly IMachine machine;
        private readonly string target;
        private readonly string initialTriggerMode;
        private readonly string initialCorruptionMode;
        private readonly int initialCutPercent;
        private readonly int triggerAfterWrites;
        private readonly int delayMS;
        private readonly int nominalVoltageMV;
        private readonly int brownoutThresholdMV;
        private readonly bool autoResetMcu;

        private string triggerMode;
        private string corruptionMode;
        private int cutPercent;

        private bool powerOn;
        private bool armed;
        private int railVoltageMV;
        private int scheduledRemainingMS;
        private int writeOpsObserved;

        private long cutEvents;
        private long tornWrites;
        private long recoveriesSucceeded;
        private long recoveriesFailed;

        private int lastCutOffset;
        private int lastCutWritten;
        private int lastCutExpected;

        private readonly byte[] shadowBuffer = new byte[ShadowSize];
        private readonly byte[] baselineBuffer = new byte[ShadowSize];
        private readonly byte[] expectedBuffer = new byte[ShadowSize];
        private bool hasBaseline;
        private uint baselineCRC;
        private uint currentCRC;
        private uint expectedCRC;
        private string integrityState;

        private string boundImagePath;
        private int boundImageOffset;
        private int boundImageLength;

        private XYDNor boundNor;
        private XYDSdio boundSdio;
        private string lastCutStage = "idle";
        private int lastAffectedStart;
        private int lastAffectedLength;
        private string lastRecoveryPolicy = "none";

        public GPIO PvdAlert { get; }

        public XYDPowerCutController(
            IMachine machine,
            string target = "nor_flash",
            string triggerMode = "mid_write",
            string corruptionMode = "torn_write",
            int cutPercent = 50,
            int triggerAfterWrites = 1,
            int delayMS = 250,
            int nominalVoltageMV = 3300,
            int brownoutThresholdMV = 2700,
            bool autoResetMcu = false)
        {
            this.machine = machine;
            this.target = string.IsNullOrWhiteSpace(target) ? "nor_flash" : target;
            this.initialTriggerMode = string.IsNullOrWhiteSpace(triggerMode) ? "mid_write" : triggerMode;
            this.initialCorruptionMode = string.IsNullOrWhiteSpace(corruptionMode) ? "torn_write" : corruptionMode;
            this.initialCutPercent = Math.Max(1, Math.Min(99, cutPercent));
            this.triggerAfterWrites = Math.Max(1, Math.Min(1000, triggerAfterWrites));
            this.delayMS = Math.Max(1, Math.Min(60000, delayMS));
            this.nominalVoltageMV = Math.Max(1800, Math.Min(5500, nominalVoltageMV));
            this.brownoutThresholdMV = Math.Max(1200, Math.Min(this.nominalVoltageMV - 100, brownoutThresholdMV));
            this.autoResetMcu = autoResetMcu;

            PvdAlert = new GPIO();
            Reset();
        }

        public void Reset()
        {
            triggerMode = initialTriggerMode;
            corruptionMode = initialCorruptionMode;
            cutPercent = initialCutPercent;
            powerOn = true;
            armed = false;
            railVoltageMV = nominalVoltageMV;
            scheduledRemainingMS = 0;
            writeOpsObserved = 0;

            cutEvents = 0;
            tornWrites = 0;
            recoveriesSucceeded = 0;
            recoveriesFailed = 0;

            lastCutOffset = 0;
            lastCutWritten = 0;
            lastCutExpected = 0;

            for (var i = 0; i < ShadowSize; i++)
            {
                shadowBuffer[i] = 0xFF;
                baselineBuffer[i] = 0xFF;
                expectedBuffer[i] = 0xFF;
            }
            hasBaseline = true;
            baselineCRC = ComputeCrc32(baselineBuffer, 0, 256);
            currentCRC = baselineCRC;
            expectedCRC = baselineCRC;
            integrityState = "clean";
            boundImageOffset = 0;
            boundImageLength = 0;
            lastCutStage = "idle";
            lastAffectedStart = 0;
            lastAffectedLength = 0;
            lastRecoveryPolicy = "none";

            PvdAlert.Unset();
        }

        public void BindImage(string path)
        {
            boundImagePath = string.IsNullOrWhiteSpace(path) ? null : path;
        }

        public void AttachNor(XYDNor nor)
        {
            boundNor = nor;
        }

        public void AttachSdio(XYDSdio sdio)
        {
            boundSdio = sdio;
        }

        public string CutAtStage(string stage, int percent, string corruption)
        {
            lastCutStage = string.IsNullOrWhiteSpace(stage) ? "idle" : stage.Trim();
            cutPercent = Math.Max(1, Math.Min(99, percent));
            if (!string.IsNullOrWhiteSpace(corruption))
            {
                corruptionMode = corruption.Trim();
            }
            armed = false;
            powerOn = false;
            railVoltageMV = 0;
            cutEvents++;
            PvdAlert.Set();

            lastAffectedStart = 0;
            lastAffectedLength = 0;
            lastCutWritten = 0;

            if (target == "nor_flash" && boundNor != null)
            {
                var norRes = boundNor.InjectPowerCut(cutPercent, corruptionMode);
                // Format: NORCUT_<stage> <startHex> <length> <written>
                var trimmed = norRes.StartsWith("NORCUT_") ? norRes.Substring("NORCUT_".Length) : norRes;
                var parts = trimmed.Split(' ');
                if (parts.Length >= 4)
                {
                    int.TryParse(parts[1], System.Globalization.NumberStyles.HexNumber, null, out lastAffectedStart);
                    int.TryParse(parts[2], out lastAffectedLength);
                    int.TryParse(parts[3], out lastCutWritten);
                }
                if (lastAffectedLength > 0)
                {
                    tornWrites++;
                    integrityState = corruptionMode == "erased_tail" ? "erased_tail"
                        : corruptionMode == "bit_flip" ? "bit_flip"
                        : "torn_write";
                    lastRecoveryPolicy = "raw_nor_keep_committed";
                }
                else
                {
                    integrityState = "clean";
                    lastRecoveryPolicy = "none";
                }
            }
            else if (lastCutStage == "data_sync" || lastCutStage == "dir_update")
            {
                integrityState = corruptionMode == "fat_table_mismatch" ? "fat_mismatch" : "torn_write";
                lastRecoveryPolicy = "fatfs_strict_error";
            }
            else
            {
                integrityState = "power_off";
                lastRecoveryPolicy = "none";
            }

            return StageReport();
        }

        public string StageReport()
        {
            return string.Format(
                "PWRCUT_STAGE_{0} {1:X6} {2} {3} {4} {5}",
                lastCutStage,
                lastAffectedStart,
                lastAffectedLength,
                lastCutWritten,
                integrityState,
                lastRecoveryPolicy);
        }

        public string PowerOff()
        {
            if (powerOn)
            {
                powerOn = false;
                railVoltageMV = 0;
                cutEvents++;
                integrityState = "power_off";
                PvdAlert.Set();
            }
            return Snapshot();
        }

        public string PowerOn()
        {
            powerOn = true;
            railVoltageMV = nominalVoltageMV;
            PvdAlert.Unset();
            if (integrityState == "power_off")
            {
                integrityState = EvaluateIntegrity();
            }
            return Snapshot();
        }

        public string Arm(string mode, int percent, string corruption)
        {
            if (!string.IsNullOrWhiteSpace(mode))
            {
                triggerMode = mode;
            }
            cutPercent = Math.Max(1, Math.Min(99, percent));
            if (!string.IsNullOrWhiteSpace(corruption))
            {
                corruptionMode = corruption;
            }
            armed = true;
            scheduledRemainingMS = triggerMode == "scheduled_delay" ? delayMS : 0;
            writeOpsObserved = 0;
            return Snapshot();
        }

        public string Disarm()
        {
            armed = false;
            scheduledRemainingMS = 0;
            return Snapshot();
        }

        public string StepMS(int milliseconds)
        {
            if (milliseconds <= 0)
            {
                return Snapshot();
            }
            if (armed && powerOn && triggerMode == "scheduled_delay")
            {
                scheduledRemainingMS -= milliseconds;
                if (scheduledRemainingMS <= 0)
                {
                    scheduledRemainingMS = 0;
                    armed = false;
                    PowerOff();
                }
                else if (scheduledRemainingMS <= 20)
                {
                    railVoltageMV = Math.Max(brownoutThresholdMV - 50, nominalVoltageMV / 2);
                    PvdAlert.Set();
                }
            }
            return Snapshot();
        }

        public string SimulateMidWriteCut(int offset, int totalBytes, string payloadHex)
        {
            if (offset < 0 || totalBytes < 2 || totalBytes > ShadowSize || offset + totalBytes > ShadowSize)
            {
                return "PWRCUT_TEST_ERR range";
            }

            var payload = ParseHex(payloadHex, totalBytes);
            // Snapshot current clean baseline before starting the interrupted write.
            Buffer.BlockCopy(shadowBuffer, 0, baselineBuffer, 0, ShadowSize);
            if (!string.IsNullOrEmpty(boundImagePath) && File.Exists(boundImagePath))
            {
                try
                {
                    using (var fs = new FileStream(boundImagePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                    {
                        if (offset + totalBytes <= fs.Length)
                        {
                            fs.Seek(offset, SeekOrigin.Begin);
                            fs.Read(baselineBuffer, offset, totalBytes);
                            Buffer.BlockCopy(baselineBuffer, offset, shadowBuffer, offset, totalBytes);
                            boundImageOffset = offset;
                            boundImageLength = totalBytes;
                        }
                    }
                }
                catch
                {
                    boundImageLength = 0;
                }
            }
            hasBaseline = true;
            baselineCRC = ComputeCrc32(baselineBuffer, offset, totalBytes);

            Buffer.BlockCopy(baselineBuffer, 0, expectedBuffer, 0, ShadowSize);
            Buffer.BlockCopy(payload, 0, expectedBuffer, offset, totalBytes);
            expectedCRC = ComputeCrc32(expectedBuffer, offset, totalBytes);

            var written = Math.Max(1, Math.Min(totalBytes - 1, (totalBytes * cutPercent) / 100));
            for (var i = 0; i < written; i++)
            {
                shadowBuffer[offset + i] = payload[i];
            }

            if (corruptionMode == "erased_tail")
            {
                for (var i = written; i < totalBytes; i++)
                {
                    shadowBuffer[offset + i] = 0xFF;
                }
            }
            else if (corruptionMode == "bit_flip")
            {
                var flipIndex = offset + Math.Max(0, written - 1);
                shadowBuffer[flipIndex] ^= 0x5A;
                for (var i = written; i < totalBytes; i++)
                {
                    shadowBuffer[offset + i] = baselineBuffer[offset + i];
                }
            }
            else
            {
                // torn_write / fat_table_mismatch: remaining bytes keep baseline content.
                for (var i = written; i < totalBytes; i++)
                {
                    shadowBuffer[offset + i] = baselineBuffer[offset + i];
                }
            }

            // Persist torn slice to bound image if present.
            if (!string.IsNullOrEmpty(boundImagePath) && boundImageLength == totalBytes && File.Exists(boundImagePath))
            {
                try
                {
                    using (var fs = new FileStream(boundImagePath, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite))
                    {
                        fs.Seek(offset, SeekOrigin.Begin);
                        fs.Write(shadowBuffer, offset, totalBytes);
                        fs.Flush(true);
                    }
                }
                catch
                {
                    // Keep shadow buffer authoritative even if file write fails.
                }
            }

            lastCutOffset = offset;
            lastCutWritten = written;
            lastCutExpected = totalBytes;
            writeOpsObserved++;
            tornWrites++;
            cutEvents++;
            armed = false;
            powerOn = false;
            railVoltageMV = 0;
            PvdAlert.Set();

            currentCRC = ComputeCrc32(shadowBuffer, offset, totalBytes);
            integrityState = corruptionMode == "erased_tail" ? "erased_tail"
                : corruptionMode == "bit_flip" ? "bit_flip"
                : corruptionMode == "fat_table_mismatch" ? "fat_mismatch"
                : "torn_write";

            return string.Format(
                "PWRCUT_TEST_{0} {1} {2} {3} {4:X8} {5:X8} {6:X8} {7}",
                offset,
                written,
                totalBytes,
                cutPercent,
                baselineCRC,
                expectedCRC,
                currentCRC,
                integrityState);
        }

        public string RestoreBaseline()
        {
            if (!hasBaseline)
            {
                recoveriesFailed++;
                return "PWRCUT_RECOVER_ERR no_baseline";
            }
            powerOn = true;
            railVoltageMV = nominalVoltageMV;
            PvdAlert.Unset();

            Buffer.BlockCopy(baselineBuffer, 0, shadowBuffer, 0, ShadowSize);
            if (!string.IsNullOrEmpty(boundImagePath) && boundImageLength > 0 && File.Exists(boundImagePath))
            {
                try
                {
                    using (var fs = new FileStream(boundImagePath, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite))
                    {
                        fs.Seek(boundImageOffset, SeekOrigin.Begin);
                        fs.Write(baselineBuffer, boundImageOffset, boundImageLength);
                        fs.Flush(true);
                    }
                }
                catch
                {
                    recoveriesFailed++;
                    return "PWRCUT_RECOVER_ERR io_error";
                }
            }

            var len = lastCutExpected > 0 ? lastCutExpected : 256;
            currentCRC = ComputeCrc32(shadowBuffer, lastCutOffset, len);
            if (currentCRC == baselineCRC)
            {
                recoveriesSucceeded++;
                integrityState = "recovered";
                return string.Format("PWRCUT_RECOVER_OK {0:X8} {1}", currentCRC, recoveriesSucceeded);
            }
            recoveriesFailed++;
            return string.Format("PWRCUT_RECOVER_ERR crc_mismatch {0:X8}", currentCRC);
        }

        public string Snapshot()
        {
            return string.Format(
                "PWRCUT_{0} {1} {2} {3} {4} {5} {6} {7} {8} {9} {10} {11} {12} {13} {14} {15:X8} {16:X8} {17}",
                powerOn ? 1 : 0,
                armed ? 1 : 0,
                railVoltageMV,
                brownoutThresholdMV,
                target,
                triggerMode,
                corruptionMode,
                cutPercent,
                cutEvents,
                tornWrites,
                recoveriesSucceeded,
                recoveriesFailed,
                lastCutOffset,
                lastCutWritten,
                lastCutExpected,
                baselineCRC,
                currentCRC,
                integrityState);
        }

        public void ClearStats()
        {
            cutEvents = 0;
            tornWrites = 0;
            recoveriesSucceeded = 0;
            recoveriesFailed = 0;
            writeOpsObserved = 0;
        }

        private string EvaluateIntegrity()
        {
            if (lastCutExpected <= 0)
            {
                return "clean";
            }
            currentCRC = ComputeCrc32(shadowBuffer, lastCutOffset, lastCutExpected);
            if (currentCRC == expectedCRC || currentCRC == baselineCRC)
            {
                return "clean";
            }
            return corruptionMode == "erased_tail" ? "erased_tail"
                : corruptionMode == "bit_flip" ? "bit_flip"
                : corruptionMode == "fat_table_mismatch" ? "fat_mismatch"
                : "torn_write";
        }

        private static byte[] ParseHex(string hex, int length)
        {
            var result = new byte[length];
            var raw = string.IsNullOrWhiteSpace(hex) || hex == "-" ? string.Empty : hex.Replace(" ", "");
            var patternLen = raw.Length / 2;
            if (patternLen <= 0)
            {
                for (var i = 0; i < length; i++)
                {
                    result[i] = (byte)((i * 37 + 0xA5) & 0xFF);
                }
                return result;
            }
            var pattern = new byte[patternLen];
            for (var i = 0; i < patternLen; i++)
            {
                pattern[i] = Convert.ToByte(raw.Substring(i * 2, 2), 16);
            }
            for (var i = 0; i < length; i++)
            {
                result[i] = pattern[i % patternLen];
            }
            return result;
        }

        private static uint ComputeCrc32(byte[] data, int offset, int length)
        {
            uint crc = 0xFFFFFFFF;
            var end = Math.Min(data.Length, offset + length);
            for (var i = offset; i < end; i++)
            {
                crc ^= data[i];
                for (var b = 0; b < 8; b++)
                {
                    crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320u : (crc >> 1);
                }
            }
            return ~crc;
        }
    }
}
