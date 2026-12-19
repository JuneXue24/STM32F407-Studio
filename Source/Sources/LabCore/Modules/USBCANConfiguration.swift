import Foundation

/// USB-CAN 过滤器帧格式约束。
public enum USBCANFilterIdType: String, Codable, CaseIterable, Identifiable, Sendable {
    case any
    case standard
    case extended

    public var id: Self { self }
    public var rawInt: Int {
        switch self {
        case .any: return 0
        case .standard: return 1
        case .extended: return 2
        }
    }
    public var title: String {
        switch self {
        case .any: return "全部帧"
        case .standard: return "标准帧 (11位)"
        case .extended: return "扩展帧 (29位)"
        }
    }
}

/// 单条 USB-CAN 验收过滤器规则（掩码模式：(frameId & mask) == (filterId & mask)）。
public struct USBCANFilterRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var enabled: Bool = true
    public var filterId: UInt32 = 0x120
    public var mask: UInt32 = 0x7F0
    public var idType: USBCANFilterIdType = .standard
    public var note: String = ""

    public init(id: UUID = UUID(), enabled: Bool = true, filterId: UInt32 = 0x120,
                mask: UInt32 = 0x7F0, idType: USBCANFilterIdType = .standard, note: String = "") {
        self.id = id
        self.enabled = enabled
        self.filterId = filterId
        self.mask = mask
        self.idType = idType
        self.note = note
    }

    // 早期 v1 模板未保存过滤规则的 UI 标识，重新保存后沿用生成的 UUID。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decode(Bool.self, forKey: .enabled)
        filterId = try c.decode(UInt32.self, forKey: .filterId)
        mask = try c.decode(UInt32.self, forKey: .mask)
        idType = try c.decode(USBCANFilterIdType.self, forKey: .idType)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    public func checked() throws -> Self {
        let limit: UInt32 = idType == .standard ? 0x7FF : 0x1FFFFFFF
        guard filterId <= limit, mask <= limit else {
            let bits = idType == .standard ? "11 位 (0x000–0x7FF)" : "29 位 (0x00000000–0x1FFFFFFF)"
            throw LabFailure("USB-CAN 过滤规则 ID 与掩码须在 \(bits) 范围内。")
        }
        return USBCANFilterRule(
            id: id,
            enabled: enabled,
            filterId: filterId,
            mask: mask,
            idType: idType,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public func matches(identifier: UInt32, isExtended: Bool) -> Bool {
        guard enabled else { return false }
        if idType == .standard && isExtended { return false }
        if idType == .extended && !isExtended { return false }
        return (identifier & mask) == (filterId & mask)
    }

    public var summary: String {
        let fmt = idType == .standard ? "0x%03X / 0x%03X" : "0x%08X / 0x%08X"
        return String(format: fmt, filterId, mask) + " · \(idType.title)"
    }
}

/// USB-CAN 分析仪配置（挂载到同名虚拟 CAN 总线）。
public struct USBCANConfiguration: Codable, Equatable, Sendable {
    public var busName: String = "CAN-Bus-1"
    public var bitrateKbps: Int = 500
    public var listenOnly: Bool = false
    public var filterEnabled: Bool = false
    public var filters: [USBCANFilterRule] = []

    public init(busName: String = "CAN-Bus-1", bitrateKbps: Int = 500, listenOnly: Bool = false,
                filterEnabled: Bool = false, filters: [USBCANFilterRule] = []) {
        self.busName = busName
        self.bitrateKbps = bitrateKbps
        self.listenOnly = listenOnly
        self.filterEnabled = filterEnabled
        self.filters = filters
    }

    public func checked() throws -> Self {
        let cleanedBus = busName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(cleanedBus.count),
              cleanedBus.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else {
            throw LabFailure("USB-CAN 虚拟总线名称须为 1–32 位字母、数字、连字符或下划线。")
        }
        guard CANConfiguration.standardBitrates.contains(bitrateKbps) else {
            throw LabFailure("USB-CAN 波特率须为 50–1000 kbps 标准值。")
        }
        guard filters.count <= 8 else {
            throw LabFailure("USB-CAN 最多支持配置 8 条验收过滤规则。")
        }
        let validatedFilters = try filters.map { try $0.checked() }
        return USBCANConfiguration(
            busName: cleanedBus,
            bitrateKbps: bitrateKbps,
            listenOnly: listenOnly,
            filterEnabled: filterEnabled,
            filters: validatedFilters
        )
    }

    public func accepts(identifier: UInt32, isExtended: Bool) -> Bool {
        guard filterEnabled else { return true }
        return filters.contains { $0.matches(identifier: identifier, isExtended: isExtended) }
    }

    private enum CodingKeys: String, CodingKey {
        case busName, bitrateKbps, listenOnly, filterEnabled, filters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        busName = try c.decodeIfPresent(String.self, forKey: .busName) ?? "CAN-Bus-1"
        bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps) ?? 500
        listenOnly = try c.decodeIfPresent(Bool.self, forKey: .listenOnly) ?? false
        filterEnabled = try c.decodeIfPresent(Bool.self, forKey: .filterEnabled) ?? false
        filters = try c.decodeIfPresent([USBCANFilterRule].self, forKey: .filters) ?? []
    }
}

