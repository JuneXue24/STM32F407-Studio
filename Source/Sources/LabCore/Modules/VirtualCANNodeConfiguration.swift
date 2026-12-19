import Foundation

/// ISO 11898-1 / STM32 bxCAN 错误码（对应 CAN_ESR.LEC）。
public enum CANErrorType: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case stuff
    case form
    case ack
    case bitRecessive
    case bitDominant
    case crc

    public var id: Self { self }

    public var lecCode: Int {
        switch self {
        case .none: return 0
        case .stuff: return 1
        case .form: return 2
        case .ack: return 3
        case .bitRecessive: return 4
        case .bitDominant: return 5
        case .crc: return 6
        }
    }

    public static func fromLEC(_ code: Int) -> Self {
        Self.allCases.first { $0.lecCode == code } ?? .none
    }

    public var title: String {
        switch self {
        case .none: return "无错误"
        case .stuff: return "位填充错误 (Stuff)"
        case .form: return "格式错误 (Form)"
        case .ack: return "应答错误 (ACK)"
        case .bitRecessive: return "隐性位错误"
        case .bitDominant: return "显性位错误"
        case .crc: return "CRC 错误"
        }
    }
}

/// ISO 11898-1 错误界定状态机。
public enum CANErrorState: String, Codable, CaseIterable, Sendable {
    case errorActive
    case errorPassive
    case busOff

    public var title: String {
        switch self {
        case .errorActive: return "主动错误 (Error Active)"
        case .errorPassive: return "被动错误 (Error Passive)"
        case .busOff: return "总线关闭 (Bus-Off)"
        }
    }
}

/// CAN 2.0 逐位非破坏性仲裁优先级比较器。
public enum CANArbitration {
    /// 返回 `< 0` 表示 lhs 胜出，返回 `> 0` 表示 rhs 胜出，返回 `0` 表示优先级相同。
    public static func compare(lhsId: UInt32, lhsExtended: Bool, lhsRemote: Bool,
                               rhsId: UInt32, rhsExtended: Bool, rhsRemote: Bool) -> Int {
        let baseA = lhsExtended ? ((lhsId >> 18) & 0x7FF) : (lhsId & 0x7FF)
        let baseB = rhsExtended ? ((rhsId >> 18) & 0x7FF) : (rhsId & 0x7FF)
        if baseA != baseB { return baseA < baseB ? -1 : 1 }
        let rankA = lhsExtended ? 2 : (lhsRemote ? 1 : 0)
        let rankB = rhsExtended ? 2 : (rhsRemote ? 1 : 0)
        if rankA != rankB { return rankA < rankB ? -1 : 1 }
        if lhsExtended && rhsExtended {
            let extA = lhsId & 0x3FFFF
            let extB = rhsId & 0x3FFFF
            if extA != extB { return extA < extB ? -1 : 1 }
            if lhsRemote != rhsRemote { return !lhsRemote ? -1 : 1 }
        }
        return 0
    }
}

/// 虚拟 CAN 节点配置（多节点通信、周期心跳、自动应答、仲裁与错误诊断）。
public struct VirtualCANNodeConfiguration: Codable, Equatable, Sendable {
    public var busName: String = "CAN-Bus-1"
    public var nodeName: String = "Node-A"
    public var txId: UInt32 = 0x181
    public var extended: Bool = false
    public var payloadHex: String = "01 02 03 04"
    /// 周期发帧间隔（毫秒）；0 表示仅手动/应答发送，10–5000 表示周期广播。
    public var periodMS: Int = 0
    public var autoRespond: Bool = true
    public var respondToId: UInt32 = 0x123
    public var responseId: UInt32 = 0x581
    public var responseHex: String = "AA 55 00 01"

    public init(busName: String = "CAN-Bus-1", nodeName: String = "Node-A", txId: UInt32 = 0x181,
                extended: Bool = false, payloadHex: String = "01 02 03 04", periodMS: Int = 0,
                autoRespond: Bool = true, respondToId: UInt32 = 0x123, responseId: UInt32 = 0x581,
                responseHex: String = "AA 55 00 01") {
        self.busName = busName
        self.nodeName = nodeName
        self.txId = txId
        self.extended = extended
        self.payloadHex = payloadHex
        self.periodMS = periodMS
        self.autoRespond = autoRespond
        self.respondToId = respondToId
        self.responseId = responseId
        self.responseHex = responseHex
    }

