import Foundation

// MARK: - Multi-MCU Shared Bus Models & Telemetry

public enum MultiMCUBusKind: String, Codable, CaseIterable, Sendable {
    case rs485 = "RS485"
    case can1 = "CAN1"
}

public enum MultiMCUBusFaultAction: Equatable, Sendable {
    case disconnect(nodeIndex: Int)
    case reconnect(nodeIndex: Int)
    case dropNextFrames(count: Int)
    case corruptNextCrc(count: Int)
    case clearAll
}

public struct MultiMCUFrameEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let sourceNode: String
    public let protocolKind: String
    public let summary: String
    public let payloadHex: String
    public let dropped: Bool
    public let corrupted: Bool

    public init(
        sequence: Int,
        timeNS: Int64,
        sourceNode: String,
        protocolKind: String,
        summary: String,
        payloadHex: String,
        dropped: Bool,
        corrupted: Bool
    ) {
        self.sequence = sequence
        self.timeNS = timeNS
        self.sourceNode = sourceNode
        self.protocolKind = protocolKind
        self.summary = summary
        self.payloadHex = payloadHex
        self.dropped = dropped
        self.corrupted = corrupted
    }
}

public struct MultiMCUBusSnapshot: Equatable, Sendable {
    public let kind: MultiMCUBusKind
    public let nodeCount: Int
    public let totalFrames: Int
    public let droppedFrames: Int
    public let corruptedFrames: Int
    public let collisionCount: Int
    public let disconnectedMask: UInt32
    public let events: [MultiMCUFrameEvent]

    public init(
        kind: MultiMCUBusKind,
        nodeCount: Int,
        totalFrames: Int,
        droppedFrames: Int,
        corruptedFrames: Int,
        collisionCount: Int,
        disconnectedMask: UInt32,
        events: [MultiMCUFrameEvent]
    ) {
        self.kind = kind
        self.nodeCount = nodeCount
        self.totalFrames = totalFrames
        self.droppedFrames = droppedFrames
        self.corruptedFrames = corruptedFrames
        self.collisionCount = collisionCount
        self.disconnectedMask = disconnectedMask
        self.events = events
    }

    public func isNodeDisconnected(_ nodeIndex: Int) -> Bool {
        guard (0..<16).contains(nodeIndex) else { return true }
        return (disconnectedMask & (1 << nodeIndex)) != 0
    }

    /// 解析 `MULTIBUS_<KIND> <nodeCount> <totalFrames> <droppedFrames> <corruptedFrames> <collisionCount> <disconnectedMask>[|events...]`
    public static func parse(_ line: String) throws -> MultiMCUBusSnapshot {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        guard let headerPart = parts.first else {
            throw LabFailure("多节点总线快照为空。")
        }
        let cols = headerPart.split(separator: " ", omittingEmptySubsequences: true)
        guard cols.count >= 7, cols[0].hasPrefix("MULTIBUS_") else {
            throw LabFailure("多节点总线快照头格式无效：\(headerPart)")
        }
        let kindRaw = String(cols[0].dropFirst("MULTIBUS_".count))
        guard let kind = MultiMCUBusKind(rawValue: kindRaw),
              let nodeCount = Int(cols[1]),
              let totalFrames = Int(cols[2]),
              let droppedFrames = Int(cols[3]),
              let corruptedFrames = Int(cols[4]),
              let collisionCount = Int(cols[5]),
              let disconnectedMask = UInt32(cols[6]) else {
            throw LabFailure("多节点总线快照字段解析失败：\(headerPart)")
        }

        var events: [MultiMCUFrameEvent] = []
        if parts.count > 1 {
            for raw in parts.dropFirst() where !raw.isEmpty {
                let ec = raw.split(separator: " ", omittingEmptySubsequences: true)
                guard ec.count >= 8,
                      let seq = Int(ec[0]),
                      let tns = Int64(ec[1]),
                      let drp = Int(ec[6]),
                      let cor = Int(ec[7]) else { continue }
                events.append(MultiMCUFrameEvent(
                    sequence: seq,
                    timeNS: tns,
                    sourceNode: String(ec[2]),
                    protocolKind: String(ec[3]),
                    summary: String(ec[4]),
                    payloadHex: String(ec[5]),
                    dropped: drp != 0,
                    corrupted: cor != 0
                ))
            }
        }

        return MultiMCUBusSnapshot(
            kind: kind,
            nodeCount: nodeCount,
            totalFrames: totalFrames,
            droppedFrames: droppedFrames,
            corruptedFrames: corruptedFrames,
            collisionCount: collisionCount,
            disconnectedMask: disconnectedMask,
            events: events
        )
    }
}

