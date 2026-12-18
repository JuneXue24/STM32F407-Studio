import Foundation

/// Ordered by capture, not target Tick (which can repeat or wrap).
public struct RTOSHistory: Sendable, Encodable {
    public struct Entry: Identifiable, Sendable, Encodable {
        public let id: UInt64
        public let report: RTOSDiagnosis
        public var label: String {
            "#\(id) · Tick \(report.tick.map { String($0) } ?? "—")"
        }
    }

    public static let limit = 32
    public let format = "STM32F407-Studio/rtos-diagnosis/1"
    public private(set) var entries: [Entry] = []
    public private(set) var discarded: UInt64 = 0

    mutating func record(_ report: RTOSDiagnosis) {
        guard !report.rows.isEmpty || report.heap != nil, entries.last?.report != report else { return }
        if entries.count == Self.limit {
            entries.removeFirst()
            discarded += 1
        }
        entries.append(Entry(id: discarded + UInt64(entries.count) + 1, report: report))
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public struct Change: Identifiable, Sendable {
        public let id: UInt32
        public let name: String
        public let before: String
        public let after: String
    }

    public struct Difference: Sendable {
        public let changes: [Change]
        public let freeDelta: Int?
        public let largestDelta: Int?
        public let cycleDelta: Int
        public let elapsed: UInt32?
    }

    public static func compare(_ old: RTOSDiagnosis, _ new: RTOSDiagnosis) -> Difference {
        typealias Edge = RTOSDiagnosis.Edge
        func summary(_ e: Edge?) -> String {
            guard let e else { return "快照中未见" }
            var pieces = ["P\(e.task.priority)",e.task.state.rawValue,e.reason]
            if !e.resource.isEmpty { pieces.append(e.resource) }
            if let address = e.address { pieces.append(hex(address)) }
            if let owner = e.owner { pieces.append("持有者 \(owner.name) \(hex(owner.id))") }
            if let wake = e.task.wake { pieces.append("到期 \(wake)") }
            return pieces.joined(separator: " · ")
        }
        func index(_ report: RTOSDiagnosis) -> [UInt32:Edge] {
            Dictionary(report.rows.map { ($0.id,$0) },uniquingKeysWith: { first,_ in first })
        }
        let left = index(old), right = index(new)
        var changes: [Change] = []
        for key in Set(left.keys).union(right.keys).sorted() {
            let a = left[key], b = right[key]
            let before = summary(a), after = summary(b)
            let name = b?.task.name ?? a?.task.name ?? hex(key)
            if let a, let b, a.task.name != b.task.name {
                changes.append(Change(id: key,name: "地址复用或更名",before: a.task.name+" · "+before,
                                      after: b.task.name+" · "+after))
            } else if before != after {
                changes.append(Change(id: key,name: name,before: before,after: after))
            }
        }
        var free: Int?, largest: Int?
        if let a = old.heap, let b = new.heap, a.capacity == b.capacity {
            free = b.free-a.free
            largest = b.largest-a.largest
        }
        let elapsed = old.tick.flatMap { start in new.tick.map { $0 &- start } }
        return Difference(changes: changes,freeDelta: free,largestDelta: largest,
                          cycleDelta: new.cycles.count-old.cycles.count,elapsed: elapsed)
    }
}

extension RTOSHistory {
    package static var renderingFixture: Self {
        var history = Self()
        let current = RTOSDiagnosis.renderingFixture
        history.record(RTOSDiagnosis(table: .renderingFixture,sync: nil,queues: nil,issues: [],
                                     heap: current.heap,heapError: nil,experiment: nil,tick: 3))
        history.record(current)
        return history
    }
}
