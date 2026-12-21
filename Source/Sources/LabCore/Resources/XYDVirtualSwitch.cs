using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Layer-2 Learning Virtual Ethernet Switch for STM32F407 Studio (v0.17.2 Build 86).
    // Supports multi-node virtual LAN, MAC table learning/aging, unicast/flood/filter forwarding,
    // virtual node ARP & ICMP Echo auto-reply, fault injection, and 64-frame packet monitoring.
    public class XYDVirtualSwitch : IPeripheral
    {
        private sealed class TcpPeerConn
        {
            public uint PeerIss;
            public uint PeerSeq;
            public uint PeerAck;
            public bool Established;
        }

        private sealed class SwitchPort
        {
            public int Index;
            public string Name;
            public string Kind; // eth_mac, w5500, virtual_node
            public byte[] Mac = new byte[6];
            public byte[] Ip = new byte[4];
            public bool LinkUp = true;
            public bool AutoReply = true;
            public int DropNextCount;
            public long RxFrames;
            public long TxFrames;
            public long DroppedFrames;
            public XYDSTM32EthMAC EthMac;
            public XYDMQTTBroker MqttBroker;
            public XYDModbusTCPServer ModbusServer;
            public Dictionary<string, TcpPeerConn> TcpPeers = new Dictionary<string, TcpPeerConn>();
        }

        private sealed class MacEntry
        {
            public string Mac;
            public int PortIndex;
            public long LastSeq;
            public long Hits;
        }

        private readonly object sync = new object();
        private readonly Dictionary<int, SwitchPort> ports = new Dictionary<int, SwitchPort>();
        private readonly Dictionary<string, MacEntry> macTable = new Dictionary<string, MacEntry>();
        private readonly List<string> packetLog = new List<string>();

        private string switchName = "LAN-SW0";
        private int agingSeconds = 300;
        private int lossPercent = 0;
        private int latencyUS = 0;
        private bool captureEnabled = true;

        private long packetSeq = 0;
        private long totalFrames = 0;
        private long totalBytes = 0;
        private long unicastFrames = 0;
        private long broadcastFrames = 0;
        private long floodedFrames = 0;
        private long filteredFrames = 0;
        private long droppedFrames = 0;
        private long autoReplies = 0;

        public XYDVirtualSwitch()
        {
            Reset();
        }

        public void Reset()
        {
            lock(sync)
            {
                macTable.Clear();
                packetLog.Clear();
                packetSeq = 0;
                totalFrames = 0;
                totalBytes = 0;
                unicastFrames = 0;
                broadcastFrames = 0;
                floodedFrames = 0;
                filteredFrames = 0;
                droppedFrames = 0;
                autoReplies = 0;
                foreach(var p in ports.Values)
                {
                    p.DropNextCount = 0;
                    p.RxFrames = 0;
                    p.TxFrames = 0;
                    p.DroppedFrames = 0;
                    p.TcpPeers.Clear();
                }
            }
        }

        public void ConfigureDefaults(string name, int agingSec, int lossPct, int latUS, bool capture)
        {
            lock(sync)
            {
                switchName = string.IsNullOrWhiteSpace(name) ? "LAN-SW0" : name.Trim().Replace(",", "_").Replace("|", "_");
                agingSeconds = Math.Max(10, Math.Min(3600, agingSec));
                lossPercent = Math.Max(0, Math.Min(100, lossPct));
                latencyUS = Math.Max(0, Math.Min(500000, latUS));
                captureEnabled = capture;
            }
        }

        public void AttachEthMac(XYDSTM32EthMAC mac, int portIndex, string name, string macStr, string ipStr)
        {
            lock(sync)
            {
                var p = EnsurePort(portIndex, name, "eth_mac", macStr, ipStr, true, false);
                p.EthMac = mac;
                if(mac != null)
                {
                    int capturedPort = portIndex;
                    mac.SwitchTxCallback = frame => HandleIngress(capturedPort, frame, 0);
                    mac.SwitchLinkCallback = up => SetPortLink(capturedPort, up);
                }
            }
        }

        public void AttachMqttBroker(XYDMQTTBroker broker, int portIndex, string name, string macStr, string ipStr)
        {
            lock(sync)
            {
                var p = EnsurePort(portIndex, name, "virtual_node", macStr, ipStr, true, true);
                p.MqttBroker = broker;
            }
        }

        public void AttachModbusTcpServer(XYDModbusTCPServer server, int portIndex, string name, string macStr, string ipStr)
        {
            lock(sync)
            {
                var p = EnsurePort(portIndex, name, "virtual_node", macStr, ipStr, true, true);
                p.ModbusServer = server;
            }
        }

        public void ConfigurePort(int portIndex, string name, string kind, string macStr, string ipStr, bool linkUp, bool autoReply)
        {
            lock(sync)
            {
                EnsurePort(portIndex, name, kind, macStr, ipStr, linkUp, autoReply);
            }
        }

        public void SetPortLink(int portIndex, bool up)
        {
            lock(sync)
            {
                if(ports.TryGetValue(portIndex, out var p))
                {
                    p.LinkUp = up;
                    if(!up)
                    {
                        foreach(var kv in p.TcpPeers)
                        {
                            p.MqttBroker?.OnTcpClosed(kv.Key, true);
                            p.ModbusServer?.OnTcpClosed(kv.Key);
                        }
                        p.TcpPeers.Clear();
                        var stale = new List<string>();
                        foreach(var kv in macTable)
                        {
                            if(kv.Value.PortIndex == portIndex) stale.Add(kv.Key);
                        }
                        foreach(var k in stale) macTable.Remove(k);
                    }
                }
            }
        }

        public void DropNextIngress(int portIndex, int count)
        {
            lock(sync)
            {
                if(ports.TryGetValue(portIndex, out var p))
                {
                    p.DropNextCount = Math.Max(0, Math.Min(64, count));
                }
            }
        }

        public void SetFaults(int lossPct, int latUS)
        {
            lock(sync)
            {
                lossPercent = Math.Max(0, Math.Min(100, lossPct));
                latencyUS = Math.Max(0, Math.Min(500000, latUS));
            }
        }

        public void SetCaptureEnabled(bool enabled)
        {
            lock(sync)
            {
                captureEnabled = enabled;
            }
        }

        public void ClearMacTable()
        {
            lock(sync)
            {
                macTable.Clear();
            }
        }

        public void ClearCapture()
        {
            lock(sync)
            {
                packetLog.Clear();
            }
        }

        public string InjectRawFrame(int srcPort, string hexFrame)
        {
            var data = ParseHex(hexFrame);
            if(data == null || data.Length < 14 || data.Length > 1518)
            {
                return "VSWACT_INVALID_LEN";
            }
            lock(sync)
            {
                if(!ports.ContainsKey(srcPort)) return "VSWACT_NO_PORT";
                return HandleIngressLocked(srcPort, data, 0) ? "VSWACT_OK" : "VSWACT_DROPPED";
            }
        }

        public string SendARP(int srcPort, string targetIpStr)
        {
            lock(sync)
            {
                if(!ports.TryGetValue(srcPort, out var p)) return "VSWACT_NO_PORT";
                var targetIp = new byte[4];
                if(!ParseIPv4(targetIpStr, targetIp)) return "VSWACT_INVALID_IP";
                var frame = BuildARP(p.Mac, p.Ip, null, targetIp, isReply: false);
                return HandleIngressLocked(srcPort, frame, 0) ? "VSWACT_OK" : "VSWACT_DROPPED";
            }
        }

        public string SendPing(int srcPort, string targetIpStr, int seq)
        {
            lock(sync)
            {
                if(!ports.TryGetValue(srcPort, out var src)) return "VSWACT_NO_PORT";
                var targetIp = new byte[4];
                if(!ParseIPv4(targetIpStr, targetIp)) return "VSWACT_INVALID_IP";

                // Resolve destination MAC from known ports if matching IP, else broadcast
                byte[] dstMac = new byte[6] { 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF };
                foreach(var cand in ports.Values)
                {
                    if(IpEquals(cand.Ip, targetIp))
                    {
                        Array.Copy(cand.Mac, dstMac, 6);
                        break;
                    }
                }
                var frame = BuildICMP(src.Mac, dstMac, src.Ip, targetIp, isReply: false, seq: seq);
                return HandleIngressLocked(srcPort, frame, 0) ? "VSWACT_OK" : "VSWACT_DROPPED";
            }
        }

        public string Snapshot()
        {
            lock(sync)
            {
                var header = string.Join(",",
                    switchName,
                    ports.Count,
                    agingSeconds,
                    lossPercent,
                    latencyUS,
                    captureEnabled ? 1 : 0,
                    totalFrames,
                    totalBytes,
                    unicastFrames,
                    broadcastFrames,
                    floodedFrames,
                    filteredFrames,
                    droppedFrames,
                    autoReplies,
                    macTable.Count
                );

                var portKeys = new List<int>(ports.Keys);
                portKeys.Sort();
                var portItems = new List<string>(portKeys.Count);
                foreach(var idx in portKeys)
                {
                    var p = ports[idx];
                    portItems.Add(string.Format("{0},{1},{2},{3},{4},{5},{6},{7},{8},{9}",
                        p.Index, p.Name, p.Kind, FormatMac(p.Mac), FormatIPv4(p.Ip),
                        p.LinkUp ? 1 : 0, p.AutoReply ? 1 : 0, p.RxFrames, p.TxFrames, p.DroppedFrames));
                }
                string portsStr = portItems.Count == 0 ? "-" : string.Join(";", portItems);

                var macItems = new List<string>(macTable.Count);
                foreach(var kv in macTable)
                {
                    macItems.Add(string.Format("{0},{1},{2}", kv.Value.Mac, kv.Value.PortIndex, kv.Value.Hits));
                }
                macItems.Sort(StringComparer.Ordinal);
                string macStr = macItems.Count == 0 ? "-" : string.Join(";", macItems);

                string pktStr = packetLog.Count == 0 ? "-" : string.Join(";", packetLog);
                return "VSWITCH_" + header + "|" + portsStr + "|" + macStr + "|" + pktStr;
            }
        }

        private SwitchPort EnsurePort(int idx, string name, string kind, string macStr, string ipStr, bool linkUp, bool autoReply)
        {
            if(!ports.TryGetValue(idx, out var p))
            {
                p = new SwitchPort { Index = idx };
                ports[idx] = p;
            }
            p.Name = string.IsNullOrWhiteSpace(name) ? ("Port" + idx) : name.Trim().Replace(",", "_").Replace(";", "_").Replace("|", "_");
            p.Kind = string.IsNullOrWhiteSpace(kind) ? "virtual_node" : kind.Trim();
            ParseMac(macStr, p.Mac);
            ParseIPv4(ipStr, p.Ip);
            p.LinkUp = linkUp;
            p.AutoReply = autoReply;
            return p;
        }

        private void HandleIngress(int srcPort, byte[] frame, int depth)
        {
            lock(sync)
            {
                HandleIngressLocked(srcPort, frame, depth);
            }
        }

        private bool HandleIngressLocked(int srcPort, byte[] frame, int depth)
        {
            if(frame == null || frame.Length < 14 || depth > 2) return false;
            if(!ports.TryGetValue(srcPort, out var ingress)) return false;

            packetSeq++;
            totalFrames++;
            totalBytes += frame.Length;

            if(!ingress.LinkUp)
            {
                ingress.DroppedFrames++;
                droppedFrames++;
                RecordPacket(packetSeq, srcPort, 0, "DROP", frame);
                return false;
            }

            // Deterministic one-shot ingress drop (for repeatable retransmission tests)
            if(depth == 0 && ingress.DropNextCount > 0)
            {
                ingress.DropNextCount--;
                ingress.DroppedFrames++;
                droppedFrames++;
                RecordPacket(packetSeq, srcPort, 0, "DROP", frame);
                return false;
            }

            // Deterministic loss injection (only on top-level frames so tests are predictable)
            if(depth == 0 && lossPercent > 0 && ((packetSeq * 37) % 100) < lossPercent)
            {
                ingress.DroppedFrames++;
                droppedFrames++;
                RecordPacket(packetSeq, srcPort, 0, "DROP", frame);
                return false;
            }

            ingress.RxFrames++;

            // Learn source MAC (ignore multicast/broadcast source)
            string srcMac = FormatMacSlice(frame, 6);
            if((frame[6] & 1) == 0)
            {
                if(!macTable.TryGetValue(srcMac, out var entry))
                {
                    entry = new MacEntry { Mac = srcMac, PortIndex = srcPort, LastSeq = packetSeq, Hits = 1 };
                    macTable[srcMac] = entry;
                }
                else
                {
                    entry.PortIndex = srcPort;
                    entry.LastSeq = packetSeq;
                    entry.Hits++;
                }
            }

            string dstMac = FormatMacSlice(frame, 0);
            bool isBroadcast = dstMac == "FF-FF-FF-FF-FF-FF";
            bool isMulticast = (frame[0] & 1) != 0;

            var targets = new List<SwitchPort>();
            string action;
            if(isBroadcast || isMulticast)
            {
                broadcastFrames++;
                floodedFrames++;
                action = "FLOOD";
                foreach(var p in ports.Values)
                {
                    if(p.Index != srcPort && p.LinkUp) targets.Add(p);
                }
            }
            else if(macTable.TryGetValue(dstMac, out var known))
            {
                if(known.PortIndex == srcPort)
                {
                    filteredFrames++;
                    action = "FILTER";
                }
                else if(ports.TryGetValue(known.PortIndex, out var destPort) && destPort.LinkUp)
                {
                    unicastFrames++;
                    action = "FWD";
                    targets.Add(destPort);
                }
                else
                {
                    droppedFrames++;
                    action = "DROP";
                }
            }
            else
            {
                floodedFrames++;
                action = "FLOOD";
                foreach(var p in ports.Values)
                {
                    if(p.Index != srcPort && p.LinkUp) targets.Add(p);
                }
            }

            int egressMask = 0;
            var replies = new List<Tuple<int, byte[]>>();
            foreach(var target in targets)
            {
                egressMask |= (1 << target.Index);
                target.TxFrames++;
                if(target.EthMac != null)
                {
                    target.EthMac.ReceiveFromSwitch(frame);
                }
                else if(target.Kind == "virtual_node" && target.AutoReply && depth < 1)
                {
                    var reply = TryBuildNodeReply(target, frame);
                    if(reply != null)
                    {
                        replies.Add(Tuple.Create(target.Index, reply));
                    }
                }
            }

            RecordPacket(packetSeq, srcPort, egressMask, action, frame);

            foreach(var rep in replies)
            {
                autoReplies++;
                HandleIngressLocked(rep.Item1, rep.Item2, depth + 1);
            }
            return true;
        }

        private byte[] TryBuildNodeReply(SwitchPort node, byte[] frame)
        {
            ushort etherType = (ushort)((frame[12] << 8) | frame[13]);
            // ARP Request (oper == 1) targeting node.Ip
            if(etherType == 0x0806 && frame.Length >= 42)
            {
                ushort oper = (ushort)((frame[20] << 8) | frame[21]);
                if(oper == 1 && IpSliceEquals(frame, 38, node.Ip))
                {
                    var reqMac = new byte[6];
                    var reqIp = new byte[4];
                    Array.Copy(frame, 22, reqMac, 0, 6);
                    Array.Copy(frame, 28, reqIp, 0, 4);
                    return BuildARP(node.Mac, node.Ip, reqMac, reqIp, isReply: true);
                }
            }
            // IPv4 ICMP / UDP / TCP targeting node.Ip
            if(etherType == 0x0800 && frame.Length >= 34)
            {
                int ihl = (frame[14] & 0x0F) * 4;
                int ipTotalLen = (frame[16] << 8) | frame[17];
                int maxIpEnd = Math.Min(frame.Length, 14 + Math.Max(ihl, ipTotalLen));
                if(ihl >= 20 && IpSliceEquals(frame, 14 + 16, node.Ip))
                {
                    byte proto = frame[14 + 9];
                    var srcMac = new byte[6];
                    var srcIp = new byte[4];
                    Array.Copy(frame, 6, srcMac, 0, 6);
                    Array.Copy(frame, 14 + 12, srcIp, 0, 4);

                    // ICMP Echo Request (proto == 1, type == 8)
                    if(proto == 1 && frame.Length >= 14 + ihl + 8)
                    {
                        int icmpOff = 14 + ihl;
                        if(frame[icmpOff] == 8)
                        {
                            int seq = (frame[icmpOff + 6] << 8) | frame[icmpOff + 7];
                            return BuildICMP(node.Mac, srcMac, node.Ip, srcIp, isReply: true, seq: seq);
                        }
                    }
                    // UDP Echo (proto == 17)
                    if(proto == 17 && maxIpEnd >= 14 + ihl + 8)
                    {
                        int udpOff = 14 + ihl;
                        ushort srcPort = (ushort)((frame[udpOff] << 8) | frame[udpOff + 1]);
                        ushort dstPort = (ushort)((frame[udpOff + 2] << 8) | frame[udpOff + 3]);
                        int udpLen = (frame[udpOff + 4] << 8) | frame[udpOff + 5];
                        int payloadLen = Math.Max(0, Math.Min(udpLen - 8, maxIpEnd - (udpOff + 8)));
                        var payload = new byte[payloadLen];
                        if(payloadLen > 0) Array.Copy(frame, udpOff + 8, payload, 0, payloadLen);
                        return BuildUDP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, payload);
                    }
                    // TCP Echo Peer (proto == 6)
                    if(proto == 6 && maxIpEnd >= 14 + ihl + 20)
                    {
                        int tcpOff = 14 + ihl;
                        ushort srcPort = (ushort)((frame[tcpOff] << 8) | frame[tcpOff + 1]);
                        ushort dstPort = (ushort)((frame[tcpOff + 2] << 8) | frame[tcpOff + 3]);
                        uint seq = ReadBE32(frame, tcpOff + 4);
                        int dataOff = ((frame[tcpOff + 12] >> 4) & 0x0F) * 4;
                        byte flags = frame[tcpOff + 13];
                        if(dataOff < 20 || tcpOff + dataOff > maxIpEnd) return null;
                        int payloadLen = Math.Max(0, maxIpEnd - (tcpOff + dataOff));
                        string key = string.Format("{0}.{1}.{2}.{3}:{4}->{5}",
                            srcIp[0], srcIp[1], srcIp[2], srcIp[3], srcPort, dstPort);

                        bool isRst = (flags & 0x04) != 0;
                        bool isSyn = (flags & 0x02) != 0;
                        bool isFin = (flags & 0x01) != 0;
                        bool isAck = (flags & 0x10) != 0;

                        if(isRst)
                        {
                            node.TcpPeers.Remove(key);
                            node.MqttBroker?.OnTcpClosed(key, true);
                            node.ModbusServer?.OnTcpClosed(key);
                            return null;
                        }
                        if(isSyn && !isAck)
                        {
                            uint iss = 0x50000001u;
                            if(!node.TcpPeers.TryGetValue(key, out var conn))
                            {
                                conn = new TcpPeerConn { PeerIss = iss, PeerSeq = iss + 1, PeerAck = seq + 1, Established = false };
                                node.TcpPeers[key] = conn;
                            }
                            else
                            {
                                conn.PeerAck = seq + 1;
                            }
                            return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, conn.PeerIss, conn.PeerAck, 0x12, null);
                        }
                        if(!node.TcpPeers.TryGetValue(key, out var active))
                        {
                            return null;
                        }
                        if(isFin)
                        {
                            active.PeerAck = seq + (uint)payloadLen + 1;
                            uint finSeq = active.PeerSeq;
                            active.PeerSeq += 1;
                            node.TcpPeers.Remove(key);
                            node.MqttBroker?.OnTcpClosed(key, false);
                            node.ModbusServer?.OnTcpClosed(key);
                            return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, finSeq, active.PeerAck, 0x11, null);
                        }
                        if(payloadLen > 0)
                        {
                            active.Established = true;
                            var payload = new byte[payloadLen];
                            Array.Copy(frame, tcpOff + dataOff, payload, 0, payloadLen);
                            if(seq == active.PeerAck)
                            {
                                active.PeerAck += (uint)payloadLen;
                                byte[] appReply = null;
                                bool handledByService = false;
                                if(node.MqttBroker != null && dstPort == (ushort)node.MqttBroker.BrokerPort)
                                {
                                    handledByService = true;
                                    appReply = node.MqttBroker.HandleTcpStream(key, payload);
                                }
                                else if(node.ModbusServer != null && dstPort == (ushort)node.ModbusServer.ListenPort)
                                {
                                    handledByService = true;
                                    appReply = node.ModbusServer.HandleTcpStream(key, payload);
                                }
                                if(handledByService)
                                {
                                    if(appReply != null && appReply.Length > 0)
                                    {
                                        uint outSeq = active.PeerSeq;
                                        active.PeerSeq += (uint)appReply.Length;
                                        return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, outSeq, active.PeerAck, 0x18, appReply);
                                    }
                                    return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, active.PeerSeq, active.PeerAck, 0x10, null);
                                }
                                uint echoSeq = active.PeerSeq;
                                active.PeerSeq += (uint)payloadLen;
                                return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, echoSeq, active.PeerAck, 0x18, payload);
                            }
                            return BuildTCP(node.Mac, srcMac, node.Ip, srcIp, dstPort, srcPort, active.PeerSeq, active.PeerAck, 0x10, null);
                        }
                        if(isAck)
                        {
                            active.Established = true;
                        }
                    }
                }
            }
            return null;
        }

        private void RecordPacket(long seq, int inPort, int outMask, string action, byte[] frame)
        {
            if(!captureEnabled) return;
            ushort etherType = (ushort)((frame[12] << 8) | frame[13]);
            string proto = ClassifyProtocol(frame, etherType);
            string srcMac = FormatMacSlice(frame, 6);
            string dstMac = FormatMacSlice(frame, 0);
            string info = ExtractSummary(frame, etherType);
            packetLog.Add(string.Format("{0},{1},{2},{3},{4},{5},{6},{7},{8}",
                seq, inPort, outMask, action, proto, frame.Length, srcMac, dstMac, info));
            if(packetLog.Count > 64) packetLog.RemoveAt(0);
        }

        private static string ClassifyProtocol(byte[] frame, ushort etherType)
        {
            if(etherType == 0x0806) return "ARP";
            if(etherType == 0x86DD) return "IPv6";
            if(etherType == 0x0800 && frame.Length >= 34)
            {
                byte p = frame[23];
                if(p == 1) return "ICMP";
                if(p == 6) return "TCP";
                if(p == 17) return "UDP";
                return "IPv4";
            }
            return string.Format("0x{0:X4}", etherType);
        }

        private static string ExtractSummary(byte[] frame, ushort etherType)
        {
            if(etherType == 0x0806 && frame.Length >= 42)
            {
                ushort oper = (ushort)((frame[20] << 8) | frame[21]);
                return string.Format("{0}:{1}.{2}.{3}.{4}->{5}.{6}.{7}.{8}",
                    oper == 1 ? "REQ" : "REP",
                    frame[28], frame[29], frame[30], frame[31],
                    frame[38], frame[39], frame[40], frame[41]);
            }
            if(etherType == 0x0800 && frame.Length >= 34)
            {
                int ihl = (frame[14] & 0x0F) * 4;
                byte p = frame[23];
                if(p == 17 && ihl >= 20 && frame.Length >= 14 + ihl + 8)
                {
                    int u = 14 + ihl;
                    int sp = (frame[u] << 8) | frame[u + 1];
                    int dp = (frame[u + 2] << 8) | frame[u + 3];
                    int ulen = Math.Max(0, ((frame[u + 4] << 8) | frame[u + 5]) - 8);
                    return string.Format("{0}.{1}.{2}.{3}:{4}->{5}.{6}.{7}.{8}:{9}[len={10}]",
                        frame[26], frame[27], frame[28], frame[29], sp,
                        frame[30], frame[31], frame[32], frame[33], dp, ulen);
                }
                if(p == 6 && ihl >= 20 && frame.Length >= 14 + ihl + 20)
                {
                    int t = 14 + ihl;
                    int sp = (frame[t] << 8) | frame[t + 1];
                    int dp = (frame[t + 2] << 8) | frame[t + 3];
                    int doff = ((frame[t + 12] >> 4) & 0x0F) * 4;
                    int ipTot = (frame[16] << 8) | frame[17];
                    int plen = Math.Max(0, ipTot - ihl - doff);
                    string flg = FormatTcpFlags(frame[t + 13]);
                    return string.Format("{0}.{1}.{2}.{3}:{4}->{5}.{6}.{7}.{8}:{9}[{10}:len={11}]",
                        frame[26], frame[27], frame[28], frame[29], sp,
                        frame[30], frame[31], frame[32], frame[33], dp, flg, plen);
                }
                return string.Format("{0}.{1}.{2}.{3}->{4}.{5}.{6}.{7}",
                    frame[26], frame[27], frame[28], frame[29],
                    frame[30], frame[31], frame[32], frame[33]);
            }
            return string.Format("ET=0x{0:X4}", etherType);
        }

        private static string FormatTcpFlags(byte f)
        {
            var parts = new List<string>();
            if((f & 0x02) != 0) parts.Add("SYN");
            if((f & 0x01) != 0) parts.Add("FIN");
            if((f & 0x04) != 0) parts.Add("RST");
            if((f & 0x08) != 0) parts.Add("PSH");
            if((f & 0x10) != 0) parts.Add("ACK");
            return parts.Count == 0 ? "NONE" : string.Join("-", parts);
        }

        private static byte[] BuildARP(byte[] srcMac, byte[] srcIp, byte[] dstMac, byte[] dstIp, bool isReply)
        {
            var frame = new byte[42];
            if(isReply && dstMac != null) Array.Copy(dstMac, 0, frame, 0, 6);
            else for(int i = 0; i < 6; i++) frame[i] = 0xFF;
            Array.Copy(srcMac, 0, frame, 6, 6);
            frame[12] = 0x08; frame[13] = 0x06;
            frame[14] = 0x00; frame[15] = 0x01;
            frame[16] = 0x08; frame[17] = 0x00;
            frame[18] = 6;    frame[19] = 4;
            frame[20] = 0x00; frame[21] = (byte)(isReply ? 2 : 1);
            Array.Copy(srcMac, 0, frame, 22, 6);
            Array.Copy(srcIp, 0, frame, 28, 4);
            if(isReply && dstMac != null) Array.Copy(dstMac, 0, frame, 32, 6);
            Array.Copy(dstIp, 0, frame, 38, 4);
            return frame;
        }

        private static byte[] BuildICMP(byte[] srcMac, byte[] dstMac, byte[] srcIp, byte[] dstIp, bool isReply, int seq)
        {
            var payload = Encoding.ASCII.GetBytes(isReply ? "VSW-PONG" : "VSW-PING");
            int ipLen = 20 + 8 + payload.Length;
            var frame = new byte[14 + ipLen];
            Array.Copy(dstMac, 0, frame, 0, 6);
            Array.Copy(srcMac, 0, frame, 6, 6);
            frame[12] = 0x08; frame[13] = 0x00;

            int ipOff = 14;
            frame[ipOff + 0] = 0x45;
            frame[ipOff + 2] = (byte)(ipLen >> 8);
            frame[ipOff + 3] = (byte)(ipLen & 0xFF);
            frame[ipOff + 4] = 0x56; frame[ipOff + 5] = 0x53;
            frame[ipOff + 6] = 0x40;
            frame[ipOff + 8] = 64;
            frame[ipOff + 9] = 1;
            Array.Copy(srcIp, 0, frame, ipOff + 12, 4);
            Array.Copy(dstIp, 0, frame, ipOff + 16, 4);
            ushort ipCsum = Checksum16(frame, ipOff, 20);
            frame[ipOff + 10] = (byte)(ipCsum >> 8);
            frame[ipOff + 11] = (byte)(ipCsum & 0xFF);

            int icmpOff = ipOff + 20;
            frame[icmpOff + 0] = (byte)(isReply ? 0 : 8);
            frame[icmpOff + 4] = 0x40; frame[icmpOff + 5] = 0x07;
            frame[icmpOff + 6] = (byte)((seq >> 8) & 0xFF);
            frame[icmpOff + 7] = (byte)(seq & 0xFF);
            Array.Copy(payload, 0, frame, icmpOff + 8, payload.Length);
            ushort icmpCsum = Checksum16(frame, icmpOff, 8 + payload.Length);
            frame[icmpOff + 2] = (byte)(icmpCsum >> 8);
            frame[icmpOff + 3] = (byte)(icmpCsum & 0xFF);
            return frame;
        }

        private static byte[] BuildUDP(byte[] srcMac, byte[] dstMac, byte[] srcIp, byte[] dstIp, ushort srcPort, ushort dstPort, byte[] payload)
        {
            int pLen = payload == null ? 0 : payload.Length;
            int udpLen = 8 + pLen;
            int ipLen = 20 + udpLen;
            var frame = new byte[14 + ipLen];
            Array.Copy(dstMac, 0, frame, 0, 6);
            Array.Copy(srcMac, 0, frame, 6, 6);
            frame[12] = 0x08; frame[13] = 0x00;

            int ipOff = 14;
            frame[ipOff + 0] = 0x45;
            frame[ipOff + 2] = (byte)(ipLen >> 8);
            frame[ipOff + 3] = (byte)(ipLen & 0xFF);
            frame[ipOff + 4] = 0x56; frame[ipOff + 5] = 0x55;
            frame[ipOff + 6] = 0x40;
            frame[ipOff + 8] = 64;
            frame[ipOff + 9] = 17;
            Array.Copy(srcIp, 0, frame, ipOff + 12, 4);
            Array.Copy(dstIp, 0, frame, ipOff + 16, 4);
            ushort ipCsum = Checksum16(frame, ipOff, 20);
            frame[ipOff + 10] = (byte)(ipCsum >> 8);
            frame[ipOff + 11] = (byte)(ipCsum & 0xFF);

            int udpOff = ipOff + 20;
            frame[udpOff + 0] = (byte)(srcPort >> 8);
            frame[udpOff + 1] = (byte)(srcPort & 0xFF);
            frame[udpOff + 2] = (byte)(dstPort >> 8);
            frame[udpOff + 3] = (byte)(dstPort & 0xFF);
            frame[udpOff + 4] = (byte)(udpLen >> 8);
            frame[udpOff + 5] = (byte)(udpLen & 0xFF);
            if(pLen > 0) Array.Copy(payload, 0, frame, udpOff + 8, pLen);
            ushort udpCsum = TransportChecksum(srcIp, dstIp, 17, frame, udpOff, udpLen);
            if(udpCsum == 0) udpCsum = 0xFFFF;
            frame[udpOff + 6] = (byte)(udpCsum >> 8);
            frame[udpOff + 7] = (byte)(udpCsum & 0xFF);
            return frame;
        }

        private static byte[] BuildTCP(byte[] srcMac, byte[] dstMac, byte[] srcIp, byte[] dstIp,
            ushort srcPort, ushort dstPort, uint seq, uint ack, byte flags, byte[] payload)
        {
            int pLen = payload == null ? 0 : payload.Length;
            int tcpLen = 20 + pLen;
            int ipLen = 20 + tcpLen;
            var frame = new byte[14 + ipLen];
            Array.Copy(dstMac, 0, frame, 0, 6);
            Array.Copy(srcMac, 0, frame, 6, 6);
            frame[12] = 0x08; frame[13] = 0x00;

            int ipOff = 14;
            frame[ipOff + 0] = 0x45;
            frame[ipOff + 2] = (byte)(ipLen >> 8);
            frame[ipOff + 3] = (byte)(ipLen & 0xFF);
            frame[ipOff + 4] = 0x56; frame[ipOff + 5] = 0x54;
            frame[ipOff + 6] = 0x40;
            frame[ipOff + 8] = 64;
            frame[ipOff + 9] = 6;
            Array.Copy(srcIp, 0, frame, ipOff + 12, 4);
            Array.Copy(dstIp, 0, frame, ipOff + 16, 4);
            ushort ipCsum = Checksum16(frame, ipOff, 20);
            frame[ipOff + 10] = (byte)(ipCsum >> 8);
            frame[ipOff + 11] = (byte)(ipCsum & 0xFF);

            int tcpOff = ipOff + 20;
            frame[tcpOff + 0] = (byte)(srcPort >> 8);
            frame[tcpOff + 1] = (byte)(srcPort & 0xFF);
            frame[tcpOff + 2] = (byte)(dstPort >> 8);
            frame[tcpOff + 3] = (byte)(dstPort & 0xFF);
            WriteBE32(frame, tcpOff + 4, seq);
            WriteBE32(frame, tcpOff + 8, ack);
            frame[tcpOff + 12] = 0x50;
            frame[tcpOff + 13] = flags;
            frame[tcpOff + 14] = 0x10; frame[tcpOff + 15] = 0x00;
            if(pLen > 0) Array.Copy(payload, 0, frame, tcpOff + 20, pLen);
            ushort tcpCsum = TransportChecksum(srcIp, dstIp, 6, frame, tcpOff, tcpLen);
            frame[tcpOff + 16] = (byte)(tcpCsum >> 8);
            frame[tcpOff + 17] = (byte)(tcpCsum & 0xFF);
            return frame;
        }

        private static uint ReadBE32(byte[] buf, int off) =>
            ((uint)buf[off] << 24) | ((uint)buf[off + 1] << 16) | ((uint)buf[off + 2] << 8) | buf[off + 3];

        private static void WriteBE32(byte[] buf, int off, uint val)
        {
            buf[off + 0] = (byte)((val >> 24) & 0xFF);
            buf[off + 1] = (byte)((val >> 16) & 0xFF);
            buf[off + 2] = (byte)((val >> 8) & 0xFF);
            buf[off + 3] = (byte)(val & 0xFF);
        }

        private static ushort TransportChecksum(byte[] srcIp, byte[] dstIp, byte proto, byte[] buf, int offset, int length)
        {
            uint sum = 0;
            sum += (uint)((srcIp[0] << 8) | srcIp[1]);
            sum += (uint)((srcIp[2] << 8) | srcIp[3]);
            sum += (uint)((dstIp[0] << 8) | dstIp[1]);
            sum += (uint)((dstIp[2] << 8) | dstIp[3]);
            sum += proto;
            sum += (uint)length;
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

        private static bool IpEquals(byte[] a, byte[] b) => a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3];
        private static bool IpSliceEquals(byte[] buf, int off, byte[] ip) =>
            buf[off] == ip[0] && buf[off + 1] == ip[1] && buf[off + 2] == ip[2] && buf[off + 3] == ip[3];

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
