import Foundation

/// 寄存器变化记录的观测来源：明确区分两次快照差分与总线实际写入追踪。
public enum RegisterChangeSource: String, Codable, CaseIterable, Hashable, Sendable {
    case snapshotDiff = "snapshot_diff"
    case busTrace = "bus_trace"

    public var label: String {
        switch self {
        case .snapshotDiff: return "快照差分"
        case .busTrace: return "总线追踪"
        }
    }

    /// 快照差分模式无法捕捉两次刷新之间“置位再清零”的短脉冲，必须显式标明可能漏变。
    public var mayMissTransient: Bool {
        switch self {
        case .snapshotDiff: return true
        case .busTrace: return false
        }
    }

    public var caveatNote: String {
        switch self {
        case .snapshotDiff:
            return "快照差分模式：仅比较相邻两次刷新采样，刷新间隔内同一位置位再清零可能漏变。"
        case .busTrace:
            return "总线追踪模式：直接记录总线实际写入，刷新间隔内的置位与清零事件均完整保留。"
        }
    }
}

/// 寄存器历史复位分段元信息：每次复位开启新段，不与上一轮做跨复位差分。
public struct RegisterHistorySegment: Identifiable, Codable, Hashable, Sendable {
    public let segmentIndex: Int
    public let sessionID: String
    public let reason: String
    public let startedVirtualTimeUS: UInt64
    public let startedWallTime: Date

    public var id: Int { segmentIndex }

    public init(
        segmentIndex: Int,
        sessionID: String,
        reason: String,
        startedVirtualTimeUS: UInt64 = 0,
        startedWallTime: Date = Date()
    ) {
        self.segmentIndex = segmentIndex
        self.sessionID = sessionID
        self.reason = reason
        self.startedVirtualTimeUS = startedVirtualTimeUS
        self.startedWallTime = startedWallTime
    }
}

/// 来自总线实际写入追踪的单条事件。
public struct RegisterBusWriteEvent: Codable, Hashable, Sendable {
    public let address: UInt32
    public let before: UInt32
    public let after: UInt32
    public let virtualTimeUS: UInt64
    public let wallTime: Date
    public let note: String?

    public var mask: UInt32 { before ^ after }

    public init(
        address: UInt32,
        before: UInt32,
        after: UInt32,
        virtualTimeUS: UInt64,
        wallTime: Date = Date(),
        note: String? = nil
    ) {
        self.address = address
        self.before = before
        self.after = after
        self.virtualTimeUS = virtualTimeUS
        self.wallTime = wallTime
        self.note = note
    }
}

/// 单条寄存器变化记录：按会话、复位分段、序号、地址与虚拟时间记录前值、后值、变化掩码及观测来源。
public struct RegisterChange: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let sessionID: String
    public let segmentIndex: Int
    public let sequence: Int
    public let address: UInt32
    public let before: UInt32
    public let after: UInt32
    public let mask: UInt32
    public let virtualTimeUS: UInt64
    public let time: Date
    public let source: RegisterChangeSource
    public let mayMissTransient: Bool
    public let note: String?

    public init(
        sessionID: String = "",
        segmentIndex: Int = 0,
        sequence: Int = 0,
        address: UInt32 = 0,
        before: UInt32,
        after: UInt32,
        virtualTimeUS: UInt64 = 0,
        time: Date = Date(),
        source: RegisterChangeSource = .snapshotDiff,
        note: String? = nil
    ) {
        let diff = before ^ after
        self.id = "\(sessionID)#\(segmentIndex)#\(sequence)"
        self.sessionID = sessionID
        self.segmentIndex = segmentIndex
        self.sequence = sequence
        self.address = address
        self.before = before
        self.after = after
        self.mask = diff
        self.virtualTimeUS = virtualTimeUS
        self.time = time
        self.source = source
        self.mayMissTransient = source.mayMissTransient
        self.note = note
    }

    public var changedBits: [Int] {
        (0..<32).filter { (mask & (UInt32(1) << $0)) != 0 }
    }

    public var setBits: [Int] {
        let bits = ~before & after
        return (0..<32).filter { (bits & (UInt32(1) << $0)) != 0 }
    }

    public var clearedBits: [Int] {
        let bits = before & ~after
        return (0..<32).filter { (bits & (UInt32(1) << $0)) != 0 }
    }

    public func touchesBit(_ bit: Int) -> Bool {
        guard (0..<32).contains(bit) else { return false }
        return (mask & (UInt32(1) << bit)) != 0
    }

    public func touchesMask(_ filterMask: UInt32) -> Bool {
        (mask & filterMask) != 0
    }

    public var changedBitsText: String {
        changedBits.map(String.init).joined(separator: ",")
    }
}

