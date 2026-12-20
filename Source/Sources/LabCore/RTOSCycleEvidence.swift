import Foundation

extension RTOSDiagnosis {
    public enum Evidence: Equatable, Sendable {
        case incomplete, timed, observed, persistent(UInt32)

        public var title: String {
            switch self {
            case .incomplete: return "循环等待 · 采集不完整，无法判断持续性"
            case .timed: return "循环等待 · 存在超时退出条件"
            case .observed: return "发现循环等待 · 推进仿真后再次采样"
            case .persistent(let ticks): return "疑似死锁 · 相隔 \(ticks) Tick 的两次采样中等待环未变"
            }
        }
    }

    // 只比较紧邻的两次完整快照。重复暂停、时间倒退和跨会话记录不能作为持续等待的证据。
    private func prior(_ history: RTOSHistory?) -> (RTOSDiagnosis, UInt32)? {
        guard warnings.isEmpty, let now = tick, let entries = history?.entries,
              entries.last?.report == self, let old = entries.dropLast().last?.report,
              old.warnings.isEmpty, let start = old.tick else { return nil }
        let delta = now &- start
        guard delta > 0, delta <= UInt32.max / 2 else { return nil }
        return (old, delta)
    }

    public func evidence(for cycle: Cycle, history: RTOSHistory?) -> Evidence {
        guard warnings.isEmpty, tick != nil, cycles.contains(cycle),
              cycle.edges.allSatisfy({ $0.address != nil && $0.owner != nil }) else { return .incomplete }
        if cycle.timed { return .timed }
        guard let (old, delta) = prior(history),
              old.cycles.contains(where: { !$0.timed && $0.sameWait(as: cycle) }) else { return .observed }
        return .persistent(delta)
    }

    public func resolvedCycles(history: RTOSHistory?) -> [Cycle] {
        guard let (old, _) = prior(history) else { return [] }
        return old.cycles.filter { priorCycle in
            // 任务消失、地址复用、或仍有阻塞却丢失了等待对象时，不能宣称已经解锁。
            let current = priorCycle.edges.compactMap { edge in
                rows.first { $0.id == edge.id && $0.task.name == edge.task.name }
            }
            return current.count == priorCycle.edges.count &&
                current.allSatisfy { row in !cycles.contains { $0.edges.contains { $0.id == row.id } } } &&
                current.contains { row in
                    row.task.state != .blocked || row.reason == "等待任务通知" ||
                        (row.address != nil && !priorCycle.edges.contains { $0.id == row.id && $0.address == row.address })
                }
        }
    }
}

extension RTOSDiagnosis.Cycle {
    // 以 TCB、任务名、锁地址及持有者匹配，允许遍历起点变化，排除同名锁或任务复用。
    fileprivate func sameWait(as other: Self) -> Bool {
        edges.count == other.edges.count && edges.allSatisfy { a in
            other.edges.contains { b in
                a.id == b.id && a.task.name == b.task.name && a.address == b.address &&
                    a.resource == b.resource && a.owner?.id == b.owner?.id &&
                    a.task.priority == b.task.priority
            }
        }
    }
}
