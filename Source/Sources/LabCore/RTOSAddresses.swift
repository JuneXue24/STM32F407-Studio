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
    public let sampleWindow: RTOSProbeWindow?
    public var observed: Int { rows.filter { $0.hits > 0 }.count }

    init(current: UInt32, tick: UInt32?, count: UInt32?, probe: RTOSProbe?) {
        self.tick = tick
        kernelCount = count
        sampleTick = probe?.tick
        sampleWindow = probe?.window
        let window = probe?.window ?? .standard
        let points = probe?.samples ?? []
        sampleCount = points.count
        let indices = Dictionary(grouping: points.indices, by: { points[$0] })
        let others = indices.keys.filter { $0 != current }.sorted()
        rows = ([current] + others).map { tcb in
            let positions = indices[tcb] ?? []
            return Row(id: tcb, current: tcb == current, hits: positions.count,
                       firstUS: positions.first.map { window.offsetUS(at: $0) },
                       lastUS: positions.last.map { window.offsetUS(at: $0) })
        }
    }

    public func csv() -> String {
        var lines = ["snapshot_tick,kernel_count,tcb,is_current,sample_end_tick,total_points,hits,first_us,last_us"]
        let snapshot = tick.map { String($0) } ?? ""
        let count = kernelCount.map { String($0) } ?? ""
        let sampled = sampleTick.map { String($0) } ?? ""
        for row in rows {
            let first = row.firstUS.map { String($0) } ?? ""
            let last = row.lastUS.map { String($0) } ?? ""
            let fields: [String] = [
                snapshot, count, hex(row.id), row.current ? "1" : "0",
                sampled, String(sampleCount), String(row.hits), first, last
            ]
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