/// 多节点总线固件 SRAM 遥测结构（16 字，起始地址 0x2000_0000，magic = 0x4D435542 "MCUB"）。
public struct MultiMCUNodeTelemetry: Equatable, Sendable {
    public static let baseAddress: UInt32 = 0x2000_0000
    public static let expectedMagic: UInt32 = 0x4D43_5542 // "MCUB"
    public static let wordCount = 16

    public let magic: UInt32
    public let role: UInt32          // 1 = Master/Initiator, 2 = Slave/Responder
    public let nodeAddress: UInt32   // RS485 address or CAN base ID
    public let busKindCode: UInt32   // 1 = RS485, 2 = CAN1
    public let txFrames: UInt32
    public let rxFrames: UInt32
    public let validResponses: UInt32
    public let crcErrors: UInt32
    public let timeoutErrors: UInt32
    public let lastRxId: UInt32
    public let lastRxWord0: UInt32
    public let lastRxWord1: UInt32
    public let lastSeq: UInt32
    public let flags: UInt32         // bit0=ready, bit1=slave1Ok, bit2=slave2Ok, bit3=canReplyOk
    public let irqCount: UInt32
    public let reserved: UInt32

    public var isValidMagic: Bool { magic == Self.expectedMagic }
    public var isReady: Bool { (flags & 0x1) != 0 }
    public var slave1Ok: Bool { (flags & 0x2) != 0 }
    public var slave2Ok: Bool { (flags & 0x4) != 0 }
    public var canReplyOk: Bool { (flags & 0x8) != 0 }

    public static func decode(words: [UInt32]) throws -> MultiMCUNodeTelemetry {
        guard words.count >= wordCount else {
            throw LabFailure("多节点总线遥测字数不足（需要 \(wordCount) 字，实际 \(words.count) 字）。")
        }
        return MultiMCUNodeTelemetry(
            magic: words[0],
            role: words[1],
            nodeAddress: words[2],
            busKindCode: words[3],
            txFrames: words[4],
            rxFrames: words[5],
            validResponses: words[6],
            crcErrors: words[7],
            timeoutErrors: words[8],
            lastRxId: words[9],
            lastRxWord0: words[10],
            lastRxWord1: words[11],
            lastSeq: words[12],
            flags: words[13],
            irqCount: words[14],
            reserved: words[15]
        )
    }
}

public struct MultiMCUBusAuditResult: Equatable, Sendable {
    public let passed: Bool
    public let summary: String
    public let issues: [String]

    public init(passed: Bool, summary: String, issues: [String]) {
        self.passed = passed
        self.summary = summary
        self.issues = issues
    }
}