/// 传入 Renode 会话的 USB-CAN 适配器挂载描述。
public struct USBCANAttachment: Sendable {
    public let id: UUID
    public let config: USBCANConfiguration

    public init(id: UUID, config: USBCANConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "usbCan_" + id.uuidString.prefix(8).lowercased() }
    var busDevice: String {
        let safe = config.busName.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
        return "canBus_" + String(safe)
    }
}

/// USB-CAN 总线监控报文记录（附带发送源节点标识）。
public struct USBCANMonitorFrame: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let direction: String
    public let source: String
    public let identifier: UInt32
    public let isExtended: Bool
    public let isRemote: Bool
    public let dlc: Int
    public let data: Data

    public init(id: Int, timeNS: Int64, direction: String, source: String, identifier: UInt32,
                isExtended: Bool, isRemote: Bool, dlc: Int, data: Data) {
        self.id = id
        self.timeNS = timeNS
        self.direction = direction
        self.source = source
        self.identifier = identifier
        self.isExtended = isExtended
        self.isRemote = isRemote
        self.dlc = dlc
        self.data = data
    }

    public var idText: String {
        isExtended ? String(format: "0x%08X (EXT)", identifier) : String(format: "0x%03X (STD)", identifier)
    }

    public var hexData: String {
        isRemote ? "RTR" : data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// 总线监控中的按 ID 帧计数统计项。
public struct USBCANIdStat: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let count: Int

    public init(id: UInt32, count: Int) {
        self.id = id
        self.count = count
    }

    public var idHex: String {
        id > 0x7FF ? String(format: "0x%08X", id) : String(format: "0x%03X", id)
    }
}

/// USB-CAN 分析仪只读诊断与总线监控快照。
public struct USBCANSnapshot: Equatable, Sendable {
    public let listenOnly: Bool
    public let bitrateKbps: Int
    public let filterEnabled: Bool
    public let activeRuleCount: Int
    public let txCount: Int
    public let rxCount: Int
    public let filteredOut: Int
    public let blockedTx: Int
    public let busTotalFrames: Int
    public let busLoadDeciPercent: Int
    public let idStats: [USBCANIdStat]
    public let frames: [USBCANMonitorFrame]

    public var busLoadText: String {
        String(format: "%.1f%%", Double(busLoadDeciPercent) / 10.0)
    }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("USB-CAN 快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 11,
              let listen = Int(fields[0]),
              let kbps = Int(fields[1]),
              let filtOn = Int(fields[2]),
              let rules = Int(fields[3]),
              let tx = Int(fields[4]),
              let rx = Int(fields[5]),
              let filtOut = Int(fields[6]),
              let blkTx = Int(fields[7]),
              let busTotal = Int(fields[8]),
              let loadDeci = Int(fields[9]) else {
            throw LabFailure("USB-CAN 状态快照格式无效。")
        }
        let idRaw = String(fields[10])
        let idStats: [USBCANIdStat]
        if idRaw == "-" {
            idStats = []
        } else {
            idStats = idRaw.split(separator: ",").compactMap { pair in
                let parts = pair.split(separator: ":")
                guard parts.count == 2,
                      let idVal = UInt32(parts[0], radix: 16),
                      let cnt = Int(parts[1]) else { return nil }
                return USBCANIdStat(id: idVal, count: cnt)
            }
        }
        let frames: [USBCANMonitorFrame] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 9,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let idVal = UInt32(parts[4], radix: 16),
                  let ext = Int(parts[5]),
                  let rtr = Int(parts[6]),
                  let dlc = Int(parts[7]) else { return nil }
            let hex = String(parts[8])
            let payload: Data
            if hex == "-" { payload = Data() }
            else if let decoded = try? LineEnding.none.decodeHex(hex, maximum: 8) { payload = decoded }
            else { return nil }
            return USBCANMonitorFrame(
                id: seq,
                timeNS: stamp,
                direction: String(parts[2]),
                source: String(parts[3]),
                identifier: idVal,
                isExtended: ext == 1,
                isRemote: rtr == 1,
                dlc: dlc,
                data: payload
            )
        }
        return USBCANSnapshot(
            listenOnly: listen == 1,
            bitrateKbps: kbps,
            filterEnabled: filtOn == 1,
            activeRuleCount: rules,
            txCount: tx,
            rxCount: rx,
            filteredOut: filtOut,
            blockedTx: blkTx,
            busTotalFrames: busTotal,
            busLoadDeciPercent: loadDeci,
            idStats: idStats,
            frames: frames
        )
    }
}
