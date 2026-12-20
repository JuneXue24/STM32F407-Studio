import Foundation

/// FSE1 独立于 FRT1。序号严格按固件写入顺序排列，不以 Tick 排序。
public struct RTOSSchedule: Sendable {
    static let wordCount = 4 + 32 * 8
    public enum Action: UInt32, Sendable {
        case ready = 1, running, delay, suspend, delete

        public var label: String {
            switch self {
            case .ready: return "进入就绪列表"
            case .running: return "切入运行"
            case .delay: return "请求延时"
            case .suspend: return "请求挂起"
            case .delete: return "请求删除"
            }
        }
    }

    public struct Event: Identifiable, Sendable {
        public let id, tick, task: UInt32
        public let generation, actor, actorGeneration: UInt32?
        public let exception: UInt32
        public let action: Action
        public let line: Int

        public var context: String {
            if exception == 15 { return "SysTick" }
            if exception == 14 { return "PendSV" }
            if exception >= 16 { return "IRQ \(exception - 16)" }
            if exception > 0 { return "异常 \(exception)" }
            guard let actor else { return "无任务来源记录" }
            return hex(actor) + (actorGeneration.map { " · 代次 \($0)" } ?? "")
        }
    }
    public let rows: [Event]
    public let overwritten, skipped: UInt32

    init(_ words: [UInt32]) throws {
        let bad = LabFailure("任务事件记录的格式、地址或顺序无效。")
        guard words.count == Self.wordCount else { throw bad }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        let n = words[2]
        guard (words[0] == 0x31455346 || words.allSatisfy({ $0 == 0 })),
              words[1] == 0, n != .max else { throw bad }
        let count = min(n, 32)
        overwritten = n - count
        skipped = words[3]
        var result: [Event] = []
        func optional(_ value: UInt32) -> UInt32? { value == 0 ? nil : value }
        for serial in (n - count)..<n {
            let i = 4 + Int(serial % 32) * 8
            let tick = words[i], target = words[i+2], actor = words[i+4], ipsr = words[i+6]
            guard let action = Action(rawValue: words[i+1]), DebugWatch.valid(target),
                  actor == 0 ? words[i+5] == 0 : (DebugWatch.valid(actor) && ipsr == 0),
                  ipsr < 512, (1...1_000_000).contains(words[i+7]),
                  (result.last.map { tick &- $0.tick <= UInt32.max / 2 } ?? true) else { throw bad }
            result.append(Event(id: serial + 1, tick: tick, task: target, generation: optional(words[i+3]),
                                actor: optional(actor), actorGeneration: optional(words[i+5]),
                                exception: ipsr, action: action, line: Int(words[i+7])))
        }
        rows = result
    }

    public func csv() -> String {
        var lines = ["sequence,tick,tcb,generation,action,actor_tcb,actor_generation,ipsr,file,line,overwritten,skipped"]
        for row in rows {
            let target = [String(row.id), String(row.tick), hex(row.task), row.generation.map { String($0) } ?? ""]
            let actor = [row.action.label, row.actor.map { hex($0) } ?? "", row.actorGeneration.map { String($0) } ?? ""]
            let origin = [String(row.exception), "tasks.c", String(row.line), String(overwritten), String(skipped)]
            lines.append((target + actor + origin).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