    public func checked() throws -> Self {
        let cleanedBus = busName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(cleanedBus.count),
              cleanedBus.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else {
            throw LabFailure("虚拟 CAN 节点的总线名称须为 1–32 位字母、数字、连字符或下划线。")
        }
        let cleanedNode = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(cleanedNode.count),
              cleanedNode.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else {
            throw LabFailure("虚拟 CAN 节点名称须为 1–24 位字母、数字、连字符或下划线。")
        }
        let idLimit: UInt32 = extended ? 0x1FFFFFFF : 0x7FF
        guard txId <= idLimit, responseId <= idLimit, respondToId <= 0x1FFFFFFF else {
            throw LabFailure(extended ? "扩展帧 ID 须在 0x00000000–0x1FFFFFFF 之间。" : "标准帧 ID 须在 0x000–0x7FF 之间。")
        }
        guard periodMS == 0 || (10...5000).contains(periodMS) else {
            throw LabFailure("周期发帧间隔须为 0（关闭）或 10–5000 ms。")
        }
        let txBytes = try LineEnding.none.decodeHex(payloadHex, maximum: 8)
        let rxBytes = try LineEnding.none.decodeHex(responseHex, maximum: 8)
        let normTxHex = txBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let normRxHex = rxBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        return VirtualCANNodeConfiguration(
            busName: cleanedBus,
            nodeName: cleanedNode,
            txId: txId,
            extended: extended,
            payloadHex: normTxHex,
            periodMS: periodMS,
            autoRespond: autoRespond,
            respondToId: respondToId,
            responseId: responseId,
            responseHex: normRxHex
        )
    }

    private enum CodingKeys: String, CodingKey {
        case busName, nodeName, txId, extended, payloadHex, periodMS, autoRespond, respondToId, responseId, responseHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        busName = try c.decodeIfPresent(String.self, forKey: .busName) ?? "CAN-Bus-1"
        nodeName = try c.decodeIfPresent(String.self, forKey: .nodeName) ?? "Node-A"
        txId = try c.decodeIfPresent(UInt32.self, forKey: .txId) ?? 0x181
        extended = try c.decodeIfPresent(Bool.self, forKey: .extended) ?? false
        payloadHex = try c.decodeIfPresent(String.self, forKey: .payloadHex) ?? "01 02 03 04"
        periodMS = try c.decodeIfPresent(Int.self, forKey: .periodMS) ?? 0
        autoRespond = try c.decodeIfPresent(Bool.self, forKey: .autoRespond) ?? true
        respondToId = try c.decodeIfPresent(UInt32.self, forKey: .respondToId) ?? 0x123
        responseId = try c.decodeIfPresent(UInt32.self, forKey: .responseId) ?? 0x581
        responseHex = try c.decodeIfPresent(String.self, forKey: .responseHex) ?? "AA 55 00 01"
    }
}

/// 传入 Renode 会话的虚拟 CAN 节点挂载描述。
public struct VirtualCANNodeAttachment: Sendable {
    public let id: UUID
    public let config: VirtualCANNodeConfiguration

    public init(id: UUID, config: VirtualCANNodeConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "canNode_" + id.uuidString.prefix(8).lowercased() }
    var busDevice: String {
        let safe = config.busName.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
        return "canBus_" + String(safe)
    }
}

/// 虚拟 CAN 节点事件记录（收发、自动应答、仲裁结果与错误状态变化）。
public struct VirtualCANNodeEvent: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let kind: String
    public let identifier: UInt32
    public let detail: String

    public init(id: Int, timeNS: Int64, kind: String, identifier: UInt32, detail: String) {
        self.id = id
        self.timeNS = timeNS
        self.kind = kind
        self.identifier = identifier
        self.detail = detail
    }

    public var idHex: String {
        identifier > 0x7FF ? String(format: "0x%08X", identifier) : String(format: "0x%03X", identifier)
    }
}

/// 虚拟 CAN 节点只读状态、仲裁与错误诊断快照。
public struct VirtualCANNodeSnapshot: Equatable, Sendable {
    public let nodeName: String
    public let online: Bool
    public let errorState: CANErrorState
    public let tec: Int
    public let rec: Int
    public let lastError: CANErrorType
    public let txCount: Int
    public let rxCount: Int
    public let autoReplyCount: Int
    public let arbitrationWon: Int
    public let arbitrationLost: Int
    public let errorCount: Int
    public let events: [VirtualCANNodeEvent]

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("虚拟 CAN 节点快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 12,
              let on = Int(fields[1]),
              let state = CANErrorState(rawValue: String(fields[2])),
              let tecVal = Int(fields[3]),
              let recVal = Int(fields[4]),
              let lecVal = Int(fields[5]),
              let tx = Int(fields[6]),
              let rx = Int(fields[7]),
              let reply = Int(fields[8]),
              let won = Int(fields[9]),
              let lost = Int(fields[10]),
              let errs = Int(fields[11]) else {
            throw LabFailure("虚拟 CAN 节点状态快照格式无效。")
        }
        let events: [VirtualCANNodeEvent] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 5,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let idVal = UInt32(parts[3], radix: 16) else { return nil }
            return VirtualCANNodeEvent(
                id: seq,
                timeNS: stamp,
                kind: String(parts[2]),
                identifier: idVal,
                detail: String(parts[4])
            )
        }
        return VirtualCANNodeSnapshot(
            nodeName: String(fields[0]),
            online: on == 1,
            errorState: state,
            tec: tecVal,
            rec: recVal,
            lastError: CANErrorType.fromLEC(lecVal),
            txCount: tx,
            rxCount: rx,
            autoReplyCount: reply,
            arbitrationWon: won,
            arbitrationLost: lost,
            errorCount: errs,
            events: events
        )
    }
}
