import Foundation
import LabCore

/// Decode only the three bundled teaching programs. Never classify an external image by filename.
enum SmartLockRecordLesson: String, CaseIterable, Sendable {
    case boot = "检查开机标志"
    case store = "登记示例记录"
    case clear = "清除两项记录"

    var asset: String {
        switch self {
        case .boot: "SmartLockRecordBoot"
        case .store: "SmartLockRecordStore"
        case .clear: "SmartLockRecordClear"
        }
    }

    func summary(_ run: SmartLockRun) -> String {
        guard let mode = run.eeprom?.mode, mode.capacity != nil else { return "尚未接入可用的 EEPROM。" }
        if run.samples.contains(where: { (3...6).contains($0.exception) }) {
            return "处理器异常，未采用本次状态。"
        }
        if let cut = run.eepromCut, cut != .idle { return "掉电 · " + cut.summary }
        guard run.uart1.count == 1, let code = run.uart1.first else {
            return "未收到完整的教学状态字节，请核对时长与设备。"
        }
        let reason: String
        switch code {
        case 0x10: reason = "首次开机，已写入标志 A5 5A"
        case 0x11: reason = "已写入合成记录 42 BD"
        case 0x12: reason = "标志和记录均有效"
        case 0x13: reason = "标志和示例记录均已清空"
        case 0x14: reason = "写入被拦截，请检查写保护"
        case 0x15: reason = "两项内容不符合当前操作的前提，原数据保留"
        case 0x16: reason = "开机标志有效，示例记录尚空"
        default: reason = "未定义的教学状态"
        }
        return String(format: "USART1 · 0x%02X · ", code) + reason
    }
}

extension SmartLockRecordLesson {
    struct Prediction {
        let code: UInt8
        let reason: String
        let finalState: SmartLockRecordSnapshot.State

        var label: String { String(format: "0x%02X · ", code) + reason }

        func verdict(serial: Data, cut: SmartEEPROMCut?, accepted: Bool, warnings: Bool,
                     before: SmartLockRecordSnapshot?, after: SmartLockRecordSnapshot?) -> String {
            guard accepted else { return "副本未采用，请查看启动报告中的异常。" }
            if let cut, cut != .idle { return "掉电中断写入，请核对保留的字段。" }
            guard serial.count == 1 else { return "状态字节缺失或多余，请检查时长与总线应答。" }
            guard serial.first == code else { return "状态码不符，请核对启动前内容、写保护和总线计数。" }
            guard let before, let after, after.state == finalState else { return "状态码相符，但工作副本字段不符，请检查写周期与掉电时点。" }
            if finalState == before.state && (before.flag != after.flag || before.record != after.record) {
                return "状态码相符，但应保留的原始字段发生变化，请核对写入记录。"
            }
            return "状态码与两项字段符合预期。" + (!warnings ? "" : "另有告警，见报告。")
        }
    }

    func predict(_ input: SmartLockRecordSnapshot, mode: SmartEEPROMMode) -> Prediction {
        func write(_ code: UInt8, _ reason: String, _ state: SmartLockRecordSnapshot.State) -> Prediction {
            if mode.writeProtected {
                return Prediction(code: 0x14, reason: "需要写入，但写保护已开启，保留原值", finalState: input.state)
            }
            return Prediction(code: code, reason: reason, finalState: state)
        }
        switch (self, input.state) {
        case (.clear, .blank): return Prediction(code: 0x13, reason: "已空白，无需写入", finalState: .blank)
        case (.clear, _): return write(0x13, "清空记录和标志", .blank)
        case (.boot, .blank): return write(0x10, "首次写入标志 A5 5A", .initialized)
        case (.store, .initialized): return write(0x11, "登记合成记录 42 BD", .stored)
        case (.boot, .initialized): return Prediction(code: 0x16, reason: "标志有效，可继续登记", finalState: .initialized)
        case (_, .stored): return Prediction(code: 0x12, reason: "两项有效，无需再写", finalState: .stored)
        default: return Prediction(code: 0x15, reason: input.state == .blank ? "请先执行检查开机标志" : "字段不一致，保留原值", finalState: input.state)
        }
    }
}

/// One transient baseline per EEPROM, never serialized into history entries.
struct RecordContinuity {
    struct Link {
        let previousID: Int
        let previousCut: SmartEEPROMCut?
        let capacity: Int
        let differenceCount: Int
        let firstDifference: Int?

