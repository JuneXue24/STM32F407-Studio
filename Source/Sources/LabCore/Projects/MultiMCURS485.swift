import Foundation

// MARK: - Multi-MCU RS485 Shared Half-Duplex Bus Model (v0.38.2)

public enum RS485NodeRole: String, Codable, CaseIterable, Sendable {
    case master
    case slave

    public var label: String {
        switch self {
        case .master: return "主站"
        case .slave: return "从站"
        }
    }
}

public enum RS485TransceiverDirection: String, Codable, CaseIterable, Sendable {
    case receive
    case transmit
    case disabled

    public var label: String {
        switch self {
        case .receive: return "接收 (DE=0, /RE=0)"
        case .transmit: return "发送 (DE=1, /RE=1)"
        case .disabled: return "高阻断开"
        }
    }
}

public enum RS485BusState: Equatable, Sendable {
    case idle
    case busy(driverNodeID: String)
    case collision(driverNodeIDs: [String])

    public var isCollision: Bool {
        if case .collision = self { return true }
        return false
    }
}

public struct RS485NodeConfig: Identifiable, Codable, Equatable, Sendable {
    public var id: String { nodeID }
    public let nodeID: String
    public var nodeName: String
    public var role: RS485NodeRole
    /// Modbus / RS485 站号：主站通常为 0；从站有效范围 1...247；0 为广播地址。
    public var stationAddress: UInt8
    public var baudRate: Int
    public var connected: Bool
    public var direction: RS485TransceiverDirection

    public init(
        nodeID: String,
        nodeName: String,
        role: RS485NodeRole,
        stationAddress: UInt8,
        baudRate: Int = 115_200,
        connected: Bool = true,
        direction: RS485TransceiverDirection = .receive
    ) {
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.role = role
        self.stationAddress = stationAddress
        self.baudRate = max(1200, baudRate)
        self.connected = connected
        self.direction = connected ? direction : .disabled
    }
}

public enum RS485BusEventKind: String, Codable, Equatable, Sendable {
    case frameDelivered = "FRAME_OK"
    case broadcastDelivered = "BROADCAST_OK"
    case collision = "COLLISION"
    case disconnectedDrop = "DISCONNECTED_DROP"
    case busReleased = "BUS_RELEASED"
}

/// 接线图级收发路径追踪：明确指出本次驱动的发送端、所有可达接收端及冲突涉事节点。
public struct RS485WiringTrace: Equatable, Sendable {
    public let netID: String
    public let transmitterNodeID: String
    public let transmitterName: String
    public let receiverNodeIDs: [String]
    public let receiverNames: [String]
    public let addressedStation: UInt8
    public let isBroadcast: Bool
    public let collidedDriverIDs: [String]

    public init(
        netID: String,
        transmitterNodeID: String,
        transmitterName: String,
        receiverNodeIDs: [String],
        receiverNames: [String],
        addressedStation: UInt8,
        isBroadcast: Bool,
        collidedDriverIDs: [String] = []
    ) {
        self.netID = netID
        self.transmitterNodeID = transmitterNodeID
        self.transmitterName = transmitterName
        self.receiverNodeIDs = receiverNodeIDs
        self.receiverNames = receiverNames
        self.addressedStation = addressedStation
        self.isBroadcast = isBroadcast
        self.collidedDriverIDs = collidedDriverIDs
    }
}

public struct RS485BusEvent: Equatable, Sendable {
    public let sequence: Int
    public let startTimeNS: Int64
    public let endTimeNS: Int64
    public let kind: RS485BusEventKind
    public let driverNodeIDs: [String]
    public let addressedStation: UInt8
    public let payloadHex: String
    public let crcValid: Bool
    public let responseLatencyNS: Int64?
    public let wiringTrace: RS485WiringTrace

    public var durationNS: Int64 { max(0, endTimeNS - startTimeNS) }
}

