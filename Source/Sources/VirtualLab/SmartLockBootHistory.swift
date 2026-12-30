import Foundation
import LabCore

/// Parameters captured before dispatch. These describe requests, never CPU observations.
struct SmartLockBootPlan: Equatable {
    let milliseconds: Int
    let finger: MG200Mode
    let reader: RC522Mode
    let keypad: KeypadMode
    let voice: NV400Mode
    let key1, pulse, manualPC4, io, tasks: Bool

    var eeprom: SmartEEPROMMode = .off
    var nor: SmartNORMode = .off
    var cutEEPROMPower = false

    enum Input: Equatable {
        case automatic, touches, cards, voice
        case keys(KeypadPractice)
        case timeline(SmartLockInputSequence.Step)

        var title: String {
            switch self {
            case .automatic: "普通启动"
            case .touches: "分步按放"
            case .cards: "分步放卡"
            case .voice: "分步语音"
            case .keys(let preset): "分步按键 · " + preset.title
            case .timeline(let step): "时间轴 #\(step.id + 1) · 预览 \(step.ms) ms · " + step.action.label
            }
        }
    }

    var input = Input.automatic

    /// The cut request is consumed once. Its automatic reset is not a user edit.
    func pendingChanges(from old: Self) -> [String] {
        var expected = old
        expected.cutEEPROMPower = false
        // Finishing a guided session also clears its one-shot input selection.
        if input == .automatic { expected.input = .automatic }
        return changes(from: expected)
    }

    func changes(from old: Self) -> [String] {
        var names: [String] = []
        if finger != old.finger { names.append("MG200") }
        if reader != old.reader { names.append("MFRC522") }
        if key1 != old.key1 { names.append("读卡按键") }
        if keypad != old.keypad { names.append("触摸键盘") }
        if voice != old.voice { names.append("NV400F") }
        if pulse != old.pulse { names.append("PA0") }
        if manualPC4 != old.manualPC4 { names.append("手动 PC4") }
        if io != old.io { names.append("内部通道观测") }
        if tasks != old.tasks { names.append("入口观测") }
        if milliseconds != old.milliseconds { names.append("启动时长") }
        if eeprom != old.eeprom { names.append("EEPROM") }
        if nor != old.nor { names.append("W25Q") }
        if cutEEPROMPower != old.cutEEPROMPower { names.append("EEPROM 掉电") }
        if input != old.input { names.append("练习方式") }
        return names
    }
}

/// Retain only bounded display fields, never a second firmware image, UART log or storage copy.
struct SmartLockBootHistory {
    enum Section: String, CaseIterable {
        case samples = "启动采样"
        case parameters = "提交的参数"
        case finger = "MG200"
        case reader = "MFRC522"
        case keypad = "CY8CMBR3116"
        case storage = "存储读写"
        case output = "内部输出"
        case voice = "语音反馈"
        case entries = "函数入口"
    }

    struct Measurement {
        enum Unit: String {
            case milliseconds = "ms", nanoseconds = "ns", bytes = "B", count = "次"
        }
        let value: UInt64
        let unit: Unit

        func delta(from other: Self) -> String? {
            guard unit == other.unit else { return nil }
            if value == other.value { return "0 " + unit.rawValue }
            let greater = value > other.value
            let magnitude = greater ? value - other.value : other.value - value
            return (greater ? "+" : "−") + String(magnitude) + " " + unit.rawValue
        }
    }

    struct Field {
        let name: String
        let value: String
        let measurement: Measurement?
        init(_ name: String, _ value: String, unit: Measurement.Unit? = nil) {
            if let unit, let number = UInt64(value), String(number) == value {
                measurement = Measurement(value: number, unit: unit)
            } else {
                measurement = nil
            }
            self.name = name
            self.value = value
        }

        init(entry name: String, nanoseconds: Int64?) {
            self.name = name
            self.value = nanoseconds.map { "\($0) ns" } ?? "未命中"
            self.measurement = nanoseconds.flatMap { UInt64(exactly: $0) }.map {
                Measurement(value: $0, unit: .nanoseconds)
            }
        }
    }

    struct Record {
        let number: Int
        let plan: SmartLockBootPlan
        let status: String
        let hasIssue: Bool
        let fields: [Section: [Field]]
        var evidence: SmartLockBootEvidence? = nil
    }

    struct Difference: Identifiable {
        struct Key: Hashable {
            let name: String
            let occurrence: Int
        }

        let id: Key
        var name: String { id.name }
        var label: String { id.occurrence == 1 ? name : "\(name) · 第 \(id.occurrence) 项" }
        let before, after: String?
        let oldMeasurement, newMeasurement: Measurement?
        var delta: String? {
            guard let oldMeasurement else { return nil }
            return newMeasurement?.delta(from: oldMeasurement)
        }
        var changed: Bool { before != after }
    }

    static func differences(_ section: Section, from reference: Record?, to current: Record) -> [Difference] {
        func index(_ fields: [Field]) -> [(Difference.Key, Field)] {
            var counts: [String: Int] = [:]
            return fields.map { field in
                counts[field.name, default: 0] += 1
                return (.init(name: field.name, occurrence: counts[field.name, default: 0]), field)
            }
        }
        let old = index(reference?.fields[section] ?? [])
        let new = index(current.fields[section] ?? [])
        let before = Dictionary(uniqueKeysWithValues: old)
        let after = Dictionary(uniqueKeysWithValues: new)
        let ordered = old.map { $0.0 } + new.compactMap { before[$0.0] == nil ? $0.0 : nil }
        return ordered.map { key in
            Difference(id: key, before: before[key]?.value, after: after[key]?.value,
                       oldMeasurement: before[key]?.measurement, newMeasurement: after[key]?.measurement)
        }
    }

