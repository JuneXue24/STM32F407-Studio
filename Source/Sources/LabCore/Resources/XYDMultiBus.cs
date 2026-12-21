using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Peripherals.UART;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    internal sealed class XYDMultiCANPacket
    {
        public uint Id;
        public bool Extended;
        public bool Remote;
        public int Dlc;
        public byte[] Data = Array.Empty<byte>();
        public int SourceIndex;
        public string SourceName = "NODE0";
        public long TimeNS;
    }

    // Process-wide shared virtual bus hub bridging 2..4 independent Renode IMachines
    // (heterogeneous STM32F407 + STM32F103 nodes) over RS485 or CAN1 with frame capture
    // and deterministic fault injection (node disconnect, frame drop, CRC corruption).
    internal sealed class XYDMultiBusHub
    {
        private static readonly object RegistryGate = new object();
        private static readonly Dictionary<string, XYDMultiBusHub> Hubs =
            new Dictionary<string, XYDMultiBusHub>(StringComparer.Ordinal);

        public static XYDMultiBusHub GetOrCreate(string busName, string kind)
        {
            string key = string.IsNullOrWhiteSpace(busName) ? "multibus0" : busName.Trim();
            lock(RegistryGate)
            {
                if(!Hubs.TryGetValue(key, out var hub) || !string.Equals(hub.Kind, kind, StringComparison.Ordinal))
                {
                    hub = new XYDMultiBusHub(key, kind);
                    Hubs[key] = hub;
                }
                return hub;
            }
        }

        public static void ClearAll()
        {
            lock(RegistryGate)
            {
                Hubs.Clear();
            }
        }

        private XYDMultiBusHub(string busName, string kind)
        {
            BusName = busName;
            Kind = kind;
        }

        public string BusName { get; }
        public string Kind { get; }

        private readonly object gate = new object();
        private readonly List<XYDMultiRS485Endpoint> rs485Nodes = new List<XYDMultiRS485Endpoint>();
        private readonly List<XYDMultiCANEndpoint> canNodes = new List<XYDMultiCANEndpoint>();
        private readonly Queue<string> frameLog = new Queue<string>();
        private readonly Queue<string> rs485DetailedLog = new Queue<string>();
        private readonly Queue<string> canDetailedLog = new Queue<string>();

        private uint disconnectedMask;
        private int dropNextFrames;
        private int corruptNextCrc;
        private long totalFrames;
        private long droppedFrames;
        private long corruptedFrames;
        private long collisionCount;
        private long sequence;
        private long rs485DetailedSeq;
        private uint rs485ActiveDriverMask;
        private bool rs485ActiveCollision;
        private long rs485BusyNS;
        private long rs485IdleNS;
        private long rs485LastTransitionNS;
        private long rs485BroadcastFrames;
        private long rs485LastRequestEndNS;
        private long rs485LastResponseLatencyNS;
        private bool canStrictAckCheck;
        private uint canListenOnlyMask;
        private long canArbContests;
        private long canArbLosses;
        private long canAckErrors;
        private long canBusErrors;
        private long canFilterHits;
        private long canFilterRejects;
        private long canDetailedSeq;

        public void RegisterRS485(XYDMultiRS485Endpoint node)
        {
            lock(gate)
            {
                rs485Nodes.RemoveAll(n => n.NodeIndex == node.NodeIndex);
                rs485Nodes.Add(node);
            }
        }

        public void RegisterCAN(XYDMultiCANEndpoint node)
        {
            lock(gate)
            {
                canNodes.RemoveAll(n => n.NodeIndex == node.NodeIndex);
                canNodes.Add(node);
            }
        }

        public void SetNodeConnected(int nodeIndex, bool connected)
        {
            if(nodeIndex < 0 || nodeIndex >= 16) return;
            lock(gate)
            {
                if(connected) disconnectedMask &= ~(1u << nodeIndex);
                else
                {
                    disconnectedMask |= (1u << nodeIndex);
                    rs485ActiveDriverMask &= ~(1u << nodeIndex);
                    if(rs485ActiveDriverMask == 0) rs485ActiveCollision = false;
                }
            }
        }

        public bool IsNodeConnected(int nodeIndex)
        {
            if(nodeIndex < 0 || nodeIndex >= 16) return false;
            lock(gate)
            {
                return (disconnectedMask & (1u << nodeIndex)) == 0;
            }
        }

        public void SetDropNextFrames(int count)
        {
            lock(gate)
            {
                dropNextFrames = Math.Max(0, Math.Min(100, count));
            }
        }

        public void SetCorruptNextCrc(int count)
        {
            lock(gate)
            {
                corruptNextCrc = Math.Max(0, Math.Min(100, count));
            }
        }

        public void ClearFaults()
        {
            lock(gate)
            {
                disconnectedMask = 0;
                dropNextFrames = 0;
                corruptNextCrc = 0;
                rs485ActiveDriverMask = 0;
                rs485ActiveCollision = false;
            }
        }

        public void ResetStats()
        {
            lock(gate)
            {
                disconnectedMask = 0;
                dropNextFrames = 0;
                corruptNextCrc = 0;
                totalFrames = 0;
                droppedFrames = 0;
                corruptedFrames = 0;
                collisionCount = 0;
                sequence = 0;
                rs485DetailedSeq = 0;
                rs485ActiveDriverMask = 0;
                rs485ActiveCollision = false;
                rs485BusyNS = 0;
                rs485IdleNS = 0;
                rs485LastTransitionNS = 0;
                rs485BroadcastFrames = 0;
                rs485LastRequestEndNS = 0;
                rs485LastResponseLatencyNS = 0;
                canArbContests = 0;
                canArbLosses = 0;
                canAckErrors = 0;
                canBusErrors = 0;
                canFilterHits = 0;
                canFilterRejects = 0;
                canDetailedSeq = 0;
                frameLog.Clear();
                rs485DetailedLog.Clear();
                canDetailedLog.Clear();
            }
        }

        public void SetCANStrictAckCheck(bool enabled)
        {
            lock(gate) { canStrictAckCheck = enabled; }
        }

        public void SetCANListenOnly(int nodeIndex, bool listenOnly)
        {
            if(nodeIndex < 0 || nodeIndex >= 16) return;
            lock(gate)
            {
                if(listenOnly) canListenOnlyMask |= (1u << nodeIndex);
                else canListenOnlyMask &= ~(1u << nodeIndex);
            }
        }

        private static int CompareCANPriority(uint lhsId, bool lhsExt, bool lhsRtr, uint rhsId, bool rhsExt, bool rhsRtr)
        {
            uint baseA = lhsExt ? ((lhsId >> 18) & 0x7FFu) : (lhsId & 0x7FFu);
            uint baseB = rhsExt ? ((rhsId >> 18) & 0x7FFu) : (rhsId & 0x7FFu);
            if(baseA != baseB) return baseA < baseB ? -1 : 1;
            int rankA = lhsExt ? 2 : (lhsRtr ? 1 : 0);
            int rankB = rhsExt ? 2 : (rhsRtr ? 1 : 0);
            if(rankA != rankB) return rankA < rankB ? -1 : 1;
            if(lhsExt && rhsExt)
            {
                uint extA = lhsId & 0x3FFFFu;
                uint extB = rhsId & 0x3FFFFu;
                if(extA != extB) return extA < extB ? -1 : 1;
                if(lhsRtr != rhsRtr) return !lhsRtr ? -1 : 1;
            }
            return 0;
        }

        private void RecordCANDetailedLocked(long timeNS, string srcName, uint frameId, bool ext, bool rtr,
            int dlc, bool acked, uint rxMask, int errCode, byte[] payload)
        {
            if(canDetailedLog.Count == 64) canDetailedLog.Dequeue();
            string safeSrc = string.IsNullOrWhiteSpace(srcName) ? "NODE" : srcName.Replace(' ', '_').Replace('|', '_');
            string hex = payload == null || payload.Length == 0 ? "-" : Convert.ToHexString(payload);
            canDetailedLog.Enqueue(FormattableString.Invariant(
                $"{++canDetailedSeq} {timeNS} {safeSrc} {frameId:X} {(ext ? 1 : 0)} {(rtr ? 1 : 0)} {dlc} {(acked ? 1 : 0)} {rxMask} {errCode} {hex}"));
        }

        private void AccountRS485TimeLocked(long nowNS)
        {
            if(nowNS <= rs485LastTransitionNS) return;
            long delta = nowNS - rs485LastTransitionNS;
            if(rs485ActiveDriverMask == 0) rs485IdleNS += delta;
            else rs485BusyNS += delta;
            rs485LastTransitionNS = nowNS;
        }

        private void RecordEventLocked(long timeNS, string srcName, string proto, string summary, byte[] payload,
            bool dropped, bool corrupted)
        {
            if(frameLog.Count == 64) frameLog.Dequeue();
            string safeSrc = string.IsNullOrWhiteSpace(srcName) ? "NODE" : srcName.Replace(' ', '_').Replace('|', '_');
            string safeSummary = string.IsNullOrWhiteSpace(summary) ? "-" : summary.Replace(' ', '_').Replace('|', '_');
            string hex = payload == null || payload.Length == 0 ? "-" : Convert.ToHexString(payload);
            frameLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {timeNS} {safeSrc} {proto} {safeSummary} {hex} {(dropped ? 1 : 0)} {(corrupted ? 1 : 0)}"));
        }

        private void RecordRS485DetailedLocked(long timeNS, string srcName, uint dstMask, byte addr,
            bool isBroadcast, bool collided, long respLatencyNS, byte[] payload)
        {
            if(rs485DetailedLog.Count == 64) rs485DetailedLog.Dequeue();
            string safeSrc = string.IsNullOrWhiteSpace(srcName) ? "NODE" : srcName.Replace(' ', '_').Replace('|', '_');
            string hex = payload == null || payload.Length == 0 ? "-" : Convert.ToHexString(payload);
            rs485DetailedLog.Enqueue(FormattableString.Invariant(
                $"{++rs485DetailedSeq} {timeNS} {safeSrc} {dstMask} {addr} {(isBroadcast ? 1 : 0)} {(collided ? 1 : 0)} {respLatencyNS} {hex}"));
        }

        public void NotifyRS485TxStart(XYDMultiRS485Endpoint sender, long timeNS)
        {
            lock(gate)
            {
                if((disconnectedMask & (1u << sender.NodeIndex)) != 0) return;
                AccountRS485TimeLocked(timeNS);
                uint bit = 1u << sender.NodeIndex;
                // Two drivers asserting DE/TX simultaneously -> explicit collision (never silently serialized).
                if((rs485ActiveDriverMask & ~bit) != 0)
                {
                    if(!rs485ActiveCollision) collisionCount++;
                    rs485ActiveCollision = true;
                }
                rs485ActiveDriverMask |= bit;
            }
        }

        public void NotifyRS485TxAbort(XYDMultiRS485Endpoint sender, long timeNS)
        {
            lock(gate)
            {
                AccountRS485TimeLocked(timeNS);
                rs485ActiveDriverMask &= ~(1u << sender.NodeIndex);
                if(rs485ActiveDriverMask == 0) rs485ActiveCollision = false;
            }
        }

        public void InjectRS485OverlapCollision(int nodeA, int nodeB, long timeNS)
        {
            lock(gate)
            {
                AccountRS485TimeLocked(timeNS);
                uint maskA = (nodeA >= 0 && nodeA < 16) ? (1u << nodeA) : 0u;
                uint maskB = (nodeB >= 0 && nodeB < 16) ? (1u << nodeB) : 0u;
                rs485ActiveDriverMask |= (maskA | maskB);
                collisionCount++;
                corruptedFrames++;
                rs485BusyNS += 694_000; // ~8 bytes @ 115200 8N1
                string srcA = rs485Nodes.FirstOrDefault(n => n.NodeIndex == nodeA)?.NodeName ?? $"NODE{nodeA}";
                string srcB = rs485Nodes.FirstOrDefault(n => n.NodeIndex == nodeB)?.NodeName ?? $"NODE{nodeB}";
                uint rxMask = 0;
                foreach(var n in rs485Nodes)
                {
                    if(n.NodeIndex != nodeA && n.NodeIndex != nodeB && (disconnectedMask & (1u << n.NodeIndex)) == 0)
                        rxMask |= (1u << n.NodeIndex);
                }
                RecordEventLocked(timeNS, $"{srcA}+{srcB}", "RS485", "COLLISION", Array.Empty<byte>(), false, true);
                RecordRS485DetailedLocked(timeNS, $"{srcA}+{srcB}", rxMask, 0, false, true, 0, Array.Empty<byte>());
                // Release bus after collision window so subsequent polls can recover cleanly.
                rs485ActiveDriverMask &= ~(maskA | maskB);
                if(rs485ActiveDriverMask == 0) rs485ActiveCollision = false;
            }
        }

        public void InjectRS485Broadcast(int sourceNodeIndex, byte funcCode, long timeNS)
        {
            XYDMultiRS485Endpoint sender = null;
            lock(gate)
            {
                sender = rs485Nodes.FirstOrDefault(n => n.NodeIndex == sourceNodeIndex);
            }
            if(sender == null) return;
            byte[] frame = new byte[8] { 0x00, funcCode, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00 };
            ushort crc = 0xFFFF;
            for(int i = 0; i < 6; i++)
            {
                crc ^= frame[i];
                for(int b = 0; b < 8; b++)
                    crc = (ushort)((crc & 1) != 0 ? ((crc >> 1) ^ 0xA001) : (crc >> 1));
            }
            frame[6] = (byte)(crc & 0xFF);
            frame[7] = (byte)(crc >> 8);
            BroadcastRS485(sender, frame, timeNS);
        }

        public void BroadcastRS485(XYDMultiRS485Endpoint sender, byte[] frame, long timeNS)
        {
            if(frame == null || frame.Length == 0) return;
            XYDMultiRS485Endpoint[] targets = null;
            byte[] delivered = frame;
            bool dropped = false;
            bool corrupted = false;
            bool collided = false;
            uint dstMask = 0;
            long respLatency = 0;
            byte addr = frame[0];
            bool isBroadcast = (addr == 0x00);

            lock(gate)
            {
                AccountRS485TimeLocked(timeNS);
                long frameDurNS = Math.Max(10_000L, (long)frame.Length * 86_805L);
                if(rs485ActiveDriverMask == 0) rs485BusyNS += frameDurNS;
                uint bit = 1u << sender.NodeIndex;
                collided = rs485ActiveCollision;
                rs485ActiveDriverMask &= ~bit;
                if(rs485ActiveDriverMask == 0) rs485ActiveCollision = false;

                totalFrames++;
                string summary = frame.Length >= 2
                    ? FormattableString.Invariant($"A{frame[0]:X2}_F{frame[1]:X2}_{frame.Length}B")
                    : FormattableString.Invariant($"{frame.Length}B");

                if((disconnectedMask & bit) != 0)
                {
                    dropped = true;
                    droppedFrames++;
                    RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, frame, true, false);
                    RecordRS485DetailedLocked(timeNS, sender.NodeName, 0, addr, isBroadcast, false, 0, frame);
                    return;
                }
                if(collided)
                {
                    corrupted = true;
                    corruptedFrames++;
                    RecordEventLocked(timeNS, sender.NodeName, "RS485", "COLLISION_" + summary, frame, false, true);
                    RecordRS485DetailedLocked(timeNS, sender.NodeName, 0, addr, isBroadcast, true, 0, frame);
                    return;
                }
                if(dropNextFrames > 0)
                {
                    dropNextFrames--;
                    dropped = true;
                    droppedFrames++;
                    RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, frame, true, false);
                    RecordRS485DetailedLocked(timeNS, sender.NodeName, 0, addr, isBroadcast, false, 0, frame);
                    return;
                }
                if(corruptNextCrc > 0 && frame.Length >= 2)
                {
                    corruptNextCrc--;
                    corrupted = true;
                    corruptedFrames++;
                    delivered = (byte[])frame.Clone();
                    delivered[delivered.Length - 1] ^= 0xFF;
                }

                if(isBroadcast) rs485BroadcastFrames++;
                if(sender.NodeIndex == 0)
                {
                    rs485LastRequestEndNS = timeNS;
                }
                else if(rs485LastRequestEndNS > 0 && timeNS >= rs485LastRequestEndNS)
                {
                    respLatency = timeNS - rs485LastRequestEndNS;
                    rs485LastResponseLatencyNS = respLatency;
                }

                targets = rs485Nodes.Where(n => n.NodeIndex != sender.NodeIndex
                    && (disconnectedMask & (1u << n.NodeIndex)) == 0).ToArray();
                foreach(var peer in targets) dstMask |= (1u << peer.NodeIndex);

                RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, delivered, dropped, corrupted);
                RecordRS485DetailedLocked(timeNS, sender.NodeName, dstMask, addr, isBroadcast, false, respLatency, delivered);
            }

            if(targets != null)
            {
                foreach(var peer in targets)
                {
                    peer.DeliverFrame(delivered);
                }
            }
        }

        public void InjectCANArbitrationContest(int nodeA, uint idA, bool extA, bool rtrA,
            int nodeB, uint idB, bool extB, bool rtrB, long timeNS)
        {
            XYDMultiCANEndpoint epA = null;
            XYDMultiCANEndpoint epB = null;
            lock(gate)
            {
                epA = canNodes.FirstOrDefault(n => n.NodeIndex == nodeA);
                epB = canNodes.FirstOrDefault(n => n.NodeIndex == nodeB);
                if(epA == null || epB == null) return;
                canArbContests++;
                canArbLosses++;
            }
            int cmp = CompareCANPriority(idA, extA, rtrA, idB, extB, rtrB);
            var winner = cmp <= 0 ? epA : epB;
            var loser = cmp <= 0 ? epB : epA;
            uint winId = cmp <= 0 ? idA : idB;
            bool winExt = cmp <= 0 ? extA : extB;
            bool winRtr = cmp <= 0 ? rtrA : rtrB;
            uint loseId = cmp <= 0 ? idB : idA;
            bool loseExt = cmp <= 0 ? extB : extA;
            bool loseRtr = cmp <= 0 ? rtrB : rtrA;

            var winPkt = new XYDMultiCANPacket
            {
                Id = winId, Extended = winExt, Remote = winRtr, Dlc = winRtr ? 0 : 4,
                Data = winRtr ? Array.Empty<byte>() : new byte[] { 0xA1, 0x00, 0x00, 0x01 },
                SourceIndex = winner.NodeIndex, SourceName = winner.NodeName, TimeNS = timeNS
            };
            var retryPkt = new XYDMultiCANPacket
            {
                Id = loseId, Extended = loseExt, Remote = loseRtr, Dlc = loseRtr ? 0 : 4,
                Data = loseRtr ? Array.Empty<byte>() : new byte[] { 0xB2, 0x00, 0x00, 0x02 },
                SourceIndex = loser.NodeIndex, SourceName = loser.NodeName, TimeNS = timeNS + 250_000
            };
            // Winner transmits first; loser retains frame and retries automatically without incrementing TEC.
            BroadcastCAN(winner, winPkt);
            BroadcastCAN(loser, retryPkt);
        }

        public void BroadcastCAN(XYDMultiCANEndpoint sender, XYDMultiCANPacket packet)
        {
            if(packet == null) return;
            XYDMultiCANEndpoint[] targets = null;
            bool corrupted = false;
            bool noAckFault = false;
            bool hasAckProvider = false;

            lock(gate)
            {
                // Passive listen-only monitors never transmit onto the shared bus.
                if((canListenOnlyMask & (1u << sender.NodeIndex)) != 0 || sender.ListenOnly)
                {
                    return;
                }
                totalFrames++;
                string summary = FormattableString.Invariant(
                    $"ID{packet.Id:X}_DLC{packet.Dlc}{(packet.Extended ? "_EXT" : "")}{(packet.Remote ? "_RTR" : "")}");

                if((disconnectedMask & (1u << sender.NodeIndex)) != 0)
                {
                    droppedFrames++;
                    RecordEventLocked(packet.TimeNS, sender.NodeName, "CAN1", summary, packet.Data, true, false);
                    return;
                }
                if(dropNextFrames > 0)
                {
                    dropNextFrames--;
                    droppedFrames++;
                    RecordEventLocked(packet.TimeNS, sender.NodeName, "CAN1", summary, packet.Data, true, false);
                    return;
                }
                if(corruptNextCrc > 0)
                {
                    corruptNextCrc--;
                    corrupted = true;
                    corruptedFrames++;
                    canBusErrors++;
                }
                targets = canNodes.Where(n => n.NodeIndex != sender.NodeIndex
                    && (disconnectedMask & (1u << n.NodeIndex)) == 0).ToArray();
                // Only connected normal (non-listen-only, non-Bus-Off) peers provide ACK.
                hasAckProvider = targets.Any(n => !n.ListenOnly && (canListenOnlyMask & (1u << n.NodeIndex)) == 0 && !n.IsBusOff);

                if(!corrupted && canStrictAckCheck && !hasAckProvider)
                {
                    noAckFault = true;
                    canAckErrors++;
                    RecordEventLocked(packet.TimeNS, sender.NodeName, "CAN1", "NOACK_" + summary, packet.Data, true, false);
                    RecordCANDetailedLocked(packet.TimeNS, sender.NodeName, packet.Id, packet.Extended, packet.Remote,
                        packet.Dlc, false, 0u, 3, packet.Data);
                }
                else
                {
                    RecordEventLocked(packet.TimeNS, sender.NodeName, "CAN1", summary, packet.Data, false, corrupted);
                    if(corrupted)
                    {
                        RecordCANDetailedLocked(packet.TimeNS, sender.NodeName, packet.Id, packet.Extended, packet.Remote,
                            packet.Dlc, false, 0u, 6, packet.Data);
                    }
                }
            }

            if(noAckFault)
            {
                sender.NotifyAckError();
                return;
            }

            if(corrupted)
            {
                sender.NotifyBusError(6); // CRC error (LEC = 6)
                if(targets != null)
                {
                    foreach(var peer in targets) peer.NotifyBusError(6);
                }
                return;
            }

            uint rxMask = 0;
            int hits = 0;
            int rejects = 0;
            if(targets != null)
            {
                foreach(var peer in targets)
                {
                    if(peer.ReceiveFromBus(packet))
                    {
                        rxMask |= (1u << peer.NodeIndex);
                        hits++;
                    }
                    else
                    {
                        rejects++;
                    }
                }
            }
            if(hasAckProvider)
            {
                sender.NotifyTxAcked();
            }
            lock(gate)
            {
                canFilterHits += hits;
                canFilterRejects += rejects;
                RecordCANDetailedLocked(packet.TimeNS, sender.NodeName, packet.Id, packet.Extended, packet.Remote,
                    packet.Dlc, hasAckProvider, rxMask, 0, packet.Data);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                int nodeCount = Kind == "CAN1" ? canNodes.Count : rs485Nodes.Count;
                string header = FormattableString.Invariant(
                    $"MULTIBUS_{Kind} {nodeCount} {totalFrames} {droppedFrames} {corruptedFrames} {collisionCount} {disconnectedMask}");
                return frameLog.Count == 0 ? header : header + "|" + string.Join("|", frameLog);
            }
        }

        public string RS485DetailedSnapshot()
        {
            lock(gate)
            {
                string header = FormattableString.Invariant(
                    $"MULTIRS485_ {rs485Nodes.Count} {totalFrames} {rs485BroadcastFrames} {collisionCount} {droppedFrames} {corruptedFrames} {rs485BusyNS} {rs485IdleNS} {rs485LastResponseLatencyNS} {rs485ActiveDriverMask} {disconnectedMask}");
                return rs485DetailedLog.Count == 0 ? header : header + "|" + string.Join("|", rs485DetailedLog);
            }
        }

        public string CANDetailedSnapshot()
        {
            lock(gate)
            {
                string header = FormattableString.Invariant(
                    $"MULTICAN_ {canNodes.Count} {totalFrames} {canArbContests} {canArbLosses} {canAckErrors} {canBusErrors} {canFilterHits} {canFilterRejects} {canListenOnlyMask} {disconnectedMask} {(canStrictAckCheck ? 1 : 0)}");
                return canDetailedLog.Count == 0 ? header : header + "|" + string.Join("|", canDetailedLog);
            }
        }
    }

    // Cross-machine shared RS485 bus endpoint attached to a node's STM32_UART (USART1/USART2).
    // Tracks per-node direction/station address, half-duplex bus busy/idle/collision/response metrics,
    // and broadcasts frames delimited by a short idle gap (600 us) to all connected peer MCUs.
    public sealed class XYDMultiRS485Endpoint : IPeripheral
    {
        public XYDMultiRS485Endpoint(IMachine machine, STM32_UART uart, string busName, int nodeIndex, string nodeName)
        {
            this.machine = machine;
            this.uart = uart;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.StationAddress = nodeIndex;
            this.hub = XYDMultiBusHub.GetOrCreate(busName, "RS485");
            this.flushTimer = new LimitTimer(machine.ClockSource, 1000000, this, $"multiRs485Flush{nodeIndex}",
                workMode: WorkMode.OneShot, eventEnabled: true);
            this.flushTimer.LimitReached += OnFlushTimer;
            this.uart.CharReceived += OnUartTx;
            this.hub.RegisterRS485(this);
        }

        public int NodeIndex { get; }
        public string NodeName { get; }
        public int StationAddress { get; private set; }
        public bool DrivingBus { get; private set; }

        private readonly IMachine machine;
        private readonly STM32_UART uart;
        private readonly XYDMultiBusHub hub;
        private readonly LimitTimer flushTimer;
        private readonly object gate = new object();
        private readonly List<byte> txBuffer = new List<byte>();

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        private void OnUartTx(byte value)
        {
            bool started = false;
            long now = NowNS();
            lock(gate)
            {
                if(txBuffer.Count == 0)
                {
                    started = true;
                    DrivingBus = true;
                }
                if(txBuffer.Count < 256) txBuffer.Add(value);
                flushTimer.Enabled = false;
                flushTimer.Limit = 600UL; // 600 us inter-frame idle gap (~6.9 chars @ 115200)
                flushTimer.ResetValue();
                flushTimer.Enabled = true;
            }
            if(started) hub.NotifyRS485TxStart(this, now);
        }

        private void OnFlushTimer()
        {
            byte[] frame;
            long now;
            lock(gate)
            {
                if(txBuffer.Count == 0) return;
                frame = txBuffer.ToArray();
                txBuffer.Clear();
                DrivingBus = false;
                now = NowNS();
            }
            hub.BroadcastRS485(this, frame, now);
        }

        internal void DeliverFrame(byte[] frame)
        {
            if(frame == null || frame.Length == 0) return;
            for(int i = 0; i < frame.Length; i++)
            {
                uart.WriteChar(frame[i]);
            }
        }

        public void SetStationAddress(int address) { StationAddress = Math.Max(0, Math.Min(247, address)); }
        public void SetDirection(bool txEnable) { DrivingBus = txEnable; }
        public void SetNodeConnected(int nodeIndex, bool connected) => hub.SetNodeConnected(nodeIndex, connected);
        public void SetDropNextFrames(int count) => hub.SetDropNextFrames(count);
        public void SetCorruptNextCrc(int count) => hub.SetCorruptNextCrc(count);
        public void InjectOverlapCollision(int nodeA, int nodeB) => hub.InjectRS485OverlapCollision(nodeA, nodeB, NowNS());
        public void InjectBroadcast(int sourceNodeIndex, byte funcCode) => hub.InjectRS485Broadcast(sourceNodeIndex, funcCode, NowNS());
        public void ClearFaults() => hub.ClearFaults();
        public void ResetBusStats() => hub.ResetStats();
        public string Snapshot() => hub.Snapshot();
        public string DetailedSnapshot() => hub.RS485DetailedSnapshot();

        public void Reset()
        {
            bool wasDriving;
            long now = NowNS();
            lock(gate)
            {
                wasDriving = DrivingBus;
                DrivingBus = false;
                flushTimer.Enabled = false;
                txBuffer.Clear();
            }
            if(wasDriving) hub.NotifyRS485TxAbort(this, now);
        }
    }

    // Cross-machine STM32 bxCAN controller (0x40006400) shared across 2..4 heterogeneous MCUs
    // (STM32F407 + STM32F103) via XYDMultiBusHub. Supports Init/Normal modes, 3 TX mailboxes,
    // 2x3 RX FIFOs, 14 filter banks (32-bit mask/list), NVIC TX/RX0/RX1/SCE IRQs, and fault injection.
    public sealed class XYDMultiCANEndpoint : IDoubleWordPeripheral, IKnownSize
    {
        public XYDMultiCANEndpoint(IMachine machine, string busName, int nodeIndex, string nodeName)
        {
            this.machine = machine;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.hub = XYDMultiBusHub.GetOrCreate(busName, "CAN1");
            TxIRQ = new GPIO();
            Rx0IRQ = new GPIO();
            Rx1IRQ = new GPIO();
            SceIRQ = new GPIO();
            Reset();
            this.hub.RegisterCAN(this);
        }

        public long Size => 0x400;
        public int NodeIndex { get; }
        public string NodeName { get; }
        public bool ListenOnly { get; private set; }
        public bool IsBusOff { get { lock(gate) { return tec >= 256; } } }
        public GPIO TxIRQ { get; }
        public GPIO Rx0IRQ { get; }
        public GPIO Rx1IRQ { get; }
        public GPIO SceIRQ { get; }

        private readonly IMachine machine;
        private readonly XYDMultiBusHub hub;
        private readonly object gate = new object();

        private uint mcr = 0x00010002u;
        private uint msr = 0x00000C02u;
        private uint tsr = 0x1C000000u;
        private uint rf0r;
        private uint rf1r;
        private uint ier;
        private uint esr;
        private uint btr = 0x01230000u;
        private uint fmr = 0x2A1C0E01u;
        private uint fm1r;
        private uint fs1r;
        private uint ffa1r;
        private uint fa1r;
        private readonly uint[,] txMailbox = new uint[3, 4];
        private readonly uint[,] filterBank = new uint[14, 2];
        private readonly Queue<XYDMultiCANPacket> fifo0 = new Queue<XYDMultiCANPacket>(3);
        private readonly Queue<XYDMultiCANPacket> fifo1 = new Queue<XYDMultiCANPacket>(3);
        private int tec;
        private int rec;
        private int lec;

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        private void SyncFifoLocked()
        {
            rf0r = (rf0r & ~3u) | (uint)fifo0.Count;
            rf1r = (rf1r & ~3u) | (uint)fifo1.Count;
        }

        private void SyncEsrLocked()
        {
            uint flags = 0;
            if(tec >= 96 || rec >= 96) flags |= 1u;
            if(tec >= 128 || rec >= 128) flags |= 2u;
            if(tec >= 256) flags |= 4u;
            esr = ((uint)Math.Min(255, rec) << 24) | ((uint)Math.Min(255, tec) << 16)
                | (((uint)lec & 7u) << 4) | flags;
        }

        private void UpdateIrqsLocked()
        {
            bool tx = ((ier & 1u) != 0) && ((tsr & 0x00010101u) != 0);
            bool rx0 = ((ier & 2u) != 0) && fifo0.Count > 0;
            bool rx1 = ((ier & 16u) != 0) && fifo1.Count > 0;
            bool sce = ((ier & (1u << 15)) != 0) && ((msr & 4u) != 0);
            TxIRQ.Set(tx);
            Rx0IRQ.Set(rx0);
            Rx1IRQ.Set(rx1);
            SceIRQ.Set(sce);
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
                    case 0x00C: SyncFifoLocked(); return rf0r;
                    case 0x010: SyncFifoLocked(); return rf1r;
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
                    return ReadRxWordLocked(fifoIdx, reg);
                }
                if(offset >= 0x240 && offset < 0x2B0)
                {
                    int idx = (int)((offset - 0x240) / 8);
                    int half = (int)(((offset - 0x240) % 8) / 4);
                    return filterBank[idx, half];
                }
                return 0;
            }
        }

        private uint ReadRxWordLocked(int fifoIdx, int reg)
        {
            var q = fifoIdx == 0 ? fifo0 : fifo1;
            if(q.Count == 0) return 0;
            var p = q.Peek();
            if(reg == 0)
            {
                uint rir = (p.Remote ? 2u : 0u) | (p.Extended ? 4u : 0u);
                rir |= p.Extended ? ((p.Id & 0x1FFFFFFFu) << 3) : ((p.Id & 0x7FFu) << 21);
                return rir;
            }
            if(reg == 1) return (uint)(p.Dlc & 0xF);
            if(reg == 2)
            {
                uint lo = 0;
                for(int i = 0; i < Math.Min(4, p.Data.Length); i++) lo |= (uint)p.Data[i] << (i * 8);
                return lo;
            }
            uint hi = 0;
            for(int i = 4; i < Math.Min(8, p.Data.Length); i++) hi |= (uint)p.Data[i] << ((i - 4) * 8);
            return hi;
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            XYDMultiCANPacket toBroadcast = null;
            lock(gate)
            {
                switch(offset)
                {
                    case 0x000:
                        if((value & (1u << 15)) != 0) { ResetLocked(); return; }
                        mcr = value & 0x000100FFu;
                        bool inrq = (mcr & 1u) != 0;
                        bool sleep = (mcr & 2u) != 0;
                        if(inrq) msr |= 1u; else msr &= ~1u;
                        if(sleep && !inrq) msr |= 2u; else msr &= ~2u;
                        UpdateIrqsLocked();
                        return;
                    case 0x004:
                        msr &= ~(value & 0x1Cu);
                        UpdateIrqsLocked();
                        return;
                    case 0x008:
                        for(int s = 0; s < 3; s++)
                        {
                            int sh = 8 * s;
                            if((value & (1u << sh)) != 0) tsr &= ~(0xFu << sh);
                        }
                        UpdateIrqsLocked();
                        return;
                    case 0x00C:
                        if((value & (1u << 5)) != 0 && fifo0.Count > 0) fifo0.Dequeue();
                        rf0r &= ~(value & 0x18u);
                        SyncFifoLocked();
                        UpdateIrqsLocked();
                        return;
                    case 0x010:
                        if((value & (1u << 5)) != 0 && fifo1.Count > 0) fifo1.Dequeue();
                        rf1r &= ~(value & 0x18u);
                        SyncFifoLocked();
                        UpdateIrqsLocked();
                        return;
                    case 0x014: ier = value; UpdateIrqsLocked(); return;
                    case 0x018: lec = (int)((value >> 4) & 7u); SyncEsrLocked(); return;
                    case 0x01C: if((msr & 1u) != 0) btr = value; return;
                    case 0x200: fmr = value; return;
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
                        // 离开端点锁后再广播，避免在邮箱分支提前返回而丢失整帧。
                        toBroadcast = BuildAndCompleteTxLocked(mb);
                    }
                }
                else if(offset >= 0x240 && offset < 0x2B0)
                {
                    int idx = (int)((offset - 0x240) / 8);
                    int half = (int)(((offset - 0x240) % 8) / 4);
                    filterBank[idx, half] = value;
                }
            }
            if(toBroadcast != null)
            {
                hub.BroadcastCAN(this, toBroadcast);
            }
        }

        private XYDMultiCANPacket BuildAndCompleteTxLocked(int mb)
        {
            uint tir = txMailbox[mb, 0];
            uint tdtr = txMailbox[mb, 1];
            uint tdlr = txMailbox[mb, 2];
            uint tdhr = txMailbox[mb, 3];
            bool ext = (tir & 4u) != 0;
            bool rtr = (tir & 2u) != 0;
            uint id = ext ? ((tir >> 3) & 0x1FFFFFFFu) : ((tir >> 21) & 0x7FFu);
            int dlc = Math.Min(8, (int)(tdtr & 0xFu));
            var data = rtr ? Array.Empty<byte>() : new byte[dlc];
            for(int i = 0; i < data.Length; i++)
                data[i] = i < 4 ? (byte)((tdlr >> (i * 8)) & 0xFFu) : (byte)((tdhr >> ((i - 4) * 8)) & 0xFFu);

            int shift = mb * 8;
            txMailbox[mb, 0] &= ~1u;
            tsr |= (1u << shift) | (1u << (shift + 1)) | (1u << (26 + mb));
            UpdateIrqsLocked();

            if((msr & 3u) != 0) return null;
            return new XYDMultiCANPacket
            {
                Id = id,
                Extended = ext,
                Remote = rtr,
                Dlc = dlc,
                Data = data,
                SourceIndex = NodeIndex,
                SourceName = NodeName,
                TimeNS = NowNS()
            };
        }

        internal bool ReceiveFromBus(XYDMultiCANPacket packet)
        {
            lock(gate)
            {
                if((msr & 3u) != 0) return false;
                int fifo = MatchFilterLocked(packet);
                if(fifo < 0) return false;
                var q = fifo == 0 ? fifo0 : fifo1;
                if(q.Count >= 3)
                {
                    if(fifo == 0) rf0r |= (1u << 4); else rf1r |= (1u << 4);
                    if((mcr & (1u << 3)) != 0) { UpdateIrqsLocked(); return true; }
                    q.Dequeue();
                }
                q.Enqueue(packet);
                if(!ListenOnly && rec > 0) { rec = Math.Max(0, rec - 1); SyncEsrLocked(); }
                SyncFifoLocked();
                UpdateIrqsLocked();
                return true;
            }
        }

        internal void NotifyAckError()
        {
            lock(gate)
            {
                lec = 3; // ACK error (LEC = 3)
                // ISO 11898-1 / v0.32.2: ACK error increments TEC up to Error Passive (128), never false Bus-Off.
                if(tec < 128) tec = Math.Min(128, tec + 8);
                msr |= 4u;
                SyncEsrLocked();
                UpdateIrqsLocked();
            }
        }

        internal void NotifyTxAcked()
        {
            lock(gate)
            {
                if(tec > 0 && tec < 256)
                {
                    tec = Math.Max(0, tec - 1);
                    SyncEsrLocked();
                }
            }
        }

        internal void NotifyBusError(int lecCode)
        {
            lock(gate)
            {
                lec = lecCode & 7;
                rec = Math.Min(255, rec + 8);
                msr |= 4u;
                SyncEsrLocked();
                UpdateIrqsLocked();
            }
        }

        private int MatchFilterLocked(XYDMultiCANPacket packet)
        {
            if((fmr & 1u) != 0) return -1;
            if(fa1r == 0) return -1;
            uint word32 = (packet.Remote ? 2u : 0u) | (packet.Extended ? 4u : 0u)
                | (packet.Extended ? ((packet.Id & 0x1FFFFFFFu) << 3) : ((packet.Id & 0x7FFu) << 21));
            for(int bank = 0; bank < 14; bank++)
            {
                uint bit = 1u << bank;
                if((fa1r & bit) == 0) continue;
                bool isList = (fm1r & bit) != 0;
                uint r1 = filterBank[bank, 0];
                uint r2 = filterBank[bank, 1];
                bool ok = isList ? (word32 == r1 || word32 == r2) : ((word32 & r2) == (r1 & r2));
                if(ok) return (ffa1r & bit) != 0 ? 1 : 0;
            }
            return -1;
        }

        public void SetListenOnly(bool enabled)
        {
            ListenOnly = enabled;
            hub.SetCANListenOnly(NodeIndex, enabled);
        }

        public void SetStrictAckCheck(bool enabled) => hub.SetCANStrictAckCheck(enabled);
        public void InjectArbitrationContest(int nodeA, uint idA, bool extA, bool rtrA, int nodeB, uint idB, bool extB, bool rtrB)
            => hub.InjectCANArbitrationContest(nodeA, idA, extA, rtrA, nodeB, idB, extB, rtrB, NowNS());
        public void SetNodeConnected(int nodeIndex, bool connected) => hub.SetNodeConnected(nodeIndex, connected);
        public void SetDropNextFrames(int count) => hub.SetDropNextFrames(count);
        public void SetCorruptNextCrc(int count) => hub.SetCorruptNextCrc(count);
        public void ClearFaults() => hub.ClearFaults();
        public void ResetBusStats() => hub.ResetStats();
        public string Snapshot() => hub.Snapshot();
        public string DetailedSnapshot() => hub.CANDetailedSnapshot();

        private void ResetLocked()
        {
            mcr = 0x00010002u;
            msr = 0x00000C02u;
            tsr = 0x1C000000u;
            rf0r = rf1r = ier = esr = 0;
            btr = 0x01230000u;
            fmr = 0x2A1C0E01u;
            fm1r = fs1r = ffa1r = fa1r = 0;
            tec = rec = lec = 0;
            Array.Clear(txMailbox, 0, txMailbox.Length);
            Array.Clear(filterBank, 0, filterBank.Length);
            fifo0.Clear();
            fifo1.Clear();
            UpdateIrqsLocked();
        }

        public void Reset()
        {
            lock(gate) { ResetLocked(); }
        }
    }

    internal struct XYDUARTFrameSpec
    {
        public uint ClockHz;
        public uint Brr;
        public bool Over8;
        public int WordBits;      // 8 or 9
        public int ParityMode;    // 0=None, 1=Even, 2=Odd
        public double StopBits;   // 1.0, 0.5, 2.0, 1.5
        public bool UsartEnabled;
        public bool TxEnabled;
        public bool RxEnabled;

        public int DataPayloadBits => WordBits - (ParityMode == 0 ? 0 : 1);
        public double TotalBitTimes => 1.0 + WordBits + StopBits;

        public double ActualBaudRate
        {
            get
            {
                if(ClockHz == 0) return 0;
                if(Over8)
                {
                    uint mantissa = (Brr >> 4) & 0xFFFu;
                    uint frac = Brr & 0x7u;
                    double denom = mantissa * 8.0 + frac;
                    return denom > 0 ? ClockHz / denom : 0;
                }
                uint raw = Brr & 0xFFFFu;
                return raw > 0 ? ClockHz / (double)raw : 0;
            }
        }

        public long FrameDurationNS
        {
            get
            {
                double baud = ActualBaudRate;
                if(baud <= 0) return 86805; // fallback ~115200 8N1
                return Math.Max(1000L, (long)Math.Round(TotalBitTimes * (1_000_000_000.0 / baud)));
            }
        }

        public int ComputeParityBit(int payload)
        {
            if(ParityMode == 0) return -1;
            int mask = (1 << DataPayloadBits) - 1;
            int v = payload & mask;
            int ones = 0;
            while(v != 0) { ones += (v & 1); v >>= 1; }
            return ParityMode == 1 ? (ones & 1) : ((ones & 1) == 0 ? 1 : 0);
        }

        public static XYDUARTFrameSpec FromRegisters(uint clockHz, uint brr, uint cr1, uint cr2, bool isF407)
        {
            bool over8 = isF407 && ((cr1 & (1u << 15)) != 0);
            bool ue = (cr1 & (1u << 13)) != 0;
            bool m9 = (cr1 & (1u << 12)) != 0;
            bool pce = (cr1 & (1u << 10)) != 0;
            bool psOdd = (cr1 & (1u << 9)) != 0;
            bool te = (cr1 & (1u << 3)) != 0;
            bool re = (cr1 & (1u << 2)) != 0;
            double stop = 1.0;
            switch((cr2 >> 12) & 0x3u)
            {
                case 1: stop = 0.5; break;
                case 2: stop = 2.0; break;
                case 3: stop = 1.5; break;
                default: stop = 1.0; break;
            }
            return new XYDUARTFrameSpec
            {
                ClockHz = clockHz,
                Brr = brr,
                Over8 = over8,
                WordBits = m9 ? 9 : 8,
                ParityMode = pce ? (psOdd ? 2 : 1) : 0,
                StopBits = stop,
                UsartEnabled = ue,
                TxEnabled = te,
                RxEnabled = re
            };
        }
    }

    // Optional frame-timing UART hub bridging 2 Renode IMachines with per-frame baud/parity/stop-bit
    // scheduling, line-level bit-center sampling validation, miswiring detection, and mid-frame reset abort.
    internal sealed class XYDMultiUARTTimingHub
    {
        private static readonly object RegistryGate = new object();
        private static readonly Dictionary<string, XYDMultiUARTTimingHub> Hubs =
            new Dictionary<string, XYDMultiUARTTimingHub>(StringComparer.Ordinal);

        public static XYDMultiUARTTimingHub GetOrCreate(string busName)
        {
            string key = string.IsNullOrWhiteSpace(busName) ? "multiuart0" : busName.Trim();
            lock(RegistryGate)
            {
                if(!Hubs.TryGetValue(key, out var hub))
                {
                    hub = new XYDMultiUARTTimingHub(key);
                    Hubs[key] = hub;
                }
                return hub;
            }
        }

        private XYDMultiUARTTimingHub(string busName) { BusName = busName; }
        public string BusName { get; }

        private readonly object gate = new object();
        private readonly List<XYDMultiUARTTimingEndpoint> nodes = new List<XYDMultiUARTTimingEndpoint>();
        private readonly Queue<string> eventLog = new Queue<string>();

        private uint disconnectedMask;
        private bool miswired;
        private long deliveredFrames;
        private long baudErrors;
        private long parityErrors;
        private long framingErrors;
        private long miswiredDrops;
        private long resetAborts;
        private long sequence;

        public void Register(XYDMultiUARTTimingEndpoint node)
        {
            lock(gate)
            {
                nodes.RemoveAll(n => n.NodeIndex == node.NodeIndex);
                nodes.Add(node);
            }
        }

        public void SetNodeConnected(int nodeIndex, bool connected)
        {
            if(nodeIndex < 0 || nodeIndex >= 16) return;
            lock(gate)
            {
                if(connected) disconnectedMask &= ~(1u << nodeIndex);
                else disconnectedMask |= (1u << nodeIndex);
            }
        }

        public void SetMiswired(bool value)
        {
            lock(gate) { miswired = value; }
        }

        public void InjectNodeReset(int nodeIndex)
        {
            XYDMultiUARTTimingEndpoint target = null;
            lock(gate)
            {
                target = nodes.FirstOrDefault(n => n.NodeIndex == nodeIndex);
            }
            target?.Reset();
        }

        private void RecordLocked(long timeNS, string src, string dst, int txVal, int rxVal,
            int txBaud, int rxBaud, long frameNS, string status)
        {
            if(eventLog.Count == 64) eventLog.Dequeue();
            string safeSrc = string.IsNullOrWhiteSpace(src) ? "NODE" : src.Replace(' ', '_').Replace('|', '_');
            string safeDst = string.IsNullOrWhiteSpace(dst) ? "NONE" : dst.Replace(' ', '_').Replace('|', '_');
            string txHex = txVal >= 0 ? FormattableString.Invariant($"{txVal:X2}") : "-";
            string rxHex = rxVal >= 0 ? FormattableString.Invariant($"{rxVal:X2}") : "-";
            eventLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {timeNS} {safeSrc} {safeDst} {txHex} {rxHex} {txBaud} {rxBaud} {frameNS} {status}"));
        }

        public void NotifyResetAbort(XYDMultiUARTTimingEndpoint node, int abortedCount, long timeNS, bool asTransmitter)
        {
            if(abortedCount <= 0) return;
            lock(gate)
            {
                resetAborts += abortedCount;
                RecordLocked(timeNS, node.NodeName, "-", -1, -1, 0, 0, 0, asTransmitter ? "TX_RESET" : "RX_RESET");
            }
        }

        public void DeliverTimedFrame(XYDMultiUARTTimingEndpoint sender, byte txByte, XYDUARTFrameSpec txSpec, long timeNS)
        {
            XYDMultiUARTTimingEndpoint peer = null;
            bool blockedByWiring = false;
            lock(gate)
            {
                peer = nodes.FirstOrDefault(n => n.NodeIndex != sender.NodeIndex);
                if(miswired || peer == null
                    || (disconnectedMask & (1u << sender.NodeIndex)) != 0
                    || (disconnectedMask & (1u << peer.NodeIndex)) != 0)
                {
                    blockedByWiring = true;
                    miswiredDrops++;
                    RecordLocked(timeNS, sender.NodeName, peer?.NodeName ?? "NONE", txByte, -1,
                        (int)Math.Round(txSpec.ActualBaudRate), 0, txSpec.FrameDurationNS, "MISWIRED");
                }
            }
            if(blockedByWiring || peer == null) return;

            var rxSpec = peer.ReadCurrentFrameSpec();
            double txBaud = txSpec.ActualBaudRate;
            double rxBaud = rxSpec.ActualBaudRate;
            long frameNS = txSpec.FrameDurationNS;

            if(!rxSpec.UsartEnabled || !rxSpec.RxEnabled || rxBaud <= 0)
            {
                lock(gate)
                {
                    framingErrors++;
                    RecordLocked(timeNS, sender.NodeName, peer.NodeName, txByte, -1,
                        (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "FRAME_ERR");
                }
                return;
            }

            double devPct = Math.Abs(txBaud - rxBaud) / rxBaud * 100.0;
            double txBitNS = 1_000_000_000.0 / Math.Max(1.0, txBaud);
            double rxBitNS = 1_000_000_000.0 / Math.Max(1.0, rxBaud);

            int txDataBits = txSpec.DataPayloadBits;
            int txMask = (1 << txDataBits) - 1;
            int maskedTx = txByte & txMask;
            var txBits = new List<int>(12) { 0 };
            for(int i = 0; i < txDataBits; i++) txBits.Add((maskedTx >> i) & 1);
            int txP = txSpec.ComputeParityBit(maskedTx);
            if(txP >= 0) txBits.Add(txP);

            Func<double, int> sampleLine = (double tNS) =>
            {
                if(tNS < 0) return 1;
                int idx = (int)Math.Floor(tNS / txBitNS);
                return idx < txBits.Count ? txBits[idx] : 1;
            };

            int rxDataBits = rxSpec.DataPayloadBits;
            int sampled = 0;
            for(int i = 0; i < rxDataBits; i++)
            {
                if(sampleLine((i + 1.5) * rxBitNS) != 0) sampled |= (1 << i);
            }

            bool parityErr = false;
            if(rxSpec.ParityMode != 0)
            {
                int sampledParity = sampleLine((rxDataBits + 1.5) * rxBitNS);
                if(sampledParity != rxSpec.ComputeParityBit(sampled)) parityErr = true;
            }
            double stopOffset = rxSpec.StopBits == 0.5 ? 1.25 : 1.5;
            bool framingErr = sampleLine((rxSpec.WordBits + stopOffset) * rxBitNS) == 0;

            if(devPct > 4.5)
            {
                lock(gate)
                {
                    baudErrors++;
                    RecordLocked(timeNS, sender.NodeName, peer.NodeName, maskedTx, sampled,
                        (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "BAUD_ERR");
                }
                return;
            }
            if(txSpec.WordBits != rxSpec.WordBits || framingErr)
            {
                lock(gate)
                {
                    framingErrors++;
                    RecordLocked(timeNS, sender.NodeName, peer.NodeName, maskedTx, sampled,
                        (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "FRAME_ERR");
                }
                return;
            }
            if(parityErr || txSpec.ParityMode != rxSpec.ParityMode)
            {
                lock(gate)
                {
                    parityErrors++;
                    RecordLocked(timeNS, sender.NodeName, peer.NodeName, maskedTx, sampled,
                        (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "PARITY_ERR");
                }
                return;
            }
            if(sampled != maskedTx)
            {
                lock(gate)
                {
                    baudErrors++;
                    RecordLocked(timeNS, sender.NodeName, peer.NodeName, maskedTx, sampled,
                        (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "BAUD_ERR");
                }
                return;
            }

            lock(gate)
            {
                deliveredFrames++;
                RecordLocked(timeNS, sender.NodeName, peer.NodeName, maskedTx, sampled,
                    (int)Math.Round(txBaud), (int)Math.Round(rxBaud), frameNS, "OK");
            }
            peer.DeliverByte((byte)(sampled & 0xFF));
        }

        public string Snapshot()
        {
            lock(gate)
            {
                int inFlight = nodes.Sum(n => n.InFlightCount);
                string header = FormattableString.Invariant(
                    $"MULTIUART_TIMED {nodes.Count} {deliveredFrames} {baudErrors} {parityErrors} {framingErrors} {miswiredDrops} {resetAborts} {inFlight}");
                return eventLog.Count == 0 ? header : header + "|" + string.Join("|", eventLog);
            }
        }
    }

    // Optional frame-timing UART endpoint for multi-MCU trials.
    // Queues back-to-back TX bytes, schedules each frame according to node USART BRR/CR1/CR2,
    // validates baud/parity/stop-bit match on delivery, and aborts in-flight frames on Reset().
    public sealed class XYDMultiUARTTimingEndpoint : IPeripheral
    {
        private struct PendingTxFrame
        {
            public byte Value;
            public XYDUARTFrameSpec Spec;
        }

        public XYDMultiUARTTimingEndpoint(IMachine machine, STM32_UART uart, string busName,
            int nodeIndex, string nodeName, uint uartBaseAddress, uint clockHz, bool isF407, string portName)
        {
            this.machine = machine;
            this.uart = uart;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.uartBaseAddress = uartBaseAddress;
            this.clockHz = clockHz;
            this.isF407 = isF407;
            this.PortName = string.IsNullOrWhiteSpace(portName) ? "usart1" : portName.Trim();
            this.hub = XYDMultiUARTTimingHub.GetOrCreate(busName);
            this.txTimer = new LimitTimer(machine.ClockSource, 1000000, this, $"multiUartFrame{nodeIndex}",
                workMode: WorkMode.OneShot, eventEnabled: true);
            this.txTimer.LimitReached += OnFrameComplete;
            this.uart.CharReceived += OnUartTx;
            this.hub.Register(this);
        }

        public int NodeIndex { get; }
        public string NodeName { get; }
        public string PortName { get; }

        private readonly IMachine machine;
        private readonly STM32_UART uart;
        private readonly XYDMultiUARTTimingHub hub;
        private readonly LimitTimer txTimer;
        private readonly uint uartBaseAddress;
        private readonly uint clockHz;
        private readonly bool isF407;
        private readonly object gate = new object();
        private readonly Queue<PendingTxFrame> txQueue = new Queue<PendingTxFrame>();
        private bool transmitting;
        private PendingTxFrame activeFrame;

        internal int InFlightCount
        {
            get { lock(gate) { return (transmitting ? 1 : 0) + txQueue.Count; } }
        }

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        internal XYDUARTFrameSpec ReadCurrentFrameSpec()
        {
            uint brr = machine.SystemBus.ReadDoubleWord(uartBaseAddress + 0x08u);
            uint cr1 = machine.SystemBus.ReadDoubleWord(uartBaseAddress + 0x0Cu);
            uint cr2 = machine.SystemBus.ReadDoubleWord(uartBaseAddress + 0x10u);
            return XYDUARTFrameSpec.FromRegisters(clockHz, brr, cr1, cr2, isF407);
        }

        private void StartNextFrameLocked()
        {
            if(txQueue.Count == 0)
            {
                transmitting = false;
                txTimer.Enabled = false;
                return;
            }
            activeFrame = txQueue.Dequeue();
            transmitting = true;
            ulong delayUS = (ulong)Math.Max(1L, (activeFrame.Spec.FrameDurationNS + 500L) / 1000L);
            txTimer.Enabled = false;
            txTimer.Limit = delayUS;
            txTimer.ResetValue();
            txTimer.Enabled = true;
        }

        private void OnUartTx(byte value)
        {
            var spec = ReadCurrentFrameSpec();
            lock(gate)
            {
                if(txQueue.Count < 256)
                {
                    txQueue.Enqueue(new PendingTxFrame { Value = value, Spec = spec });
                }
                if(!transmitting)
                {
                    StartNextFrameLocked();
                }
            }
        }

        private void OnFrameComplete()
        {
            PendingTxFrame completed;
            long now = NowNS();
            lock(gate)
            {
                if(!transmitting) return;
                completed = activeFrame;
                StartNextFrameLocked();
            }
            hub.DeliverTimedFrame(this, completed.Value, completed.Spec, now);
        }

        internal void DeliverByte(byte value)
        {
            uart.WriteChar(value);
        }

        public void SetNodeConnected(int nodeIndex, bool connected) => hub.SetNodeConnected(nodeIndex, connected);
        public void SetMiswired(bool value) => hub.SetMiswired(value);
        public void InjectNodeReset(int nodeIndex) => hub.InjectNodeReset(nodeIndex);
        public string Snapshot() => hub.Snapshot();

        public void Reset()
        {
            int aborted;
            long now = NowNS();
            lock(gate)
            {
                aborted = (transmitting ? 1 : 0) + txQueue.Count;
                transmitting = false;
                txTimer.Enabled = false;
                txQueue.Clear();
            }
            if(aborted > 0) hub.NotifyResetAbort(this, aborted, now, true);
        }
    }

    // Cross-machine I2C1 network hub (single-master multi-slave, 7-bit address ACK/NACK,
    // duplicate slave address conflict detection, Repeated START, open-drain pull-up validation,
    // clock stretching, and incrementing slave data generation).
    internal sealed class XYDMultiI2CHub
    {
        private static readonly object RegistryGate = new object();
        private static readonly Dictionary<string, XYDMultiI2CHub> Hubs =
            new Dictionary<string, XYDMultiI2CHub>(StringComparer.Ordinal);

        public static XYDMultiI2CHub GetOrCreate(string busName)
        {
            string key = string.IsNullOrWhiteSpace(busName) ? "multii2c0" : busName.Trim();
            lock(RegistryGate)
            {
                if(!Hubs.TryGetValue(key, out var hub))
                {
                    hub = new XYDMultiI2CHub(key);
                    Hubs[key] = hub;
                }
                return hub;
            }
        }

        private XYDMultiI2CHub(string busName) { BusName = busName; }
        public string BusName { get; }

        private readonly object gate = new object();
        private readonly List<XYDMultiI2CEndpoint> nodes = new List<XYDMultiI2CEndpoint>();
        private readonly Queue<string> eventLog = new Queue<string>();
        private bool pullUpEnabled = true;
        private long totalTransactions;
        private long repeatedStarts;
        private long ackCount;
        private long nackCount;
        private long duplicateAddrConflicts;
        private long clockStretches;
        private long openDrainFaults;
        private long sequence;

        public void Register(XYDMultiI2CEndpoint node)
        {
            lock(gate)
            {
                nodes.RemoveAll(n => n.NodeIndex == node.NodeIndex);
                nodes.Add(node);
            }
        }

        public void SetPullUpEnabled(bool enabled)
        {
            lock(gate) { pullUpEnabled = enabled; }
        }

        private void RecordLocked(long timeNS, string src, byte addr, bool rstart, bool ack, bool dup, int stretchUS, byte[] payload)
        {
            if(eventLog.Count == 64) eventLog.Dequeue();
            string safeSrc = string.IsNullOrWhiteSpace(src) ? "NODE" : src.Replace(' ', '_').Replace('|', '_');
            string hex = payload == null || payload.Length == 0 ? "-" : Convert.ToHexString(payload);
            eventLog.Enqueue(FormattableString.Invariant(
                $"{++sequence} {timeNS} {safeSrc} {addr:X2} {(rstart ? 1 : 0)} {(ack ? 1 : 0)} {(dup ? 1 : 0)} {stretchUS} {hex}"));
        }

        public byte[] ExecuteMasterRepeatedStartRead(XYDMultiI2CEndpoint master, byte addr7Bit, byte regOffset, int readCount, long timeNS)
        {
            lock(gate)
            {
                totalTransactions++;
                if(!pullUpEnabled)
                {
                    openDrainFaults++;
                    nackCount++;
                    RecordLocked(timeNS, master.NodeName, addr7Bit, false, false, false, 0, Array.Empty<byte>());
                    return Array.Empty<byte>();
                }
                var matches = nodes.Where(n => !n.IsMaster && n.Address7Bit == addr7Bit).ToList();
                if(matches.Count >= 2)
                {
                    duplicateAddrConflicts++;
                    nackCount++;
                    string names = string.Join("+", matches.Select(m => m.NodeName));
                    RecordLocked(timeNS, names, addr7Bit, false, false, true, 0, Array.Empty<byte>());
                    return Array.Empty<byte>();
                }
                if(matches.Count == 0)
                {
                    nackCount++;
                    RecordLocked(timeNS, master.NodeName, addr7Bit, false, false, false, 0, Array.Empty<byte>());
                    return Array.Empty<byte>();
                }
                var slave = matches[0];
                slave.RecordRxByte(regOffset);
                ackCount += 2; // ADDR+W + regOffset
                repeatedStarts++;
                ackCount++; // ADDR+R
                int stretchTotal = 0;
                int count = Math.Max(0, Math.Min(64, readCount));
                var result = new byte[count];
                for(int i = 0; i < count; i++)
                {
                    if(slave.ClockStretchUS > 0)
                    {
                        clockStretches++;
                        stretchTotal += slave.ClockStretchUS;
                    }
                    result[i] = slave.NextIncrementingByte();
                }
                master.RecordMasterRx(result);
                RecordLocked(timeNS, master.NodeName, addr7Bit, true, true, false, stretchTotal, result);
                return result;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string header = FormattableString.Invariant(
                    $"MULTII2C_ {nodes.Count} {totalTransactions} {repeatedStarts} {ackCount} {nackCount} {duplicateAddrConflicts} {clockStretches} {openDrainFaults}");
                return eventLog.Count == 0 ? header : header + "|" + string.Join("|", eventLog);
            }
        }
    }

    // Cross-machine STM32 I2C1 endpoint (0x40005400) for multi-MCU I2C networks.
    public sealed class XYDMultiI2CEndpoint : IDoubleWordPeripheral, IKnownSize
    {
        public XYDMultiI2CEndpoint(IMachine machine, string busName, int nodeIndex, string nodeName)
        {
            this.machine = machine;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.IsMaster = (nodeIndex == 0);
            this.Address7Bit = (byte)(0x20 + nodeIndex);
            this.hub = XYDMultiI2CHub.GetOrCreate(busName);
            EventIRQ = new GPIO();
            ErrorIRQ = new GPIO();
            Reset();
            this.hub.Register(this);
        }

        public long Size => 0x400;
        public int NodeIndex { get; }
        public string NodeName { get; }
        public bool IsMaster { get; private set; }
        public byte Address7Bit { get; private set; }
        public int ClockStretchUS { get; private set; }
        public GPIO EventIRQ { get; }
        public GPIO ErrorIRQ { get; }

        private readonly IMachine machine;
        private readonly XYDMultiI2CHub hub;
        private readonly object gate = new object();
        private uint cr1, cr2, oar1, sr1, sr2;
        private byte nextSeed = 0x10;
        private readonly List<byte> slaveTxLog = new List<byte>();
        private readonly List<byte> slaveRxLog = new List<byte>();
        private readonly List<byte> masterRxLog = new List<byte>();

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        internal void RecordRxByte(byte b)
        {
            lock(gate) { if(slaveRxLog.Count < 256) slaveRxLog.Add(b); }
        }

        internal byte NextIncrementingByte()
        {
            lock(gate)
            {
                byte v = nextSeed;
                nextSeed = (byte)((nextSeed + 1) & 0xFF);
                if(slaveTxLog.Count < 256) slaveTxLog.Add(v);
                return v;
            }
        }

        internal void RecordMasterRx(byte[] bytes)
        {
            lock(gate)
            {
                foreach(var b in bytes) if(masterRxLog.Count < 256) masterRxLog.Add(b);
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return cr1;
                    case 0x04: return cr2;
                    case 0x08: return oar1;
                    case 0x14: return sr1;
                    case 0x18: return sr2;
                    default: return 0;
                }
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: cr1 = value; break;
                    case 0x04: cr2 = value; break;
                    case 0x08: oar1 = value; Address7Bit = (byte)((value >> 1) & 0x7Fu); break;
                    case 0x14: sr1 &= ~value; break;
                }
            }
        }

        public void SetRole(bool isMaster) { IsMaster = isMaster; }
        public void SetAddress7Bit(int addr) { Address7Bit = (byte)(addr & 0x7F); }
        public void SetClockStretchUS(int us) { ClockStretchUS = Math.Max(0, us); }
        public void SetInitialSeed(int seed) { lock(gate) { nextSeed = (byte)(seed & 0xFF); slaveTxLog.Clear(); } }
        public void SetPullUpEnabled(bool enabled) => hub.SetPullUpEnabled(enabled);

        public string MasterRepeatedStartRead(int addr7Bit, int regOffset, int readCount)
        {
            var data = hub.ExecuteMasterRepeatedStartRead(this, (byte)(addr7Bit & 0x7F), (byte)(regOffset & 0xFF), readCount, NowNS());
            return data.Length == 0 ? "I2CRX_ -" : "I2CRX_ " + Convert.ToHexString(data);
        }

        public string GetMasterRxHex() { lock(gate) { return "I2CMRX_ " + (masterRxLog.Count == 0 ? "-" : Convert.ToHexString(masterRxLog.ToArray())); } }
        public string GetSlaveTxHex() { lock(gate) { return "I2CSTX_ " + (slaveTxLog.Count == 0 ? "-" : Convert.ToHexString(slaveTxLog.ToArray())); } }
        public string Snapshot() => hub.Snapshot();

        public void Reset()
        {
            lock(gate)
            {
                cr1 = cr2 = oar1 = sr1 = sr2 = 0;
                slaveTxLog.Clear();
                slaveRxLog.Clear();
                masterRxLog.Clear();
                EventIRQ.Set(false);
                ErrorIRQ.Set(false);
            }
        }
    }

    // Cross-machine SPI1 network hub (SCK/MOSI/MISO + per-slave CS, CPOL/CPHA Mode 0..3,
    // wrong CS detection, mode mismatch distortion, dual-CS MISO contention, incrementing slave TX).
    internal sealed class XYDMultiSPIHub
    {
        private static readonly object RegistryGate = new object();
        private static readonly Dictionary<string, XYDMultiSPIHub> Hubs =
            new Dictionary<string, XYDMultiSPIHub>(StringComparer.Ordinal);

        public static XYDMultiSPIHub GetOrCreate(string busName)
        {
            string key = string.IsNullOrWhiteSpace(busName) ? "multispi0" : busName.Trim();
            lock(RegistryGate)
            {
                if(!Hubs.TryGetValue(key, out var hub))
                {
                    hub = new XYDMultiSPIHub(key);
                    Hubs[key] = hub;
                }
                return hub;
            }
        }

        private XYDMultiSPIHub(string busName) { BusName = busName; }
        public string BusName { get; }

        private readonly object gate = new object();
        private readonly List<XYDMultiSPIEndpoint> nodes = new List<XYDMultiSPIEndpoint>();
        private readonly Queue<string> eventLog = new Queue<string>();
        private long totalTransfers;
        private long cleanTransfers;
        private long wrongCSCount;
        private long modeMismatchCount;
        private long dualCSContentionCount;
        private long sequence;

        public void Register(XYDMultiSPIEndpoint node)
        {
            lock(gate)
            {
                nodes.RemoveAll(n => n.NodeIndex == node.NodeIndex);
                nodes.Add(node);
            }
        }

        private static byte DistortModeMismatch(byte value, int masterMode, int slaveMode)
        {
            bool mCpol = (masterMode & 2) != 0;
            bool mCpha = (masterMode & 1) != 0;
            bool sCpol = (slaveMode & 2) != 0;
            bool sCpha = (slaveMode & 1) != 0;
            byte outVal = value;
            if(mCpha != sCpha) outVal = (byte)((outVal >> 1) | 0x80);
            if(mCpol != sCpol) outVal ^= 0x55;
            return outVal == value ? (byte)(value ^ 0x01) : outVal;
        }

        public byte[] ExecuteMasterTransfer(XYDMultiSPIEndpoint master, uint csMask, byte[] txBytes, long timeNS)
        {
            lock(gate)
            {
                totalTransfers++;
                var selected = nodes.Where(n => !n.IsMaster && n.CSChannel >= 0 && (csMask & (1u << n.CSChannel)) != 0).ToList();
                bool wrongCS = selected.Count == 0;
                bool dualCS = selected.Count >= 2;
                bool modeMismatch = selected.Any(s => s.SpiMode != master.SpiMode);
                var rxBytes = new byte[txBytes.Length];

                if(wrongCS)
                {
                    wrongCSCount++;
                    for(int i = 0; i < rxBytes.Length; i++) rxBytes[i] = 0xFF;
                }
                else if(dualCS)
                {
                    dualCSContentionCount++;
                    for(int i = 0; i < txBytes.Length; i++)
                    {
                        byte combined = 0xFF;
                        foreach(var s in selected)
                        {
                            combined &= s.NextIncrementingByte();
                            s.RecordRxByte(txBytes[i]);
                        }
                        rxBytes[i] = (byte)(combined ^ 0xA5);
                    }
                }
                else
                {
                    var slave = selected[0];
                    if(modeMismatch) modeMismatchCount++;
                    else cleanTransfers++;
                    for(int i = 0; i < txBytes.Length; i++)
                    {
                        byte sByte = slave.NextIncrementingByte();
                        if(modeMismatch)
                        {
                            slave.RecordRxByte(DistortModeMismatch(txBytes[i], master.SpiMode, slave.SpiMode));
                            rxBytes[i] = DistortModeMismatch(sByte, master.SpiMode, slave.SpiMode);
                        }
                        else
                        {
                            slave.RecordRxByte(txBytes[i]);
                            rxBytes[i] = sByte;
                        }
                    }
                }

                master.RecordMasterRx(rxBytes);
                if(eventLog.Count == 64) eventLog.Dequeue();
                string safeSrc = string.IsNullOrWhiteSpace(master.NodeName) ? "NODE" : master.NodeName.Replace(' ', '_').Replace('|', '_');
                string mosiHex = txBytes.Length == 0 ? "-" : Convert.ToHexString(txBytes);
                string misoHex = rxBytes.Length == 0 ? "-" : Convert.ToHexString(rxBytes);
                eventLog.Enqueue(FormattableString.Invariant(
                    $"{++sequence} {timeNS} {safeSrc} {csMask} {master.SpiMode} {(wrongCS ? 1 : 0)} {(modeMismatch ? 1 : 0)} {(dualCS ? 1 : 0)} {mosiHex} {misoHex}"));
                return rxBytes;
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string header = FormattableString.Invariant(
                    $"MULTISPI_ {nodes.Count} {totalTransfers} {cleanTransfers} {wrongCSCount} {modeMismatchCount} {dualCSContentionCount}");
                return eventLog.Count == 0 ? header : header + "|" + string.Join("|", eventLog);
            }
        }
    }

    // Cross-machine STM32 SPI1 endpoint (0x40013000) for multi-MCU SPI networks.
    public sealed class XYDMultiSPIEndpoint : IDoubleWordPeripheral, IKnownSize
    {
        public XYDMultiSPIEndpoint(IMachine machine, string busName, int nodeIndex, string nodeName)
        {
            this.machine = machine;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.IsMaster = (nodeIndex == 0);
            this.CSChannel = Math.Max(0, nodeIndex - 1);
            this.hub = XYDMultiSPIHub.GetOrCreate(busName);
            IRQ = new GPIO();
            Reset();
            this.hub.Register(this);
        }

        public long Size => 0x400;
        public int NodeIndex { get; }
        public string NodeName { get; }
        public bool IsMaster { get; private set; }
        public int SpiMode { get; private set; }
        public int CSChannel { get; private set; }
        public GPIO IRQ { get; }

        private readonly IMachine machine;
        private readonly XYDMultiSPIHub hub;
        private readonly object gate = new object();
        private uint cr1, cr2, sr = 0x02u;
        private byte nextSeed = 0x40;
        private readonly List<byte> slaveTxLog = new List<byte>();
        private readonly List<byte> slaveRxLog = new List<byte>();
        private readonly List<byte> masterRxLog = new List<byte>();

        private long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        internal void RecordRxByte(byte b)
        {
            lock(gate) { if(slaveRxLog.Count < 256) slaveRxLog.Add(b); }
        }

        internal byte NextIncrementingByte()
        {
            lock(gate)
            {
                byte v = nextSeed;
                nextSeed = (byte)((nextSeed + 1) & 0xFF);
                if(slaveTxLog.Count < 256) slaveTxLog.Add(v);
                return v;
            }
        }

        internal void RecordMasterRx(byte[] bytes)
        {
            lock(gate)
            {
                foreach(var b in bytes) if(masterRxLog.Count < 256) masterRxLog.Add(b);
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: return cr1;
                    case 0x04: return cr2;
                    case 0x08: return sr;
                    default: return 0;
                }
            }
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            lock(gate)
            {
                switch(offset)
                {
                    case 0x00: cr1 = value; SpiMode = (int)(value & 3u); break;
                    case 0x04: cr2 = value; break;
                }
            }
        }

        public void SetRole(bool isMaster) { IsMaster = isMaster; }
        public void SetMode(int mode) { SpiMode = mode & 3; }
        public void SetCSChannel(int ch) { CSChannel = ch; }
        public void SetInitialSeed(int seed) { lock(gate) { nextSeed = (byte)(seed & 0xFF); slaveTxLog.Clear(); } }

        public string MasterTransfer(uint csMask, int byteCount)
        {
            int count = Math.Max(1, Math.Min(64, byteCount));
            var tx = new byte[count];
            for(int i = 0; i < count; i++) tx[i] = (byte)(0xA0 + i);
            var rx = hub.ExecuteMasterTransfer(this, csMask, tx, NowNS());
            return "SPIRX_ " + Convert.ToHexString(rx);
        }

        public string GetMasterRxHex() { lock(gate) { return "SPIMRX_ " + (masterRxLog.Count == 0 ? "-" : Convert.ToHexString(masterRxLog.ToArray())); } }
        public string GetSlaveTxHex() { lock(gate) { return "SPISTX_ " + (slaveTxLog.Count == 0 ? "-" : Convert.ToHexString(slaveTxLog.ToArray())); } }
        public string Snapshot() => hub.Snapshot();

        public void Reset()
        {
            lock(gate)
            {
                cr1 = cr2 = 0;
                sr = 0x02u;
                slaveTxLog.Clear();
                slaveRxLog.Clear();
                masterRxLog.Clear();
                IRQ.Set(false);
            }
        }
    }
}