public struct RS485NodeRuntimeStats: Equatable, Sendable {
    public let nodeID: String
    public var nodeName: String
    public var role: RS485NodeRole
    public var stationAddress: UInt8
    public var connected: Bool
    public var direction: RS485TransceiverDirection
    public var txFrames: Int = 0
    public var rxFrames: Int = 0
    public var validResponses: Int = 0
    public var broadcastRxCount: Int = 0
    public var unaddressedSilences: Int = 0
    public var collisionsInvolved: Int = 0
    public var crcErrors: Int = 0
    public var timeoutErrors: Int = 0
    public var lastResponseLatencyNS: Int64?
}

public struct RS485BusMetrics: Equatable, Sendable {
    public let totalBusyNS: Int64
    public let totalIdleNS: Int64
    public let collisionCount: Int
    public let deliveredFrameCount: Int
    public let broadcastCount: Int
    public let averageResponseLatencyNS: Int64?
    public let maxResponseLatencyNS: Int64?
    public let currentState: RS485BusState
}

public struct RS485PollOutcome: Equatable, Sendable {
    public let targetAddress: UInt8
    public let requestEvent: RS485BusEvent
    public let responseEvent: RS485BusEvent?
    public let respondedNodeIDs: [String]
    public let silentSlaveIDs: [String]
    public let collided: Bool
    public let timedOut: Bool
    public let responseLatencyNS: Int64?
}

public enum RS485ModbusCodec {
    public static func crc16Modbus(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    public static func makeFrame(address: UInt8, function: UInt8, payload: [UInt8]) -> [UInt8] {
        var frame: [UInt8] = [address, function]
        frame.append(contentsOf: payload)
        let crc = crc16Modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return frame
    }

    public static func verifyCRC(_ frame: [UInt8]) -> Bool {
        guard frame.count >= 4 else { return false }
        let expected = crc16Modbus(Array(frame.dropLast(2)))
        let actual = UInt16(frame[frame.count - 2]) | (UInt16(frame[frame.count - 1]) << 8)
        return expected == actual
    }

    public static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    /// 8N1 字符传输总时长（10 bit / byte），与 v0.32.0 RS485 字符时长一致。
    public static func frameDurationNS(byteCount: Int, baudRate: Int) -> Int64 {
        let safeBaud = max(1200, baudRate)
        let bits = Double(max(1, byteCount) * 10)
        return max(1_000, Int64((bits * 1_000_000_000.0 / Double(safeBaud)).rounded()))
    }
}

/// 多 MCU 共享 RS485 半双工总线仿真器：
/// - 每个节点独立维护方向（DE/RE）与站号；
/// - 记录总线占用、空闲、冲突与响应时间；
/// - 追踪接线图上的具体发送端与接收端；
/// - 严禁将两路同时驱动静默串行化：时间窗口重叠或重复地址同时回复必触发显式冲突并破坏在途帧。
public struct MultiMCURS485BusSimulator: Sendable {
    private struct ActiveTransmission: Sendable {
        let nodeID: String
        let startTimeNS: Int64
        let endTimeNS: Int64
        let frame: [UInt8]
        var collided: Bool
    }

    public let netID: String
    public private(set) var currentTimeNS: Int64 = 0
    public private(set) var events: [RS485BusEvent] = []
    private var nodes: [String: RS485NodeConfig] = [:]
    private var nodeOrder: [String] = []
    private var stats: [String: RS485NodeRuntimeStats] = [:]
    private var activeTransmissions: [ActiveTransmission] = []

    private var totalBusyNS: Int64 = 0
    private var totalIdleNS: Int64 = 0
    private var collisionCount: Int = 0
    private var deliveredFrameCount: Int = 0
    private var broadcastCount: Int = 0
    private var responseLatenciesNS: [Int64] = []
    private var lastBusTransitionNS: Int64 = 0
    private var sequence: Int = 0

    public init(netID: String = "net-rs485-ab", nodes: [RS485NodeConfig]) {
        self.netID = netID
        for node in nodes {
            self.nodes[node.nodeID] = node
            self.nodeOrder.append(node.nodeID)
            self.stats[node.nodeID] = RS485NodeRuntimeStats(
                nodeID: node.nodeID,
                nodeName: node.nodeName,
                role: node.role,
                stationAddress: node.stationAddress,
                connected: node.connected,
                direction: node.connected ? node.direction : .disabled
            )
        }
    }

