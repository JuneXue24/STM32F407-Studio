import Foundation

/// Each preset bounds the monitor round trips independently of the time span.
public enum RTOSProbeWindow: Int, CaseIterable, Sendable {
    case detail = 4, standard = 20, medium = 200, long = 2000

    public static let points = 80
    public var binUS: Int { rawValue * 1000 / Self.points }
    public var staggered: Bool { self == .medium || self == .long }
    public var cadence: String {
        staggered ? "每 \(binUS) µs 段内错开取样" : "每 \(binUS) µs 取样"
    }

    // One observation in each bin, indexed from zero. 29 is coprime to 80:
    // visit all phases once, ending exactly at the requested duration.
    public func offsetUS(at index: Int) -> Int {
        precondition((0..<Self.points).contains(index))
        let end = (index + 1) * binUS
        guard staggered else { return end }
        let phase = ((index + 1) * 29) % Self.points
        return end - phase * binUS / Self.points
    }

    public var title: String { self == .long ? "2 s" : "\(rawValue) ms" }
}

/// Compare only complete, consecutive captures from one LabSession. A row is
/// keyed by address, not by name or by an assumed persistent task identity.
public struct RTOSProbeComparison: Sendable {
    public struct Row: Identifiable, Sendable {
        public let id: UInt32
        public let before: Int
        public let after: Int
        public let changedName: Bool
        public var difference: Double {
            100 * Double(after - before) / Double(RTOSProbeWindow.points)
        }
    }

    public let previous: RTOSProbe
    public let latest: RTOSProbe
    public let rows: [Row]

    package init?(_ previous: RTOSProbe?, _ latest: RTOSProbe) {
        guard let previous, previous.window == latest.window,
              previous.samples.count == RTOSProbeWindow.points,
              latest.samples.count == RTOSProbeWindow.points else { return nil }
        self.previous = previous
        self.latest = latest
        let a = Dictionary(grouping: previous.samples, by: { $0 })
        let b = Dictionary(grouping: latest.samples, by: { $0 })
        let addresses = Set(a.keys).union(b.keys).sorted()
        rows = addresses.map { address in
            let old = previous.names[address]
            let new = latest.names[address]
            return Row(id: address, before: a[address]?.count ?? 0, after: b[address]?.count ?? 0,
                       changedName: old != nil && new != nil && old != new)
        }
    }

    public func csv() -> String {
        var lines = ["tcb,previous_name,latest_name,previous_end_tick,latest_end_tick,bin_us,points,previous_hits,latest_hits,delta_pp,name_changed"]
        let t1 = previous.tick.map { String($0) } ?? ""
        let t2 = latest.tick.map { String($0) } ?? ""
        for row in rows {
            let old = RTOSSnapshot.quoted(previous.names[row.id] ?? "")
            let new = RTOSSnapshot.quoted(latest.names[row.id] ?? "")
            let fields: [String] = [
                hex(row.id), old, new, t1, t2, String(latest.window.binUS),
                String(latest.samples.count), String(row.before), String(row.after),
                String(row.difference), row.changedName ? "1" : "0"
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}
