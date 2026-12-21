using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Core.Structure.Registers;
using Antmicro.Renode.Logging;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F407 Native Ethernet MAC + DMA (0x40028000, RMII) with external PHY (LAN8720A / DP83848 / KSZ8081).
    public class XYDSTM32EthMAC : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver
    {
        private readonly IMachine machine;
        private readonly object sync = new object();

        public GPIO IRQ { get; } = new GPIO();
        public long Size => 0x1400;
        public Action<byte[]> SwitchTxCallback { get; set; }
        public Action<bool> SwitchLinkCallback { get; set; }

        // PHY identity & link state
        private string chipName = "LAN8720A";
        private int phyAddress = 0;
        private ushort phyId1 = 0x0007;
        private ushort phyId2 = 0xC0F1;
        private byte[] macAddress = new byte[6] { 0x02, 0x00, 0x40, 0x7E, 0x01, 0x01 };
        private byte[] ipAddress = new byte[4] { 192, 168, 1, 101 };
        private bool linkUp = true;
        private bool linkLatchedDown = false;
        private int speedMbps = 100;
        private bool fullDuplex = true;
        private bool autoNegEnabled = true;
        private bool autoNegComplete = true;
        private bool phyLoopback = false;
        private bool phyPowerDown = false;
        private bool loopbackEcho = true;
        private readonly ushort[] phyRegs = new ushort[32];

        // STM32F407 ETH MAC registers
        private uint maccr = 0x00008000;
        private uint macffr = 0;
        private uint machthr = 0;
        private uint machtlr = 0;
        private uint macmiiar = 0;
        private uint macmiidr = 0;
        private uint macfcr = 0;
        private uint macvlantr = 0;
        private uint macsr = 0;
        private uint macimr = 0;
        private uint maca0hr = 0x0000FFFF;
        private uint maca0lr = 0xFFFFFFFF;

        // STM32F407 ETH DMA registers (offset 0x1000)
        private uint dmabmr = 0x00020101;
        private uint dmardlar = 0;
        private uint dmatdlar = 0;
        private uint dmasr = 0;
        private uint dmaomr = 0;
        private uint dmaier = 0;
        private uint dmachtdr = 0;
        private uint dmachrdr = 0;
        private uint dmachtbar = 0;
        private uint dmachrbar = 0;

        // Runtime queues & statistics
        private readonly Queue<byte[]> rxQueue = new Queue<byte[]>();
        private readonly List<string> frameLog = new List<string>();
        private long txFrames = 0;
        private long rxFrames = 0;
        private long txBytes = 0;
        private long rxBytes = 0;
        private long mdioReads = 0;
        private long mdioWrites = 0;
        private long droppedFrames = 0;
        private long irqCount = 0;
        private long txRingWraps = 0;
        private long rxRingWraps = 0;
        private long tbuEvents = 0;
        private long rbuEvents = 0;
        private long txLinkDrops = 0;
        private uint lastTxDescStatus = 0;
        private uint lastRxDescStatus = 0;

        public XYDSTM32EthMAC(IMachine machine)
        {
            this.machine = machine;
            Reset();
        }

        public void Reset()
        {
            lock(sync)
            {
                maccr = 0x00008000;
                macffr = 0;
                machthr = 0;
                machtlr = 0;
                macmiiar = 0;
                macmiidr = 0;
                macfcr = 0;
                macvlantr = 0;
                macsr = 0;
                macimr = 0;
                SyncMacAddressRegs();

                dmabmr = 0x00020101;
                dmardlar = 0;
                dmatdlar = 0;
                dmasr = 0;
                dmaomr = 0;
                dmaier = 0;
                dmachtdr = 0;
                dmachrdr = 0;
                dmachtbar = 0;
                dmachrbar = 0;

                rxQueue.Clear();
                frameLog.Clear();
                txFrames = 0;
                rxFrames = 0;
                txBytes = 0;
                rxBytes = 0;
                mdioReads = 0;
                mdioWrites = 0;
                droppedFrames = 0;
                irqCount = 0;
                txRingWraps = 0;
                rxRingWraps = 0;
                tbuEvents = 0;
                rbuEvents = 0;
                txLinkDrops = 0;
                lastTxDescStatus = 0;
                lastRxDescStatus = 0;
                linkLatchedDown = !linkUp;

                ResetPhyRegisters();
                UpdateIrq();
            }
        }

        public void ConfigureDefaults(string chip, int phyAddr, string mac, string ip, int speed, bool duplex, bool link, bool autoNeg, bool echo)
        {
            lock(sync)
            {
                chipName = string.IsNullOrWhiteSpace(chip) ? "LAN8720A" : chip.Trim().ToUpperInvariant();
                phyAddress = Math.Max(0, Math.Min(31, phyAddr));
                switch(chipName)
                {
                    case "DP83848":
                        phyId1 = 0x2000;
                        phyId2 = 0x5C90;
                        break;
                    case "KSZ8081":
                        phyId1 = 0x0022;
                        phyId2 = 0x1560;
                        break;
                    default:
                        chipName = "LAN8720A";
                        phyId1 = 0x0007;
                        phyId2 = 0xC0F1;
                        break;
                }
                ParseMac(mac, macAddress);
                ParseIPv4(ip, ipAddress);
                speedMbps = speed == 10 ? 10 : 100;
                fullDuplex = duplex;
                linkUp = link;
                linkLatchedDown = !linkUp;
                autoNegEnabled = autoNeg;
                autoNegComplete = autoNeg && linkUp;
                loopbackEcho = echo;
                SyncMacAddressRegs();
                ResetPhyRegisters();
            }
        }

        public void SetLinkState(bool up, int speed, bool duplex)
        {
            Action<bool> linkCb;
            lock(sync)
            {
                if(!up) linkLatchedDown = true;
                linkUp = up;
                speedMbps = speed == 10 ? 10 : 100;
                fullDuplex = duplex;
                autoNegComplete = autoNegEnabled && linkUp;
                SyncPhyStatusRegisters();
                linkCb = SwitchLinkCallback;
            }
            linkCb?.Invoke(up);
        }

        public void SetLoopbackEcho(bool enabled)
        {
            lock(sync)
            {
                loopbackEcho = enabled;
            }
        }

        public void ReceiveFromSwitch(byte[] frame)
        {
            if(frame == null || frame.Length < 14 || frame.Length > 1518) return;
            lock(sync)
            {
                if(!linkUp || phyPowerDown)
                {
                    droppedFrames++;
                    return;
                }
                var copy = new byte[frame.Length];
                Array.Copy(frame, copy, frame.Length);
                EnqueueRxFrame(copy, "SW");
                DrainRxQueueToDescriptors();
            }
        }

        // Active-low hardware nRST pin on GPIO input @0
        public void OnGPIO(int number, bool value)
        {
            if(number != 0) return;
            if(!value)
            {
                lock(sync)
                {
                    ResetPhyRegisters();
                }
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            lock(sync)
            {
                switch(offset)
                {
                    case 0x0000: return maccr;
                    case 0x0004: return macffr;
                    case 0x0008: return machthr;
                    case 0x000C: return machtlr;
                    case 0x0010: return macmiiar;
                    case 0x0014: return macmiidr;
                    case 0x0018: return macfcr;
                    case 0x001C: return macvlantr;
                    case 0x0038: return macsr;
                    case 0x003C: return macimr;
                    case 0x0040: return maca0hr;
                    case 0x0044: return maca0lr;

                    case 0x1000: return dmabmr;
                    case 0x1004: return 0;
                    case 0x1008: return 0;
                    case 0x100C: return dmardlar;
                    case 0x1010: return dmatdlar;
                    case 0x1014: return dmasr;
                    case 0x1018: return dmaomr;
                    case 0x101C: return dmaier;
                    case 0x1048: return dmachtdr;
                    case 0x104C: return dmachrdr;
                    case 0x1050: return dmachtbar;
                    case 0x1054: return dmachrbar;
                    default: return 0;
                }
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            lock(sync)
            {
                switch(offset)
                {
                    case 0x0000:
                        maccr = value;
                        break;
                    case 0x0004:
                        macffr = value;
                        break;
                    case 0x0008:
                        machthr = value;
                        break;
                    case 0x000C:
                        machtlr = value;
                        break;
                    case 0x0010:
                        macmiiar = value;
                        if((value & 1u) != 0)
                        {
                            ExecuteMdioFromRegisters();
                        }
                        break;
                    case 0x0014:
                        macmiidr = value & 0xFFFFu;
                        break;
                    case 0x0018:
                        macfcr = value;
                        break;
                    case 0x001C:
                        macvlantr = value & 0xFFFFu;
                        break;
                    case 0x003C:
                        macimr = value;
                        break;
                    case 0x0040:
                        maca0hr = value & 0x8000FFFFu;
                        macAddress[4] = (byte)(value & 0xFF);
                        macAddress[5] = (byte)((value >> 8) & 0xFF);
                        break;
                    case 0x0044:
                        maca0lr = value;
                        macAddress[0] = (byte)(value & 0xFF);
                        macAddress[1] = (byte)((value >> 8) & 0xFF);
                        macAddress[2] = (byte)((value >> 16) & 0xFF);
                        macAddress[3] = (byte)((value >> 24) & 0xFF);
                        break;

                    case 0x1000:
                        if((value & 1u) != 0)
                        {
                            // Software reset (self-clearing)
                            dmabmr = (value & ~1u);
                            dmasr = 0;
                            dmachtdr = dmatdlar;
                            dmachrdr = dmardlar;
                            UpdateIrq();
                        }
                        else
                        {
                            dmabmr = value;
                        }
                        break;
                    case 0x1004:
                        ProcessTxDescriptors();
                        break;
                    case 0x1008:
                        DrainRxQueueToDescriptors();
                        break;
                    case 0x100C:
                        dmardlar = value & ~3u;
                        dmachrdr = dmardlar;
                        break;
                    case 0x1010:
                        dmatdlar = value & ~3u;
                        dmachtdr = dmatdlar;
                        break;
                    case 0x1014:
                        // Write-1-to-clear status bits (bits 0..16)
                        dmasr &= ~(value & 0x0001FFFFu);
                        RefreshSummaryBits();
                        UpdateIrq();
                        break;
                    case 0x1018:
                        dmaomr = value;
                        if((dmaomr & (1u << 13)) != 0) ProcessTxDescriptors();
                        if((dmaomr & (1u << 1)) != 0) DrainRxQueueToDescriptors();
                        break;
                    case 0x101C:
                        dmaier = value;
                        RefreshSummaryBits();
                        UpdateIrq();
                        break;
                }
            }
        }

        public string MdioRead(int pa, int reg)
        {
            lock(sync)
            {
                var val = ReadPhyRegister(pa & 0x1F, reg & 0x1F);
                return string.Format("ETHMDIO_{0:X4}", val);
            }
        }

        public string MdioWrite(int pa, int reg, int val)
        {
            lock(sync)
            {
                WritePhyRegister(pa & 0x1F, reg & 0x1F, (ushort)(val & 0xFFFF));
                return "ETHMDIO_OK";
            }
        }

        public string InjectFrame(string hexFrame)
        {
            lock(sync)
            {
                var data = ParseHex(hexFrame);
                if(data == null || data.Length < 14 || data.Length > 1518)
                {
                    return "ETHACT_INVALID_LEN";
                }
                if(!linkUp || phyPowerDown)
                {
                    droppedFrames++;
                    return "ETHACT_LINK_DOWN";
                }
                EnqueueRxFrame(data, "RX");
                DrainRxQueueToDescriptors();
                return "ETHACT_OK";
            }
        }

        public string InjectARPRequest(string senderIpStr, string targetIpStr, string senderMacStr)
        {
            lock(sync)
            {
                var srcIp = new byte[4];
                var dstIp = new byte[4];
                var srcMac = new byte[6];
                if(!ParseIPv4(senderIpStr, srcIp) || !ParseIPv4(targetIpStr, dstIp) || !ParseMac(senderMacStr, srcMac))
                {
                    return "ETHACT_INVALID_ARG";
                }
                var frame = new byte[42];
                for(int i = 0; i < 6; i++) frame[i] = 0xFF; // Broadcast dst MAC
                Array.Copy(srcMac, 0, frame, 6, 6);
                frame[12] = 0x08; frame[13] = 0x06; // ARP
                frame[14] = 0x00; frame[15] = 0x01; // HTYPE Ethernet
                frame[16] = 0x08; frame[17] = 0x00; // PTYPE IPv4
                frame[18] = 6;    frame[19] = 4;    // HLEN/PLEN
                frame[20] = 0x00; frame[21] = 0x01; // OPER Request
                Array.Copy(srcMac, 0, frame, 22, 6);
                Array.Copy(srcIp, 0, frame, 28, 4);
                Array.Copy(dstIp, 0, frame, 38, 4);
                if(!linkUp || phyPowerDown)
                {
                    droppedFrames++;
                    return "ETHACT_LINK_DOWN";
                }
                EnqueueRxFrame(frame, "RX");
                DrainRxQueueToDescriptors();
                return "ETHACT_OK";
            }
        }

        public string InjectICMPPing(string srcIpStr, string dstIpStr, string srcMacStr, int seq)
        {
            lock(sync)
            {
                var srcIp = new byte[4];
                var dstIp = new byte[4];
                var srcMac = new byte[6];
                if(!ParseIPv4(srcIpStr, srcIp) || !ParseIPv4(dstIpStr, dstIp) || !ParseMac(srcMacStr, srcMac))
                {
                    return "ETHACT_INVALID_ARG";
                }
                var payload = Encoding.ASCII.GetBytes("STM32F407-PING");
                int ipLen = 20 + 8 + payload.Length;
                var frame = new byte[14 + ipLen];
                Array.Copy(macAddress, 0, frame, 0, 6);
                Array.Copy(srcMac, 0, frame, 6, 6);
                frame[12] = 0x08; frame[13] = 0x00; // IPv4

                // IPv4 header
                int ipOff = 14;
                frame[ipOff + 0] = 0x45;
                frame[ipOff + 1] = 0x00;
                frame[ipOff + 2] = (byte)(ipLen >> 8);
                frame[ipOff + 3] = (byte)(ipLen & 0xFF);
                frame[ipOff + 4] = 0x12; frame[ipOff + 5] = 0x34;
                frame[ipOff + 6] = 0x40; frame[ipOff + 7] = 0x00;
                frame[ipOff + 8] = 64;   // TTL
                frame[ipOff + 9] = 1;    // ICMP
                Array.Copy(srcIp, 0, frame, ipOff + 12, 4);
                Array.Copy(dstIp, 0, frame, ipOff + 16, 4);
                ushort ipCsum = Checksum16(frame, ipOff, 20);
                frame[ipOff + 10] = (byte)(ipCsum >> 8);
                frame[ipOff + 11] = (byte)(ipCsum & 0xFF);

                // ICMP Echo Request
                int icmpOff = ipOff + 20;
                frame[icmpOff + 0] = 8; // Echo Request
                frame[icmpOff + 1] = 0;
                frame[icmpOff + 4] = 0x40; frame[icmpOff + 5] = 0x07;
                frame[icmpOff + 6] = (byte)((seq >> 8) & 0xFF);
                frame[icmpOff + 7] = (byte)(seq & 0xFF);
                Array.Copy(payload, 0, frame, icmpOff + 8, payload.Length);
                ushort icmpCsum = Checksum16(frame, icmpOff, 8 + payload.Length);
                frame[icmpOff + 2] = (byte)(icmpCsum >> 8);
                frame[icmpOff + 3] = (byte)(icmpCsum & 0xFF);

                if(!linkUp || phyPowerDown)
                {
                    droppedFrames++;
                    return "ETHACT_LINK_DOWN";
                }
                EnqueueRxFrame(frame, "RX");
                DrainRxQueueToDescriptors();
                return "ETHACT_OK";
            }
        }

        public string Snapshot()
        {
            lock(sync)
            {
                SyncPhyStatusRegisters();
                int vendorReg = chipName == "DP83848" ? 0x10 : (chipName == "KSZ8081" ? 0x1E : 0x1F);
                var header = string.Join(",",
                    chipName,
                    phyAddress,
                    FormatMac(macAddress),
                    FormatIPv4(ipAddress),
                    linkUp ? 1 : 0,
                    speedMbps,
                    fullDuplex ? 1 : 0,
                    autoNegEnabled ? 1 : 0,
                    autoNegComplete ? 1 : 0,
                    loopbackEcho ? 1 : 0,
                    ((maccr & (1u << 3)) != 0) ? 1 : 0, // MAC TE
                    ((maccr & (1u << 2)) != 0) ? 1 : 0, // MAC RE
                    ((dmaomr & (1u << 13)) != 0) ? 1 : 0, // DMA ST
                    ((dmaomr & (1u << 1)) != 0) ? 1 : 0,  // DMA SR
                    string.Format("{0:X4}", phyRegs[0]),  // BMCR
                    string.Format("{0:X4}", phyRegs[1]),  // BMSR
                    string.Format("{0:X4}", phyRegs[vendorReg]), // Vendor status
                    string.Format("{0:X8}", dmasr),
                    txFrames,
                    rxFrames,
                    txBytes,
                    rxBytes,
                    mdioReads,
                    mdioWrites,
                    rxQueue.Count,
                    droppedFrames,
                    irqCount
                );
                var framesStr = frameLog.Count == 0 ? "-" : string.Join(";", frameLog);
                return "ETHPHY_" + header + "|" + framesStr;
            }
        }

        public string DescriptorStatus()
        {
            lock(sync)
            {
                return "ETHDIAG_" + string.Join(",",
                    string.Format("{0:X8}", dmatdlar),
                    string.Format("{0:X8}", dmardlar),
                    string.Format("{0:X8}", dmachtdr),
                    string.Format("{0:X8}", dmachrdr),
                    string.Format("{0:X8}", dmachtbar),
                    string.Format("{0:X8}", dmachrbar),
                    txRingWraps,
                    rxRingWraps,
                    tbuEvents,
                    rbuEvents,
                    txLinkDrops,
                    string.Format("{0:X8}", lastTxDescStatus),
                    string.Format("{0:X8}", lastRxDescStatus),
                    irqCount
                );
            }
        }

        private void ExecuteMdioFromRegisters()
        {
            int pa = (int)((macmiiar >> 11) & 0x1Fu);
            int mr = (int)((macmiiar >> 6) & 0x1Fu);
            bool isWrite = (macmiiar & (1u << 1)) != 0;
            if(isWrite)
            {
                WritePhyRegister(pa, mr, (ushort)(macmiidr & 0xFFFFu));
            }
            else
            {
                macmiidr = ReadPhyRegister(pa, mr);
            }
            // Clear MB (busy) bit immediately after synchronous MDIO completion
            macmiiar &= ~1u;
        }

        private ushort ReadPhyRegister(int pa, int mr)
        {
            mdioReads++;
            if(pa != phyAddress) return 0xFFFF;
            SyncPhyStatusRegisters();
            ushort val = phyRegs[mr & 0x1F];
            if((mr & 0x1F) == 1 && linkUp)
            {
                // BMSR Link Status bit is latched-low: clear latch after read
                linkLatchedDown = false;
            }
            return val;
        }

        private void WritePhyRegister(int pa, int mr, ushort val)
        {
            mdioWrites++;
            if(pa != phyAddress) return;
            mr &= 0x1F;
            if(mr == 0)
            {
                if((val & 0x8000) != 0)
                {
                    ResetPhyRegisters();
                    return;
                }
                phyLoopback = (val & 0x4000) != 0;
                speedMbps = (val & 0x2000) != 0 ? 100 : 10;
                autoNegEnabled = (val & 0x1000) != 0;
                phyPowerDown = (val & 0x0800) != 0;
                fullDuplex = (val & 0x0100) != 0;
                if((val & 0x0200) != 0)
                {
                    autoNegComplete = autoNegEnabled && linkUp && !phyPowerDown;
                }
                phyRegs[0] = (ushort)(val & ~0x8200);
                SyncPhyStatusRegisters();
            }
            else if(mr == 4)
            {
                phyRegs[4] = val;
            }
            else if(mr != 1 && mr != 2 && mr != 3)
            {
                phyRegs[mr] = val;
            }
        }

        private void ResetPhyRegisters()
        {
            Array.Clear(phyRegs, 0, phyRegs.Length);
            phyLoopback = false;
            phyPowerDown = false;
            phyRegs[0] = (ushort)((speedMbps == 100 ? 0x2000 : 0) | (autoNegEnabled ? 0x1000 : 0) | (fullDuplex ? 0x0100 : 0));
            phyRegs[2] = phyId1;
            phyRegs[3] = phyId2;
            phyRegs[4] = 0x01E1; // 10/100 HD/FD + IEEE 802.3
            phyRegs[5] = 0x45E1; // Link partner ability
            phyRegs[6] = 0x0001; // Partner AN able
            SyncPhyStatusRegisters();
        }

        private void SyncPhyStatusRegisters()
        {
            ushort bmcr = 0;
            if(phyLoopback) bmcr |= 0x4000;
            if(speedMbps == 100) bmcr |= 0x2000;
            if(autoNegEnabled) bmcr |= 0x1000;
            if(phyPowerDown) bmcr |= 0x0800;
            if(fullDuplex) bmcr |= 0x0100;
            phyRegs[0] = bmcr;

            bool effectiveLink = linkUp && !phyPowerDown;
            ushort bmsr = 0x7808; // 100TX FD/HD, 10T FD/HD, AN ability
            if(effectiveLink && !linkLatchedDown) bmsr |= 0x0004;
            if(effectiveLink && autoNegComplete) bmsr |= 0x0020;
            phyRegs[1] = bmsr;
            phyRegs[2] = phyId1;
            phyRegs[3] = phyId2;

            int modeBits = (speedMbps == 100 ? 0x02 : 0x01) | (fullDuplex ? 0x04 : 0x00);
            if(chipName == "LAN8720A")
            {
                // Reg 0x1F (31): bit 12 = Auto-Neg Done, bits 4:2 = speed/duplex indication
                ushort scsr = 0x0040;
                if(effectiveLink && autoNegComplete) scsr |= 0x1000;
                scsr |= (ushort)(modeBits << 2);
                phyRegs[0x1F] = scsr;
            }
            else if(chipName == "DP83848")
            {
                // Reg 0x10 (16): bit 0 = Link, bit 1 = 10Mbps, bit 2 = Full Duplex, bit 4 = AN Complete
                ushort physts = 0;
                if(effectiveLink) physts |= 0x0001;
                if(speedMbps == 10) physts |= 0x0002;
                if(fullDuplex) physts |= 0x0004;
                if(effectiveLink && autoNegComplete) physts |= 0x0010;
                phyRegs[0x10] = physts;
            }
            else if(chipName == "KSZ8081")
            {
                // Reg 0x1E (30): bits 2:0 = operation mode indication
                phyRegs[0x1E] = (ushort)modeBits;
            }
        }

        private void ProcessTxDescriptors()
        {
            if(dmatdlar == 0 || (dmaomr & (1u << 13)) == 0) return;
            if(dmachtdr == 0) dmachtdr = dmatdlar;
            var sysbus = machine.SystemBus;
            var switchOutbound = new List<byte[]>();
            int guard = 0;
            while(guard++ < 32)
            {
                uint descAddr = dmachtdr;
                uint tdes0 = sysbus.ReadDoubleWord(descAddr);
                if((tdes0 & 0x80000000u) == 0)
                {
                    dmasr |= (1u << 2); // TBUS (Transmit Buffer Unavailable)
                    tbuEvents++;
                    break;
                }
                uint tdes1 = sysbus.ReadDoubleWord(descAddr + 4);
                uint tdes2 = sysbus.ReadDoubleWord(descAddr + 8);
                uint tdes3 = sysbus.ReadDoubleWord(descAddr + 12);
                int len = (int)(tdes1 & 0x1FFFu);
                dmachtbar = tdes2;

                uint completedTdes0 = tdes0 & ~0x80000000u;
                completedTdes0 &= ~((1u << 15) | (1u << 10)); // Clear ES/NC before evaluating
                if(len >= 14 && len <= 1518 && tdes2 != 0)
                {
                    var frame = new byte[len];
                    for(int i = 0; i < len; i++)
                    {
                        frame[i] = sysbus.ReadByte(tdes2 + (uint)i);
                    }
                    bool macLoopback = (maccr & (1u << 12)) != 0;
                    if(macLoopback || phyLoopback)
                    {
                        txFrames++;
                        txBytes += len;
                        LogFrame("TX", frame);
                        EnqueueRxFrame(frame, "LOOP");
                    }
                    else if(!linkUp || phyPowerDown)
                    {
                        // RM0090 TDES0: ES (bit 15) | NC (No Carrier, bit 10)
                        completedTdes0 |= (1u << 15) | (1u << 10);
                        txLinkDrops++;
                        droppedFrames++;
                        LogFrame("TX_DROP", frame);
                    }
                    else
                    {
                        txFrames++;
                        txBytes += len;
                        LogFrame("TX", frame);
                        if(SwitchTxCallback != null)
                        {
                            switchOutbound.Add(frame);
                        }
                        else if(loopbackEcho)
                        {
                            EnqueueRxFrame(frame, "LOOP");
                        }
                    }
                }
                else
                {
                    completedTdes0 |= (1u << 15); // ES for invalid length/buffer
                    droppedFrames++;
                }

                // Clear OWN bit and persist completion status before forwarding to switch
                sysbus.WriteDoubleWord(descAddr, completedTdes0);
                lastTxDescStatus = completedTdes0;
                dmasr |= (1u << 0); // TS (Transmit Status)

                bool chained = (tdes0 & (1u << 20)) != 0;
                bool endOfRing = (tdes0 & (1u << 21)) != 0;
                if(chained && tdes3 != 0) dmachtdr = tdes3 & ~3u;
                else if(endOfRing)
                {
                    dmachtdr = dmatdlar;
                    txRingWraps++;
                }
                else dmachtdr = descAddr + 16;
            }
            foreach(var frame in switchOutbound)
            {
                SwitchTxCallback?.Invoke(frame);
            }
            DrainRxQueueToDescriptors();
            RefreshSummaryBits();
            UpdateIrq();
        }

        private void DrainRxQueueToDescriptors()
        {
            if(rxQueue.Count == 0) return;
            if(dmardlar == 0 || (dmaomr & (1u << 1)) == 0) return;
            if(dmachrdr == 0) dmachrdr = dmardlar;
            var sysbus = machine.SystemBus;
            int guard = 0;
            while(rxQueue.Count > 0 && guard++ < 32)
            {
                uint descAddr = dmachrdr;
                uint rdes0 = sysbus.ReadDoubleWord(descAddr);
                if((rdes0 & 0x80000000u) == 0)
                {
                    dmasr |= (1u << 7); // RBUS (Receive Buffer Unavailable)
                    rbuEvents++;
                    break;
                }
                uint rdes1 = sysbus.ReadDoubleWord(descAddr + 4);
                uint rdes2 = sysbus.ReadDoubleWord(descAddr + 8);
                uint rdes3 = sysbus.ReadDoubleWord(descAddr + 12);
                int bufCap = (int)(rdes1 & 0x1FFFu);
                dmachrbar = rdes2;

                var frame = rxQueue.Dequeue();
                uint newRdes0;
                if(rdes2 == 0 || bufCap == 0)
                {
                    droppedFrames++;
                    newRdes0 = (1u << 15); // ES: invalid RX buffer
                }
                else
                {
                    int writeLen = Math.Min(frame.Length, bufCap);
                    for(int i = 0; i < writeLen; i++)
                    {
                        sysbus.WriteByte(rdes2 + (uint)i, frame[i]);
                    }
                    // RDES0: clear OWN, set FS (bit 9) | LS (bit 8) | FL (bits 29:16)
                    newRdes0 = ((uint)(writeLen & 0x3FFF) << 16) | (1u << 9) | (1u << 8);
                }
                sysbus.WriteDoubleWord(descAddr, newRdes0);
                lastRxDescStatus = newRdes0;
                dmasr |= (1u << 6); // RS (Receive Status)

                bool chained = (rdes1 & (1u << 14)) != 0;
                bool endOfRing = (rdes1 & (1u << 15)) != 0;
                if(chained && rdes3 != 0) dmachrdr = rdes3 & ~3u;
                else if(endOfRing)
                {
                    dmachrdr = dmardlar;
                    rxRingWraps++;
                }
                else dmachrdr = descAddr + 16;
            }
            RefreshSummaryBits();
            UpdateIrq();
        }

        private void EnqueueRxFrame(byte[] frame, string dir)
        {
            if(rxQueue.Count >= 32)
            {
                droppedFrames++;
                return;
            }
            rxQueue.Enqueue(frame);
            rxFrames++;
            rxBytes += frame.Length;
            LogFrame(dir, frame);
        }

        private void LogFrame(string dir, byte[] frame)
        {
            ushort etherType = frame.Length >= 14 ? (ushort)((frame[12] << 8) | frame[13]) : (ushort)0;
            string proto = etherType == 0x0806 ? "ARP" : (etherType == 0x0800 ? "IPv4" : (etherType == 0x86DD ? "IPv6" : string.Format("0x{0:X4}", etherType)));
            string dst = frame.Length >= 6 ? FormatMacSlice(frame, 0) : "-";
            string src = frame.Length >= 12 ? FormatMacSlice(frame, 6) : "-";
            frameLog.Add(string.Format("{0}:{1}:{2}:{3}:{4}", dir, proto, frame.Length, src, dst));
            if(frameLog.Count > 24) frameLog.RemoveAt(0);
        }

        private void RefreshSummaryBits()
        {
            // NIS (bit 16): TS (0), TBUS (2), RS (6), ERIE (14)
            bool normal = ((dmasr & dmaier) & 0x00004045u) != 0;
            if(normal) dmasr |= (1u << 16); else dmasr &= ~(1u << 16);
            // AIS (bit 15): RBUS (7), RPS (8), TPS (1), etc.
            bool abnormal = ((dmasr & dmaier) & 0x000023BAu) != 0;
            if(abnormal) dmasr |= (1u << 15); else dmasr &= ~(1u << 15);
        }

        private void UpdateIrq()
        {
            bool assertNormal = ((dmasr & (1u << 16)) != 0) && ((dmaier & (1u << 16)) != 0);
            bool assertAbnormal = ((dmasr & (1u << 15)) != 0) && ((dmaier & (1u << 15)) != 0);
            bool active = assertNormal || assertAbnormal;
            if(active && !IRQ.IsSet) irqCount++;
            IRQ.Set(active);
        }

        private void SyncMacAddressRegs()
        {
            maca0lr = (uint)(macAddress[0] | (macAddress[1] << 8) | (macAddress[2] << 16) | (macAddress[3] << 24));
            maca0hr = 0x80000000u | (uint)(macAddress[4] | (macAddress[5] << 8));
        }

        private static ushort Checksum16(byte[] buf, int offset, int length)
        {
            uint sum = 0;
            int i = 0;
            while(i + 1 < length)
            {
                sum += (uint)((buf[offset + i] << 8) | buf[offset + i + 1]);
                i += 2;
            }
            if(i < length) sum += (uint)(buf[offset + i] << 8);
            while((sum >> 16) != 0) sum = (sum & 0xFFFFu) + (sum >> 16);
            return (ushort)(~sum & 0xFFFFu);
        }

        private static bool ParseIPv4(string text, byte[] dst)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split('.');
            if(parts.Length != 4) return false;
            for(int i = 0; i < 4; i++)
            {
                if(!byte.TryParse(parts[i], out var b)) return false;
                dst[i] = b;
            }
            return true;
        }

        private static bool ParseMac(string text, byte[] dst)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split(new[] { ':', '-' });
            if(parts.Length != 6) return false;
            for(int i = 0; i < 6; i++)
            {
                if(!byte.TryParse(parts[i], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var b)) return false;
                dst[i] = b;
            }
            return true;
        }

        private static byte[] ParseHex(string hex)
        {
            if(string.IsNullOrWhiteSpace(hex)) return null;
            var clean = hex.Replace(" ", "").Replace("-", "").Trim();
            if(clean.Length == 0 || (clean.Length % 2) != 0) return null;
            var bytes = new byte[clean.Length / 2];
            for(int i = 0; i < bytes.Length; i++)
            {
                if(!byte.TryParse(clean.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out bytes[i])) return null;
            }
            return bytes;
        }

        private static string FormatIPv4(byte[] ip) => string.Format("{0}.{1}.{2}.{3}", ip[0], ip[1], ip[2], ip[3]);
        private static string FormatMac(byte[] mac) => FormatMacSlice(mac, 0);
        private static string FormatMacSlice(byte[] buf, int off) =>
            string.Format("{0:X2}-{1:X2}-{2:X2}-{3:X2}-{4:X2}-{5:X2}",
                buf[off], buf[off + 1], buf[off + 2], buf[off + 3], buf[off + 4], buf[off + 5]);
    }
}