    public var currentBusState: RS485BusState {
        if activeTransmissions.isEmpty {
            return .idle
        }
        if activeTransmissions.count == 1 && !activeTransmissions[0].collided {
            return .busy(driverNodeID: activeTransmissions[0].nodeID)
        }
        return .collision(driverNodeIDs: activeTransmissions.map(\.nodeID))
    }

    public var metrics: RS485BusMetrics {
        let avg: Int64? = responseLatenciesNS.isEmpty
            ? nil
            : responseLatenciesNS.reduce(0, +) / Int64(responseLatenciesNS.count)
        return RS485BusMetrics(
            totalBusyNS: totalBusyNS,
            totalIdleNS: totalIdleNS,
            collisionCount: collisionCount,
            deliveredFrameCount: deliveredFrameCount,
            broadcastCount: broadcastCount,
            averageResponseLatencyNS: avg,
            maxResponseLatencyNS: responseLatenciesNS.max(),
            currentState: currentBusState
        )
    }

    public func nodeStats(for nodeID: String) -> RS485NodeRuntimeStats? {
        stats[nodeID]
    }

    public func allNodeStats() -> [RS485NodeRuntimeStats] {
        nodeOrder.compactMap { stats[$0] }
    }

    public func nodeConfig(for nodeID: String) -> RS485NodeConfig? {
        nodes[nodeID]
    }

    public mutating func setNodeConnected(_ nodeID: String, connected: Bool) {
        guard var cfg = nodes[nodeID], var st = stats[nodeID] else { return }
        cfg.connected = connected
        cfg.direction = connected ? .receive : .disabled
        st.connected = connected
        st.direction = cfg.direction
        nodes[nodeID] = cfg
        stats[nodeID] = st
        if !connected {
            activeTransmissions.removeAll { $0.nodeID == nodeID }
        }
    }

    public mutating func setStationAddress(_ nodeID: String, address: UInt8) {
        guard var cfg = nodes[nodeID], var st = stats[nodeID] else { return }
        cfg.stationAddress = address
        st.stationAddress = address
        nodes[nodeID] = cfg
        stats[nodeID] = st
    }

    public mutating func advanceTime(to targetTimeNS: Int64) {
        guard targetTimeNS > currentTimeNS else { return }
        // 若存在在途发送且推进越过其结束时刻，先结算结束
        let delta = targetTimeNS - currentTimeNS
        if activeTransmissions.isEmpty {
            totalIdleNS += delta
        } else {
            totalBusyNS += delta
        }
        currentTimeNS = targetTimeNS
        lastBusTransitionNS = targetTimeNS
    }

    /// 显式开启某节点的 DE 驱动（用于测试发送重叠冲突：两路同时驱动绝不被静默串行化）。
    @discardableResult
    public mutating func beginTransmit(
        nodeID: String,
        frame: [UInt8],
        at timeNS: Int64? = nil
    ) -> RS485BusState {
        let start = max(currentTimeNS, timeNS ?? currentTimeNS)
        if start > currentTimeNS {
            advanceTime(to: start)
        }
        guard var cfg = nodes[nodeID], cfg.connected else {
            return currentBusState
        }
        let duration = RS485ModbusCodec.frameDurationNS(byteCount: frame.count, baudRate: cfg.baudRate)
        cfg.direction = .transmit
        nodes[nodeID] = cfg
        stats[nodeID]?.direction = .transmit
        stats[nodeID]?.txFrames += 1

        let alreadyDriving = !activeTransmissions.isEmpty
        if alreadyDriving {
            for idx in activeTransmissions.indices {
                activeTransmissions[idx].collided = true
            }
        }
        activeTransmissions.append(ActiveTransmission(
            nodeID: nodeID,
            startTimeNS: start,
            endTimeNS: start + duration,
            frame: frame,
            collided: alreadyDriving
        ))
        return currentBusState
    }

