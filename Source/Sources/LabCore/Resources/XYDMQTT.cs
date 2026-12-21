using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    // MQTT 3.1.1 Lab Environment for STM32F407 Studio (v0.18.1 Build 88).
    // Simulates a local MQTT Broker + STM32 Client session lifecycle with
    // Publish/Subscribe, MQTT 3.1.1 '+' and '#' wildcard topic matching,
    // QoS 0/1/2 tracking, Retained messages, Last Will & Testament (LWT),
    // unexpected disconnect injection, auto-reconnect, keep-alive PING, and
    // a 64-entry ring event log.
    public class XYDMQTTBroker : IPeripheral
    {
        private sealed class Subscription
        {
            public string TopicFilter;
            public int QoS;
            public long DeliveredCount;
        }

        private sealed class RetainedEntry
        {
            public string Topic;
            public int QoS;
            public byte[] Payload;
        }

        private sealed class TcpStreamSession
        {
            public readonly List<byte> RxBuffer = new List<byte>();
            public bool WaitingSplit;
            public bool CleanDisconnected;
            public ushort LastQos1Pid;
            public bool HasLastQos1Pid;
        }

        private readonly object sync = new object();
        private readonly List<Subscription> subscriptions = new List<Subscription>();
        private readonly List<Subscription> initialSubscriptions = new List<Subscription>();
        private readonly Dictionary<string, RetainedEntry> retained = new Dictionary<string, RetainedEntry>();
        private readonly List<string> eventLog = new List<string>();
        private readonly Dictionary<string, TcpStreamSession> tcpSessions = new Dictionary<string, TcpStreamSession>();

        private string brokerName = "MQTT-Lab-0";
        private string brokerIP = "192.168.1.50";
        private int brokerPort = 1883;
        private string clientId = "stm32f407-node-01";
        private bool cleanSession = false;
        private int keepAliveSec = 60;
        private bool autoReconnect = true;
        private int reconnectIntervalMS = 3000;
        private bool autoConnect = true;

        private string lwtTopic = "stm32/status";
        private byte[] lwtPayload = Encoding.UTF8.GetBytes("offline");
        private int lwtQos = 1;
        private bool lwtRetain = true;

        private string state = "disconnected"; // disconnected, connecting, connected, reconnecting
        private long logSeq = 0;
        private long connectCount = 0;
        private long disconnectCount = 0;
        private long reconnectAttempts = 0;
        private long pubTxCount = 0;
        private long pubRxCount = 0;
        private long pingCount = 0;

        // TCP byte-stream adapter diagnostics (v0.35.2)
        private long tcpRxChunks = 0;
        private long tcpRxBytes = 0;
        private long tcpTxBytes = 0;
        private long wirePacketsDecoded = 0;
        private long splitPacketReassemblies = 0;
        private long coalescedPacketBatches = 0;
        private long qos0PubCount = 0;
        private long qos1PubCount = 0;
        private long qos1DupCount = 0;
        private long pubAckSentCount = 0;
        private long pubAckDroppedCount = 0;
        private int dropNextPubAckCount = 0;

        public string BrokerName { get { lock(sync) { return brokerName; } } }
        public string BrokerIP { get { lock(sync) { return brokerIP; } } }
        public int BrokerPort { get { lock(sync) { return brokerPort; } } }

        public XYDMQTTBroker()
        {
            Reset();
        }

        public void Reset()
        {
            lock(sync)
            {
                eventLog.Clear();
                retained.Clear();
                subscriptions.Clear();
                tcpSessions.Clear();
                foreach(var sub in initialSubscriptions)
                {
                    subscriptions.Add(new Subscription
                    {
                        TopicFilter = sub.TopicFilter,
                        QoS = sub.QoS,
                        DeliveredCount = 0
                    });
                }
                logSeq = 0;
                connectCount = 0;
                disconnectCount = 0;
                reconnectAttempts = 0;
                pubTxCount = 0;
                pubRxCount = 0;
                pingCount = 0;
                tcpRxChunks = 0;
                tcpRxBytes = 0;
                tcpTxBytes = 0;
                wirePacketsDecoded = 0;
                splitPacketReassemblies = 0;
                coalescedPacketBatches = 0;
                qos0PubCount = 0;
                qos1PubCount = 0;
                qos1DupCount = 0;
                pubAckSentCount = 0;
                pubAckDroppedCount = 0;
                dropNextPubAckCount = 0;
                state = "disconnected";
                if(autoConnect)
                {
                    state = "connected";
                    connectCount = 1;
                    RecordLog("CONN", clientId, 0, false, 0, "CONNACK_OK");
                }
            }
        }

        public void ConfigureDefaults(string name, string ip, int port, string client, bool clean, int keepAlive, bool autoReconn, int reconnMs, bool autoConn)
        {
            lock(sync)
            {
                brokerName = Sanitize(name, "MQTT-Lab-0");
                brokerIP = IsValidIPv4(ip) ? ip.Trim() : "192.168.1.50";
                brokerPort = (port >= 1 && port <= 65535) ? port : 1883;
                clientId = Sanitize(client, "stm32f407-node-01");
                cleanSession = clean;
                keepAliveSec = (keepAlive >= 5 && keepAlive <= 3600) ? keepAlive : 60;
                autoReconnect = autoReconn;
                reconnectIntervalMS = (reconnMs >= 100 && reconnMs <= 60000) ? reconnMs : 3000;
                autoConnect = autoConn;
                state = autoConnect ? "connected" : "disconnected";
                connectCount = autoConnect ? 1 : 0;
            }
        }

        public void ConfigureLWT(string topic, string payloadHex, int qos, bool retain)
        {
            lock(sync)
            {
                lwtTopic = IsValidPublishTopic(topic) ? topic.Trim() : "";
                var parsed = ParseHex(payloadHex);
                lwtPayload = parsed ?? Array.Empty<byte>();
                lwtQos = ClampQoS(qos);
                lwtRetain = retain;
            }
        }

        public void ConfigureSubscription(string topicFilter, int qos)
        {
            if(!IsValidTopicFilter(topicFilter)) return;
            lock(sync)
            {
                string filter = topicFilter.Trim();
                int q = ClampQoS(qos);
                UpsertSubscription(initialSubscriptions, filter, q);
                UpsertSubscription(subscriptions, filter, q);
            }
        }

        public string Connect()
        {
            lock(sync)
            {
                if(state == "connected") return "MQTTACT_ALREADY_CONNECTED";
                if(cleanSession)
                {
                    subscriptions.Clear();
                }
                state = "connected";
                connectCount++;
                RecordLog("CONN", clientId, 0, false, 0, cleanSession ? "CONNACK_CLEAN" : "CONNACK_RESUME");
                return "MQTTACT_OK";
            }
        }

        public string Disconnect(bool unexpected)
        {
            lock(sync)
            {
                if(state == "disconnected") return "MQTTACT_NOT_CONNECTED";
                bool wasConnected = (state == "connected");
                disconnectCount++;
                if(unexpected)
                {
                    state = autoReconnect ? "reconnecting" : "disconnected";
                    RecordLog("DISC", clientId, 0, false, 0, "UNEXPECTED_DROP");
                    if(wasConnected && !string.IsNullOrEmpty(lwtTopic))
                    {
                        DeliverLwtLocked();
                    }
                }
                else
                {
                    state = "disconnected";
                    if(cleanSession)
                    {
                        subscriptions.Clear();
                    }
                    RecordLog("DISC", clientId, 0, false, 0, "CLEAN_DISCONNECT");
                }
                return "MQTTACT_OK";
            }
        }

        public string TriggerReconnect()
        {
            lock(sync)
            {
                if(state == "connected") return "MQTTACT_ALREADY_CONNECTED";
                reconnectAttempts++;
                if(cleanSession)
                {
                    subscriptions.Clear();
                }
                state = "connected";
                connectCount++;
                RecordLog("RECONN", clientId, 0, false, 0,
                    cleanSession ? ("ATTEMPT_" + reconnectAttempts + "_CLEAN") : ("ATTEMPT_" + reconnectAttempts + "_RESTORED_" + subscriptions.Count));
                // Deliver any retained messages matching active subscriptions after reconnect
                foreach(var entry in retained.Values)
                {
                    DeliverToMatchingSubscriptionsLocked(entry.Topic, entry.Payload, entry.QoS, true);
                }
                return "MQTTACT_OK";
            }
        }

        public string Subscribe(string topicFilter, int qos)
        {
            if(!IsValidTopicFilter(topicFilter)) return "MQTTACT_INVALID_FILTER";
            lock(sync)
            {
                if(state != "connected") return "MQTTACT_NOT_CONNECTED";
                string filter = topicFilter.Trim();
                int q = ClampQoS(qos);
                bool exists = subscriptions.Exists(s => s.TopicFilter == filter);
                if(!exists && subscriptions.Count >= 16) return "MQTTACT_SUB_FULL";
                UpsertSubscription(subscriptions, filter, q);
                RecordLog("SUB", filter, q, false, 0, "SUBACK_QOS" + q);

                // Deliver matching retained messages immediately per MQTT 3.1.1 section 3.3.1.3
                foreach(var entry in retained.Values)
                {
                    if(TopicMatches(filter, entry.Topic))
                    {
                        int effectiveQos = Math.Min(q, entry.QoS);
                        pubRxCount++;
                        var sub = subscriptions.Find(s => s.TopicFilter == filter);
                        if(sub != null) sub.DeliveredCount++;
                        RecordLog("PUB_RX", entry.Topic, effectiveQos, true, entry.Payload.Length, BytesToHex(entry.Payload));
                    }
                }
                return "MQTTACT_OK";
            }
        }

        public string Unsubscribe(string topicFilter)
        {
            if(string.IsNullOrWhiteSpace(topicFilter)) return "MQTTACT_INVALID_FILTER";
            lock(sync)
            {
                if(state != "connected") return "MQTTACT_NOT_CONNECTED";
                string filter = topicFilter.Trim();
                int removed = subscriptions.RemoveAll(s => s.TopicFilter == filter);
                if(removed == 0) return "MQTTACT_NOT_SUBSCRIBED";
                RecordLog("UNSUB", filter, 0, false, 0, "UNSUBACK");
                return "MQTTACT_OK";
            }
        }

        public string Publish(string topic, string payloadHex, int qos, bool retain, string source)
        {
            if(!IsValidPublishTopic(topic)) return "MQTTACT_INVALID_TOPIC";
            byte[] data;
            if(string.IsNullOrWhiteSpace(payloadHex) || payloadHex.Trim() == "-")
            {
                data = Array.Empty<byte>();
            }
            else
            {
                data = ParseHex(payloadHex);
                if(data == null || data.Length > 1024) return "MQTTACT_INVALID_PAYLOAD";
            }
            lock(sync)
            {
                string cleanTopic = topic.Trim();
                int q = ClampQoS(qos);
                bool fromClient = !string.Equals(source, "BROKER", StringComparison.OrdinalIgnoreCase);
                if(fromClient && state != "connected") return "MQTTACT_NOT_CONNECTED";

                if(retain)
                {
                    if(data.Length == 0)
                    {
                        retained.Remove(cleanTopic);
                    }
                    else if(retained.ContainsKey(cleanTopic) || retained.Count < 16)
                    {
                        retained[cleanTopic] = new RetainedEntry
                        {
                            Topic = cleanTopic,
                            QoS = q,
                            Payload = data
                        };
                    }
                }

                if(fromClient)
                {
                    pubTxCount++;
                    RecordLog("PUB_TX", cleanTopic, q, retain, data.Length, data.Length == 0 ? "-" : BytesToHex(data));
                }

                if(state == "connected")
                {
                    DeliverToMatchingSubscriptionsLocked(cleanTopic, data, q, retain);
                }
                return "MQTTACT_OK";
            }
        }

        public string SendPing()
        {
            lock(sync)
            {
                if(state != "connected") return "MQTTACT_NOT_CONNECTED";
                pingCount++;
                RecordLog("PING", clientId, 0, false, 0, "PINGRESP");
                return "MQTTACT_OK";
            }
        }

        public void SetAutoReconnect(bool enabled)
        {
            lock(sync)
            {
                autoReconnect = enabled;
            }
        }

        public void SetCleanSession(bool enabled)
        {
            lock(sync)
            {
                cleanSession = enabled;
            }
        }

        public void ClearRetained(string topic)
        {
            lock(sync)
            {
                if(string.IsNullOrWhiteSpace(topic) || topic.Trim() == "-")
                {
                    retained.Clear();
                }
                else
                {
                    retained.Remove(topic.Trim());
                }
            }
        }

        public void ClearLog()
        {
            lock(sync)
            {
                eventLog.Clear();
            }
        }

        public void SetDropNextPubAck(int count)
        {
            lock(sync)
            {
                dropNextPubAckCount = Math.Max(0, Math.Min(16, count));
            }
        }

        public string StreamDiagnostics()
        {
            lock(sync)
            {
                return "MQTTSTREAM_" + string.Join(",",
                    tcpRxChunks,
                    tcpRxBytes,
                    tcpTxBytes,
                    wirePacketsDecoded,
                    splitPacketReassemblies,
                    coalescedPacketBatches,
                    qos0PubCount,
                    qos1PubCount,
                    qos1DupCount,
                    pubAckSentCount,
                    pubAckDroppedCount,
                    tcpSessions.Count
                );
            }
        }

        public byte[] HandleTcpStream(string clientEndpoint, byte[] chunk)
        {
            if(chunk == null || chunk.Length == 0) return Array.Empty<byte>();
            string key = Sanitize(clientEndpoint, "tcp-client");
            var outBytes = new List<byte>();

            lock(sync)
            {
                tcpRxChunks++;
                tcpRxBytes += chunk.Length;
                if(!tcpSessions.TryGetValue(key, out var session))
                {
                    session = new TcpStreamSession();
                    tcpSessions[key] = session;
                }
                session.RxBuffer.AddRange(chunk);
                if(session.RxBuffer.Count > 8192)
                {
                    session.RxBuffer.Clear();
                    session.WaitingSplit = false;
                    return Array.Empty<byte>();
                }

                int decodedInChunk = 0;
                while(session.RxBuffer.Count >= 2)
                {
                    if(!TryDecodeRemainingLength(session.RxBuffer, out int remLen, out int headerLen))
                    {
                        if(remLen == -2)
                        {
                            session.RxBuffer.Clear();
                            session.WaitingSplit = false;
                            break;
                        }
                        session.WaitingSplit = true;
                        break;
                    }
                    int totalLen = headerLen + remLen;
                    if(totalLen > 4096)
                    {
                        session.RxBuffer.Clear();
                        session.WaitingSplit = false;
                        break;
                    }
                    if(session.RxBuffer.Count < totalLen)
                    {
                        session.WaitingSplit = true;
                        break;
                    }

                    var packet = new byte[totalLen];
                    session.RxBuffer.CopyTo(0, packet, 0, totalLen);
                    session.RxBuffer.RemoveRange(0, totalLen);

                    if(session.WaitingSplit)
                    {
                        splitPacketReassemblies++;
                        session.WaitingSplit = false;
                    }

                    decodedInChunk++;
                    wirePacketsDecoded++;
                    ProcessWirePacketLocked(session, packet, headerLen, outBytes);
                }

                if(decodedInChunk >= 2)
                {
                    coalescedPacketBatches++;
                }
                if(outBytes.Count > 0)
                {
                    tcpTxBytes += outBytes.Count;
                }
                return outBytes.ToArray();
            }
        }

        public void OnTcpClosed(string clientEndpoint, bool unexpected)
        {
            string key = Sanitize(clientEndpoint, "tcp-client");
            lock(sync)
            {
                bool clean = false;
                if(tcpSessions.TryGetValue(key, out var session))
                {
                    clean = session.CleanDisconnected;
                    tcpSessions.Remove(key);
                }
                if(unexpected && !clean && state == "connected")
                {
                    disconnectCount++;
                    state = autoReconnect ? "reconnecting" : "disconnected";
                    RecordLog("DISC", clientId, 0, false, 0, "UNEXPECTED_DROP");
                    if(!string.IsNullOrEmpty(lwtTopic))
                    {
                        DeliverLwtLocked();
                    }
                }
            }
        }

        private void ProcessWirePacketLocked(TcpStreamSession session, byte[] pkt, int payloadStart, List<byte> outBytes)
        {
            byte b0 = pkt[0];
            int pktType = (b0 >> 4) & 0x0F;
            int idx = payloadStart;

            switch(pktType)
            {
                case 1: // CONNECT
                {
                    if(!TryReadMqttString(pkt, ref idx, out _)) return;
                    if(idx + 4 > pkt.Length) return;
                    idx++;
                    byte flags = pkt[idx++];
                    int ka = (pkt[idx] << 8) | pkt[idx + 1];
                    idx += 2;
                    bool clean = (flags & 0x02) != 0;
                    bool willFlag = (flags & 0x04) != 0;
                    int wQos = (flags >> 3) & 0x03;
                    bool wRetain = (flags & 0x20) != 0;

                    if(TryReadMqttString(pkt, ref idx, out string cid) && !string.IsNullOrWhiteSpace(cid))
                    {
                        clientId = Sanitize(cid, clientId);
                    }
                    if(willFlag)
                    {
                        if(TryReadMqttString(pkt, ref idx, out string wt) && TryReadMqttBytes(pkt, ref idx, out byte[] wp))
                        {
                            lwtTopic = IsValidPublishTopic(wt) ? wt.Trim() : lwtTopic;
                            lwtPayload = wp ?? Array.Empty<byte>();
                            lwtQos = ClampQoS(wQos);
                            lwtRetain = wRetain;
                        }
                    }

                    bool isReconnect = (state == "reconnecting") || (disconnectCount > 0);
                    cleanSession = clean;
                    if(ka >= 5 && ka <= 3600) keepAliveSec = ka;
                    bool sessionPresent = !clean && (connectCount > 0);
                    if(clean)
                    {
                        subscriptions.Clear();
                    }
                    state = "connected";
                    connectCount++;
                    session.CleanDisconnected = false;

                    if(isReconnect)
                    {
                        reconnectAttempts++;
                        RecordLog("RECONN", clientId, 0, false, 0,
                            clean ? ("WIRE_RECONN_" + reconnectAttempts + "_CLEAN")
                                  : ("WIRE_RECONN_" + reconnectAttempts + "_RESTORED_" + subscriptions.Count));
                    }
                    else
                    {
                        RecordLog("CONN", clientId, 0, false, 0, clean ? "CONNACK_CLEAN" : "CONNACK_RESUME");
                    }

                    outBytes.Add(0x20);
                    outBytes.Add(0x02);
                    outBytes.Add((byte)(sessionPresent ? 0x01 : 0x00));
                    outBytes.Add(0x00);
                    break;
                }
                case 3: // PUBLISH
                {
                    if(state != "connected") return;
                    bool dup = (b0 & 0x08) != 0;
                    int qos = ClampQoS((b0 >> 1) & 0x03);
                    bool retain = (b0 & 0x01) != 0;

                    if(!TryReadMqttString(pkt, ref idx, out string topic) || !IsValidPublishTopic(topic)) return;
                    ushort pid = 0;
                    if(qos > 0)
                    {
                        if(idx + 2 > pkt.Length) return;
                        pid = (ushort)((pkt[idx] << 8) | pkt[idx + 1]);
                        idx += 2;
                    }
                    int pLen = Math.Max(0, pkt.Length - idx);
                    var payload = new byte[pLen];
                    if(pLen > 0) Buffer.BlockCopy(pkt, idx, payload, 0, pLen);

                    string cleanTopic = topic.Trim();
                    if(qos == 0) qos0PubCount++;
                    else
                    {
                        qos1PubCount++;
                        if(dup) qos1DupCount++;
                    }

                    bool isDuplicateQos1 = (qos == 1 && dup && session.HasLastQos1Pid && session.LastQos1Pid == pid);
                    if(qos == 1)
                    {
                        session.LastQos1Pid = pid;
                        session.HasLastQos1Pid = true;
                    }

                    if(!isDuplicateQos1)
                    {
                        if(retain)
                        {
                            if(payload.Length == 0) retained.Remove(cleanTopic);
                            else if(retained.ContainsKey(cleanTopic) || retained.Count < 16)
                            {
                                retained[cleanTopic] = new RetainedEntry { Topic = cleanTopic, QoS = qos, Payload = payload };
                            }
                        }
                        pubTxCount++;
                        RecordLog("PUB_TX", cleanTopic, qos, retain, payload.Length,
                            payload.Length == 0 ? "-" : BytesToHex(payload));

                        bool matched = DeliverToMatchingSubscriptionsLocked(cleanTopic, payload, qos, retain);
                        if(matched)
                        {
                            AppendWirePublish(outBytes, cleanTopic, payload, 0, retain, 0);
                        }
                    }

                    if(qos == 1)
                    {
                        if(dropNextPubAckCount > 0)
                        {
                            dropNextPubAckCount--;
                            pubAckDroppedCount++;
                        }
                        else
                        {
                            pubAckSentCount++;
                            outBytes.Add(0x40);
                            outBytes.Add(0x02);
                            outBytes.Add((byte)(pid >> 8));
                            outBytes.Add((byte)(pid & 0xFF));
                        }
                    }
                    else if(qos == 2)
                    {
                        outBytes.Add(0x50);
                        outBytes.Add(0x02);
                        outBytes.Add((byte)(pid >> 8));
                        outBytes.Add((byte)(pid & 0xFF));
                    }
                    break;
                }
                case 6: // PUBREL
                {
                    if(idx + 2 > pkt.Length) return;
                    outBytes.Add(0x70);
                    outBytes.Add(0x02);
                    outBytes.Add(pkt[idx]);
                    outBytes.Add(pkt[idx + 1]);
                    break;
                }
                case 8: // SUBSCRIBE
                {
                    if(state != "connected" || idx + 2 > pkt.Length) return;
                    byte pidHi = pkt[idx++];
                    byte pidLo = pkt[idx++];
                    var granted = new List<byte>();
                    var matchedRetained = new List<RetainedEntry>();
                    while(idx < pkt.Length)
                    {
                        if(!TryReadMqttString(pkt, ref idx, out string filter)) break;
                        if(idx >= pkt.Length) break;
                        int reqQos = ClampQoS(pkt[idx++] & 0x03);
                        if(!IsValidTopicFilter(filter))
                        {
                            granted.Add(0x80);
                            continue;
                        }
                        string f = filter.Trim();
                        UpsertSubscription(subscriptions, f, reqQos);
                        RecordLog("SUB", f, reqQos, false, 0, "SUBACK_QOS" + reqQos);
                        granted.Add((byte)reqQos);
                        foreach(var entry in retained.Values)
                        {
                            if(TopicMatches(f, entry.Topic))
                            {
                                matchedRetained.Add(entry);
                            }
                        }
                    }
                    outBytes.Add(0x90);
                    AppendVarint(outBytes, 2 + granted.Count);
                    outBytes.Add(pidHi);
                    outBytes.Add(pidLo);
                    outBytes.AddRange(granted);

                    foreach(var entry in matchedRetained)
                    {
                        pubRxCount++;
                        RecordLog("PUB_RX", entry.Topic, 0, true, entry.Payload.Length, BytesToHex(entry.Payload));
                        AppendWirePublish(outBytes, entry.Topic, entry.Payload, 0, true, 0);
                    }
                    break;
                }
                case 10: // UNSUBSCRIBE
                {
                    if(state != "connected" || idx + 2 > pkt.Length) return;
                    byte pidHi = pkt[idx++];
                    byte pidLo = pkt[idx++];
                    while(idx < pkt.Length)
                    {
                        if(!TryReadMqttString(pkt, ref idx, out string filter)) break;
                        string f = filter.Trim();
                        subscriptions.RemoveAll(s => s.TopicFilter == f);
                        RecordLog("UNSUB", f, 0, false, 0, "UNSUBACK");
                    }
                    outBytes.Add(0xB0);
                    outBytes.Add(0x02);
                    outBytes.Add(pidHi);
                    outBytes.Add(pidLo);
                    break;
                }
                case 12: // PINGREQ
                {
                    if(state != "connected") return;
                    pingCount++;
                    RecordLog("PING", clientId, 0, false, 0, "PINGRESP");
                    outBytes.Add(0xD0);
                    outBytes.Add(0x00);
                    break;
                }
                case 14: // DISCONNECT
                {
                    session.CleanDisconnected = true;
                    if(state != "disconnected")
                    {
                        disconnectCount++;
                        state = "disconnected";
                        if(cleanSession) subscriptions.Clear();
                        RecordLog("DISC", clientId, 0, false, 0, "CLEAN_DISCONNECT");
                    }
                    break;
                }
            }
        }

        private static bool TryDecodeRemainingLength(List<byte> buf, out int remLen, out int headerLen)
        {
            remLen = 0;
            headerLen = 0;
            int multiplier = 1;
            int pos = 1;
            while(pos < buf.Count)
            {
                byte encoded = buf[pos++];
                remLen += (encoded & 0x7F) * multiplier;
                if((encoded & 0x80) == 0)
                {
                    headerLen = pos;
                    return true;
                }
                multiplier *= 128;
                if(multiplier > 128 * 128 * 128)
                {
                    remLen = -2;
                    return false;
                }
            }
            remLen = -1;
            return false;
        }

        private static bool TryReadMqttString(byte[] buf, ref int idx, out string value)
        {
            value = "";
            if(idx + 2 > buf.Length) return false;
            int len = (buf[idx] << 8) | buf[idx + 1];
            idx += 2;
            if(idx + len > buf.Length) return false;
            value = Encoding.UTF8.GetString(buf, idx, len);
            idx += len;
            return true;
        }

        private static bool TryReadMqttBytes(byte[] buf, ref int idx, out byte[] value)
        {
            value = Array.Empty<byte>();
            if(idx + 2 > buf.Length) return false;
            int len = (buf[idx] << 8) | buf[idx + 1];
            idx += 2;
            if(idx + len > buf.Length) return false;
            value = new byte[len];
            if(len > 0) Buffer.BlockCopy(buf, idx, value, 0, len);
            idx += len;
            return true;
        }

        private static void AppendVarint(List<byte> dst, int value)
        {
            int x = value;
            do
            {
                byte encoded = (byte)(x & 0x7F);
                x >>= 7;
                if(x > 0) encoded |= 0x80;
                dst.Add(encoded);
            } while(x > 0);
        }

        private static void AppendWirePublish(List<byte> dst, string topic, byte[] payload, int qos, bool retain, ushort pid)
        {
            var topicBytes = Encoding.UTF8.GetBytes(topic);
            int pLen = payload == null ? 0 : payload.Length;
            int remLen = 2 + topicBytes.Length + (qos > 0 ? 2 : 0) + pLen;
            byte flags = (byte)(0x30 | ((qos & 0x03) << 1) | (retain ? 0x01 : 0x00));
            dst.Add(flags);
            AppendVarint(dst, remLen);
            dst.Add((byte)(topicBytes.Length >> 8));
            dst.Add((byte)(topicBytes.Length & 0xFF));
            dst.AddRange(topicBytes);
            if(qos > 0)
            {
                dst.Add((byte)(pid >> 8));
                dst.Add((byte)(pid & 0xFF));
            }
            if(pLen > 0) dst.AddRange(payload);
        }

        public string Snapshot()
        {
            lock(sync)
            {
                var header = string.Join(",",
                    brokerName,
                    brokerIP,
                    brokerPort,
                    clientId,
                    state,
                    cleanSession ? 1 : 0,
                    keepAliveSec,
                    autoReconnect ? 1 : 0,
                    reconnectIntervalMS,
                    connectCount,
                    disconnectCount,
                    reconnectAttempts,
                    pubTxCount,
                    pubRxCount,
                    pingCount
                );

                var subItems = new List<string>(subscriptions.Count);
                foreach(var s in subscriptions)
                {
                    subItems.Add(string.Format("{0},{1},{2}", SanitizeTopic(s.TopicFilter), s.QoS, s.DeliveredCount));
                }
                string subStr = subItems.Count == 0 ? "-" : string.Join(";", subItems);

                var retKeys = new List<string>(retained.Keys);
                retKeys.Sort(StringComparer.Ordinal);
                var retItems = new List<string>(retKeys.Count);
                foreach(var k in retKeys)
                {
                    var r = retained[k];
                    retItems.Add(string.Format("{0},{1},{2},{3}", SanitizeTopic(r.Topic), r.QoS, r.Payload.Length, BytesToHex(r.Payload)));
                }
                string retStr = retItems.Count == 0 ? "-" : string.Join(";", retItems);

                string logStr = eventLog.Count == 0 ? "-" : string.Join(";", eventLog);
                return "MQTT_" + header + "|" + subStr + "|" + retStr + "|" + logStr;
            }
        }

        private void DeliverLwtLocked()
        {
            if(lwtRetain && lwtPayload.Length > 0 && (retained.ContainsKey(lwtTopic) || retained.Count < 16))
            {
                retained[lwtTopic] = new RetainedEntry
                {
                    Topic = lwtTopic,
                    QoS = lwtQos,
                    Payload = lwtPayload
                };
            }
            RecordLog("LWT", lwtTopic, lwtQos, lwtRetain, lwtPayload.Length,
                lwtPayload.Length == 0 ? "-" : BytesToHex(lwtPayload));
        }

        private bool DeliverToMatchingSubscriptionsLocked(string topic, byte[] payload, int publishQos, bool retainFlag)
        {
            int matchedMaxQos = -1;
            foreach(var sub in subscriptions)
            {
                if(TopicMatches(sub.TopicFilter, topic))
                {
                    sub.DeliveredCount++;
                    int granted = Math.Min(sub.QoS, publishQos);
                    if(granted > matchedMaxQos) matchedMaxQos = granted;
                }
            }
            if(matchedMaxQos >= 0)
            {
                pubRxCount++;
                RecordLog("PUB_RX", topic, matchedMaxQos, retainFlag, payload.Length,
                    payload.Length == 0 ? "-" : BytesToHex(payload));
                return true;
            }
            return false;
        }

        private void RecordLog(string evType, string topic, int qos, bool retain, int length, string payloadOrTag)
        {
            logSeq++;
            string cleanTag = string.IsNullOrEmpty(payloadOrTag) ? "-" : payloadOrTag;
            eventLog.Add(string.Format("{0},{1},{2},{3},{4},{5},{6}",
                logSeq, evType, SanitizeTopic(topic), qos, retain ? 1 : 0, length, cleanTag));
            if(eventLog.Count > 64) eventLog.RemoveAt(0);
        }

        private static void UpsertSubscription(List<Subscription> list, string filter, int qos)
        {
            var existing = list.Find(s => s.TopicFilter == filter);
            if(existing != null)
            {
                existing.QoS = qos;
            }
            else if(list.Count < 16)
            {
                list.Add(new Subscription { TopicFilter = filter, QoS = qos, DeliveredCount = 0 });
            }
        }

        public static bool TopicMatches(string filter, string topic)
        {
            if(string.IsNullOrEmpty(filter) || string.IsNullOrEmpty(topic)) return false;
            var fLevels = filter.Split('/');
            var tLevels = topic.Split('/');
            for(int i = 0; i < fLevels.Length; i++)
            {
                string fl = fLevels[i];
                if(fl == "#") return true;
                if(i >= tLevels.Length) return false;
                if(fl != "+" && fl != tLevels[i]) return false;
            }
            return fLevels.Length == tLevels.Length;
        }

        private static bool IsValidPublishTopic(string topic)
        {
            if(string.IsNullOrWhiteSpace(topic)) return false;
            var t = topic.Trim();
            if(t.Length > 128) return false;
            if(t.Contains("+") || t.Contains("#") || t.Contains(",") || t.Contains(";") || t.Contains("|")) return false;
            return true;
        }

        private static bool IsValidTopicFilter(string filter)
        {
            if(string.IsNullOrWhiteSpace(filter)) return false;
            var f = filter.Trim();
            if(f.Length > 128) return false;
            if(f.Contains(",") || f.Contains(";") || f.Contains("|")) return false;
            var levels = f.Split('/');
            for(int i = 0; i < levels.Length; i++)
            {
                string lv = levels[i];
                if(lv.Contains("#") && (lv != "#" || i != levels.Length - 1)) return false;
                if(lv.Contains("+") && lv != "+") return false;
            }
            return true;
        }

        private static int ClampQoS(int qos) => qos <= 0 ? 0 : (qos >= 2 ? 2 : 1);

        private static string Sanitize(string input, string fallback)
        {
            if(string.IsNullOrWhiteSpace(input)) return fallback;
            return input.Trim().Replace(",", "_").Replace(";", "_").Replace("|", "_");
        }

        private static string SanitizeTopic(string input)
        {
            if(string.IsNullOrWhiteSpace(input)) return "-";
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
            if(clean.Length == 0) return Array.Empty<byte>();
            if((clean.Length % 2) != 0) return null;
            var bytes = new byte[clean.Length / 2];
            for(int i = 0; i < bytes.Length; i++)
            {
                if(!byte.TryParse(clean.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out bytes[i])) return null;
            }
            return bytes;
        }

        private static string BytesToHex(byte[] data)
        {
            if(data == null || data.Length == 0) return "-";
            var sb = new StringBuilder(data.Length * 2);
            for(int i = 0; i < data.Length; i++) sb.Append(data[i].ToString("X2"));
            return sb.ToString();
        }
    }
}
