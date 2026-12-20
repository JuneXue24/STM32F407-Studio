import Foundation

/// WAK1 的时间戳来自同一目标时钟。有效位和时间值分开，回绕到零仍是有效时间。
public struct RTOSWakeStudy: Sendable {
    static let wordCount = 28
    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let explicitYield: Bool
        public let higher: Bool?
        public let readyException, switchException: UInt32?
        public let marks: [UInt32?]
        public var paired: Bool {
            guard higher == true, readyException == 15, switchException == 14,
                  explicitYield == (marks[4] != nil) else { return false }
            let times = marks.compactMap { $0 }
            guard times.count == (explicitYield ? 7 : 6), let first = times.first else { return false }
            let offsets = times.map { $0 &- first }
            return offsets.allSatisfy { $0 <= UInt32.max / 2 } && offsets == offsets.sorted()
        }
        public var readyToSwitch: UInt32? { paired ? marks[5]! &- marks[2]! : nil }
        public var response: UInt32? { paired ? marks[6]! &- marks[0]! : nil }
    }
    public let hz: UInt32
    public let task: UInt32?
    public let rows: [Row]
    public static let labels = ["SysTick 入口","调用 FromISR","进入就绪列表","FromISR 返回",
                                "显式请求切换后","PendSV 切入","任务恢复执行"]

    init(_ words: [UInt32], runtime: RTOSRuntime) throws {
        let invalid = LabFailure("WAK1 时间源、任务或阶段标记不一致。")
        guard words.count == Self.wordCount else { throw invalid }
        hz = runtime.hz
        if words.allSatisfy({ $0 == 0 }) {
            task = nil
            rows = []
            return
        }
        guard words[0] == 0x314b4157, words[1] == hz, hz > 0, words[2] <= 2,
              runtime.counters.contains(where: { $0.task.id == words[3] && $0.task.name == "IRQWorker" })
        else { throw invalid }
        task = words[3]
        var output: [Row] = []
        for n in 0..<2 {
            let i = 4 + n * 12
            let mask = words[i]
            guard mask < 128, words[i+1] <= 1, words[i+2] <= 1,
                  words[i+10] <= 511, words[i+11] <= 511 else { throw invalid }
            if mask == 0 && n >= Int(words[2]) { continue }
            var marks: [UInt32?] = []
            for k in 0..<7 { marks.append(mask & (1 << k) == 0 ? nil : words[i+3+k]) }
            output.append(Row(id: n,explicitYield: words[i+1] == 1,
                              higher: marks[3] == nil ? nil : words[i+2] == 1,
                              readyException: marks[2] == nil ? nil : words[i+10],
                              switchException: marks[5] == nil ? nil : words[i+11],marks: marks))
        }
        rows = output
    }

    public func csv() -> String {
        var lines = ["round,explicit_yield,tcb,hz,higher,ready_exception,switch_exception,irq,call,ready,returned,yielded,switched,resumed,ready_to_switch,response"]
        func number(_ value: UInt32?) -> String { value.map { String($0) } ?? "" }
        for row in rows {
            var parts = [String(row.id+1),row.explicitYield ? "1" : "0",task.map(hex) ?? "",String(hz)]
            parts += [row.higher.map { $0 ? "1" : "0" } ?? "",number(row.readyException),number(row.switchException)]
            parts += row.marks.map(number)
            parts += [number(row.readyToSwitch),number(row.response)]
            lines.append(parts.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