    /// 结束当前在途传输并释放所有驱动节点的 DE 回到接收态；
    /// 若存在多个重叠驱动器，立即记录显式冲突事件并递增各涉事节点冲突与 CRC 错误计数，而非串行交付。
    @discardableResult
    public mutating func finishActiveTransmissions(responseLatencyNS: Int64? = nil) -> RS485BusEvent? {
        guard !activeTransmissions.isEmpty else { return nil }
        let startNS = activeTransmissions.map(\.startTimeNS).min() ?? currentTimeNS
        let endNS = activeTransmissions.map(\.endTimeNS).max() ?? currentTimeNS
        if endNS > currentTimeNS {
            advanceTime(to: endNS)
        }

        let drivers = activeTransmissions
        activeTransmissions.removeAll()

        // 释放所有驱动节点的 DE 回到接收态
        for drv in drivers {
            if var cfg = nodes[drv.nodeID], cfg.connected {
                cfg.direction = .receive
                nodes[drv.nodeID] = cfg
                stats[drv.nodeID]?.direction = .receive
            }
        }

        let driverIDs = drivers.map(\.nodeID)
        let isCollision = drivers.count > 1 || drivers.contains(where: \.collided)

        if isCollision {
            collisionCount += 1
            for drvID in driverIDs {
                stats[drvID]?.collisionsInvolved += 1
            }
            let receiverIDs = nodeOrder.filter { id in
                guard let n = nodes[id], n.connected else { return false }
                return !driverIDs.contains(id)
            }
            for rxID in receiverIDs {
                stats[rxID]?.crcErrors += 1
            }
            let lead = drivers[0]
            let leadName = nodes[lead.nodeID]?.nodeName ?? lead.nodeID
            let trace = RS485WiringTrace(
                netID: netID,
                transmitterNodeID: lead.nodeID,
                transmitterName: leadName,
                receiverNodeIDs: receiverIDs,
                receiverNames: receiverIDs.compactMap { nodes[$0]?.nodeName },
                addressedStation: lead.frame.first ?? 0,
                isBroadcast: false,
                collidedDriverIDs: driverIDs
            )
            sequence += 1
            let ev = RS485BusEvent(
                sequence: sequence,
                startTimeNS: startNS,
                endTimeNS: endNS,
                kind: .collision,
                driverNodeIDs: driverIDs,
                addressedStation: lead.frame.first ?? 0,
                payloadHex: RS485ModbusCodec.hexString(lead.frame),
                crcValid: false,
                responseLatencyNS: nil,
                wiringTrace: trace
            )
            events.append(ev)
            return ev
        }

        let single = drivers[0]
        let addr = single.frame.first ?? 0
        let isBroadcast = (addr == 0)
        let crcOk = RS485ModbusCodec.verifyCRC(single.frame)
        let receiverIDs = nodeOrder.filter { id in
            guard id != single.nodeID, let n = nodes[id], n.connected else { return false }
            return true
        }
        for rxID in receiverIDs {
            stats[rxID]?.rxFrames += 1
            if !crcOk {
                stats[rxID]?.crcErrors += 1
            } else if isBroadcast {
                stats[rxID]?.broadcastRxCount += 1
            }
        }

        if isBroadcast {
            broadcastCount += 1
        } else {
            deliveredFrameCount += 1
        }
        if let lat = responseLatencyNS {
            responseLatenciesNS.append(lat)
            stats[single.nodeID]?.lastResponseLatencyNS = lat
        }

        let trace = RS485WiringTrace(
            netID: netID,
            transmitterNodeID: single.nodeID,
            transmitterName: nodes[single.nodeID]?.nodeName ?? single.nodeID,
            receiverNodeIDs: receiverIDs,
            receiverNames: receiverIDs.compactMap { nodes[$0]?.nodeName },
            addressedStation: addr,
            isBroadcast: isBroadcast,
            collidedDriverIDs: []
        )
        sequence += 1
        let ev = RS485BusEvent(
            sequence: sequence,
            startTimeNS: startNS,
            endTimeNS: endNS,
            kind: isBroadcast ? .broadcastDelivered : .frameDelivered,
            driverNodeIDs: [single.nodeID],
            addressedStation: addr,
            payloadHex: RS485ModbusCodec.hexString(single.frame),
            crcValid: crcOk,
            responseLatencyNS: responseLatencyNS,
            wiringTrace: trace
        )
        events.append(ev)
        return ev
    }