    static let capacity = 12
    let session = UUID()
    private(set) var recent: [Record] = []
    var latest: Record? { recent.first }
    var previous: Record? { recent.dropFirst().first }

    var available: [Record] {
        guard let pinned, !recent.contains(where: { $0.number == pinned.number }) else { return recent }
        return recent + [pinned]
    }

    mutating func pin(number: Int) {
        guard let found = available.first(where: { $0.number == number }) else { return }
        pinned = found
    }

    private(set) var pinned: Record?
    private(set) var failure: String?
    var reference: Record? { pinned ?? previous }

    struct Cleanup: Identifiable {
        let id = UUID()
        let session: UUID
        let current: Int
        let fixed: Int?
        let removed: [Int]
    }

    var cleanup: Cleanup? {
        guard let latest else { return nil }
        let removed = recent.map(\.number).filter { $0 != latest.number && $0 != pinned?.number }
        guard !removed.isEmpty else { return nil }
        return Cleanup(session: session, current: latest.number, fixed: pinned?.number, removed: removed)
    }

    @discardableResult
    mutating func applyCleanup(_ plan: Cleanup) -> Bool {
        guard let current = cleanup, current.session == plan.session,
              current.current == plan.current, current.fixed == plan.fixed,
              current.removed == plan.removed else { return false }
        recent.removeAll { plan.removed.contains($0.number) }
        return true
    }

    mutating func pinLatest() { pinned = latest }
    mutating func unpin() { pinned = nil }

    mutating func fail(_ reason: String) {
        failure = reason
    }

    mutating func record(_ plan: SmartLockBootPlan, status: String, hasIssue: Bool, fields: [Section: [Field]],
                         evidence: SmartLockBootEvidence? = nil) {
        var fields = fields
        fields[.parameters] = [
            Field("初始时长 (ms)", String(plan.milliseconds), unit: .milliseconds),
            Field("练习方式", plan.input.title),
            Field("MG200", plan.finger.title), Field("MFRC522", plan.reader.title),
            Field("读卡按键", plan.key1 ? "开" : "关"), Field("键盘", plan.keypad.title),
            Field("NV400F", plan.voice.title), Field("PA0 脉冲", plan.pulse ? "开" : "关"),
            Field("手动 PC4", plan.manualPC4 ? "开" : "关"),
            Field("内部观测", plan.io ? "开" : "关"), Field("入口观测", plan.tasks ? "开" : "关"),
            Field("EEPROM", plan.eeprom.title), Field("W25Q", plan.nor.title),
            Field("EEPROM 掉电", plan.cutEEPROMPower ? "本次结束时" : "未请求")
        ]
        failure = nil
        let report = Record(number: (latest?.number ?? 0) + 1, plan: plan, status: status,
                            hasIssue: hasIssue, fields: fields, evidence: evidence)
        recent.insert(report, at: 0)
        if recent.count > Self.capacity { recent.removeLast() }
    }

    static func inputs(finger: MG200Report?, card: RC522Report?, keys: KeypadReport?,
                       key1: Bool) -> [Section: [Field]] {
        var fields: [Section: [Field]] = [:]
        if let mg = finger {
            fields[.finger] = [
                Field("模型场景", mg.scenario), Field("PC1 / PC0", "\(mg.powered ? 1 : 0) / \(mg.detected ? 1 : 0)"),
                Field("请求 / 拒绝", "\(mg.requests) / \(mg.rejected)"),
                Field("TX / RX (B)", "\(mg.transmitted.count) / \(mg.received.count)"),
                Field("待发 (B)", String(mg.pending)), Field("登记数", String(mg.registered))
            ]
        }
        if let rf = card {
            fields[.reader] = [
                Field("模型场景", rf.scenario), Field("按键注入", key1 ? "已注入" : "未注入"),
                Field("PD2", rf.released ? "已释放" : "复位中"),
                Field("天线使能位", String(rf.antenna)), Field("SPI 读 / 写", "\(rf.reads) / \(rf.writes)"),
                Field("忽略 (B)", String(rf.ignored))
            ]
        }
        if let keys {
            fields[.keypad] = [
                Field("模型场景", keys.scenario), Field("完整读取", String(keys.reads)),
                Field("NACK", String(keys.nacks)), Field("XRES 拉低", String(keys.resets))
            ]
        }
        return fields
    }
}

extension SmartLockBootHistory {
    struct StepSummary {
        let newest: Int
        let count: Int
        let warnings: Int
    }

    func reports(for step: SmartLockInputSequence.Step) -> StepSummary? {
        let matches = available.filter { record in
            guard case .timeline(let origin) = record.plan.input else { return false }
            return origin == step
        }
        guard let newest = matches.first else { return nil }
        return StepSummary(newest: newest.number, count: matches.count, warnings: matches.filter(\.hasIssue).count)
    }
}

// Numbers are local to one firmware session, including when a report is pinned.
extension SmartLockBootHistory {
    struct ReportLink: Equatable, Identifiable {
        let session: UUID
        let number: Int
        var id: String { "\(session.uuidString)-\(number)" }

        func available(in history: SmartLockBootHistory) -> Bool {
            history.session == session && history.available.contains { $0.number == number }
        }
    }

    struct ArchiveRequest: Identifiable {
        let id = UUID()
        let a: ReportLink?
        let b: ReportLink

        func available(in history: SmartLockBootHistory) -> Bool {
            b.available(in: history) && (a?.available(in: history) ?? true)
        }
    }
}
