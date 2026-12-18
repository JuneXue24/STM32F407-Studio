import Foundation

/// A sampled address is not proof that a task still exists. A later snapshot
/// may refer to a reused TCB, so we never promote these rows to an RTOSTaskTable.
public struct RTOSAddresses: Sendable {
    public struct Row: Sendable, Identifiable {
        public let id: UInt32
        public let current: Bool
        public let hits: Int
        public let firstUS: Int?
        public let lastUS: Int?
    }

    public let rows: [Row]
    public let tick: UInt32?
    public let kernelCount: UInt32?
    public let sampleTick: UInt32?
    public let sampleCount: Int
    public var observed: Int { rows.filter { $0.hits > 0 }.count }

    init(current: UInt32, tick: UInt32?, count: UInt32?, probe: RTOSProbe?) {
        self.tick = tick
        kernelCount = count
        sampleTick = probe?.tick
        let points = probe?.samples ?? []
        sampleCount = points.count
        let indices = Dictionary(grouping: points.indices, by: { points[$0] })
        let others = indices.keys.filter { $0 != current }.sorted()
        rows = ([current] + others).map { tcb in
            let positions = indices[tcb] ?? []
            return Row(id: tcb, current: tcb == current, hits: positions.count,
                       firstUS: positions.first.map { ($0 + 1) * RTOSProbe.intervalUS },
                       lastUS: positions.last.map { ($0 + 1) * RTOSProbe.intervalUS })
        }
    }

    public func csv() -> String {
        var lines = ["snapshot_tick,kernel_count,tcb,is_current,sample_end_tick,total_points,hits,first_us,last_us"]
        for row in rows {
            let fields = [tick.map { String($0) } ?? "", kernelCount.map { String($0) } ?? "",
                          hex(row.id), row.current ? "1" : "0", sampleTick.map { String($0) } ?? "",
                          String(sampleCount), String(row.hits), row.firstUS.map { String($0) } ?? "",
                          row.lastUS.map { String($0) } ?? ""]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    package static func renderingFixture(sampled: Bool) -> Self {
        Self(current: 0x20001238,tick: 3375,count: 3,probe: sampled ? .renderingFixture : nil)
    }
}

extension RTOSSnapshot {
    public var addresses: RTOSAddresses? {
        guard automatic, table == nil, let current else { return nil }
        return RTOSAddresses(current: current,tick: tick,count: taskCount,probe: probe)
    }
}
