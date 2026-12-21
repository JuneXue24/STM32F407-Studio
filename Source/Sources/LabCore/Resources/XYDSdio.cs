using System;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F407 SDIO controller with SDHC/SDXC (>2 GiB), multi-block CMD18/CMD25,
    // 1-bit/4-bit bus width (ACMD6), and DMA2 Stream3/Stream6 Channel 4 burst support.
    public sealed class XYDSdio : IDoubleWordPeripheral, IKnownSize, IDisposable
    {
        public long Size => 0x400;
        public GPIO IRQ { get; } = new GPIO();
        public GPIO DMAReceive { get; } = new GPIO();
        public GPIO DMATransmit { get; } = new GPIO();

        private const ulong Dma2Base = 0x40026400;
        private const uint SdioFifoAddress = 0x40012C80;

        private readonly IMachine machine;
        private readonly uint[] reg = new uint[17];
        private readonly uint[] response = new uint[4];
        private uint flags, mask, arg, cmd, lastCommand, length, dataCtrl, remaining, blockSize;
        private long offset;
        private long configuredCapacity;
        private bool forceHighCapacity;
        private bool readOnly;
        private bool injectDataTimeout;
        private bool app, selected, reading, writing, multi;
        private int state;
        private int busWidth = 1;
        private int commandCount, readBlocks, writeBlocks, dmaRxBlocks, dmaTxBlocks, errorCount;
        private long dmaRxBytes, dmaTxBytes;
        private uint lastLBA;
        private FileStream file;
        private byte[] special;
        private int specialPos;

        public XYDSdio(IMachine machine)
        {
            this.machine = machine;
            Reset();
        }

        public void UseFile(string path)
        {
            UseFile(path, 0, false);
        }

        public void UseFile(string path, long capacityBytes, bool highCapacity)
        {
            file?.Dispose();
            file = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.ReadWrite);
            configuredCapacity = capacityBytes > 0 ? capacityBytes : file.Length;
            forceHighCapacity = highCapacity;
            readOnly = false;
            injectDataTimeout = false;
        }

        public void SetReadOnly(bool enabled)
        {
            readOnly = enabled;
        }

        public void SetInjectDataTimeout(bool enabled)
        {
            injectDataTimeout = enabled;
        }

        public void DetachCard()
        {
            file?.Flush();
            file?.Dispose();
            file = null;
            configuredCapacity = 0;
            forceHighCapacity = false;
            readOnly = false;
            injectDataTimeout = false;
            reading = writing = multi = selected = app = false;
            remaining = 0;
            state = 0;
            busWidth = 1;
            Update();
        }

        public void ClearStats()
        {
            commandCount = readBlocks = writeBlocks = dmaRxBlocks = dmaTxBlocks = errorCount = 0;
            dmaRxBytes = dmaTxBytes = 0;
            lastLBA = 0;
        }

        public void Reset()
        {
            Array.Clear(reg, 0, reg.Length);
            Array.Clear(response, 0, response.Length);
            flags = mask = arg = cmd = lastCommand = length = dataCtrl = remaining = 0;
            blockSize = 512;
            state = 0;
            busWidth = 1;
            app = selected = reading = writing = multi = false;
            injectDataTimeout = false;
            special = null;
            specialPos = 0;
            ClearStats();
            IRQ.Set(false);
            DMAReceive.Set(false);
            DMATransmit.Set(false);
        }

        public void Dispose()
        {
            file?.Dispose();
        }

        private long EffectiveCapacity => file != null ? Math.Max(file.Length, configuredCapacity) : 0;
        private bool HighCapacity => forceHighCapacity || EffectiveCapacity > 2147483648L;
        private uint Status => (uint)(state << 9) | 256u;

        private uint DynamicFlags()
        {
            uint value = 1u << 18; // TXFIFOHE
            if (reading && remaining > 0)
            {
                value |= (1u << 13) | (1u << 21); // RXACT | RXDAVL
                if (remaining >= 32) value |= 1u << 15; // RXFIFOHF
                if (remaining >= 128) value |= 1u << 17; // RXFIFOF
            }
            else
            {
                value |= 1u << 19; // RXFIFOE
            }
            if (writing && remaining > 0)
            {
                value |= (1u << 12) | (1u << 14); // TXACT | TXFIFOHE
            }
            return value;
        }

        private void Update()
        {
            IRQ.Set(((flags | DynamicFlags()) & mask) != 0);
        }

        private void Complete()
        {
            flags |= (1u << 8) | (1u << 10); // DATAEND | DBCKEND
            reading = writing = false;
            state = 4; // TRAN
            file?.Flush();
            Update();
        }

        private void StartData(bool read, long position, byte[] fixedData = null)
        {
            offset = position;
            reading = read;
            writing = !read;
            special = fixedData;
            specialPos = 0;
            remaining = fixedData != null ? (uint)fixedData.Length : (length == 0 ? blockSize : length);
            if (fixedData == null && (injectDataTimeout || (!read && readOnly) || file == null || offset < 0 || offset + remaining > EffectiveCapacity))
            {
                flags |= 1u << 3; // DTIMEOUT
                errorCount++;
                reading = writing = false;
                remaining = 0;
                Update();
            }
            else
            {
                state = read ? 5 : 6; // DATA / RCV
                if (fixedData == null)
                {
                    lastLBA = (uint)(position / 512);
                    int blocks = (int)Math.Max(1, (remaining + 511) / 512);
                    if (read) readBlocks += blocks; else writeBlocks += blocks;
                }
            }
        }

        private void TriggerDMAIfReady()
        {
            if ((dataCtrl & 8u) == 0 || (dataCtrl & 1u) == 0) return; // DMAEN & DTEN
            if (reading && remaining > 0)
            {
                if (!TryRunSTM32DMA(isRead: true))
                {
                    DMAReceive.Blink();
                }
            }
            else if (writing && remaining > 0)
            {
                if (!TryRunSTM32DMA(isRead: false))
                {
                    DMATransmit.Blink();
                }
            }
        }

        /// Direct STM32F407 DMA2 Stream3 / Stream6 (Channel 4) burst bridge for SDIO_FIFO.
        private bool TryRunSTM32DMA(bool isRead)
        {
            if (machine == null || (!reading && !writing) || remaining == 0) return false;
            var bus = machine.SystemBus;
            int[] streams = { 3, 6 };
            foreach (var s in streams)
            {
                ulong sBase = Dma2Base + 0x10ul + (ulong)s * 0x18ul;
                uint cr = bus.ReadDoubleWord(sBase + 0x00);
                if ((cr & 1u) == 0) continue; // EN
                uint chsel = (cr >> 25) & 7u;
                if (chsel != 4u) continue; // Channel 4 = SDIO
                uint dir = (cr >> 6) & 3u;
                if (isRead && dir != 0u) continue;  // P2M
                if (!isRead && dir != 1u) continue; // M2P
                uint par = bus.ReadDoubleWord(sBase + 0x08);
                if (par != SdioFifoAddress) continue;

                uint ndtr = bus.ReadDoubleWord(sBase + 0x04) & 0xFFFFu;
                uint m0ar = bus.ReadDoubleWord(sBase + 0x0C);
                if (ndtr == 0) continue;
                bool minc = ((cr >> 10) & 1u) != 0;
                uint msize = (cr >> 13) & 3u;
                uint step = msize == 2 ? 4u : (msize == 1 ? 2u : 1u);
                uint bytesTransferred = 0;

                while (ndtr > 0 && remaining > 0)
                {
                    if (isRead)
                    {
                        uint word = FifoRead();
                        if (step == 4) bus.WriteDoubleWord(m0ar, word);
                        else if (step == 2) bus.WriteWord(m0ar, (ushort)word);
                        else bus.WriteByte(m0ar, (byte)word);
                    }
                    else
                    {
                        uint word = step == 4 ? bus.ReadDoubleWord(m0ar)
                            : (step == 2 ? bus.ReadWord(m0ar) : bus.ReadByte(m0ar));
                        FifoWrite(word);
                    }
                    if (minc) m0ar += step;
                    ndtr--;
                    bytesTransferred += step;
                }

                bus.WriteDoubleWord(sBase + 0x04, ndtr);
                bus.WriteDoubleWord(sBase + 0x0C, m0ar);
                if (ndtr == 0)
                {
                    // Clear EN bit when stream completes
                    bus.WriteDoubleWord(sBase + 0x00, cr & ~1u);
                }

                if (bytesTransferred > 0)
                {
                    int blk = (int)Math.Max(1, (bytesTransferred + 511) / 512);
                    if (isRead) { dmaRxBlocks += blk; dmaRxBytes += bytesTransferred; }
                    else { dmaTxBlocks += blk; dmaTxBytes += bytesTransferred; }
                    return true;
                }
            }
            return false;
        }

        private void StartCommand(uint value)
        {
            cmd = value;
            lastCommand = value & 63u;
            if ((value & 1024u) == 0) return; // CPSMEN
            commandCount++;
            bool ac = app;
            app = false;
            Array.Clear(response, 0, 4);
            if (file == null)
            {
                if ((value & 0xC0u) != 0) flags |= 1u << 2; // CTIMEOUT
                else flags |= 1u << 7; // CMDSENT
                errorCount++;
                Update();
                return;
            }
            uint c = lastCommand;
            response[0] = Status;
            switch (c)
            {
                case 0: // GO_IDLE_STATE
                    state = 0;
                    selected = false;
                    reading = writing = multi = false;
                    busWidth = 1;
                    break;
                case 2: // ALL_SEND_CID
                case 10: // SEND_CID
                    response[0] = 0x03585958;
                    response[1] = 0x59445344;
                    response[2] = 0x10140732;
                    response[3] = 0x012701FF;
                    if (c == 2) state = 2;
                    break;
                case 3: // SEND_RELATIVE_ADDR
                    state = 3;
                    response[0] = (1u << 16) | Status;
                    break;
                case 6: // SWITCH_FUNC / ACMD6 SET_BUS_WIDTH
                    if (ac)
                    {
                        busWidth = (arg & 3u) == 2u ? 4 : 1;
                        response[0] = Status | 32u;
                    }
                    else
                    {
                        StartData(true, 0, new byte[64]);
                    }
                    break;
                case 7: // SELECT_DESELECT_CARD
                    selected = (arg >> 16) == 1u;
                    state = selected ? 4 : 3;
                    response[0] = Status;
                    break;
                case 8: // SEND_IF_COND
                    response[0] = arg & 0xFFFu;
                    break;
                case 9: // SEND_CSD
                    if (HighCapacity)
                    {
                        // CSD Version 2.0 (SDHC/SDXC): capacity = (C_SIZE + 1) * 512 KiB
                        uint cSize = (uint)Math.Max(0, EffectiveCapacity / 524288L - 1);
                        response[0] = 0x400E0032u;
                        response[1] = 0x5B590000u | ((cSize >> 16) & 0x3Fu);
                        response[2] = (cSize << 16) | 0x7F80u;
                        response[3] = 0x0A4000FFu;
                    }
                    else
                    {
                        int exp = 0;
                        long units = EffectiveCapacity / 512L / 4L;
                        while (units > 4096 && exp < 7) { units /= 2; exp++; }
                        uint cap = (uint)Math.Max(0, units - 1);
                        response[0] = 0x000E0032u;
                        response[1] = 0x5B590000u | (cap >> 10);
                        response[2] = ((cap & 1023u) << 22) | ((uint)exp << 15) | 0x7F80u;
                        response[3] = 0x0A4000FFu;
                    }
                    break;
                case 12: // STOP_TRANSMISSION
                    reading = writing = multi = false;
                    remaining = 0;
                    state = 4;
                    file?.Flush();
                    break;
                case 13: // SEND_STATUS / ACMD13 SD_STATUS
                    if (ac) StartData(true, 0, new byte[64]);
                    else response[0] = Status;
                    break;
                case 16: // SET_BLOCKLEN
                    if (arg > 0 && arg <= 2048) blockSize = arg;
                    break;
                case 17: // READ_SINGLE_BLOCK
                case 18: // READ_MULTIPLE_BLOCK
                case 24: // WRITE_BLOCK
                case 25: // WRITE_MULTIPLE_BLOCK
                    multi = (c == 18 || c == 25);
                    if (!selected)
                    {
                        response[0] |= 1u << 22;
                        errorCount++;
                        break;
                    }
                    if ((c == 24 || c == 25) && readOnly)
                    {
                        response[0] |= 1u << 26; // WP_VIOLATION
                        errorCount++;
                        break;
                    }
                    StartData(c < 24, HighCapacity ? (long)arg * 512L : (long)arg);
                    break;
                case 23: // SET_BLOCK_COUNT / ACMD23 SET_WR_BLK_ERASE_COUNT
                    if (arg > 0 && arg <= 65535) length = arg * 512u;
                    break;
                case 41: // ACMD41 SD_SEND_OP_COND
                    if (ac)
                    {
                        state = 1;
                        response[0] = 0x80FF8000u | (HighCapacity ? (1u << 30) : 0u);
                    }
                    else
                    {
                        response[0] |= 1u << 22;
                        errorCount++;
                    }
                    break;
                case 51: // ACMD51 SEND_SCR
                    if (ac) StartData(true, 0, new byte[] { 0x02, 0x35, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 });
                    break;
                case 55: // APP_CMD
                    app = true;
                    response[0] = Status | 32u;
                    break;
                default:
                    response[0] |= 1u << 22;
                    errorCount++;
                    break;
            }
            flags |= (value & 0xC0u) != 0 ? (1u << 6) : (1u << 7); // CMDREND : CMDSENT
            Update();
            TriggerDMAIfReady();
        }

        private uint FifoRead()
        {
            if (!reading || remaining == 0 || (special == null && file == null)) return 0;
            uint word = 0;
            int n = (int)Math.Min(4, remaining);
            if (special == null) file.Position = offset;
            for (int i = 0; i < n; i++)
            {
                int b = special == null ? file.ReadByte() : special[specialPos++];
                word |= (uint)Math.Max(0, b) << (8 * i);
            }
            offset += n;
            remaining -= (uint)n;
            if (remaining == 0) Complete(); else Update();
            return word;
        }

        private void FifoWrite(uint word)
        {
            if (!writing || remaining == 0 || file == null || readOnly) return;
            int n = (int)Math.Min(4, remaining);
            file.Position = offset;
            for (int i = 0; i < n; i++)
            {
                file.WriteByte((byte)(word >> (8 * i)));
            }
            offset += n;
            remaining -= (uint)n;
            if (remaining == 0) Complete(); else Update();
        }

        public string Snapshot()
        {
            uint sta = flags | DynamicFlags();
            return string.Format(
                "SDIO_{0} {1} {2} {3} {4} {5} {6} {7} {8} {9} {10} {11} {12} {13} {14:X8} {15:X8} {16:X8} {17} {18} {19}",
                file != null ? 1 : 0,
                EffectiveCapacity,
                HighCapacity ? 1 : 0,
                busWidth,
                state,
                lastCommand,
                commandCount,
                readBlocks,
                writeBlocks,
                dmaRxBlocks,
                dmaTxBlocks,
                dmaRxBytes,
                dmaTxBytes,
                lastLBA,
                dataCtrl,
                sta,
                reg[1],
                errorCount,
                readOnly ? 1 : 0,
                injectDataTimeout ? 1 : 0
            );
        }

        public uint ReadDoubleWord(long o)
        {
            if (o >= 0x80 && o <= 0xBC) return FifoRead();
            if (o >= 0x14 && o <= 0x20) return response[(o - 0x14) / 4];
            switch (o)
            {
                case 0x08: return arg;
                case 0x0C: return cmd & ~1024u;
                case 0x10: return lastCommand;
                case 0x28: return length;
                case 0x2C: return dataCtrl;
                case 0x30: return remaining;
                case 0x34: return flags | DynamicFlags();
                case 0x3C: return mask;
                case 0x48: return (remaining + 3) / 4;
                default: return o < reg.Length * 4 ? reg[o / 4] : 0;
            }
        }

        public void WriteDoubleWord(long o, uint v)
        {
            if (o >= 0x80 && o <= 0xBC) { FifoWrite(v); return; }
            switch (o)
            {
                case 0x08: arg = v; return;
                case 0x0C: StartCommand(v); return;
                case 0x28:
                    length = v & 0x01FFFFFFu;
                    if ((reading || writing) && special == null && length != 0) remaining = length;
                    return;
                case 0x2C:
                    dataCtrl = v;
                    TriggerDMAIfReady();
                    return;
                case 0x38: flags &= ~v; Update(); return;
                case 0x3C: mask = v; Update(); return;
                default:
                    if (o < reg.Length * 4) reg[o / 4] = v;
                    return;
            }
        }
    }
}