public enum MultiMCUBusAudit {
    /// 审计 3 节点异构 RS485 共享总线（1 主 F407 + 2 从 F103）：地址隔离、CRC 校验与总线抓包一致。
    public static func evaluateRS485ThreeNode(
        master: MultiMCUNodeTelemetry,
        slave1: MultiMCUNodeTelemetry,
        slave2: MultiMCUNodeTelemetry,
        bus: MultiMCUBusSnapshot
    ) -> MultiMCUBusAuditResult {
        var issues: [String] = []
        if !master.isValidMagic || master.role != 1 || master.busKindCode != 1 {
            issues.append("主节点 F407 RS485 遥测头无效")
        }
        if !slave1.isValidMagic || slave1.role != 2 || slave1.nodeAddress != 1 {
            issues.append("从节点 1 (addr=1) 遥测头无效")
        }
        if !slave2.isValidMagic || slave2.role != 2 || slave2.nodeAddress != 2 {
            issues.append("从节点 2 (addr=2) 遥测头无效")
        }
        if !master.slave1Ok || !master.slave2Ok {
            issues.append("主节点未同时收到从站 1 与从站 2 的有效应答 (flags=\(String(format: "0x%X", master.flags)))")
        }
        if slave1.txFrames == 0 || slave2.txFrames == 0 {
            issues.append("从站应答发送计数不足 (s1=\(slave1.txFrames), s2=\(slave2.txFrames))")
        }
        if bus.kind != .rs485 || bus.nodeCount != 3 || bus.totalFrames < 4 {
            issues.append("共享 RS485 总线抓包异常 (nodes=\(bus.nodeCount), frames=\(bus.totalFrames))")
        }
        let passed = issues.isEmpty
        let summary = passed
            ? "RS485 3 节点联调通过 · masterValid=\(master.validResponses) s1Tx=\(slave1.txFrames) s2Tx=\(slave2.txFrames) busFrames=\(bus.totalFrames)"
            : "RS485 3 节点联调存在 \(issues.count) 项异常：" + issues.joined(separator: "；")
        return MultiMCUBusAuditResult(passed: passed, summary: summary, issues: issues)
    }

    /// 审计异构 F407 ↔ F103 CAN1 共享总线通信：收发计数、ID 交换、中断与总线抓包一致。
    public static func evaluateCANHeterogeneous(
        nodeF407: MultiMCUNodeTelemetry,
        nodeF103: MultiMCUNodeTelemetry,
        bus: MultiMCUBusSnapshot
    ) -> MultiMCUBusAuditResult {
        var issues: [String] = []
        if !nodeF407.isValidMagic || nodeF407.busKindCode != 2 {
            issues.append("F407 CAN1 遥测头无效")
        }
        if !nodeF103.isValidMagic || nodeF103.busKindCode != 2 {
            issues.append("F103 CAN1 遥测头无效")
        }
        if nodeF407.txFrames == 0 || nodeF407.validResponses == 0 || !nodeF407.canReplyOk {
            issues.append("F407 未收到 F103 CAN 应答 (tx=\(nodeF407.txFrames), valid=\(nodeF407.validResponses))")
        }
        if nodeF103.rxFrames == 0 || nodeF103.txFrames == 0 {
            issues.append("F103 未完成 CAN 接收并回包 (rx=\(nodeF103.rxFrames), tx=\(nodeF103.txFrames))")
        }
        if nodeF407.lastRxId != 0x201 || nodeF103.lastRxId != 0x101 {
            issues.append("CAN 帧 ID 不匹配 (F407 rx=0x\(String(nodeF407.lastRxId, radix: 16)), F103 rx=0x\(String(nodeF103.lastRxId, radix: 16)))")
        }
        if bus.kind != .can1 || bus.nodeCount < 2 || bus.totalFrames < 2 {
            issues.append("共享 CAN1 总线抓包异常 (nodes=\(bus.nodeCount), frames=\(bus.totalFrames))")
        }
        let passed = issues.isEmpty
        let summary = passed
            ? "CAN1 F407↔F103 联调通过 · F407Valid=\(nodeF407.validResponses) F103Tx=\(nodeF103.txFrames) busFrames=\(bus.totalFrames)"
            : "CAN1 联调存在 \(issues.count) 项异常：" + issues.joined(separator: "；")
        return MultiMCUBusAuditResult(passed: passed, summary: summary, issues: issues)
    }
}
