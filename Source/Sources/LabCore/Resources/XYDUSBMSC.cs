using System;
using System.IO;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    /// <summary>
    /// Virtual USB Full-Speed Mass Storage Class (MSC, Bulk-Only Transport / SCSI Transparent)
    /// flash drive attached to STM32F407 OTG_FS (J7 PA11/PA12) in USB Host mode.
    /// </summary>
    public sealed class XYDUSBFlashDrive : IPeripheral, IDisposable
    {
        private const uint CbwSignature = 0x43425355u; // "USBC"
        private const uint CswSignature = 0x53425355u; // "USBS"
        private const int SectorSize = 512;

        private readonly string vendor;
        private readonly string product;
        private readonly string serial;
        private readonly int vid;
        private readonly int pid;
        private readonly bool initialAttached;
        private readonly bool initialWriteProtect;

        private FileStream stream;
        private string imagePath;
        private long capacityBytes;
        private long sectorCount;

        private bool attached;
        private string hostState = "detached";
        private int usbAddress;
        private int configurationValue;
        private bool writeProtect;

        private long readSectors;
        private long writeSectors;
        private long cbwCount;
        private long cswFailed;
        private int lastOpcode;
        private long lastLba;
        private byte senseKey;
        private byte asc;
        private byte ascq;
        private long enumerationCount;

        public XYDUSBFlashDrive(
            string vendor = "XYDLAB",
            string product = "STM32F4-MSC",
            string serial = "40701630",
            int vid = 0x0483,
            int pid = 0x5720,
            bool initialAttached = true,
            bool writeProtect = false)
        {
            this.vendor = string.IsNullOrWhiteSpace(vendor) ? "XYDLAB" : vendor;
            this.product = string.IsNullOrWhiteSpace(product) ? "STM32F4-MSC" : product;
            this.serial = string.IsNullOrWhiteSpace(serial) ? "40701630" : serial;
            this.vid = vid & 0xFFFF;
            this.pid = pid & 0xFFFF;
            this.initialAttached = initialAttached;
            this.initialWriteProtect = writeProtect;
            this.attached = initialAttached;
            this.writeProtect = writeProtect;
            this.hostState = initialAttached ? "attached" : "detached";
        }

        public void Dispose()
        {
            stream?.Dispose();
            stream = null;
        }

        public void Reset()
        {
            attached = initialAttached;
            writeProtect = initialWriteProtect;
            usbAddress = 0;
            configurationValue = 0;
            hostState = attached ? "attached" : "detached";
            readSectors = 0;
            writeSectors = 0;
            cbwCount = 0;
            cswFailed = 0;
            lastOpcode = 0;
            lastLba = 0;
            senseKey = 0;
            asc = 0;
            ascq = 0;
            enumerationCount = 0;
        }

        public void ClearStats()
        {
            readSectors = 0;
            writeSectors = 0;
            cbwCount = 0;
            cswFailed = 0;
            lastOpcode = 0;
            lastLba = 0;
        }

        public void UseFile(string path, long sizeBytes)
        {
            stream?.Dispose();
            stream = null;
            imagePath = path;
            if (!string.IsNullOrEmpty(path) && File.Exists(path))
            {
                stream = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite);
                capacityBytes = sizeBytes > 0 ? sizeBytes : stream.Length;
                if (stream.Length < capacityBytes)
                {
                    stream.SetLength(capacityBytes);
                }
                sectorCount = capacityBytes / SectorSize;
            }
            else
            {
                capacityBytes = Math.Max(0, sizeBytes);
                sectorCount = capacityBytes / SectorSize;
            }
        }

        public void SetAttached(bool isAttached)
        {
            attached = isAttached;
            if (!attached)
            {
                usbAddress = 0;
                configurationValue = 0;
                hostState = "detached";
                SetSense(0x02, 0x3A, 0x00); // Not Ready - Medium not present
            }
            else if (hostState == "detached")
            {
                hostState = "attached";
                ClearSense();
            }
        }

        public void SetWriteProtect(bool enabled)
        {
            writeProtect = enabled;
        }

        public string Enumerate()
        {
            if (!attached)
            {
                hostState = "detached";
                SetSense(0x02, 0x3A, 0x00);
                return Snapshot();
            }
            usbAddress = 1;
            configurationValue = 1;
            hostState = "mscReady";
            enumerationCount++;
            ClearSense();
            return Snapshot();
        }

        public string ReadSector(long lba)
        {
            if (stream == null || lba < 0 || lba >= sectorCount)
            {
                return "HEX_";
            }
            var buf = new byte[SectorSize];
            stream.Seek(lba * SectorSize, SeekOrigin.Begin);
            int got = stream.Read(buf, 0, SectorSize);
            if (got < SectorSize)
            {
                Array.Clear(buf, got, SectorSize - got);
            }
            return "HEX_" + Convert.ToHexString(buf);
        }

        public void WriteSector(long lba, string hex)
        {
            if (stream == null || writeProtect || lba < 0 || lba >= sectorCount)
            {
                return;
            }
            var data = FromHex(hex);
            if (data.Length == 0)
            {
                return;
            }
            var buf = new byte[SectorSize];
            int copyLen = Math.Min(SectorSize, data.Length);
            Array.Copy(data, 0, buf, 0, copyLen);
            stream.Seek(lba * SectorSize, SeekOrigin.Begin);
            stream.Write(buf, 0, SectorSize);
            stream.Flush();
        }

        /// <summary>
        /// Processes a 31-byte USB MSC Bulk-Only Transport CBW and optional OUT payload.
        /// Returns "USBMSC_RES_<cswHex>|<dataInHex>".
        /// </summary>
        public string SubmitCBW(string cbwHex, string dataOutHex)
        {
            var cbw = FromHex(cbwHex);
            var dataOut = FromHex(dataOutHex);
            if (cbw.Length != 31)
            {
                cswFailed++;
                var errCsw = BuildCSW(0, 0, 2);
                return "USBMSC_RES_" + Convert.ToHexString(errCsw) + "|";
            }
            uint sig = ReadU32LE(cbw, 0);
            uint tag = ReadU32LE(cbw, 4);
            uint transferLen = ReadU32LE(cbw, 8);
            byte lun = (byte)(cbw[13] & 0x0F);
            byte cbLen = (byte)(cbw[14] & 0x1F);

            if (sig != CbwSignature || lun != 0 || cbLen == 0 || cbLen > 16)
            {
                cswFailed++;
                var errCsw = BuildCSW(tag, transferLen, 2);
                return "USBMSC_RES_" + Convert.ToHexString(errCsw) + "|";
            }

            cbwCount++;
            byte opcode = cbw[15];
            lastOpcode = opcode;

            if (!attached || hostState == "detached")
            {
                SetSense(0x02, 0x3A, 0x00); // Not Ready - Medium not present
                cswFailed++;
                var csw = BuildCSW(tag, transferLen, 1);
                return "USBMSC_RES_" + Convert.ToHexString(csw) + "|";
            }

            if (hostState != "mscReady")
            {
                usbAddress = 1;
                configurationValue = 1;
                hostState = "mscReady";
            }

            byte[] dataIn = Array.Empty<byte>();
            byte status = 0;
            uint residue = 0;

            switch (opcode)
            {
                case 0x00: // TEST UNIT READY
                    if (stream == null || sectorCount <= 0)
                    {
                        SetSense(0x02, 0x3A, 0x00);
                        status = 1;
                    }
                    else
                    {
                        ClearSense();
                    }
                    break;

                case 0x03: // REQUEST SENSE
                    {
                        var sense = new byte[18];
                        sense[0] = 0x70; // Fixed format, current error
                        sense[2] = senseKey;
                        sense[7] = 10;   // Additional sense length
                        sense[12] = asc;
                        sense[13] = ascq;
                        int take = (int)Math.Min(transferLen == 0 ? 18u : transferLen, (uint)sense.Length);
                        dataIn = new byte[take];
                        Array.Copy(sense, 0, dataIn, 0, take);
                        residue = transferLen > (uint)take ? transferLen - (uint)take : 0u;
                        ClearSense();
                        break;
                    }

                case 0x12: // INQUIRY
                    {
                        var inq = new byte[36];
                        inq[0] = 0x00; // Direct-access block device
                        inq[1] = 0x80; // Removable media (RMB=1)
                        inq[2] = 0x04; // SPC-2
                        inq[3] = 0x02; // Response data format
                        inq[4] = 31;   // Additional length
                        WriteAsciiPadded(inq, 8, vendor, 8);
                        WriteAsciiPadded(inq, 16, product, 16);
                        WriteAsciiPadded(inq, 32, "1.00", 4);
                        int take = (int)Math.Min(transferLen == 0 ? 36u : transferLen, (uint)inq.Length);
                        dataIn = new byte[take];
                        Array.Copy(inq, 0, dataIn, 0, take);
                        residue = transferLen > (uint)take ? transferLen - (uint)take : 0u;
                        ClearSense();
                        break;
                    }

                case 0x1A: // MODE SENSE (6)
                    {
                        var mode = new byte[4];
                        mode[0] = 0x03; // Mode data length
                        mode[1] = 0x00; // Medium type
                        mode[2] = writeProtect ? (byte)0x80 : (byte)0x00; // Device-specific parameter (WP bit)
                        mode[3] = 0x00; // Block descriptor length
                        int take = (int)Math.Min(transferLen == 0 ? 4u : transferLen, (uint)mode.Length);
                        dataIn = new byte[take];
                        Array.Copy(mode, 0, dataIn, 0, take);
                        residue = transferLen > (uint)take ? transferLen - (uint)take : 0u;
                        ClearSense();
                        break;
                    }

                case 0x1E: // PREVENT ALLOW MEDIUM REMOVAL
                case 0x35: // SYNCHRONIZE CACHE (10)
                    stream?.Flush();
                    ClearSense();
                    break;

                case 0x25: // READ CAPACITY (10)
                    {
                        if (stream == null || sectorCount <= 0)
                        {
                            SetSense(0x02, 0x3A, 0x00);
                            status = 1;
                            residue = transferLen;
                            break;
                        }
                        uint lastBlock = (uint)Math.Min((ulong)(sectorCount - 1), (ulong)uint.MaxValue);
                        var cap = new byte[8];
                        WriteU32BE(cap, 0, lastBlock);
                        WriteU32BE(cap, 4, (uint)SectorSize);
                        int take = (int)Math.Min(transferLen == 0 ? 8u : transferLen, 8u);
                        dataIn = new byte[take];
                        Array.Copy(cap, 0, dataIn, 0, take);
                        residue = transferLen > (uint)take ? transferLen - (uint)take : 0u;
                        ClearSense();
                        break;
                    }

                case 0x28: // READ (10)
                    {
                        uint lba = ReadU32BE(cbw, 17);
                        ushort blocks = ReadU16BE(cbw, 22);
                        lastLba = lba;
                        if (stream == null || (long)lba + blocks > sectorCount)
                        {
                            SetSense(0x05, 0x21, 0x00); // Illegal Request - LBA out of range
                            status = 1;
                            residue = transferLen;
                            break;
                        }
                        int bytesToRead = blocks * SectorSize;
                        dataIn = new byte[bytesToRead];
                        if (bytesToRead > 0)
                        {
                            stream.Seek((long)lba * SectorSize, SeekOrigin.Begin);
                            int got = stream.Read(dataIn, 0, bytesToRead);
                            if (got < bytesToRead)
                            {
                                Array.Clear(dataIn, got, bytesToRead - got);
                            }
                            readSectors += blocks;
                        }
                        residue = transferLen > (uint)bytesToRead ? transferLen - (uint)bytesToRead : 0u;
                        ClearSense();
                        break;
                    }

                case 0x2A: // WRITE (10)
                    {
                        uint lba = ReadU32BE(cbw, 17);
                        ushort blocks = ReadU16BE(cbw, 22);
                        lastLba = lba;
                        if (writeProtect)
                        {
                            SetSense(0x07, 0x27, 0x00); // Data Protect - Write Protected
                            status = 1;
                            residue = transferLen;
                            break;
                        }
                        if (stream == null || (long)lba + blocks > sectorCount)
                        {
                            SetSense(0x05, 0x21, 0x00); // Illegal Request - LBA out of range
                            status = 1;
                            residue = transferLen;
                            break;
                        }
                        int expectedBytes = blocks * SectorSize;
                        if (dataOut.Length < expectedBytes)
                        {
                            SetSense(0x05, 0x24, 0x00); // Invalid field in CDB / short data
                            status = 1;
                            residue = (uint)(expectedBytes - dataOut.Length);
                            break;
                        }
                        if (expectedBytes > 0)
                        {
                            stream.Seek((long)lba * SectorSize, SeekOrigin.Begin);
                            stream.Write(dataOut, 0, expectedBytes);
                            stream.Flush();
                            writeSectors += blocks;
                        }
                        residue = transferLen > (uint)expectedBytes ? transferLen - (uint)expectedBytes : 0u;
                        ClearSense();
                        break;
                    }

                default:
                    SetSense(0x05, 0x20, 0x00); // Illegal Request - Invalid command operation code
                    status = 1;
                    residue = transferLen;
                    break;
            }

            if (status != 0)
            {
                cswFailed++;
            }
            var responseCsw = BuildCSW(tag, residue, status);
            string inHex = dataIn.Length > 0 ? Convert.ToHexString(dataIn) : string.Empty;
            return "USBMSC_RES_" + Convert.ToHexString(responseCsw) + "|" + inHex;
        }

        public string Snapshot()
        {
            return string.Format(
                "USBMSC_{0} {1} {2} {3} {4:X4} {5:X4} {6} {7} {8} {9} {10} {11} {12} {13:X2} {14} {15:X2} {16:X2} {17}",
                attached ? 1 : 0,
                hostState,
                usbAddress,
                configurationValue,
                vid,
                pid,
                capacityBytes,
                sectorCount,
                writeProtect ? 1 : 0,
                readSectors,
                writeSectors,
                cbwCount,
                cswFailed,
                lastOpcode,
                lastLba,
                senseKey,
                asc,
                enumerationCount);
        }

        private void SetSense(byte key, byte additionalSenseCode, byte additionalSenseQualifier)
        {
            senseKey = key;
            asc = additionalSenseCode;
            ascq = additionalSenseQualifier;
        }

        private void ClearSense()
        {
            senseKey = 0;
            asc = 0;
            ascq = 0;
        }

        private static byte[] BuildCSW(uint tag, uint residue, byte status)
        {
            var csw = new byte[13];
            WriteU32LE(csw, 0, CswSignature);
            WriteU32LE(csw, 4, tag);
            WriteU32LE(csw, 8, residue);
            csw[12] = status;
            return csw;
        }

        private static uint ReadU32LE(byte[] b, int o) =>
            (uint)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24));

        private static uint ReadU32BE(byte[] b, int o) =>
            (uint)((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]);

        private static ushort ReadU16BE(byte[] b, int o) =>
            (ushort)((b[o] << 8) | b[o + 1]);

        private static void WriteU32LE(byte[] b, int o, uint v)
        {
            b[o] = (byte)(v & 0xFF);
            b[o + 1] = (byte)((v >> 8) & 0xFF);
            b[o + 2] = (byte)((v >> 16) & 0xFF);
            b[o + 3] = (byte)((v >> 24) & 0xFF);
        }

        private static void WriteU32BE(byte[] b, int o, uint v)
        {
            b[o] = (byte)((v >> 24) & 0xFF);
            b[o + 1] = (byte)((v >> 16) & 0xFF);
            b[o + 2] = (byte)((v >> 8) & 0xFF);
            b[o + 3] = (byte)(v & 0xFF);
        }

        private static void WriteAsciiPadded(byte[] dest, int offset, string text, int length)
        {
            var ascii = Encoding.ASCII.GetBytes(text ?? string.Empty);
            for (int i = 0; i < length; i++)
            {
                dest[offset + i] = i < ascii.Length ? ascii[i] : (byte)0x20;
            }
        }

        private static byte[] FromHex(string hex)
        {
            if (string.IsNullOrWhiteSpace(hex) || hex == "-")
            {
                return Array.Empty<byte>();
            }
            string clean = hex.Replace(" ", "").Replace("\t", "").Replace("\r", "").Replace("\n", "");
            if (clean.Length == 0 || (clean.Length % 2) != 0)
            {
                return Array.Empty<byte>();
            }
            return Convert.FromHexString(clean);
        }
    }
}
