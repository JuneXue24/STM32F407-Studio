import Foundation

/// A completed single-core FreeRTOS accounting boundary. The last running
/// task is still accumulating time and is intentionally excluded until switch-out.
public struct RTOSRuntime: Sendable {
    static let wordCount = 8 + RTOSDirectory.slots
    public let session: UUID
    public let hz: UInt32
    public let tick: UInt32
    public let total: UInt64
    public let loggerWork: UInt32?
    let idle: UInt32
    let counters: [Counter]

    struct Counter: Sendable {
        let task: RTOSTask
        let generation: UInt32
        let value: UInt64
    }

    static func decode(_ words: [UInt32], directory: [UInt32], table: RTOSTaskTable,
                       session: UUID, work: UInt32?, read: ([UInt32]) throws -> [UInt32]) throws -> Self {
        _ = try RTOSDirectory(directory)
        let invalid = LabFailure("运行统计区无效，请检查内核配置、计数器和任务目录。")
        guard words.count == wordCount else { throw invalid }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x31535552, words[1] == 0, words[2] > 0,
              words[3] % 4 == 0, Int(words[3]) + 8 <= Int(directory[3]),
              DebugWatch.valid(words[4]) else { throw invalid }
        var slots: [UInt32: UInt32] = [:]
        var seen = Set<UInt32>()
        for i in 0..<RTOSDirectory.slots {
            let address = directory[20+i], generation = words[8+i]
            if address == 0 {
                guard generation == 0 else { throw invalid }
                continue
            }
            guard generation > 0, seen.insert(generation).inserted else { throw invalid }
            slots[address] = generation
        }
        guard slots.count == table.tasks.count,
              Set(table.tasks.map(\.id)) == Set(slots.keys) else { throw invalid }
        // All addresses come from the validated FTM1 region, never from a counter.
        let addresses = table.tasks.flatMap { task -> [UInt32] in
            let low = task.id + words[3]
            return [low, low + 4]
        }
        let data = try read(addresses)
        guard data.count == addresses.count else { throw invalid }
        func join(_ low: UInt32, _ high: UInt32) -> UInt64 {
            UInt64(low) | (UInt64(high) << 32)
        }
        let total = join(words[5], words[6])
        var remaining = total
        var counters: [Counter] = []
        for (i, task) in table.tasks.enumerated() {
            let value = join(data[2*i], data[2*i+1])
            guard value <= remaining, let generation = slots[task.id] else { throw invalid }
            remaining -= value
            counters.append(Counter(task: task, generation: generation, value: value))
        }
        return Self(session: session, hz: words[2], tick: words[7], total: total,
                    loggerWork: work, idle: words[4], counters: counters)
    }

    /// A deleted task is absent at the second boundary. Keep its time in the
    /// denominator, and never attribute it to another task which reused the TCB.
    public func report(since start: Self? = nil) throws -> RTOSRuntimeReport {
        let invalid = LabFailure("统计起点已失效，请切回启动累计或重新设定起点。")
        if let start {
            guard start.session == session, start.hz == hz, start.idle == idle,
                  start.total <= total else { throw invalid }
        }
        let duration = total - (start?.total ?? 0)
        var unassigned = duration
        var rows: [RTOSRuntimeReport.Row] = []
        for item in counters {
            let before = start?.counters.first {
                $0.task.id == item.task.id && $0.generation == item.generation
            }?.value ?? 0
            guard before <= item.value, item.value - before <= unassigned else { throw invalid }
            let elapsed = item.value - before
            unassigned -= elapsed
            rows.append(.init(task: item.task, generation: item.generation,
                              count: elapsed, isIdle: item.task.id == idle))
        }
        rows.sort { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
        return RTOSRuntimeReport(rows: rows, hz: hz, fromTick: start?.tick, tick: tick,
                                 start: start?.total ?? 0, end: total, unassigned: unassigned)
    }
}

public struct RTOSRuntimeReport: Sendable {
    public struct Row: Identifiable, Sendable {
        public var id: UInt32 { task.id }
        public let task: RTOSTask
        public let generation: UInt32
        public let count: UInt64
        public let isIdle: Bool
    }
    public let rows: [Row]
    public let hz: UInt32
    public let fromTick: UInt32?
    public let tick: UInt32
    public let start: UInt64
    public let end: UInt64
    public let unassigned: UInt64
    public var duration: UInt64 { end - start }
    public var idle: UInt64? { rows.first(where: \.isIdle)?.count }
    public var busy: UInt64? { idle.map { duration - $0 } }
    public func milliseconds(_ count: UInt64) -> Double { Double(count) * 1000 / Double(hz) }
    public func fraction(_ count: UInt64) -> Double? {
        duration == 0 ? nil : Double(count) / Double(duration)
    }

    public func csv() -> String {
        var lines = ["mode,from_tick,to_tick,start_count,end_count,hz,kind,tcb,generation,name,run_count,run_ms,percent"]
        let common = [fromTick == nil ? "startup" : "interval", fromTick.map { String($0) } ?? "",
                      String(tick), String(start), String(end), String(hz)]
        let locale = Locale(identifier: "en_US_POSIX")
        func append(_ kind: String, _ count: UInt64, row: Row? = nil) {
            let ms = String(format: "%.6f", locale: locale, milliseconds(count))
            let share = fraction(count).map { String(format: "%.6f", locale: locale, $0 * 100) } ?? ""
            let fields = [kind, row.map { hex($0.id) } ?? "", row.map { String($0.generation) } ?? "",
                          row.map { RTOSSnapshot.quoted($0.task.name) } ?? "", String(count), ms, share]
            lines.append((common + fields).joined(separator: ","))
        }
        for row in rows { append(row.isIdle ? "idle" : "task", row.count, row: row) }
        if unassigned > 0 { append("unassigned", unassigned) }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

extension RTOSRuntime {
    package static var renderingFixture: Self {
        let tasks = RTOSTaskTable.renderingFixture.tasks
        let sample: [UInt64] = [21000, 250, 32000, 46750]
        let counters = tasks.enumerated().map { index, task in
            Counter(task: task, generation: UInt32(index + 1), value: sample[index])
        }
        return Self(session: UUID(), hz: 1_000_000, tick: 101, total: 100_000,
                    loggerWork: 4, idle: tasks[3].id, counters: counters)
    }
}