    /// 主站轮询指定从站（支持单播轮询、重复地址冲突自动检测、未寻址从机静默与单从机断连超时）。
    public mutating func pollSlave(
        masterID: String,
        targetAddress: UInt8,
        functionCode: UInt8 = 0x03,
        payload: [UInt8] = [0x00, 0x01, 0x00, 0x01],
        turnaroundDelayNS: Int64 = 450_000,
        interFrameGapNS: Int64 = 600_000
    ) -> RS485PollOutcome {
        if interFrameGapNS > 0 {
            advanceTime(to: currentTimeNS + interFrameGapNS)
        }
        let reqFrame = RS485ModbusCodec.makeFrame(address: targetAddress, function: functionCode, payload: payload)
        _ = beginTransmit(nodeID: masterID, frame: reqFrame)
        let reqEvent = finishActiveTransmissions()!

        let onlineSlaves = nodeOrder.compactMap { id -> RS485NodeConfig? in
            guard id != masterID, let cfg = nodes[id], cfg.connected, cfg.role == .slave else { return nil }
            return cfg
        }

        // 广播（地址 0x00）：所有在线从站接收但绝不驱动 DE 回复
        if targetAddress == 0 {
            let silentIDs = onlineSlaves.map(\.nodeID)
            return RS485PollOutcome(
                targetAddress: 0,
                requestEvent: reqEvent,
                responseEvent: nil,
                respondedNodeIDs: [],
                silentSlaveIDs: silentIDs,
                collided: false,
                timedOut: false,
                responseLatencyNS: nil
            )
        }

        let matchedSlaves = onlineSlaves.filter { $0.stationAddress == targetAddress }
        let silentSlaves = onlineSlaves.filter { $0.stationAddress != targetAddress }
        for s in silentSlaves {
            stats[s.nodeID]?.unaddressedSilences += 1
        }

        if matchedSlaves.isEmpty {
            stats[masterID]?.timeoutErrors += 1
            return RS485PollOutcome(
                targetAddress: targetAddress,
                requestEvent: reqEvent,
                responseEvent: nil,
                respondedNodeIDs: [],
                silentSlaveIDs: silentSlaves.map(\.nodeID),
                collided: false,
                timedOut: true,
                responseLatencyNS: nil
            )
        }

        // 从站处理换向延迟后开启 DE 回复；若有多个从站匹配同一地址（重复地址），它们在同一时刻驱动总线 -> 必然冲突！
        let replyStart = reqEvent.endTimeNS + max(50_000, turnaroundDelayNS)
        for (idx, slave) in matchedSlaves.enumerated() {
            let respFrame = RS485ModbusCodec.makeFrame(
                address: slave.stationAddress,
                function: functionCode,
                payload: [0x02, UInt8(0x10 + idx), slave.stationAddress]
            )
            // 故意让重复地址的第二台从站在首字节发送期间叠加驱动（不允许静默串行化）
            _ = beginTransmit(nodeID: slave.nodeID, frame: respFrame, at: replyStart)
        }

        let latency = replyStart - reqEvent.endTimeNS
        let respEvent = finishActiveTransmissions(responseLatencyNS: matchedSlaves.count == 1 ? latency : nil)!
        let collided = (respEvent.kind == .collision)
        if !collided {
            stats[masterID]?.validResponses += 1
            stats[masterID]?.lastResponseLatencyNS = latency
        }
        return RS485PollOutcome(
            targetAddress: targetAddress,
            requestEvent: reqEvent,
            responseEvent: respEvent,
            respondedNodeIDs: matchedSlaves.map(\.nodeID),
            silentSlaveIDs: silentSlaves.map(\.nodeID),
            collided: collided,
            timedOut: false,
            responseLatencyNS: collided ? nil : latency
        )
    }
}

// MARK: - Renode Detailed RS485 Bus Snapshot (`MULTIRS485_`)

public struct MultiMCURS485DetailedEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let sourceNode: String
    public let destinationMask: UInt32
    public let addressedStation: UInt8
    public let isBroadcast: Bool
    public let collided: Bool
    public let responseLatencyNS: Int64
    public let payloadHex: String
}