/// 寄存器变化历史筛选条件：支持按地址、单一位、位掩码、观测来源与复位分段筛选。
public struct RegisterHistoryFilter: Hashable, Sendable {
    public var address: UInt32?
    public var bitIndex: Int?
    public var bitMask: UInt32?
    public var source: RegisterChangeSource?
    public var segmentIndex: Int?

    public init(
        address: UInt32? = nil,
        bitIndex: Int? = nil,
        bitMask: UInt32? = nil,
        source: RegisterChangeSource? = nil,
        segmentIndex: Int? = nil
    ) {
        self.address = address
        self.bitIndex = bitIndex
        self.bitMask = bitMask
        self.source = source
        self.segmentIndex = segmentIndex
    }

    public func matches(_ change: RegisterChange) -> Bool {
        if let address, change.address != address { return false }
        if let bitIndex, !change.touchesBit(bitIndex) { return false }
        if let bitMask, filterMaskValid(bitMask), !change.touchesMask(bitMask) { return false }
        if let source, change.source != source { return false }
        if let segmentIndex, change.segmentIndex != segmentIndex { return false }
        return true
    }

    private func filterMaskValid(_ mask: UInt32) -> Bool {
        mask != 0
    }
}

/// 导出 JSON 中的单条历史记录结构。
public struct RegisterHistoryExportRecord: Codable, Equatable, Sendable {
    public let sessionID: String
    public let segmentIndex: Int
    public let sequence: Int
    public let virtualTimeUS: UInt64
    public let wallTimeISO: String
    public let addressHex: String
    public let registerName: String
    public let beforeHex: String
    public let afterHex: String
    public let maskHex: String
    public let changedBits: [Int]
    public let source: RegisterChangeSource
    public let mayMissTransient: Bool
    public let note: String?
}

/// 导出 JSON 的完整载荷，保留会话、分段与快照漏变说明。
public struct RegisterHistoryExportPayload: Codable, Equatable, Sendable {
    public let sessionID: String
    public let currentSegmentIndex: Int
    public let segments: [RegisterHistorySegment]
    public let snapshotModeCaveat: String
    public let entries: [RegisterHistoryExportRecord]
}

/// 按会话、复位分段、地址与虚拟时间维护寄存器当前值、最近变化掩码与历史列表。
public struct RegisterHistory: Sendable {
    public let sessionID: String
    public private(set) var currentSegmentIndex: Int
    public private(set) var segments: [RegisterHistorySegment]
    public private(set) var nextSequence: Int
    public private(set) var values = [UInt32: UInt32]()
    public private(set) var changes = [UInt32: [RegisterChange]]()
    public private(set) var changed = Set<UInt32>()
    public private(set) var lastChangedMask = [UInt32: UInt32]()
    public private(set) var lastObservedSource = [UInt32: RegisterChangeSource]()
    public let maxEntriesPerAddress: Int