        var followsLoss: Bool { previousCut == .pending || previousCut == .buffered }

        var summary: String {
            let source = followsLoss ? "掉电后复查" : "连续性"
            let prefix = "\(source) · #\(previousID) 输出 → 本次输入 · "
            if let firstDifference {
                return prefix + String(format: "%d 字节不同，首处 0x%03X，请核对中途编辑或导入",
                                       differenceCount, firstDifference)
            }
            return prefix + "\(capacity) 字节全部一致"
        }
    }

    private var outputs: [SmartLockMedium: (id: Int, bytes: Data, cut: SmartEEPROMCut?)] = [:]

    mutating func invalidate(_ part: SmartLockMedium) { outputs[part] = nil }

    mutating func compare(id: Int, mode: SmartEEPROMMode, input: Data?, output: Data?,
                          cut: SmartEEPROMCut? = nil) -> Link? {
        guard let part = SmartLockMedium(mode) else { return nil }
        let previous = outputs.removeValue(forKey: part)
        guard let input, input.count == part.capacity else { return nil }
        if let output, output.count == part.capacity { outputs[part] = (id, output, cut) }
        guard let previous else { return nil }
        var count = 0
        var first: Int?
        for (offset, pair) in zip(previous.bytes, input).enumerated() where pair.0 != pair.1 {
            count += 1
            if first == nil { first = offset }
        }
        return Link(previousID: previous.id, previousCut: previous.cut, capacity: part.capacity,
                    differenceCount: count, firstDifference: first)
    }
}

struct SmartLockRecordHistory {
    struct Entry: Identifiable {
        let id: Int
        let action: SmartLockRecordLesson
        let mode: SmartEEPROMMode
        let duration: Int
        let cutRequested: Bool
        let cut: SmartEEPROMCut?
        let changedFields: [String]?
        let before: String
        let after: String
        let expected: String
        let verdict: String
        let continuity: RecordContinuity.Link?
        let status: String
        let counts: SmartEEPROMReport?
        let hasIssue: Bool
        let report: SmartLockBootHistory.ReportLink
    }

    private var continuity = RecordContinuity()

    mutating func interrupt(_ mode: SmartEEPROMMode) {
        if let part = SmartLockMedium(mode) {
            continuity.invalidate(part)
        }
    }

    static let capacity = 24
    private(set) var entries: [Entry] = []

    mutating func append(action: SmartLockRecordLesson, plan: SmartLockBootPlan,
                         before: SmartLockStorage, after: SmartLockStorage,
                         run: SmartLockRun, accepted: Bool, hasIssue: Bool, report: SmartLockBootHistory.ReportLink) {
        let a = SmartLockRecordSnapshot(before, mode: plan.eeprom)
        let b = SmartLockRecordSnapshot(after, mode: plan.eeprom)
        var changed: [String]?
        if let a, let b {
            var names: [String] = []
            if a.flag != b.flag { names.append("开机标志") }
            if a.record != b.record { names.append("示例记录") }
            changed = names
        }
        let id = (entries.first?.id ?? 0) + 1
        let prediction = a.map { action.predict($0, mode: plan.eeprom) }
        let link = continuity.compare(id: id, mode: plan.eeprom,
                                      input: before.seed(SmartLockMedium(plan.eeprom), selfTest: false),
                                      output: accepted ? run.eepromImage : nil, cut: run.eepromCut)
        let entry = Entry(id: id, action: action, mode: plan.eeprom,
                          duration: plan.milliseconds, cutRequested: plan.cutEEPROMPower,
                          cut: run.eepromCut, changedFields: changed,
                          before: a?.description ?? "无可用介质", after: b?.description ?? "无可用介质",
                          expected: prediction?.label ?? "无介质，无法预判",
                          verdict: prediction?.verdict(serial: run.uart1, cut: run.eepromCut, accepted: accepted,
                                                       warnings: !run.warnings.isEmpty, before: a, after: b) ?? "请接入 C02 或 C04A。",
                          continuity: link, status: action.summary(run), counts: run.eeprom, hasIssue: hasIssue, report: report)
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity { entries.removeLast() }
    }
}

extension SmartLockRecordSnapshot {
    var description: String {
        switch state {
        case .blank: "两项均为空白"
        case .initialized: "开机标志有效，记录为空"
        case .stored: "开机标志和示例记录均有效"
        case .inconsistent: "字节组合异常，请先核对副本"
        }
    }
}
