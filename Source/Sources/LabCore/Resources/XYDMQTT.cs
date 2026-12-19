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

        private readonly object sync = new object();
        private readonly List<Subscription> subscriptions = new List<Subscription>();
        private readonly List<Subscription> initialSubscriptions = new List<Subscription>();
        private readonly Dictionary<string, RetainedEntry> retained = new Dictionary<string, RetainedEntry>();
        private readonly List<string> eventLog = new List<string>();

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

        private void DeliverToMatchingSubscriptionsLocked(string topic, byte[] payload, int publishQos, bool retainFlag)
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
            }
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