    public init(
        sessionID: String = UUID().uuidString,
        startedVirtualTimeUS: UInt64 = 0,
        at time: Date = Date(),
        maxEntriesPerAddress: Int = 128
    ) {
        self.sessionID = sessionID
        self.currentSegmentIndex = 0
        self.segments = [
            RegisterHistorySegment(
                segmentIndex: 0,
                sessionID: sessionID,
                reason: "初始会话",
                startedVirtualTimeUS: startedVirtualTimeUS,
                startedWallTime: time
            )
        ]
        self.nextSequence = 1
        self.maxEntriesPerAddress = max(1, maxEntriesPerAddress)
    }

    /// 记录一次快照刷新：
    /// - 本分段首次采样的地址仅建立基线，不产生变化条目（复位后不会与上一轮做无意义差分）；
    /// - 重复刷新若值未变，不增加变化条目并清除该地址本次高亮掩码；
    /// - 若值发生变化，标明来源为 `.snapshotDiff`（`mayMissTransient == true`）。
    public mutating func record(
        _ sample: [UInt32: UInt32],
        virtualTimeUS: UInt64 = 0,
        at time: Date = Date(),
        note: String? = nil
    ) {
        for address in sample.keys.sorted() {
            guard let value = sample[address] else { continue }
            changed.remove(address)
            lastChangedMask.removeValue(forKey: address)
            guard let old = values.updateValue(value, forKey: address), old != value else {
                continue
            }
            let entry = RegisterChange(
                sessionID: sessionID,
                segmentIndex: currentSegmentIndex,
                sequence: nextSequence,
                address: address,
                before: old,
                after: value,
                virtualTimeUS: virtualTimeUS,
                time: time,
                source: .snapshotDiff,
                note: note
            )
            nextSequence += 1
            changed.insert(address)
            lastChangedMask[address] = entry.mask
            lastObservedSource[address] = .snapshotDiff
            append(entry)
        }
    }

    /// 记录来自总线实际写入追踪的事件：
    /// - 保留两次快照刷新之间的每一次写入（例如同一位置位再清零会保留两条事件）；
    /// - 同步更新当前分段基线值 `values[address]`，避免后续快照重复记账。
    public mutating func recordBusWrites(_ events: [RegisterBusWriteEvent]) {
        for event in events {
            values[event.address] = event.after
            guard event.before != event.after else { continue }
            let entry = RegisterChange(
                sessionID: sessionID,
                segmentIndex: currentSegmentIndex,
                sequence: nextSequence,
                address: event.address,
                before: event.before,
                after: event.after,
                virtualTimeUS: event.virtualTimeUS,
                time: event.wallTime,
                source: .busTrace,
                note: event.note
            )
            nextSequence += 1
            changed.insert(event.address)
            lastChangedMask[event.address, default: 0] |= entry.mask
            lastObservedSource[event.address] = .busTrace
            append(entry)
        }
    }

    /// 复位时开启新段：清空当前分段的基线值与本次高亮掩码，但保留历史各段记录。
    /// 复位后的首次刷新将重新建立基线，绝不与上一轮做无意义差分。
    public mutating func beginResetSegment(
        virtualTimeUS: UInt64 = 0,
        at time: Date = Date(),
        reason: String = "芯片复位"
    ) {
        currentSegmentIndex += 1
        segments.append(
            RegisterHistorySegment(
                segmentIndex: currentSegmentIndex,
                sessionID: sessionID,
                reason: reason,
                startedVirtualTimeUS: virtualTimeUS,
                startedWallTime: time
            )
        )
        values.removeAll()
        changed.removeAll()
        lastChangedMask.removeAll()
        lastObservedSource.removeAll()
    }

    /// 按地址（可选）与筛选条件返回变化记录（按序号降序，最新在前）。
    public func filteredChanges(
        for address: UInt32? = nil,
        filter: RegisterHistoryFilter = RegisterHistoryFilter()
    ) -> [RegisterChange] {
        var effective = filter
        if let address { effective.address = address }
        let pool: [RegisterChange]
        if let target = effective.address {
            pool = changes[target] ?? []
        } else {
            pool = changes.values.flatMap { $0 }
        }
        return pool.filter { effective.matches($0) }.sorted { $0.sequence > $1.sequence }
    }