public struct MultiMCURS485DetailedSnapshot: Equatable, Sendable {
    public let nodeCount: Int
    public let totalFrames: Int
    public let broadcastFrames: Int
    public let collisionCount: Int
    public let droppedFrames: Int
    public let corruptedFrames: Int
    public let busyNS: Int64
    public let idleNS: Int64
    public let lastResponseLatencyNS: Int64
    public let activeDriverMask: UInt32
    public let disconnectedMask: UInt32
    public let events: [MultiMCURS485DetailedEvent]

    public func isNodeDisconnected(_ nodeIndex: Int) -> Bool {
        guard (0..<16).contains(nodeIndex) else { return true }
        return (disconnectedMask & (1 << nodeIndex)) != 0
    }

    /// 解析 `MULTIRS485_ <nodes> <total> <broadcasts> <collisions> <dropped> <corrupted> <busyNS> <idleNS> <lastRespNS> <activeMask> <discMask>[|events...]`
    public static func parse(_ line: String) throws -> MultiMCURS485DetailedSnapshot {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        guard let header = parts.first else {
            throw LabFailure("RS485 详细总线快照为空。")
        }
        let cols = header.split(separator: " ", omittingEmptySubsequences: true)
        guard cols.count >= 12, cols[0] == "MULTIRS485_",
              let nodeCount = Int(cols[1]),
              let totalFrames = Int(cols[2]),
              let broadcastFrames = Int(cols[3]),
              let collisionCount = Int(cols[4]),
              let droppedFrames = Int(cols[5]),
              let corruptedFrames = Int(cols[6]),
              let busyNS = Int64(cols[7]),
              let idleNS = Int64(cols[8]),
              let lastRespNS = Int64(cols[9]),
              let activeMask = UInt32(cols[10]),
              let discMask = UInt32(cols[11]) else {
            throw LabFailure("RS485 详细总线快照头解析失败：\(header)")
        }

        var parsedEvents: [MultiMCURS485DetailedEvent] = []
        if parts.count > 1 {
            for raw in parts.dropFirst() where !raw.isEmpty {
                let ec = raw.split(separator: " ", omittingEmptySubsequences: true)
                guard ec.count >= 9,
                      let seq = Int(ec[0]),
                      let tns = Int64(ec[1]),
                      let dstMask = UInt32(ec[3]),
                      let addr = UInt8(ec[4]),
                      let bcast = Int(ec[5]),
                      let col = Int(ec[6]),
                      let respNS = Int64(ec[7]) else { continue }
                parsedEvents.append(MultiMCURS485DetailedEvent(
                    sequence: seq,
                    timeNS: tns,
                    sourceNode: String(ec[2]),
                    destinationMask: dstMask,
                    addressedStation: addr,
                    isBroadcast: bcast != 0,
                    collided: col != 0,
                    responseLatencyNS: respNS,
                    payloadHex: String(ec[8])
                ))
            }
        }

        return MultiMCURS485DetailedSnapshot(
            nodeCount: nodeCount,
            totalFrames: totalFrames,
            broadcastFrames: broadcastFrames,
            collisionCount: collisionCount,
            droppedFrames: droppedFrames,
            corruptedFrames: corruptedFrames,
            busyNS: busyNS,
            idleNS: idleNS,
            lastResponseLatencyNS: lastRespNS,
            activeDriverMask: activeMask,
            disconnectedMask: discMask,
            events: parsedEvents
        )
    }
}
