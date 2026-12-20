import Foundation

/// FSG1。置位请求与等待返回分开记录，避免将退出清位后的值误认成返回快照。
public struct RTOSSignalTrace: Sendable {
    static let wordCount = 4 + 32 * 8
    public enum Action: UInt32, Sendable {
        case post = 1, waitAll, anyResult, allResult, increment, bits, noOverwrite, overwrite, notification
        public var label: String {
            switch self {
            case .post: return "请求置位"
            case .waitAll: return "开始等待全部位"
            case .anyResult: return "任一满足 · 退出清位"
            case .allResult: return "全部满足 · 退出清位"
            case .increment: return "递增"
            case .bits: return "按位置位"
            case .noOverwrite: return "不覆盖"
            case .overwrite: return "覆盖"
            case .notification: return "等待通知返回"
            }
        }
        public var group: Bool { rawValue <= 4 }
        public var waiting: Bool { self == .anyResult || self == .allResult || self == .notification }
    }
    public struct Event: Identifiable, Sendable {
        public let id, tick, task, target, operand, value: UInt32
        public let action: Action
        public let after: UInt32?
        public let success: Bool?
        public var result: String {
            guard let success else { return action == .post || action == .waitAll ? "请求" : "未知" }
            if success { return "成功" }
            if action.waiting { return "等待超时" }
            return action == .noOverwrite ? "已有待处理通知" : "失败"
        }
    }
    public let events: [Event]
    public let dropped: UInt32

    init(_ words: [UInt32], report: RTOSSyncReport) throws {
        let bad = LabFailure("事件组或通知记录与任务、对象、索引或事件位不匹配。")
        guard words.count == Self.wordCount else { throw bad }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x31475346, words[1] == 0, words[2] != .max, words[3] == 0 else { throw bad }
        let total = words[2]
        dropped = total - min(32, total)
        var rows: [Event] = []
        for sequence in dropped..<total {
            let i = 4 + Int(sequence % 32) * 8
            let tick = words[i], task = words[i+2], target = words[i+3]
            let operand = words[i+4], value = words[i+5], after = words[i+6], result = words[i+7]
            guard let action = Action(rawValue: words[i+1]), result <= 2,
                  report.notifications.contains(where: { $0.task.id == task }),
                  rows.last.map({ tick &- $0.tick <= UInt32.max / 2 }) ?? true else { throw bad }
            if action.group {
                guard report.objects.contains(where: { $0.id == target && $0.kind == "事件组" }),
                      operand > 0, (operand | value | after) <= 0x00ff_ffff else { throw bad }
            } else {
                guard report.notifications.contains(where: { $0.task.id == task && $0.slot == Int(target) }) else { throw bad }
            }
            let pending = action == .post || action == .waitAll
            guard !pending || result == 2 else { throw bad }
            rows.append(Event(id: sequence + 1, tick: tick, task: task, target: target,
                              operand: operand, value: value, action: action,
                              after: pending ? nil : after, success: result == 2 ? nil : result == 1))
        }
        events = rows
    }

    public func csv() -> String {
        var lines = ["sequence,tick,task,group,notification_index,action,operand,before_or_return,after,result,overwritten"]
        for e in events {
            let prefix = [String(e.id), String(e.tick), hex(e.task), e.action.group ? hex(e.target) : "",
                          e.action.group ? "" : String(e.target)]
            let details = [e.action.label, hex(e.operand), hex(e.value), e.after.map(hex) ?? "", e.result, String(dropped)]
            lines.append((prefix + details).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