    /// 判断当前结果中是否包含快照差分记录（或其对应地址尚无总线追踪记录）。
    public func hasSnapshotCaveat(
        for address: UInt32? = nil,
        filter: RegisterHistoryFilter = RegisterHistoryFilter()
    ) -> Bool {
        let items = filteredChanges(for: address, filter: filter)
        if items.contains(where: \.mayMissTransient) { return true }
        if let address, lastObservedSource[address] == .busTrace { return false }
        return filter.source != .busTrace
    }

    /// 导出筛选后的变化历史为 CSV（含会话、分段、虚拟时间、前值/后值/掩码、来源与漏变标记）。
    public func exportCSV(
        catalog: ChipRegisterCatalog? = nil,
        filter: RegisterHistoryFilter = RegisterHistoryFilter()
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = [
            "session_id,segment,sequence,virtual_time_us,wall_time_iso,address,register_name,before_hex,after_hex,mask_hex,changed_bits,source,may_miss_transient,note"
        ]
        for entry in filteredChanges(filter: filter).reversed() {
            let regName = catalog?.register(at: entry.address)?.name ?? hex(entry.address)
            let cols = [
                csvEscape(entry.sessionID),
                String(entry.segmentIndex),
                String(entry.sequence),
                String(entry.virtualTimeUS),
                csvEscape(iso.string(from: entry.time)),
                hex(entry.address),
                csvEscape(regName),
                hex(entry.before),
                hex(entry.after),
                hex(entry.mask),
                csvEscape(entry.changedBitsText),
                entry.source.rawValue,
                entry.mayMissTransient ? "true" : "false",
                csvEscape(entry.note ?? "")
            ]
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 导出筛选后的变化历史为 JSON 数据。
    public func exportJSON(
        catalog: ChipRegisterCatalog? = nil,
        filter: RegisterHistoryFilter = RegisterHistoryFilter()
    ) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let records = filteredChanges(filter: filter).reversed().map { entry in
            RegisterHistoryExportRecord(
                sessionID: entry.sessionID,
                segmentIndex: entry.segmentIndex,
                sequence: entry.sequence,
                virtualTimeUS: entry.virtualTimeUS,
                wallTimeISO: iso.string(from: entry.time),
                addressHex: hex(entry.address),
                registerName: catalog?.register(at: entry.address)?.name ?? hex(entry.address),
                beforeHex: hex(entry.before),
                afterHex: hex(entry.after),
                maskHex: hex(entry.mask),
                changedBits: entry.changedBits,
                source: entry.source,
                mayMissTransient: entry.mayMissTransient,
                note: entry.note
            )
        }
        let payload = RegisterHistoryExportPayload(
            sessionID: sessionID,
            currentSegmentIndex: currentSegmentIndex,
            segments: segments,
            snapshotModeCaveat: RegisterChangeSource.snapshotDiff.caveatNote,
            entries: records
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    private mutating func append(_ entry: RegisterChange) {
        var list = changes[entry.address] ?? []
        list.insert(entry, at: 0)
        if list.count > maxEntriesPerAddress {
            list = Array(list.prefix(maxEntriesPerAddress))
        }
        changes[entry.address] = list
    }

    private func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }
}

extension Pin {
    public func field(at address: UInt32) -> Range<Int>? {
        guard address >= gpioBase else { return nil }
        let width: Int
        switch address - gpioBase {
        case 0, 8, 12: width = 2
        case 4, 16, 20: width = 1
        case 32 where number < 8, 36 where number >= 8: width = 4
        default: return nil
        }
        let start = (width == 4 ? number % 8 : number) * width
        return start..<(start + width)
    }
}
