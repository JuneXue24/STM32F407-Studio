using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Network Debug Assistant for STM32F407 Studio (v0.18.0 Build 87).
    // Supports up to 8 concurrent TCP Server, TCP Client, and UDP sessions with
    // connection lifecycle management, HEX/UTF-8 payload TX/RX, auto-echo loopback,
    // optional W5500 peer bridging, and a 64-entry ring traffic log.
    public class XYDNetworkAssistant : IPeripheral
    {
        private sealed class NetSession
        {
            public int Id;
            public string Name;
            public string Proto; // tcp_server, tcp_client, udp
            public string State; // closed, listen, established, bound
            public int LocalPort;
            public string RemoteIP = "192.168.1.100";
            public int RemotePort = 5000;
            public string ConnectedPeerIP = "0.0.0.0";
            public int ConnectedPeerPort = 0;
            public bool AutoStart;
            public long TxFrames;
            public long RxFrames;
            public long TxBytes;
            public long RxBytes;
            public long ConnectCount;
        }

        private readonly object sync = new object();
        private readonly Dictionary<int, NetSession> sessions = new Dictionary<int, NetSession>();
        private readonly List<string> trafficLog = new List<string>();

        private string assistantName = "NetDebug-0";
        private string localIP = "192.168.1.10";
        private bool autoEcho = true;
        private bool captureLog = true;

        private long logSeq = 0;
        private long totalTxFrames = 0;
        private long totalRxFrames = 0;
        private long totalTxBytes = 0;
        private long totalRxBytes = 0;

        public XYDNetworkAssistant()
        {
            Reset();
        }

        public void Reset()
        {
            lock(sync)
            {
                trafficLog.Clear();
                logSeq = 0;
                totalTxFrames = 0;
                totalRxFrames = 0;
                totalTxBytes = 0;
                totalRxBytes = 0;
                foreach(var s in sessions.Values)
                {
                    s.TxFrames = 0;
                    s.RxFrames = 0;
                    s.TxBytes = 0;
                    s.RxBytes = 0;
                    s.ConnectCount = 0;
                    s.ConnectedPeerIP = "0.0.0.0";
                    s.ConnectedPeerPort = 0;
                    s.State = "closed";
                    if(s.AutoStart)
                    {
                        OpenSessionLocked(s, recordEvent: false);
                    }
                }
            }
        }

        public void ConfigureDefaults(string name, string ip, bool echo, bool capture)
        {
            lock(sync)
            {
                assistantName = Sanitize(name, "NetDebug-0");
                localIP = IsValidIPv4(ip) ? ip.Trim() : "192.168.1.10";
                autoEcho = echo;
                captureLog = capture;
            }
        }

        public void ConfigureSession(int id, string name, string proto, int localPort, string remoteIP, int remotePort, bool autoStart)
        {
            if(id < 0 || id >= 8) return;
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s))
                {
                    s = new NetSession { Id = id };
                    sessions[id] = s;
                }
                s.Name = Sanitize(name, "Session-" + id);
                s.Proto = NormalizeProto(proto);
                s.LocalPort = ClampPort(localPort, 5000 + id);
                s.RemoteIP = IsValidIPv4(remoteIP) ? remoteIP.Trim() : "192.168.1.100";
                s.RemotePort = ClampPort(remotePort, 5000);
                s.AutoStart = autoStart;
                s.State = "closed";
                s.ConnectedPeerIP = "0.0.0.0";
                s.ConnectedPeerPort = 0;
                if(autoStart)
                {
                    OpenSessionLocked(s, recordEvent: false);
                }
            }
        }

        public string OpenSession(int id)
        {
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                OpenSessionLocked(s, recordEvent: true);
                return "NETDBGACT_OK";
            }
        }

        public string CloseSession(int id)
        {
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                s.State = "closed";
                s.ConnectedPeerIP = "0.0.0.0";
                s.ConnectedPeerPort = 0;
                RecordLog(s.Id, "SYS", s.Proto, localIP + ":" + s.LocalPort, 0, "CLOSE");
                return "NETDBGACT_OK";
            }
        }

        public string SimulatePeerConnect(int id, string peerIP, int peerPort)
        {
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                if(s.Proto != "tcp_server") return "NETDBGACT_NOT_SERVER";
                if(s.State != "listen") return "NETDBGACT_NOT_LISTENING";
                if(!IsValidIPv4(peerIP) || peerPort < 1 || peerPort > 65535) return "NETDBGACT_INVALID_PEER";

                s.State = "established";
                s.ConnectedPeerIP = peerIP.Trim();
                s.ConnectedPeerPort = peerPort;
                s.ConnectCount++;
                RecordLog(s.Id, "SYS", s.Proto, s.ConnectedPeerIP + ":" + s.ConnectedPeerPort, 0, "CONNECT");
                return "NETDBGACT_OK";
            }
        }

        public string SimulatePeerDisconnect(int id)
        {
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                if(s.State != "established") return "NETDBGACT_NOT_CONNECTED";
                string peer = s.ConnectedPeerIP + ":" + s.ConnectedPeerPort;
                s.ConnectedPeerIP = "0.0.0.0";
                s.ConnectedPeerPort = 0;
                s.State = (s.Proto == "tcp_server") ? "listen" : "closed";
                RecordLog(s.Id, "SYS", s.Proto, peer, 0, "DISCONN");
                return "NETDBGACT_OK";
            }
        }

        public string SendHex(int id, string hexPayload, string dstIP, int dstPort)
        {
            var data = ParseHex(hexPayload);
            if(data == null || data.Length == 0 || data.Length > 1460)
            {
                return "NETDBGACT_INVALID_PAYLOAD";
            }
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                string endpoint;
                if(s.Proto == "udp")
                {
                    if(s.State != "bound") return "NETDBGACT_NOT_BOUND";
                    string ip = IsValidIPv4(dstIP) ? dstIP.Trim() : s.RemoteIP;
                    int port = (dstPort >= 1 && dstPort <= 65535) ? dstPort : s.RemotePort;
                    endpoint = ip + ":" + port;
                }
                else
                {
                    if(s.State != "established") return "NETDBGACT_NOT_CONNECTED";
                    endpoint = s.ConnectedPeerIP + ":" + s.ConnectedPeerPort;
                }

                s.TxFrames++;
                s.TxBytes += data.Length;
                totalTxFrames++;
                totalTxBytes += data.Length;
                string upperHex = BytesToHex(data);
                RecordLog(s.Id, "TX", s.Proto, endpoint, data.Length, upperHex);

                if(autoEcho)
                {
                    s.RxFrames++;
                    s.RxBytes += data.Length;
                    totalRxFrames++;
                    totalRxBytes += data.Length;
                    RecordLog(s.Id, "RX", s.Proto, endpoint, data.Length, upperHex);
                }
                return "NETDBGACT_OK";
            }
        }

        public string InjectReceiveHex(int id, string hexPayload, string srcIP, int srcPort)
        {
            var data = ParseHex(hexPayload);
            if(data == null || data.Length == 0 || data.Length > 1460)
            {
                return "NETDBGACT_INVALID_PAYLOAD";
            }
            lock(sync)
            {
                if(!sessions.TryGetValue(id, out var s)) return "NETDBGACT_NO_SESSION";
                string endpoint;
                if(s.Proto == "udp")
                {
                    if(s.State != "bound") return "NETDBGACT_NOT_BOUND";
                    string ip = IsValidIPv4(srcIP) ? srcIP.Trim() : s.RemoteIP;
                    int port = (srcPort >= 1 && srcPort <= 65535) ? srcPort : s.RemotePort;
                    endpoint = ip + ":" + port;
                }
                else
                {
                    if(s.State != "established") return "NETDBGACT_NOT_CONNECTED";
                    endpoint = s.ConnectedPeerIP + ":" + s.ConnectedPeerPort;
                }

                s.RxFrames++;
                s.RxBytes += data.Length;
                totalRxFrames++;
                totalRxBytes += data.Length;
                RecordLog(s.Id, "RX", s.Proto, endpoint, data.Length, BytesToHex(data));
                return "NETDBGACT_OK";
            }
        }

        public void SetAutoEcho(bool enabled)
        {
            lock(sync)
            {
                autoEcho = enabled;
            }
        }

        public void SetCaptureLog(bool enabled)
        {
            lock(sync)
            {
                captureLog = enabled;
            }
        }

        public void ClearLog()
        {
            lock(sync)
            {
                trafficLog.Clear();
            }
        }

        public string Snapshot()
        {
            lock(sync)
            {
                int activeCount = 0;
                foreach(var s in sessions.Values)
                {
                    if(s.State != "closed") activeCount++;
                }

                var header = string.Join(",",
                    assistantName,
                    localIP,
                    autoEcho ? 1 : 0,
                    captureLog ? 1 : 0,
                    sessions.Count,
                    activeCount,
                    totalTxFrames,
                    totalRxFrames,
                    totalTxBytes,
                    totalRxBytes
                );

                var keys = new List<int>(sessions.Keys);
                keys.Sort();
                var sessItems = new List<string>(keys.Count);
                foreach(var id in keys)
                {
                    var s = sessions[id];
                    sessItems.Add(string.Format("{0},{1},{2},{3},{4},{5},{6},{7},{8},{9},{10},{11},{12},{13}",
                        s.Id, s.Name, s.Proto, s.State, s.LocalPort, s.RemoteIP, s.RemotePort,
                        s.ConnectedPeerIP, s.ConnectedPeerPort, s.TxFrames, s.RxFrames, s.TxBytes, s.RxBytes, s.ConnectCount));
                }
                string sessStr = sessItems.Count == 0 ? "-" : string.Join(";", sessItems);
                string logStr = trafficLog.Count == 0 ? "-" : string.Join(";", trafficLog);
                return "NETDBG_" + header + "|" + sessStr + "|" + logStr;
            }
        }

        private void OpenSessionLocked(NetSession s, bool recordEvent)
        {
            if(s.Proto == "tcp_server")
            {
                s.State = "listen";
                s.ConnectedPeerIP = "0.0.0.0";
                s.ConnectedPeerPort = 0;
                if(recordEvent) RecordLog(s.Id, "SYS", s.Proto, localIP + ":" + s.LocalPort, 0, "LISTEN");
            }
            else if(s.Proto == "tcp_client")
            {
                s.State = "established";
                s.ConnectedPeerIP = s.RemoteIP;
                s.ConnectedPeerPort = s.RemotePort;
                s.ConnectCount++;
                if(recordEvent) RecordLog(s.Id, "SYS", s.Proto, s.RemoteIP + ":" + s.RemotePort, 0, "CONNECT");
            }
            else
            {
                s.State = "bound";
                s.ConnectedPeerIP = s.RemoteIP;
                s.ConnectedPeerPort = s.RemotePort;
                if(recordEvent) RecordLog(s.Id, "SYS", s.Proto, localIP + ":" + s.LocalPort, 0, "BOUND");
            }
        }

        private void RecordLog(int sessionId, string dir, string proto, string peer, int length, string payloadOrTag)
        {
            if(!captureLog) return;
            logSeq++;
            string cleanTag = string.IsNullOrEmpty(payloadOrTag) ? "-" : payloadOrTag;
            trafficLog.Add(string.Format("{0},{1},{2},{3},{4},{5},{6}",
                logSeq, sessionId, dir, proto, peer, length, cleanTag));
            if(trafficLog.Count > 64) trafficLog.RemoveAt(0);
        }

        private static string NormalizeProto(string proto)
        {
            var p = (proto ?? "").Trim().ToLowerInvariant();
            if(p == "tcp_server" || p == "tcp_client" || p == "udp") return p;
            return "tcp_server";
        }

        private static int ClampPort(int port, int fallback) => (port >= 1 && port <= 65535) ? port : fallback;

        private static string Sanitize(string input, string fallback)
        {
            if(string.IsNullOrWhiteSpace(input)) return fallback;
            return input.Trim().Replace(",", "_").Replace(";", "_").Replace("|", "_");
        }

        private static bool IsValidIPv4(string text)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split('.');
            if(parts.Length != 4) return false;
            for(int i = 0; i < 4; i++)
            {
                if(!byte.TryParse(parts[i], out _)) return false;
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

        private static string BytesToHex(byte[] data)
        {
            var sb = new StringBuilder(data.Length * 2);
            for(int i = 0; i < data.Length; i++) sb.Append(data[i].ToString("X2"));
            return sb.ToString();
        }
    }
}
