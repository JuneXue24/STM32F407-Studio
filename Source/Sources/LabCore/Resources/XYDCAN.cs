using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    public sealed class XYDCANFrame
    {
        public uint Id;
        public bool Extended;
        public bool Remote;
        public int Dlc;
        public byte[] Data = Array.Empty<byte>();
        public string Source = "BUS";
        public long TimeNS;
    }

    // Virtual CAN differential bus (CAN_H / CAN_L) connecting CAN1, CAN2, USB-CAN adapters, and virtual CAN nodes.
    // Implements ISO 11898-1 bitwise arbitration ordering and bus-wide error frame propagation.
    public sealed class XYDCANBus : IPeripheral
    {
        public XYDCANBus(IMachine machine, string busName)
        {
            this.machine = machine;
            this.busName = string.IsNullOrWhiteSpace(busName) ? "CAN-Bus-1" : busName;
        }

        private readonly IMachine machine;
        private readonly string busName;
        private readonly object gate = new object();
        private readonly List<XYDBxCAN> controllers = new List<XYDBxCAN>();
        private readonly List<XYDUSBCAN> hostAdapters = new List<XYDUSBCAN>();
        private readonly List<XYDVirtualCANNode> virtualNodes = new List<XYDVirtualCANNode>();
        private readonly Queue<string> frameLog = new Queue<string>();
        private long totalFrames, totalErrors, arbitrationRounds, sequence;

        internal long TotalFrames
        {
            get { lock(gate) { return totalFrames; } }
        }

        internal long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        internal void RegisterController(XYDBxCAN controller)
        {
            lock(gate)
            {
                if(!controllers.Contains(controller)) controllers.Add(controller);
            }
        }

        internal void RegisterHost(XYDUSBCAN host)
        {
            lock(gate)
            {
                if(!hostAdapters.Contains(host)) hostAdapters.Add(host);
            }
        }

        internal void RegisterVirtualNode(XYDVirtualCANNode node)
        {
            lock(gate)
            {
                if(!virtualNodes.Contains(node)) virtualNodes.Add(node);
            }
        }

        // ISO 11898-1 bitwise arbitration comparison: returns < 0 if frame a wins over frame b.
        internal static int CompareArbitrationPriority(XYDCANFrame a, XYDCANFrame b)
        {
            uint baseA = a.Extended ? ((a.Id >> 18) & 0x7FFu) : (a.Id & 0x7FFu);
            uint baseB = b.Extended ? ((b.Id >> 18) & 0x7FFu) : (b.Id & 0x7FFu);
            if(baseA != baseB) return baseA < baseB ? -1 : 1;

            // After 11-bit base ID: standard frame has RTR (0=Data, 1=Remote) then IDE=0;
            // extended frame has SRR=1 then IDE=1. Dominant (0) beats Recessive (1).
            int rankA = a.Extended ? 2 : (a.Remote ? 1 : 0);
            int rankB = b.Extended ? 2 : (b.Remote ? 1 : 0);
            if(rankA != rankB) return rankA < rankB ? -1 : 1;

            if(a.Extended && b.Extended)
            {
                uint extA = a.Id & 0x3FFFFu;
                uint extB = b.Id & 0x3FFFFu;
                if(extA != extB) return extA < extB ? -1 : 1;
                if(a.Remote != b.Remote) return !a.Remote ? -1 : 1;
            }
            return 0;
        }

        internal void Broadcast(XYDCANFrame frame, XYDBxCAN sender, XYDUSBCAN hostSender = null, XYDVirtualCANNode nodeSender = null)
        {
            XYDBxCAN[] ctrlTargets;
            XYDUSBCAN[] hostTargets;
            XYDVirtualCANNode[] nodeTargets;
            lock(gate)
            {
                frame.TimeNS = NowNS();
                totalFrames++;
                RecordLocked(frame);
                ctrlTargets = controllers.ToArray();
                hostTargets = hostAdapters.ToArray();
                nodeTargets = virtualNodes.ToArray();
            }
            foreach(var ctrl in ctrlTargets)
            {
                if(ReferenceEquals(ctrl, sender)) continue;
                ctrl.ReceiveFromBus(frame);
            }
            foreach(var host in hostTargets)
            {
                if(ReferenceEquals(host, hostSender)) continue;
                host.ReceiveFromBus(frame);
            }
            foreach(var node in nodeTargets)
            {
                if(ReferenceEquals(node, nodeSender)) continue;
                node.ReceiveFromBus(frame);
            }
        }

        internal bool RunArbitration(XYDCANFrame primary, XYDVirtualCANNode primaryNode, XYDCANFrame contender)
        {
            lock(gate)
            {
                arbitrationRounds++;
            }
            int cmp = CompareArbitrationPriority(primary, contender);
            bool primaryWon = cmp <= 0;
            if(primaryWon)
            {
                primaryNode.RecordArbitrationOutcome(true, primary.Id, contender.Id);
                Broadcast(primary, null, null, primaryNode);
                Broadcast(contender, null, null, null);
            }
            else
            {
                primaryNode.RecordArbitrationOutcome(false, primary.Id, contender.Id);
                Broadcast(contender, null, null, null);
                Broadcast(primary, null, null, primaryNode);
            }
            return primaryWon;
        }

        internal void BroadcastError(int lecCode, string errorName, string sourceNode, XYDVirtualCANNode faultSender)
        {
            XYDBxCAN[] ctrlTargets;
            XYDVirtualCANNode[] nodeTargets;
            lock(gate)
            {
                totalErrors++;
                ctrlTargets = controllers.ToArray();
                nodeTargets = virtualNodes.ToArray();
            }
            foreach(var ctrl in ctrlTargets)
            {
                ctrl.ReceiveBusError(lecCode);
            }
            foreach(var node in nodeTargets)
            {
                if(ReferenceEquals(node, faultSender)) continue;
                node.ReceiveBusError(lecCode, errorName, sourceNode);
            }
        }

        private void RecordLocked(XYDCANFrame frame)
        {
            if(frameLog.Count == 64) frameLog.Dequeue();
            string dataHex = frame.Data.Length == 0 ? "-" : Convert.ToHexString(frame.Data);
            frameLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {frame.TimeNS} {frame.Source} {frame.Id:X} {(frame.Extended ? 1 : 0)} {(frame.Remote ? 1 : 0)} {frame.Dlc} {dataHex}"));
        }

        public void InjectFrame(uint id, bool extended, bool remote, string hex)
        {
            byte[] payload = string.IsNullOrWhiteSpace(hex) || hex == "-"
                ? Array.Empty<byte>()
                : Convert.FromHexString(hex);
            int dlc = Math.Min(8, payload.Length);
            var trimmed = new byte[dlc];
            if(dlc > 0) Buffer.BlockCopy(payload, 0, trimmed, 0, dlc);
            var frame = new XYDCANFrame
            {
                Id = extended ? (id & 0x1FFFFFFFu) : (id & 0x7FFu),
                Extended = extended,
                Remote = remote,
                Dlc = dlc,
                Data = trimmed,
                Source = "BUS"
            };
            Broadcast(frame, null, null, null);
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string header = FormattableString.Invariant(
                    $"CANBUS_{busName} {controllers.Count} {totalFrames} {virtualNodes.Count} {arbitrationRounds} {totalErrors}");
                return frameLog.Count == 0 ? header : header + "|" + string.Join("|", frameLog);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                totalFrames = 0;
                totalErrors = 0;
                arbitrationRounds = 0;
                sequence = 0;
                frameLog.Clear();
            }
        }
    }

    // Virtual CAN Bus Node: periodic telemetry, ID-triggered auto-response, bitwise arbitration contention,
    // and ISO 11898-1 error confinement state machine (Error Active / Error Passive / Bus-Off).
    public sealed class XYDVirtualCANNode : IPeripheral
    {
        public XYDVirtualCANNode(IMachine machine, XYDCANBus bus, string nodeName, uint txId, bool extended,
            int periodMS = 0, string payloadHex = "01020304", bool autoRespond = true,
            uint respondToId = 0x123, uint responseId = 0x581, string responseHex = "AA550001")
        {
            this.machine = machine;
            this.bus = bus;
            this.nodeName = string.IsNullOrWhiteSpace(nodeName) ? "Node-A" : nodeName.Trim();
            this.extended = extended;
            this.txId = extended ? (txId & 0x1FFFFFFFu) : (txId & 0x7FFu);
            this.periodMS = periodMS >= 10 ? Math.Min(5000, periodMS) : 0;
            this.payload = DecodeHex(payloadHex);
            this.autoRespond = autoRespond;
            this.respondToId = respondToId & 0x1FFFFFFFu;
            this.responseId = extended ? (responseId & 0x1FFFFFFFu) : (responseId & 0x7FFu);
            this.responsePayload = DecodeHex(responseHex);

            if(this.periodMS > 0)
            {
                periodicTimer = new LimitTimer(machine.ClockSource, 1000, this, "CANNodePeriodic",
                    (ulong)this.periodMS, Direction.Ascending, enabled: true, workMode: WorkMode.Periodic, eventEnabled: true);
                periodicTimer.LimitReached += OnPeriodicTick;
            }

            this.bus.RegisterVirtualNode(this);
        }

        private readonly IMachine machine;
        private readonly XYDCANBus bus;
        private readonly string nodeName;
        private readonly bool extended;
        private readonly uint txId;
        private readonly int periodMS;
        private readonly bool autoRespond;
        private readonly uint respondToId;
        private readonly uint responseId;
        private readonly byte[] responsePayload;
        private readonly LimitTimer periodicTimer;
        private readonly object gate = new object();
        private readonly Queue<string> eventLog = new Queue<string>();

        private byte[] payload;
        private bool online = true;
        private int tec;
        private int rec;
        private int lastErrorCode;
        private long txCount, rxCount, autoReplyCount, arbWon, arbLost, errorCount, sequence;

        private static byte[] DecodeHex(string hex)
        {
            if(string.IsNullOrWhiteSpace(hex) || hex == "-") return Array.Empty<byte>();
            string clean = new string(hex.Where(c => !char.IsWhiteSpace(c)).ToArray());
            if(clean.Length == 0 || clean.Length % 2 != 0) return Array.Empty<byte>();
            byte[] raw = Convert.FromHexString(clean);
            if(raw.Length <= 8) return raw;
            var trimmed = new byte[8];
            Buffer.BlockCopy(raw, 0, trimmed, 0, 8);
            return trimmed;
        }

        private string ErrorStateLocked()
        {
            if(tec >= 256) return "busOff";
            if(tec >= 128 || rec >= 128) return "errorPassive";
            return "errorActive";
        }

        private void RecordEventLocked(string kind, uint id, string detail)
        {
            if(eventLog.Count == 32) eventLog.Dequeue();
            string safeDetail = string.IsNullOrWhiteSpace(detail) ? "-" : detail.Replace(' ', '_').Replace('|', '_');
            eventLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {bus.NowNS()} {kind} {id:X} {safeDetail}"));
        }

        private void OnPeriodicTick()
        {
            XYDCANFrame frame = null;
            lock(gate)
            {
                if(!online || tec >= 256) return;
                frame = new XYDCANFrame
                {
                    Id = txId,
                    Extended = extended,
                    Remote = false,
                    Dlc = payload.Length,
                    Data = (byte[])payload.Clone(),
                    Source = nodeName,
                    TimeNS = bus.NowNS()
                };
                txCount++;
                if(tec > 0) tec--;
                RecordEventLocked("TX_PERIODIC", frame.Id, frame.Data.Length == 0 ? "-" : Convert.ToHexString(frame.Data));
            }
            if(frame != null) bus.Broadcast(frame, null, null, this);
        }

        public void SetOnline(bool isOnline)
        {
            lock(gate)
            {
                online = isOnline;
                RecordEventLocked(isOnline ? "ONLINE" : "OFFLINE", txId, "-");
            }
        }

        public void SetPayload(string hex)
        {
            lock(gate)
            {
                payload = DecodeHex(hex);
            }
        }

        public void SendNow(uint id, bool isExtended, bool isRemote, string hex)
        {
            byte[] data = isRemote ? Array.Empty<byte>() : DecodeHex(hex);
            XYDCANFrame frame = null;
            lock(gate)
            {
                if(!online || tec >= 256)
                {
                    RecordEventLocked("TX_BLK", id, tec >= 256 ? "BUS_OFF" : "OFFLINE");
                    return;
                }
                uint masked = isExtended ? (id & 0x1FFFFFFFu) : (id & 0x7FFu);
                frame = new XYDCANFrame
                {
                    Id = masked,
                    Extended = isExtended,
                    Remote = isRemote,
                    Dlc = data.Length,
                    Data = data,
                    Source = nodeName,
                    TimeNS = bus.NowNS()
                };
                txCount++;
                if(tec > 0) tec--;
                RecordEventLocked("TX", masked, data.Length == 0 ? "-" : Convert.ToHexString(data));
            }
            if(frame != null) bus.Broadcast(frame, null, null, this);
        }

        public void TriggerContention(uint peerId, string peerHex)
        {
            XYDCANFrame ownFrame = null;
            XYDCANFrame peerFrame = null;
            lock(gate)
            {
                if(!online || tec >= 256)
                {
                    RecordEventLocked("ARB_BLK", txId, tec >= 256 ? "BUS_OFF" : "OFFLINE");
                    return;
                }
                ownFrame = new XYDCANFrame
                {
                    Id = txId,
                    Extended = extended,
                    Remote = false,
                    Dlc = payload.Length,
                    Data = (byte[])payload.Clone(),
                    Source = nodeName,
                    TimeNS = bus.NowNS()
                };
                byte[] peerData = DecodeHex(peerHex);
                bool peerExt = peerId > 0x7FFu;
                peerFrame = new XYDCANFrame
                {
                    Id = peerExt ? (peerId & 0x1FFFFFFFu) : (peerId & 0x7FFu),
                    Extended = peerExt,
                    Remote = false,
                    Dlc = peerData.Length,
                    Data = peerData,
                    Source = "PEER",
                    TimeNS = bus.NowNS()
                };
                txCount++;
                if(tec > 0) tec--;
            }
            bus.RunArbitration(ownFrame, this, peerFrame);
        }

        internal void RecordArbitrationOutcome(bool won, uint ownId, uint peerId)
        {
            lock(gate)
            {
                if(won)
                {
                    arbWon++;
                    RecordEventLocked("ARB_WIN", ownId, FormattableString.Invariant($"vs_0x{peerId:X}"));
                }
                else
                {
                    arbLost++;
                    RecordEventLocked("ARB_LOST", ownId, FormattableString.Invariant($"vs_0x{peerId:X}"));
                }
            }
        }

        public void InjectError(string errorType, int repeatCount = 1)
        {
            int lec = ParseErrorCode(errorType, out string normalized);
            if(lec == 0) return;
            int reps = Math.Max(1, Math.Min(40, repeatCount));
            for(int i = 0; i < reps; i++)
            {
                bool shouldBroadcast;
                lock(gate)
                {
                    if(!online) return;
                    if(tec >= 256)
                    {
                        RecordEventLocked("BUS_OFF", txId, normalized);
                        return;
                    }
                    lastErrorCode = lec;
                    errorCount++;
                    tec = Math.Min(256, tec + 8);
                    RecordEventLocked("ERR_" + normalized.ToUpperInvariant(), txId, FormattableString.Invariant($"TEC={tec}"));
                    if(tec >= 256) RecordEventLocked("BUS_OFF", txId, "TEC>=256");
                    shouldBroadcast = true;
                }
                if(shouldBroadcast)
                {
                    bus.BroadcastError(lec, normalized, nodeName, this);
                }
            }
        }

        public void RecoverBusOff()
        {
            lock(gate)
            {
                tec = 0;
                rec = 0;
                lastErrorCode = 0;
                RecordEventLocked("RECOVER", txId, "ErrorActive");
            }
        }

        internal void ReceiveFromBus(XYDCANFrame frame)
        {
            XYDCANFrame reply = null;
            lock(gate)
            {
                if(!online || tec >= 256) return;
                rxCount++;
                if(rec > 0) rec--;
                RecordEventLocked("RX", frame.Id, frame.Source);
                if(autoRespond && frame.Id == respondToId)
                {
                    reply = new XYDCANFrame
                    {
                        Id = responseId,
                        Extended = extended,
                        Remote = false,
                        Dlc = responsePayload.Length,
                        Data = (byte[])responsePayload.Clone(),
                        Source = nodeName,
                        TimeNS = bus.NowNS()
                    };
                    autoReplyCount++;
                    txCount++;
                    RecordEventLocked("REPLY", reply.Id, reply.Data.Length == 0 ? "-" : Convert.ToHexString(reply.Data));
                }
            }
            if(reply != null)
            {
                bus.Broadcast(reply, null, null, this);
            }
        }

        internal void ReceiveBusError(int lecCode, string errorName, string sourceNode)
        {
            lock(gate)
            {
                if(!online || tec >= 256) return;
                lastErrorCode = lecCode;
                errorCount++;
                rec = Math.Min(128, rec + 1);
                RecordEventLocked("RX_ERR", txId, FormattableString.Invariant($"{errorName}:{sourceNode}"));
            }
        }

        private static int ParseErrorCode(string errorType, out string normalized)
        {
            string key = (errorType ?? "none").Trim().ToLowerInvariant();
            switch(key)
            {
                case "stuff": normalized = "stuff"; return 1;
                case "form": normalized = "form"; return 2;
                case "ack": normalized = "ack"; return 3;
                case "bitrecessive":
                case "bit_recessive": normalized = "bitRecessive"; return 4;
                case "bitdominant":
                case "bit_dominant": normalized = "bitDominant"; return 5;
                case "crc": normalized = "crc"; return 6;
                default: normalized = "none"; return 0;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string safeName = nodeName.Replace(' ', '_');
                string state = ErrorStateLocked();
                string header = FormattableString.Invariant(
                    $"CANNODE_{safeName} {(online ? 1 : 0)} {state} {tec} {rec} {lastErrorCode} {txCount} {rxCount} {autoReplyCount} {arbWon} {arbLost} {errorCount}");
                return eventLog.Count == 0 ? header : header + "|" + string.Join("|", eventLog);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                online = true;
                tec = 0;
                rec = 0;
                lastErrorCode = 0;
                txCount = rxCount = autoReplyCount = arbWon = arbLost = errorCount = sequence = 0;
                eventLog.Clear();
            }
        }
    }

    // Virtual USB-CAN host adapter: bidirectional frame transmit/receive, 8-bank ID/mask acceptance filter,
    // listen-only mode, bus load estimation, ID histogram, and 64-frame bus monitor ring buffer.
    public sealed class XYDUSBCAN : IPeripheral
    {
        private struct FilterRule
        {
            public bool Enabled;
            public uint Id;
            public uint Mask;
            public int IdType; // 0 = Any, 1 = Standard Only, 2 = Extended Only
        }

        public XYDUSBCAN(IMachine machine, XYDCANBus bus, int bitrateKbps = 500, bool listenOnly = false)
        {
            this.machine = machine;
            this.bus = bus;
            this.bitrateKbps = Math.Max(50, Math.Min(1000, bitrateKbps));
            this.listenOnly = listenOnly;
            this.bus.RegisterHost(this);
        }

        private readonly IMachine machine;
        private readonly XYDCANBus bus;
        private readonly int bitrateKbps;
        private readonly object gate = new object();
        private readonly FilterRule[] filters = new FilterRule[8];
        private readonly Queue<string> monitorLog = new Queue<string>();
        private readonly Dictionary<uint, int> idCounts = new Dictionary<uint, int>();

        private bool listenOnly;
        private bool filterEnabled;
        private long txCount, rxCount, filteredOut, blockedTx, sequence;
        private long totalBitsObserved, firstFrameNS = -1, lastFrameNS = -1;

        public void SetListenOnly(bool enabled)
        {
            lock(gate)
            {
                listenOnly = enabled;
            }
        }

        public void SetFilterEnabled(bool enabled)
        {
            lock(gate)
            {
                filterEnabled = enabled;
            }
        }

        public void SetFilterRule(int index, bool enabled, uint id, uint mask, int idType)
        {
            if(index < 0 || index >= filters.Length) return;
            lock(gate)
            {
                int clampedType = (idType == 1 || idType == 2) ? idType : 0;
                uint limit = clampedType == 1 ? 0x7FFu : 0x1FFFFFFFu;
                filters[index] = new FilterRule
                {
                    Enabled = enabled,
                    Id = id & limit,
                    Mask = mask & limit,
                    IdType = clampedType
                };
            }
        }

        public void ClearFilters()
        {
            lock(gate)
            {
                Array.Clear(filters, 0, filters.Length);
                filterEnabled = false;
            }
        }

        public void SendFrame(uint id, bool extended, bool remote, string hex)
        {
            SendBurst(id, extended, remote, hex, 1, 0);
        }

        public void SendBurst(uint id, bool extended, bool remote, string hex, int count, uint idStep)
        {
            byte[] payload = string.IsNullOrWhiteSpace(hex) || hex == "-"
                ? Array.Empty<byte>()
                : Convert.FromHexString(hex);
            int dlc = Math.Min(8, payload.Length);
            var trimmed = new byte[dlc];
            if(dlc > 0) Buffer.BlockCopy(payload, 0, trimmed, 0, dlc);

            int clampedCount = Math.Max(1, Math.Min(16, count));
            uint maskLimit = extended ? 0x1FFFFFFFu : 0x7FFu;

            for(int i = 0; i < clampedCount; i++)
            {
                uint frameId = (id + (uint)i * idStep) & maskLimit;
                var frame = new XYDCANFrame
                {
                    Id = frameId,
                    Extended = extended,
                    Remote = remote,
                    Dlc = dlc,
                    Data = trimmed,
                    Source = "USBCAN",
                    TimeNS = bus.NowNS()
                };

                bool shouldBroadcast;
                lock(gate)
                {
                    if(listenOnly)
                    {
                        blockedTx++;
                        RecordMonitorLocked("TX_BLK", frame);
                        shouldBroadcast = false;
                    }
                    else
                    {
                        txCount++;
                        ObserveTrafficLocked(frame);
                        RecordMonitorLocked("TX", frame);
                        shouldBroadcast = true;
                    }
                }
                if(shouldBroadcast)
                {
                    bus.Broadcast(frame, null, this, null);
                }
            }
        }

        internal void ReceiveFromBus(XYDCANFrame frame)
        {
            lock(gate)
            {
                ObserveTrafficLocked(frame);
                if(!MatchesFiltersLocked(frame))
                {
                    filteredOut++;
                    return;
                }
                rxCount++;
                RecordMonitorLocked("RX", frame);
            }
        }

        private bool MatchesFiltersLocked(XYDCANFrame frame)
        {
            if(!filterEnabled) return true;
            for(int i = 0; i < filters.Length; i++)
            {
                var r = filters[i];
                if(!r.Enabled) continue;
                if(r.IdType == 1 && frame.Extended) continue;
                if(r.IdType == 2 && !frame.Extended) continue;
                if((frame.Id & r.Mask) == (r.Id & r.Mask)) return true;
            }
            return false;
        }

        private void ObserveTrafficLocked(XYDCANFrame frame)
        {
            long bits = (frame.Extended ? 67L : 47L) + (frame.Remote ? 0L : (long)frame.Dlc * 8L);
            totalBitsObserved += bits;
            if(firstFrameNS < 0) firstFrameNS = frame.TimeNS;
            lastFrameNS = frame.TimeNS;
            idCounts[frame.Id] = idCounts.TryGetValue(frame.Id, out int current) ? current + 1 : 1;
        }

        private void RecordMonitorLocked(string dir, XYDCANFrame frame)
        {
            if(monitorLog.Count == 64) monitorLog.Dequeue();
            string dataHex = frame.Data.Length == 0 ? "-" : Convert.ToHexString(frame.Data);
            monitorLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {frame.TimeNS} {dir} {frame.Source} {frame.Id:X} {(frame.Extended ? 1 : 0)} {(frame.Remote ? 1 : 0)} {frame.Dlc} {dataHex}"));
        }

        private int ComputeBusLoadDeciPercentLocked()
        {
            if(totalBitsObserved <= 0) return 0;
            long spanNS = Math.Max(100_000_000L, lastFrameNS - firstFrameNS); // minimum 100ms window
            double capacityBits = (double)bitrateKbps * 1000.0 * (spanNS / 1_000_000_000.0);
            if(capacityBits <= 0) return 0;
            int deciPct = (int)Math.Round((totalBitsObserved / capacityBits) * 1000.0);
            return Math.Max(1, Math.Min(1000, deciPct));
        }

        public string Snapshot()
        {
            lock(gate)
            {
                int activeRules = 0;
                for(int i = 0; i < filters.Length; i++) if(filters[i].Enabled) activeRules++;
                int loadDeciPct = ComputeBusLoadDeciPercentLocked();
                string idSummary = idCounts.Count == 0
                    ? "-"
                    : string.Join(",", idCounts
                        .OrderByDescending(kv => kv.Value)
                        .ThenBy(kv => kv.Key)
                        .Take(12)
                        .Select(kv => FormattableString.Invariant($"{kv.Key:X}:{kv.Value}")));
                string header = FormattableString.Invariant(
                    $"USBCAN_{(listenOnly ? 1 : 0)} {bitrateKbps} {(filterEnabled ? 1 : 0)} {activeRules} {txCount} {rxCount} {filteredOut} {blockedTx} {bus.TotalFrames} {loadDeciPct} {idSummary}");
                return monitorLog.Count == 0 ? header : header + "|" + string.Join("|", monitorLog);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                txCount = rxCount = filteredOut = blockedTx = sequence = 0;
                totalBitsObserved = 0;
                firstFrameNS = -1;
                lastFrameNS = -1;
                idCounts.Clear();
                monitorLog.Clear();
            }
        }
    }

    // STM32F407 bxCAN controller (CAN1 @ 0x40006400, CAN2 @ 0x40006800) with 3 TX mailboxes,
    // 2x3-deep RX FIFOs, 28 shared filter banks (on CAN1), loopback/silent modes, transceiver mode gating,
    // error status register (ESR) diagnostics, and NVIC TX/RX0/RX1/SCE interrupts.
    public sealed class XYDBxCAN : IDoubleWordPeripheral, IKnownSize
    {
        public XYDBxCAN(IMachine machine, XYDCANBus bus, int controllerIndex, string chip, string transceiverMode,
            XYDBxCAN masterController = null)
        {
            this.machine = machine;
            this.bus = bus;
            this.controllerIndex = controllerIndex == 2 ? 2 : 1;
            this.chip = string.IsNullOrWhiteSpace(chip) ? "TJA1050" : chip;
            this.masterController = masterController;
            TxIRQ = new GPIO();
            Rx0IRQ = new GPIO();
            Rx1IRQ = new GPIO();
            SceIRQ = new GPIO();
            SetTransceiverMode(transceiverMode);
            Reset();
            bus.RegisterController(this);
        }

        public long Size => 0x400;
        public GPIO TxIRQ { get; }
        public GPIO Rx0IRQ { get; }
        public GPIO Rx1IRQ { get; }
        public GPIO SceIRQ { get; }

        private readonly IMachine machine;
        private readonly XYDCANBus bus;
        private readonly int controllerIndex;
        private readonly string chip;
        private readonly XYDBxCAN masterController;
        private readonly object gate = new object();

        // Core control/status registers
        private uint mcr = 0x00010002u; // SLEEP=1 on reset
        private uint msr = 0x00000C02u; // SLAK=1, RX=1, SAMP=1
        private uint tsr = 0x1C000000u; // TME0..2 = 1
        private uint rf0r;
        private uint rf1r;
        private uint ier;
        private uint esr;
        private uint btr = 0x01230000u;

        // 3 TX mailboxes (4 words each: TIR, TDTR, TDLR, TDHR)
        private readonly uint[,] txMailbox = new uint[3, 4];

        // 2 RX FIFOs (depth 3 each)
        private readonly Queue<XYDCANFrame> fifo0 = new Queue<XYDCANFrame>(3);
        private readonly Queue<XYDCANFrame> fifo1 = new Queue<XYDCANFrame>(3);
        private readonly Queue<string> recentFrames = new Queue<string>();

        // 28 filter banks (owned by CAN1; CAN2 consults masterController if provided, else its own banks)
        private uint fmr = 0x2A1C0E01u; // CAN2SB = 14, FINIT = 1
        private uint fm1r;
        private uint fs1r;
        private uint ffa1r;
        private uint fa1r;
        private readonly uint[,] filterBank = new uint[28, 2];

        private string transceiverMode = "normal";
        private long txCount, rxCount, filteredOut, droppedTx, droppedRx, overrunCount, sequence;

        private XYDBxCAN FilterOwner => masterController ?? this;

        public void SetTransceiverMode(string mode)
        {
            lock(gate)
            {
                string m = (mode ?? "normal").Trim().ToLowerInvariant();
                if(m != "normal" && m != "silent" && m != "standby") m = "normal";
                transceiverMode = m;
            }
        }

        private void RecordFrameLocked(string dir, XYDCANFrame frame)
        {
            if(recentFrames.Count == 32) recentFrames.Dequeue();
            string dataHex = frame.Data.Length == 0 ? "-" : Convert.ToHexString(frame.Data);
            recentFrames.Enqueue(FormattableString.Invariant(
                $"{++sequence} {frame.TimeNS} {dir} {frame.Id:X} {(frame.Extended ? 1 : 0)} {(frame.Remote ? 1 : 0)} {frame.Dlc} {dataHex}"));
        }

        private void UpdateIrqsLocked()
        {
            bool txPending = ((ier & 0x1u) != 0) && ((tsr & 0x00010101u) != 0);
            bool rx0Pending = (((ier & (1u << 1)) != 0) && fifo0.Count > 0)
                || (((ier & (1u << 2)) != 0) && ((rf0r & (1u << 3)) != 0))
                || (((ier & (1u << 3)) != 0) && ((rf0r & (1u << 4)) != 0));
            bool rx1Pending = (((ier & (1u << 4)) != 0) && fifo1.Count > 0)
                || (((ier & (1u << 5)) != 0) && ((rf1r & (1u << 3)) != 0))
                || (((ier & (1u << 6)) != 0) && ((rf1r & (1u << 4)) != 0));
            bool scePending = ((ier & (1u << 15)) != 0) && ((msr & (1u << 2)) != 0);
            TxIRQ.Set(txPending);
            Rx0IRQ.Set(rx0Pending);
            Rx1IRQ.Set(rx1Pending);
            SceIRQ.Set(scePending);
        }

        private void SyncFifoStatusLocked()
        {
            // 只有 FMP 是实时计数。FULL 和 FOVR 是独立的写 1 清除标志，读寄存器不重新置位。
            rf0r = (rf0r & ~3u) | (uint)fifo0.Count;
            rf1r = (rf1r & ~3u) | (uint)fifo1.Count;
        }

        private uint NominalBitrateKbpsLocked()
        {
            uint brp = (btr & 0x3FFu) + 1u;
            uint ts1 = ((btr >> 16) & 0xFu) + 1u;
            uint ts2 = ((btr >> 20) & 0x7u) + 1u;
            uint tq = 1u + ts1 + ts2;
            ulong bps = 42_000_000UL / ((ulong)brp * (ulong)tq);
            return (uint)Math.Max(1UL, bps / 1000UL);
        }

        internal void ReceiveBusError(int lecCode)
        {
            lock(gate)
            {
                if((msr & 3u) != 0 || transceiverMode == "standby") return;
                uint recVal = (esr >> 24) & 0xFFu;
                uint tecVal = (esr >> 16) & 0xFFu;
                recVal = Math.Min(255u, recVal + 8u);
                uint flags = 0;
                if(recVal >= 96u || tecVal >= 96u) flags |= 1u;   // EWGF
                if(recVal >= 128u || tecVal >= 128u) flags |= 2u; // EPVF
                if(tecVal >= 255u) flags |= 4u;                   // BOFF
                esr = (recVal << 24) | (tecVal << 16) | (((uint)lecCode & 0x7u) << 4) | flags;
                msr |= (1u << 2); // ERRI
                UpdateIrqsLocked();
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            lock(gate)
            {
                switch(offset)
                {
                    case 0x000: return mcr;
                    case 0x004: return msr;
                    case 0x008: return tsr;
                    case 0x00C: SyncFifoStatusLocked(); return rf0r;
                    case 0x010: SyncFifoStatusLocked(); return rf1r;
                    case 0x014: return ier;
                    case 0x018: return esr;
                    case 0x01C: return btr;
                    case 0x200: return fmr;
                    case 0x204: return fm1r;
                    case 0x20C: return fs1r;
                    case 0x214: return ffa1r;
                    case 0x21C: return fa1r;
                }
                if(offset >= 0x180 && offset < 0x1B0)
                {
                    int mb = (int)((offset - 0x180) / 0x10);
                    int reg = (int)(((offset - 0x180) % 0x10) / 4);
                    return txMailbox[mb, reg];
                }
                if(offset >= 0x1B0 && offset < 0x1D0)
                {
                    int fifoIdx = offset < 0x1C0 ? 0 : 1;
                    int reg = (int)(((offset - 0x1B0) % 0x10) / 4);
                    return ReadRxFifoWordLocked(fifoIdx, reg);
                }
                if(offset >= 0x240 && offset < 0x320)
                {
                    int idx = (int)((offset - 0x240) / 8);
                    int half = (int)(((offset - 0x240) % 8) / 4);
                    return filterBank[idx, half];
                }
                return 0;
            }
        }

        private uint ReadRxFifoWordLocked(int fifoIdx, int reg)
        {
            var q = fifoIdx == 0 ? fifo0 : fifo1;
            if(q.Count == 0) return 0;
            var f = q.Peek();
            if(reg == 0)
            {
                uint rir = (f.Remote ? 2u : 0u) | (f.Extended ? 4u : 0u);
                if(f.Extended) rir |= (f.Id & 0x1FFFFFFFu) << 3;
                else rir |= (f.Id & 0x7FFu) << 21;
                return rir;
            }
            if(reg == 1) return (uint)(f.Dlc & 0xF);
            if(reg == 2)
            {
                uint lo = 0;
                for(int i = 0; i < Math.Min(4, f.Data.Length); i++) lo |= (uint)f.Data[i] << (i * 8);
                return lo;
            }
            uint hi = 0;
            for(int i = 4; i < Math.Min(8, f.Data.Length); i++) hi |= (uint)f.Data[i] << ((i - 4) * 8);
            return hi;
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            XYDCANFrame broadcastFrame = null;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x000: // MCR
                        if((value & (1u << 15)) != 0)
                        {
                            ResetInternalLocked();
                            return;
                        }
                        mcr = value & 0x000100FFu;
                        bool inrq = (mcr & 1u) != 0;
                        bool sleep = (mcr & 2u) != 0;
                        if(inrq) msr |= 1u; else msr &= ~1u;
                        if(sleep && !inrq) msr |= 2u; else msr &= ~2u;
                        UpdateIrqsLocked();
                        return;
                    case 0x004: // MSR (W1C on ERRI/WKUI/SLAKI bits 2,3,4)
                        msr &= ~(value & 0x1Cu);
                        UpdateIrqsLocked();
                        return;
                    case 0x008: // 每个 RQCPx 只清除本邮箱的完成与结果位，保留其他邮箱。
                        for(int slot = 0; slot < 3; slot++)
                        {
                            int shift = 8 * slot;
                            if((value & (1u << shift)) != 0) tsr &= ~(0xFu << shift);
                        }
                        UpdateIrqsLocked();
                        return;
                    case 0x00C: // RF0R
                        if((value & (1u << 5)) != 0 && fifo0.Count > 0) fifo0.Dequeue();
                        rf0r &= ~(value & 0x18u); // clear FULL / FOVR if written 1
                        SyncFifoStatusLocked();
                        UpdateIrqsLocked();
                        return;
                    case 0x010: // RF1R
                        if((value & (1u << 5)) != 0 && fifo1.Count > 0) fifo1.Dequeue();
                        rf1r &= ~(value & 0x18u);
                        SyncFifoStatusLocked();
                        UpdateIrqsLocked();
                        return;
                    case 0x014:
                        ier = value;
                        UpdateIrqsLocked();
                        return;
                    case 0x018:
                        esr = (esr & ~0x70u) | (value & 0x70u);
                        return;
                    case 0x01C:
                        if((msr & 1u) != 0) btr = value; // writable only in Init mode
                        return;
                    case 0x200:
                        fmr = value;
                        return;
                    case 0x204: fm1r = value; return;
                    case 0x20C: fs1r = value; return;
                    case 0x214: ffa1r = value; return;
                    case 0x21C: fa1r = value; return;
                }
                if(offset >= 0x180 && offset < 0x1B0)
                {
                    int mb = (int)((offset - 0x180) / 0x10);
                    int reg = (int)(((offset - 0x180) % 0x10) / 4);
                    txMailbox[mb, reg] = value;
                    if(reg == 0 && (value & 1u) != 0)
                    {
                        // 离开控制器锁后再投递，允许从节点立即应答。
                        broadcastFrame = HandleTransmitLocked(mb);
                    }
                }
                if(offset >= 0x240 && offset < 0x320)
                {
                    int idx = (int)((offset - 0x240) / 8);
                    int half = (int)(((offset - 0x240) % 8) / 4);
                    filterBank[idx, half] = value;
                    return;
                }
            }
            if(broadcastFrame != null)
            {
                bus.Broadcast(broadcastFrame, this, null, null);
            }
        }

        private XYDCANFrame HandleTransmitLocked(int mb)
        {
            uint tir = txMailbox[mb, 0];
            uint tdtr = txMailbox[mb, 1];
            uint tdlr = txMailbox[mb, 2];
            uint tdhr = txMailbox[mb, 3];
            txMailbox[mb, 0] &= ~1u; // clear TXRQ

            bool extended = (tir & 4u) != 0;
            bool remote = (tir & 2u) != 0;
            uint id = extended ? ((tir >> 3) & 0x1FFFFFFFu) : ((tir >> 21) & 0x7FFu);
            int dlc = (int)(tdtr & 0xFu);
            if(dlc > 8) dlc = 8;
            // 远程帧保留请求的 DLC，不携带发送邮箱里上一次留下的数据。
            var data = remote ? Array.Empty<byte>() : new byte[dlc];
            for(int i = 0; i < data.Length; i++)
            {
                data[i] = i < 4 ? (byte)((tdlr >> (i * 8)) & 0xFFu) : (byte)((tdhr >> ((i - 4) * 8)) & 0xFFu);
            }

            var frame = new XYDCANFrame
            {
                Id = id,
                Extended = extended,
                Remote = remote,
                Dlc = dlc,
                Data = data,
                Source = controllerIndex == 1 ? "CAN1" : "CAN2",
                TimeNS = bus.NowNS()
            };

            bool loopback = (btr & (1u << 30)) != 0;
            bool silent = (btr & (1u << 31)) != 0;

            // Mark mailbox completed (RQCPx | TXOKx | TMEx)
            int shift = mb * 8;
            tsr |= (1u << shift) | (1u << (shift + 1)) | (1u << (26 + mb));

            if(loopback)
            {
                txCount++;
                RecordFrameLocked("TX_LB", frame);
                EnqueueIfMatchedLocked(frame);
            }

            if(silent || transceiverMode != "normal")
            {
                if(!loopback)
                {
                    droppedTx++;
                    RecordFrameLocked("TX_BLK", frame);
                }
                UpdateIrqsLocked();
                return null;
            }

            if(!loopback)
            {
                txCount++;
                RecordFrameLocked("TX", frame);
            }
            UpdateIrqsLocked();
            return frame;
        }

        internal void ReceiveFromBus(XYDCANFrame frame)
        {
            lock(gate)
            {
                if((msr & 3u) != 0 || transceiverMode == "standby")
                {
                    droppedRx++;
                    return;
                }
                EnqueueIfMatchedLocked(frame);
                UpdateIrqsLocked();
            }
        }

        private void EnqueueIfMatchedLocked(XYDCANFrame frame)
        {
            int targetFifo = MatchFilter(frame);
            if(targetFifo < 0)
            {
                filteredOut++;
                return;
            }
            var q = targetFifo == 0 ? fifo0 : fifo1;
            if(q.Count >= 3)
            {
                overrunCount++;
                if(targetFifo == 0) rf0r |= (1u << 4);
                else rf1r |= (1u << 4);
                if((mcr & (1u << 3)) != 0) return; // RFLM 锁定时保留三帧
                // 非锁定时只覆盖最后一个槽位，保持前两个报文的读取顺序。
                var first = q.Dequeue();
                var second = q.Dequeue();
                q.Clear();
                q.Enqueue(first);
                q.Enqueue(second);
            }
            else if(q.Count == 2)
            {
                if(targetFifo == 0) rf0r |= (1u << 3);
                else rf1r |= (1u << 3);
            }
            q.Enqueue(frame);
            rxCount++;
            RecordFrameLocked("RX", frame);
            SyncFifoStatusLocked();
        }

        private int MatchFilter(XYDCANFrame frame)
        {
            var owner = FilterOwner;
            if((owner.fmr & 1u) != 0) return -1; // FINIT 期间不接收
            int can2sb = (int)((owner.fmr >> 8) & 0x3Fu);
            if(can2sb > 28) can2sb = 28;
            int start = controllerIndex == 1 ? 0 : can2sb;
            int end = controllerIndex == 1 ? can2sb : 28;

            uint frameWord32 = (frame.Remote ? 2u : 0u) | (frame.Extended ? 4u : 0u)
                | (frame.Extended ? ((frame.Id & 0x1FFFFFFFu) << 3) : ((frame.Id & 0x7FFu) << 21));
            // 16 位格式依次为 STID[10:0]、RTR、IDE、EXID[17:15]。
            uint standardPart = frame.Extended ? (frame.Id >> 18) : frame.Id;
            uint extendedPart = frame.Extended ? (8u | ((frame.Id >> 15) & 7u)) : 0u;
            ushort frameHalf16 = (ushort)(((standardPart & 0x7FFu) << 5) |
                (frame.Remote ? 0x10u : 0u) | extendedPart);
            int bestRank = -1, selected = -1;

            for(int bank = start; bank < end; bank++)
            {
                uint bit = 1u << bank;
                if((owner.fa1r & bit) == 0) continue;
                bool isList = (owner.fm1r & bit) != 0;
                bool is32 = (owner.fs1r & bit) != 0;
                int fifo = (owner.ffa1r & bit) != 0 ? 1 : 0;
                uint r1 = owner.filterBank[bank, 0];
                uint r2 = owner.filterBank[bank, 1];

                bool matched;
                if(is32)
                {
                    matched = isList
                        ? (frameWord32 == r1 || frameWord32 == r2)
                        : ((frameWord32 & r2) == (r1 & r2));
                }
                else
                {
                    ushort r1Lo = (ushort)(r1 & 0xFFFFu), r1Hi = (ushort)(r1 >> 16);
                    ushort r2Lo = (ushort)(r2 & 0xFFFFu), r2Hi = (ushort)(r2 >> 16);
                    matched = isList
                        ? (frameHalf16 == r1Lo || frameHalf16 == r1Hi || frameHalf16 == r2Lo || frameHalf16 == r2Hi)
                        : (((frameHalf16 & r1Hi) == (r1Lo & r1Hi)) || ((frameHalf16 & r2Hi) == (r2Lo & r2Hi)));
                }
                // 先比位宽、再比列表和掩码，同级保留先匹配的低编号组。
                int rank = (is32 ? 2 : 0) + (isList ? 1 : 0);
                if(matched && rank > bestRank)
                {
                    bestRank = rank;
                    selected = fifo;
                }
            }
            return selected;
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string ctrlState = (msr & 1u) != 0 ? "INIT" : ((msr & 2u) != 0 ? "SLEEP" : "NORMAL");
                bool lb = (btr & (1u << 30)) != 0;
                bool sil = (btr & (1u << 31)) != 0;
                uint kbps = NominalBitrateKbpsLocked();
                string header = FormattableString.Invariant(
                    $"CAN_{controllerIndex} {chip} {transceiverMode} {ctrlState} {(lb ? 1 : 0)} {(sil ? 1 : 0)} {kbps} {txCount} {rxCount} {filteredOut} {droppedTx} {droppedRx} {overrunCount} {fifo0.Count} {fifo1.Count}");
                return recentFrames.Count == 0 ? header : header + "|" + string.Join("|", recentFrames);
            }
        }

        private void ResetInternalLocked()
        {
            mcr = 0x00010002u;
            msr = 0x00000C02u;
            tsr = 0x1C000000u;
            rf0r = 0;
            rf1r = 0;
            ier = 0;
            esr = 0;
            btr = 0x01230000u;
            Array.Clear(txMailbox, 0, txMailbox.Length);
            fifo0.Clear();
            fifo1.Clear();
            recentFrames.Clear();
            fmr = 0x2A1C0E01u;
            fm1r = fs1r = ffa1r = fa1r = 0;
            Array.Clear(filterBank, 0, filterBank.Length);
            txCount = rxCount = filteredOut = droppedTx = droppedRx = overrunCount = sequence = 0;
            UpdateIrqsLocked();
        }

        public void Reset()
        {
            lock(gate)
            {
                ResetInternalLocked();
            }
        }
    }
}
