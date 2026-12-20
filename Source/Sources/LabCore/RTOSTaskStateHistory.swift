import Foundation

/// 暂停快照保留观测点，不补齐两次暂停之间的状态。切入记录来自独立的固件环形缓冲。
public struct RTOSTaskStateHistory: Sendable {
    public struct Point: Sendable, Identifiable {
        public let id: UInt64
        public let tick: UInt32?
        public let tasks: [RTOSTask]
        public let generations: [UInt32: UInt32]
        public let complete: Bool
    }

    public private(set) var points: [Point] = []
    public private(set) var dropped = 0

    mutating func observe(pause: UInt64, tick: UInt32?, table: RTOSTaskTable?, generations: [UInt32: UInt32]) {
        let tasks = table?.tasks ?? []
        let complete = table?.kernelCount.map { Int($0) == tasks.count } ?? false
        let point = Point(id: pause, tick: tick, tasks: tasks, generations: generations, complete: complete)
        if points.last?.id == pause {
            points[points.count - 1] = point
            return
        }
        if points.count == 32 { points.removeFirst(); dropped += 1 }
        points.append(point)
    }

    public func change(at point: Point, task: RTOSTask) -> String? {
        guard let index = points.firstIndex(where: { $0.id == point.id }), index > 0 else { return nil }
        let before = points[index - 1]
        guard let old = before.tasks.first(where: { $0.tcb == task.tcb }),
              let prior = before.generations[task.tcb], let current = point.generations[task.tcb] else { return nil }
        guard prior == current else { return "地址复用 · 新代次" }
        guard old.state != task.state else { return nil }
        return "上次观测为 " + old.state.rawValue
    }

    /// 只报告已确认代次退出完整目录。不能把消失时刻当成内核执行删除的精确 Tick。
    public func departed(at point: Point) -> [RTOSTask] {
        guard point.complete, let index = points.firstIndex(where: { $0.id == point.id }), index > 0 else { return [] }
        let before = points[index - 1]
        return before.tasks.filter { task in
            guard let previous = before.generations[task.tcb] else { return false }
            if let generation = point.generations[task.tcb] { return generation != previous }
            return !point.tasks.contains(where: { $0.tcb == task.tcb })
        }
    }
}

public extension RTOSSnapshot {
    /// 同 Tick 的多条切入使用固件序号保持顺序，筛选后不重算区间。
    func switches(for address: UInt32?) -> [RTOSSwitch] {
        guard let address else { return events }
        return events.filter { $0.tcb == address }
    }

    func tickOffset(of event: RTOSSwitch) -> UInt64 {
        events.prefix { $0.id < event.id }.reduce(0) { $0 + UInt64($1.elapsed ?? 0) }
    }
}
