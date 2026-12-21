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

        private uint disconnectedMask;
        private int dropNextFrames;
        private int corruptNextCrc;
        private long totalFrames;
        private long droppedFrames;
        private long corruptedFrames;
        private long collisionCount;
        private long sequence;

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
                else disconnectedMask |= (1u << nodeIndex);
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
                frameLog.Clear();
            }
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

        public void BroadcastRS485(XYDMultiRS485Endpoint sender, byte[] frame, long timeNS)
        {
            if(frame == null || frame.Length == 0) return;
            XYDMultiRS485Endpoint[] targets = null;
            byte[] delivered = frame;
            bool dropped = false;
            bool corrupted = false;

            lock(gate)
            {
                totalFrames++;
                string summary = frame.Length >= 2
                    ? FormattableString.Invariant($"A{frame[0]:X2}_F{frame[1]:X2}_{frame.Length}B")
                    : FormattableString.Invariant($"{frame.Length}B");

                if((disconnectedMask & (1u << sender.NodeIndex)) != 0)
                {
                    dropped = true;
                    droppedFrames++;
                    RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, frame, true, false);
                    return;
                }
                if(dropNextFrames > 0)
                {
                    dropNextFrames--;
                    dropped = true;
                    droppedFrames++;
                    RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, frame, true, false);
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
                RecordEventLocked(timeNS, sender.NodeName, "RS485", summary, delivered, dropped, corrupted);
                targets = rs485Nodes.Where(n => n.NodeIndex != sender.NodeIndex
                    && (disconnectedMask & (1u << n.NodeIndex)) == 0).ToArray();
            }

            if(targets != null)
            {
                foreach(var peer in targets)
                {
                    peer.DeliverFrame(delivered);
                }
            }
        }

        public void BroadcastCAN(XYDMultiCANEndpoint sender, XYDMultiCANPacket packet)
        {
            if(packet == null) return;
            XYDMultiCANEndpoint[] targets = null;
            bool corrupted = false;

            lock(gate)
            {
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
                }
                RecordEventLocked(packet.TimeNS, sender.NodeName, "CAN1", summary, packet.Data, false, corrupted);
                targets = canNodes.Where(n => n.NodeIndex != sender.NodeIndex
                    && (disconnectedMask & (1u << n.NodeIndex)) == 0).ToArray();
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

            if(targets != null)
            {
                foreach(var peer in targets)
                {
                    peer.ReceiveFromBus(packet);
                }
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
    }

    // Cross-machine shared RS485 bus endpoint attached to a node's STM32_UART (USART1/USART2).
    // Buffers outgoing frames delimited by a short idle gap (600 us) or fixed 8-byte frame flush,
    // then broadcasts to all other connected MCUs on the same virtual RS485 bus.
    public sealed class XYDMultiRS485Endpoint : IPeripheral
    {
        public XYDMultiRS485Endpoint(IMachine machine, STM32_UART uart, string busName, int nodeIndex, string nodeName)
        {
            this.machine = machine;
            this.uart = uart;
            this.NodeIndex = nodeIndex;
            this.NodeName = string.IsNullOrWhiteSpace(nodeName) ? $"NODE{nodeIndex}" : nodeName.Trim();
            this.hub = XYDMultiBusHub.GetOrCreate(busName, "RS485");
            this.flushTimer = new LimitTimer(machine.ClockSource, 1000000, this, $"multiRs485Flush{nodeIndex}",
                workMode: WorkMode.OneShot, eventEnabled: true);
            this.flushTimer.LimitReached += OnFlushTimer;
            this.uart.CharReceived += OnUartTx;
            this.hub.RegisterRS485(this);
        }

        public int NodeIndex { get; }
        public string NodeName { get; }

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
            lock(gate)
            {
                if(txBuffer.Count < 256) txBuffer.Add(value);
                flushTimer.Enabled = false;
                flushTimer.Limit = 600UL; // 600 us inter-frame idle gap (~6.9 chars @ 115200)
                flushTimer.ResetValue();
                flushTimer.Enabled = true;
            }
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

        public void SetNodeConnected(int nodeIndex, bool connected) => hub.SetNodeConnected(nodeIndex, connected);
        public void SetDropNextFrames(int count) => hub.SetDropNextFrames(count);
        public void SetCorruptNextCrc(int count) => hub.SetCorruptNextCrc(count);
        public void ClearFaults() => hub.ClearFaults();
        public void ResetBusStats() => hub.ResetStats();
        public string Snapshot() => hub.Snapshot();

        public void Reset()
        {
            lock(gate)
            {
                flushTimer.Enabled = false;
                txBuffer.Clear();
            }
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
                        toBroadcast = BuildAndCompleteTxLocked(mb);
                    }
                    return;
                }
                if(offset >= 0x240 && offset < 0x2B0)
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

        internal void ReceiveFromBus(XYDMultiCANPacket packet)
        {
            lock(gate)
            {
                if((msr & 3u) != 0) return;
                int fifo = MatchFilterLocked(packet);
                if(fifo < 0) return;
                var q = fifo == 0 ? fifo0 : fifo1;
                if(q.Count >= 3)
                {
                    if(fifo == 0) rf0r |= (1u << 4); else rf1r |= (1u << 4);
                    if((mcr & (1u << 3)) != 0) { UpdateIrqsLocked(); return; }
                    q.Dequeue();
                }
                q.Enqueue(packet);
                SyncFifoLocked();
                UpdateIrqsLocked();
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

        public void SetNodeConnected(int nodeIndex, bool connected) => hub.SetNodeConnected(nodeIndex, connected);
        public void SetDropNextFrames(int count) => hub.SetDropNextFrames(count);
        public void SetCorruptNextCrc(int count) => hub.SetCorruptNextCrc(count);
        public void ClearFaults() => hub.ClearFaults();
        public void ResetBusStats() => hub.ResetStats();
        public string Snapshot() => hub.Snapshot();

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
}
