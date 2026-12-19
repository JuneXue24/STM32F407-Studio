using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SPI;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Wiznet W5500 hardwired TCP/IP Ethernet controller over SPI (VDM/FDM, 8 sockets, 32 KiB TX/RX SRAM).
    public sealed class XYDW5500 : ISPIPeripheral, IGPIOReceiver
    {
        public GPIO Int { get; } = new GPIO();

        private const int SocketCount = 8;
        private const int BufferSize = 2048;

        // Common register block (0x0000 - 0x003F)
        private readonly byte[] common = new byte[0x40];

        // 8 sockets: register blocks (0x0000 - 0x002F) + 2 KiB TX + 2 KiB RX buffers
        private readonly byte[][] sockRegs = new byte[SocketCount][];
        private readonly byte[][] txBuf = new byte[SocketCount][];
        private readonly byte[][] rxBuf = new byte[SocketCount][];

        // Default network configuration restored on Reset()
        private byte[] defaultIp = new byte[] { 192, 168, 1, 100 };
        private byte[] defaultSubnet = new byte[] { 255, 255, 255, 0 };
        private byte[] defaultGateway = new byte[] { 192, 168, 1, 1 };
        private byte[] defaultMac = new byte[] { 0x00, 0x08, 0xDC, 0x12, 0x34, 0x56 };
        private bool defaultLinkUp = true;
        private bool defaultLoopback = false;

        // Runtime state
        private bool linkUp = true;
        private bool loopbackEcho = false;
        private bool selected = false;
        private int frameByteIndex = 0;
        private ushort frameOffset = 0;
        private int frameBsb = 0;
        private bool frameWrite = false;
        private int frameOm = 0;
        private int frameDataLimit = int.MaxValue;
        private int frameDataBytes = 0;

        // Diagnostics
        private long spiFrames = 0;
        private long txPackets = 0;
        private long rxPackets = 0;
        private long txBytes = 0;
        private long rxBytes = 0;
        private int eventSeq = 0;
        private readonly Queue<string> events = new Queue<string>();

        public XYDW5500()
        {
            for(int i = 0; i < SocketCount; i++)
            {
                sockRegs[i] = new byte[0x30];
                txBuf[i] = new byte[BufferSize];
                rxBuf[i] = new byte[BufferSize];
            }
            Reset();
        }

        public void ConfigureDefaults(string ip, string subnet, string gateway, string mac, bool initialLinkUp, bool initialLoopback)
        {
            TryParseIp(ip, defaultIp);
            TryParseIp(subnet, defaultSubnet);
            TryParseIp(gateway, defaultGateway);
            TryParseMac(mac, defaultMac);
            defaultLinkUp = initialLinkUp;
            defaultLoopback = initialLoopback;
            Reset();
        }

        public void ConfigureNetwork(string ip, string subnet, string gateway, string mac)
        {
            var ipBytes = new byte[4];
            var subBytes = new byte[4];
            var gwBytes = new byte[4];
            var macBytes = new byte[6];
            if(TryParseIp(ip, ipBytes)) Array.Copy(ipBytes, 0, common, 0x0F, 4);
            if(TryParseIp(subnet, subBytes)) Array.Copy(subBytes, 0, common, 0x05, 4);
            if(TryParseIp(gateway, gwBytes)) Array.Copy(gwBytes, 0, common, 0x01, 4);
            if(TryParseMac(mac, macBytes)) Array.Copy(macBytes, 0, common, 0x09, 6);
            RecordEvent("NET_CFG", -1, FormatIp(common, 0x0F));
        }

        public void SetLinkUp(bool up)
        {
            linkUp = up;
            if(up) common[0x2E] |= 0x01;
            else common[0x2E] &= 0xFE;
            RecordEvent(up ? "LINK_UP" : "LINK_DOWN", -1, up ? "100FDX" : "OFFLINE");
        }

        public void SetLoopbackEcho(bool enabled)
        {
            loopbackEcho = enabled;
            RecordEvent("LOOPBACK", -1, enabled ? "ON" : "OFF");
        }

        public void Reset()
        {
            Array.Clear(common, 0, common.Length);
            Array.Copy(defaultGateway, 0, common, 0x01, 4);
            Array.Copy(defaultSubnet, 0, common, 0x05, 4);
            Array.Copy(defaultMac, 0, common, 0x09, 6);
            Array.Copy(defaultIp, 0, common, 0x0F, 4);
            common[0x19] = 0x07; // RTR = 2000 (200 ms)
            common[0x1A] = 0xD0;
            common[0x1B] = 0x08; // RCR = 8
            common[0x1C] = 0x28; // PTIMER = 40
            linkUp = defaultLinkUp;
            loopbackEcho = defaultLoopback;
            // PHYCFGR: RST=1, OPMD=0, DPX=1(Full), SPD=1(100M), LNK=linkUp
            common[0x2E] = (byte)(linkUp ? 0xBF : 0xBE);
            common[0x39] = 0x04; // VERSIONR = 0x04

            for(int i = 0; i < SocketCount; i++)
            {
                Array.Clear(sockRegs[i], 0, sockRegs[i].Length);
                Array.Clear(txBuf[i], 0, BufferSize);
                Array.Clear(rxBuf[i], 0, BufferSize);
                sockRegs[i][0x1E] = 2; // Sn_RXBUF_SIZE = 2 KiB
                sockRegs[i][0x1F] = 2; // Sn_TXBUF_SIZE = 2 KiB
                WriteU16(sockRegs[i], 0x20, BufferSize); // Sn_TX_FSR = 2048
                sockRegs[i][0x2C] = 0xFF; // Sn_IMR default all enabled
            }

            selected = false;
            ResetFrame();
            spiFrames = 0;
            txPackets = 0;
            rxPackets = 0;
            txBytes = 0;
            rxBytes = 0;
            eventSeq = 0;
            events.Clear();
            UpdateInterruptPin();
        }

        public void ClearStats()
        {
            spiFrames = 0;
            txPackets = 0;
            rxPackets = 0;
            txBytes = 0;
            rxBytes = 0;
            events.Clear();
        }

        public void OnGPIO(int number, bool value)
        {
            if(number == 0)
            {
                // Active-low CS (SCSn)
                bool nextSelected = !value;
                if(selected && !nextSelected && frameByteIndex >= 3)
                {
                    spiFrames++;
                }
                selected = nextSelected;
                ResetFrame();
                return;
            }
            if(number == 1)
            {
                // Active-low hardware RSTn
                if(!value) Reset();
            }
        }

        public byte Transmit(byte value)
        {
            if(!selected) return 0xFF;
            return ProcessSpiByte(value);
        }

        public void FinishTransmission()
        {
            if(frameByteIndex >= 3) spiFrames++;
            ResetFrame();
        }

        // Host-callable raw W5500 SPI frame execution (returns hex MISO bytes)
        public string ExecuteSPIFrame(string hexFrame)
        {
            var input = ParseHex(hexFrame);
            if(input == null || input.Length < 3) return "W5500SPI_ERR";
            var output = new byte[input.Length];
            bool prevSelected = selected;
            selected = true;
            ResetFrame();
            for(int i = 0; i < input.Length; i++)
            {
                output[i] = ProcessSpiByte(input[i]);
            }
            spiFrames++;
            ResetFrame();
            selected = prevSelected;
            return "W5500SPI_" + Convert.ToHexString(output);
        }

        public string ReadCommonRegister(int offset)
        {
            if(offset < 0 || offset >= common.Length) return "W5500REG_ERR";
            return "W5500REG_" + common[offset].ToString("X2");
        }

        public string ReadSocketRegister(int socket, int offset)
        {
            if(socket < 0 || socket >= SocketCount || offset < 0 || offset >= sockRegs[socket].Length)
            {
                return "W5500REG_ERR";
            }
            return "W5500REG_" + sockRegs[socket][offset].ToString("X2");
        }

        public string SimulatePeerConnect(int socket, string peerIp, int peerPort)
        {
            if(socket < 0 || socket >= SocketCount || peerPort < 0 || peerPort > 65535) return "W5500ACT_ERR";
            var regs = sockRegs[socket];
            if(regs[0x03] != 0x14) return "W5500ACT_NOT_LISTENING";
            var ipBytes = new byte[4];
            if(TryParseIp(peerIp, ipBytes)) Array.Copy(ipBytes, 0, regs, 0x0C, 4);
            WriteU16(regs, 0x10, (ushort)peerPort);
            regs[0x03] = 0x17; // SOCK_ESTABLISHED
            regs[0x02] |= 0x01; // Sn_IR.CON
            UpdateInterruptPin();
            RecordEvent("PEER_CON", socket, FormatIp(regs, 0x0C) + ":" + peerPort);
            return "W5500ACT_OK";
        }

        public string InjectReceive(int socket, string hexPayload, string peerIp, int peerPort)
        {
            if(socket < 0 || socket >= SocketCount) return "W5500ACT_ERR";
            var payload = ParseHex(hexPayload);
            if(payload == null || payload.Length == 0) return "W5500ACT_ERR";

            var regs = sockRegs[socket];
            byte sr = regs[0x03];
            if(sr != 0x17 && sr != 0x22 && sr != 0x42) return "W5500ACT_SOCKET_NOT_READY";

            byte[] frame;
            if(sr == 0x22)
            {
                // UDP mode: prepend 8-byte W5500 UDP header (DIPR[4] + DPORT[2] + LEN[2])
                var ipBytes = new byte[4] { 192, 168, 1, 1 };
                TryParseIp(peerIp, ipBytes);
                ushort port = (ushort)Math.Max(0, Math.Min(65535, peerPort));
                frame = new byte[8 + payload.Length];
                Array.Copy(ipBytes, 0, frame, 0, 4);
                frame[4] = (byte)(port >> 8);
                frame[5] = (byte)(port & 0xFF);
                frame[6] = (byte)(payload.Length >> 8);
                frame[7] = (byte)(payload.Length & 0xFF);
                Array.Copy(payload, 0, frame, 8, payload.Length);
                Array.Copy(ipBytes, 0, regs, 0x0C, 4);
                WriteU16(regs, 0x10, port);
            }
            else
            {
                frame = payload;
            }

            EnqueueRxBytes(socket, frame);
            rxPackets++;
            rxBytes += payload.Length;
            regs[0x02] |= 0x04; // Sn_IR.RECV
            UpdateInterruptPin();
            RecordEvent("RX", socket, payload.Length + "B");
            return "W5500ACT_OK";
        }

        public string Snapshot()
        {
            var sb = new StringBuilder("W5500_");
            sb.Append(linkUp ? "1 " : "0 ");
            sb.Append(common[0x2E].ToString("X2")).Append(' ');
            sb.Append(common[0x39].ToString("X2")).Append(' ');
            sb.Append(FormatIp(common, 0x0F)).Append(' ');
            sb.Append(FormatIp(common, 0x05)).Append(' ');
            sb.Append(FormatIp(common, 0x01)).Append(' ');
            sb.Append(FormatMac(common, 0x09)).Append(' ');
            sb.Append(common[0x15].ToString("X2")).Append(' ');
            sb.Append(common[0x17].ToString("X2")).Append(' ');
            sb.Append(Int.IsSet ? "0 " : "1 "); // intLow: 1 means active-low asserted
            sb.Append(spiFrames).Append(' ');
            sb.Append(txPackets).Append(' ');
            sb.Append(rxPackets).Append(' ');
            sb.Append(txBytes).Append(' ');
            sb.Append(rxBytes).Append(' ');
            sb.Append(loopbackEcho ? "1" : "0");
            sb.Append('|');

            for(int i = 0; i < SocketCount; i++)
            {
                if(i > 0) sb.Append(';');
                var r = sockRegs[i];
                byte proto = (byte)(r[0x00] & 0x0F);
                byte sr = r[0x03];
                ushort localPort = ReadU16(r, 0x04);
                string dip = FormatIp(r, 0x0C);
                ushort dport = ReadU16(r, 0x10);
                ushort txFsr = ReadU16(r, 0x20);
                ushort rxRsr = ReadU16(r, 0x26);
                byte ir = r[0x02];
                sb.Append(i).Append(',')
                  .Append(proto).Append(',')
                  .Append(sr.ToString("X2")).Append(',')
                  .Append(localPort).Append(',')
                  .Append(dip).Append(',')
                  .Append(dport).Append(',')
                  .Append(txFsr).Append(',')
                  .Append(rxRsr).Append(',')
                  .Append(ir.ToString("X2"));
            }

            sb.Append('|');
            if(events.Count > 0) sb.Append(string.Join(";", events));
            return sb.ToString();
        }

        private void ResetFrame()
        {
            frameByteIndex = 0;
            frameOffset = 0;
            frameBsb = 0;
            frameWrite = false;
            frameOm = 0;
            frameDataLimit = int.MaxValue;
            frameDataBytes = 0;
        }

        private byte ProcessSpiByte(byte value)
        {
            if(frameByteIndex == 0)
            {
                frameOffset = (ushort)(value << 8);
                frameByteIndex = 1;
                return 0x00;
            }
            if(frameByteIndex == 1)
            {
                frameOffset |= value;
                frameByteIndex = 2;
                return 0x01;
            }
            if(frameByteIndex == 2)
            {
                frameBsb = (value >> 3) & 0x1F;
                frameWrite = (value & 0x04) != 0;
                frameOm = value & 0x03;
                frameDataLimit = frameOm == 0 ? int.MaxValue : (1 << (frameOm - 1));
                frameDataBytes = 0;
                frameByteIndex = 3;
                return 0x02;
            }

            if(frameDataBytes >= frameDataLimit) return 0xFF;

            ushort addr = (ushort)(frameOffset + frameDataBytes);
            frameDataBytes++;
            frameByteIndex++;

            if(frameWrite)
            {
                WriteBlockByte(frameBsb, addr, value);
                return 0x00;
            }
            return ReadBlockByte(frameBsb, addr);
        }

        private byte ReadBlockByte(int bsb, ushort addr)
        {
            if(bsb == 0)
            {
                if(addr == 0x39) return 0x04;
                if(addr < common.Length) return common[addr];
                return 0x00;
            }
            int socket = (bsb - 1) / 4;
            int sub = (bsb - 1) % 4;
            if(socket < 0 || socket >= SocketCount) return 0x00;

            if(sub == 0)
            {
                // Socket n registers
                if(addr < sockRegs[socket].Length) return sockRegs[socket][addr];
                return 0x00;
            }
            if(sub == 1)
            {
                return txBuf[socket][addr & (BufferSize - 1)];
            }
            if(sub == 2)
            {
                return rxBuf[socket][addr & (BufferSize - 1)];
            }
            return 0x00;
        }

        private void WriteBlockByte(int bsb, ushort addr, byte value)
        {
            if(bsb == 0)
            {
                if(addr == 0x00)
                {
                    if((value & 0x80) != 0)
                    {
                        Reset();
                        RecordEvent("SW_RST", -1, "MR");
                        return;
                    }
                    common[0x00] = (byte)(value & 0x7F);
                    return;
                }
                if(addr == 0x15)
                {
                    // IR: write-1-to-clear
                    common[0x15] = (byte)(common[0x15] & ~value);
                    UpdateInterruptPin();
                    return;
                }
                if(addr == 0x17 || addr == 0x39) return; // SIR & VERSIONR are read-only
                if(addr == 0x2E)
                {
                    // PHYCFGR: bit0 reflects link status
                    common[0x2E] = (byte)((value & 0xFE) | (linkUp ? 1 : 0));
                    return;
                }
                if(addr < common.Length)
                {
                    common[addr] = value;
                    if(addr == 0x16 || addr == 0x18) UpdateInterruptPin();
                }
                return;
            }

            int socket = (bsb - 1) / 4;
            int sub = (bsb - 1) % 4;
            if(socket < 0 || socket >= SocketCount) return;

            if(sub == 0)
            {
                WriteSocketRegister(socket, addr, value);
            }
            else if(sub == 1)
            {
                txBuf[socket][addr & (BufferSize - 1)] = value;
            }
            else if(sub == 2)
            {
                rxBuf[socket][addr & (BufferSize - 1)] = value;
            }
        }

        private void WriteSocketRegister(int socket, ushort addr, byte value)
        {
            var r = sockRegs[socket];
            if(addr >= r.Length) return;

            switch(addr)
            {
                case 0x01: // Sn_CR
                    r[0x01] = value;
                    ExecuteSocketCommand(socket, value);
                    r[0x01] = 0x00; // Auto-cleared after execution
                    return;
                case 0x02: // Sn_IR: write-1-to-clear
                    r[0x02] = (byte)(r[0x02] & ~value);
                    UpdateInterruptPin();
                    return;
                case 0x03: // Sn_SR read-only
                case 0x20:
                case 0x21: // Sn_TX_FSR read-only
                case 0x22:
                case 0x23: // Sn_TX_RD read-only
                case 0x26:
                case 0x27: // Sn_RX_RSR read-only
                case 0x2A:
                case 0x2B: // Sn_RX_WR read-only
                    return;
                default:
                    r[addr] = value;
                    if(addr == 0x24 || addr == 0x25) UpdateTxFreeSize(socket);
                    if(addr == 0x2C) UpdateInterruptPin();
                    return;
            }
        }

        private void ExecuteSocketCommand(int socket, byte cmd)
        {
            var r = sockRegs[socket];
            byte proto = (byte)(r[0x00] & 0x0F);

            switch(cmd)
            {
                case 0x01: // OPEN
                    WriteU16(r, 0x22, 0);
                    WriteU16(r, 0x24, 0);
                    WriteU16(r, 0x20, BufferSize);
                    WriteU16(r, 0x28, 0);
                    WriteU16(r, 0x2A, 0);
                    WriteU16(r, 0x26, 0);
                    if(proto == 0x01) r[0x03] = 0x13;      // SOCK_INIT (TCP)
                    else if(proto == 0x02) r[0x03] = 0x22; // SOCK_UDP
                    else if(proto == 0x04 && socket == 0) r[0x03] = 0x42; // SOCK_MACRAW
                    else r[0x03] = 0x00;
                    RecordEvent("OPEN", socket, "SR=" + r[0x03].ToString("X2"));
                    break;

                case 0x02: // LISTEN
                    if(r[0x03] == 0x13)
                    {
                        r[0x03] = 0x14; // SOCK_LISTEN
                        RecordEvent("LISTEN", socket, "P=" + ReadU16(r, 0x04));
                    }
                    break;

                case 0x04: // CONNECT
                    if(r[0x03] == 0x13)
                    {
                        if(linkUp)
                        {
                            r[0x03] = 0x17; // SOCK_ESTABLISHED
                            r[0x02] |= 0x01; // Sn_IR.CON
                            RecordEvent("CONNECT", socket, FormatIp(r, 0x0C) + ":" + ReadU16(r, 0x10));
                        }
                        else
                        {
                            r[0x03] = 0x00;
                            r[0x02] |= 0x08; // Sn_IR.TIMEOUT
                            RecordEvent("TIMEOUT", socket, "LINK_DOWN");
                        }
                    }
                    break;

                case 0x08: // DISCON
                    if(r[0x03] == 0x17 || r[0x03] == 0x1C)
                    {
                        r[0x03] = 0x00;
                        r[0x02] |= 0x02; // Sn_IR.DISCON
                        RecordEvent("DISCON", socket, "CLOSED");
                    }
                    break;

                case 0x10: // CLOSE
                    r[0x03] = 0x00;
                    r[0x02] = 0x00;
                    RecordEvent("CLOSE", socket, "CLOSED");
                    break;

                case 0x20: // SEND
                {
                    ushort txRd = ReadU16(r, 0x22);
                    ushort txWr = ReadU16(r, 0x24);
                    int len = (ushort)(txWr - txRd);
                    if(len > BufferSize) len = BufferSize;
                    var sent = new byte[len];
                    for(int i = 0; i < len; i++)
                    {
                        sent[i] = txBuf[socket][(txRd + i) & (BufferSize - 1)];
                    }
                    WriteU16(r, 0x22, txWr);
                    UpdateTxFreeSize(socket);
                    if(linkUp)
                    {
                        txPackets++;
                        txBytes += len;
                        r[0x02] |= 0x10; // Sn_IR.SEND_OK
                        RecordEvent("TX", socket, len + "B");
                        if(loopbackEcho && len > 0)
                        {
                            if(r[0x03] == 0x22)
                            {
                                var echoed = new byte[8 + len];
                                Array.Copy(common, 0x0F, echoed, 0, 4);
                                ushort lp = ReadU16(r, 0x04);
                                echoed[4] = (byte)(lp >> 8);
                                echoed[5] = (byte)(lp & 0xFF);
                                echoed[6] = (byte)(len >> 8);
                                echoed[7] = (byte)(len & 0xFF);
                                Array.Copy(sent, 0, echoed, 8, len);
                                EnqueueRxBytes(socket, echoed);
                            }
                            else
                            {
                                EnqueueRxBytes(socket, sent);
                            }
                            rxPackets++;
                            rxBytes += len;
                            r[0x02] |= 0x04; // Sn_IR.RECV
                        }
                    }
                    else
                    {
                        r[0x02] |= 0x08; // Sn_IR.TIMEOUT
                        RecordEvent("TX_FAIL", socket, "LINK_DOWN");
                    }
                    break;
                }

                case 0x40: // RECV
                    UpdateRxReceivedSize(socket);
                    RecordEvent("RECV_ACK", socket, "RSR=" + ReadU16(r, 0x26));
                    break;
            }

            UpdateInterruptPin();
        }

        private void EnqueueRxBytes(int socket, byte[] data)
        {
            var r = sockRegs[socket];
            ushort rxWr = ReadU16(r, 0x2A);
            for(int i = 0; i < data.Length; i++)
            {
                rxBuf[socket][(rxWr + i) & (BufferSize - 1)] = data[i];
            }
            WriteU16(r, 0x2A, (ushort)(rxWr + data.Length));
            UpdateRxReceivedSize(socket);
        }

        private void UpdateTxFreeSize(int socket)
        {
            var r = sockRegs[socket];
            ushort used = (ushort)(ReadU16(r, 0x24) - ReadU16(r, 0x22));
            ushort free = used >= BufferSize ? (ushort)0 : (ushort)(BufferSize - used);
            WriteU16(r, 0x20, free);
        }

        private void UpdateRxReceivedSize(int socket)
        {
            var r = sockRegs[socket];
            ushort used = (ushort)(ReadU16(r, 0x2A) - ReadU16(r, 0x28));
            if(used > BufferSize) used = BufferSize;
            WriteU16(r, 0x26, used);
        }

        private void UpdateInterruptPin()
        {
            byte sir = 0;
            for(int i = 0; i < SocketCount; i++)
            {
                if((sockRegs[i][0x02] & sockRegs[i][0x2C]) != 0)
                {
                    sir |= (byte)(1 << i);
                }
            }
            common[0x17] = sir;
            bool commonPending = (common[0x15] & common[0x16]) != 0;
            bool socketPending = (common[0x17] & common[0x18]) != 0;
            // INTn is active-low
            Int.Set(!(commonPending || socketPending));
        }

        private void RecordEvent(string action, int socket, string detail)
        {
            eventSeq++;
            if(events.Count >= 16) events.Dequeue();
            string sockStr = socket >= 0 ? ("S" + socket) : "SYS";
            events.Enqueue(eventSeq + ":" + sockStr + ":" + action + ":" + detail);
        }

        private static ushort ReadU16(byte[] buf, int offset) => (ushort)((buf[offset] << 8) | buf[offset + 1]);

        private static void WriteU16(byte[] buf, int offset, ushort val)
        {
            buf[offset] = (byte)(val >> 8);
            buf[offset + 1] = (byte)(val & 0xFF);
        }

        private static string FormatIp(byte[] buf, int offset) =>
            buf[offset] + "." + buf[offset + 1] + "." + buf[offset + 2] + "." + buf[offset + 3];

        private static string FormatMac(byte[] buf, int offset) =>
            string.Format("{0:X2}:{1:X2}:{2:X2}:{3:X2}:{4:X2}:{5:X2}",
                buf[offset], buf[offset + 1], buf[offset + 2], buf[offset + 3], buf[offset + 4], buf[offset + 5]);

        private static bool TryParseIp(string text, byte[] dest)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split('.');
            if(parts.Length != 4) return false;
            var tmp = new byte[4];
            for(int i = 0; i < 4; i++)
            {
                if(!byte.TryParse(parts[i], out tmp[i])) return false;
            }
            Array.Copy(tmp, dest, 4);
            return true;
        }

        private static bool TryParseMac(string text, byte[] dest)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split(new[] { ':', '-' });
            if(parts.Length != 6) return false;
            var tmp = new byte[6];
            for(int i = 0; i < 6; i++)
            {
                if(!byte.TryParse(parts[i], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out tmp[i])) return false;
            }
            Array.Copy(tmp, dest, 6);
            return true;
        }

        private static byte[] ParseHex(string hex)
        {
            if(string.IsNullOrWhiteSpace(hex)) return null;
            var cleaned = hex.Replace(" ", "").Replace("-", "").Replace(":", "").Trim();
            if(cleaned.Length == 0 || (cleaned.Length & 1) != 0) return null;
            var result = new byte[cleaned.Length / 2];
            for(int i = 0; i < result.Length; i++)
            {
                if(!byte.TryParse(cleaned.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out result[i]))
                {
                    return null;
                }
            }
            return result;
        }
    }
}
