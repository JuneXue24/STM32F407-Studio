import Foundation

/// 教学固件的 FSM1 事件。初始计数来自创建后读数，当前计数来自同步对象快照。
public struct RTOSSemaphoreTrace: Sendable {
    static let wordCount = 8 + 16 * 6
    public enum Operation: UInt32, Sendable {
        case take = 1, timedTake, give, wait, interruptGive, switchIn, takeResult
        public var label: String {
            switch self {
            case .take: return "零等待获取"
            case .timedTake: return "限时获取（3 Tick）"
            case .give: return "任务释放"
            case .wait: return "开始等待"
            case .interruptGive: return "SysTick 释放"
            case .switchIn: return "任务切入"
            case .takeResult: return "等待返回"
            }
        }
    }
    public struct Event: Identifiable, Sendable {
        public let id: Int
        public let tick, address: UInt32
        public let operation: Operation
        public let success: Bool?
        public let count: UInt32?
        public let higherPriorityWoken: Bool?
    }
    public let task: UInt32
    public let initial: [UInt32: UInt32]
    public let events: [Event]

    init(_ words: [UInt32], objects: [RTOSSyncReport.Object], tasks: [RTOSTask]) throws {
        let invalid = LabFailure("信号量教学记录与任务、对象或计数不一致。")
        guard words.count == Self.wordCount else { throw invalid }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x314d5346, words[1] == 0, words[2] <= 16,
              tasks.contains(where: { $0.tcb == words[3] }), words[4] != words[6],
              let counter = objects.first(where: { $0.id == words[4] && $0.kind == "计数信号量" }),
              let capacity = counter.capacity, words[5] <= capacity, words[7] <= 1,
              objects.contains(where: { $0.id == words[6] && $0.kind == "二值信号量" && $0.capacity == 1 })
        else { throw invalid }
        task = words[3]
        initial = [words[4]: words[5], words[6]: words[7]]
        var result: [Event] = []
        for n in 0..<Int(words[2]) {
            let i = 8 + n * 6
            let tick = words[i], address = words[i+1], raw = words[i+3]
            let after = words[i+4], wake = words[i+5]
            guard let op = Operation(rawValue: words[i+2]),
                  address == (op.rawValue <= 3 ? words[4] : words[6]),
                  raw <= 2, wake <= 2, op == .interruptGive || wake == 2,
                  (op != .switchIn && op != .wait) || raw == 2,
                  (op == .switchIn ? after == UInt32.max : after <= (address == words[4] ? capacity : 1)),
                  result.last.map({ tick &- $0.tick <= UInt32.max / 2 }) ?? true else { throw invalid }
            result.append(Event(id: n + 1, tick: tick, address: address, operation: op,
                                success: raw == 2 ? nil : raw == 1, count: after == .max ? nil : after,
                                higherPriorityWoken: wake == 2 ? nil : wake == 1))
        }
        events = result
    }

    public func csv() -> String {
        func yes(_ flag: Bool?) -> String { flag.map { $0 ? "1" : "0" } ?? "" }
        var rows = ["sequence,tick,object,initial,operation,task,exception,success,count_after,higher_priority_woken"]
        for e in events {
            let fromISR = e.operation == .interruptGive
            let first = [String(e.id), String(e.tick), hex(e.address), initial[e.address].map { String($0) } ?? ""]
            let source = [e.operation.label, fromISR ? "" : hex(task), fromISR ? "15" : ""]
            let last = [yes(e.success), e.count.map { String($0) } ?? "", yes(e.higherPriorityWoken)]
            rows.append((first + source + last).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}
