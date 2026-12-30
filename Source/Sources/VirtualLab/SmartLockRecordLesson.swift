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

/// Spans only the three built-in record exercises. Never retain an EEPROM image or serial log.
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
        let status: String
        let counts: String?
        let hasIssue: Bool
        let report: SmartLockBootHistory.ReportLink
    }

    static let capacity = 24
    private(set) var entries: [Entry] = []

    mutating func append(action: SmartLockRecordLesson, plan: SmartLockBootPlan,
                         before: SmartLockStorage, after: SmartLockStorage,
                         run: SmartLockRun, hasIssue: Bool, report: SmartLockBootHistory.ReportLink) {
        let a = SmartLockRecordSnapshot(before, mode: plan.eeprom)
        let b = SmartLockRecordSnapshot(after, mode: plan.eeprom)
        var changed: [String]?
        if let a, let b {
            var names: [String] = []
            if a.flag != b.flag { names.append("开机标志") }
            if a.record != b.record { names.append("示例记录") }
            changed = names
        }
        let counts = run.eeprom.map {
            "读 \($0.reads) · 写 \($0.writes) · 忙 \($0.busy) · 拒绝 \($0.rejected) · 拦截 \($0.blocked)"
        }
        let entry = Entry(id: (entries.first?.id ?? 0) + 1, action: action, mode: plan.eeprom,
                          duration: plan.milliseconds, cutRequested: plan.cutEEPROMPower,
                          cut: run.eepromCut, changedFields: changed,
                          before: a?.description ?? "无可用介质", after: b?.description ?? "无可用介质",
                          status: action.summary(run), counts: counts, hasIssue: hasIssue, report: report)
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
