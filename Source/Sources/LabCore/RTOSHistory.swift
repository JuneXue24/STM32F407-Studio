import Foundation

/// Ordered by capture, not target Tick (which can repeat or wrap).
public struct RTOSHistory: Sendable, Encodable {
    public struct Entry: Identifiable, Sendable, Codable {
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

extension RTOSHistory {
    // Keep decoding separate from the live session. Do not trust indices, cycle
    // paths, totals or memory bounds supplied by a previously exported file.
    private struct Archive: Decodable {
        let format: String
        let entries: [Entry]
        let discarded: UInt64
    }
    private static let maxFileBytes = 48 * 1024 * 1024
    private static let invalid = LabFailure("文件不是有效的 FreeRTOS 诊断历史，或快照字段不一致。")

    public static func open(_ url: URL) throws -> Self {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, (1...maxFileBytes).contains(size)
        else { throw LabFailure("请选择不超过 48 MB 的诊断历史 JSON 文件。") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: maxFileBytes+1), data.count == size else { throw invalid }
        return try restore(data)
    }

    public static func restore(_ data: Data) throws -> Self {
        var history = Self()
        guard data.count <= maxFileBytes, let archive = try? JSONDecoder().decode(Archive.self,from: data),
              archive.format == history.format, (1...limit).contains(archive.entries.count),
              archive.discarded <= UInt64.max - UInt64(limit) else { throw invalid }
        var previous = archive.discarded
        for entry in archive.entries {
            previous += 1
            guard entry.id == previous else { throw invalid }
            try validate(entry.report)
        }
        history.entries = archive.entries
        history.discarded = archive.discarded
        return history
    }

    private static func validate(_ r: RTOSDiagnosis) throws {
        let tasks = r.rows.map(\.task)
        guard tasks.count <= 16, Set(tasks.map(\.id)).count == tasks.count,
              !tasks.isEmpty || r.heap != nil, r.warnings.count <= 64,
              r.cycles.count <= tasks.count, r.warnings.allSatisfy({ $0.utf8.count <= 8192 }),
              (r.heapError?.utf8.count ?? 0) <= 8192, (r.experiment?.mode ?? 0) <= 2 else { throw invalid }
        if let experiment = r.experiment {
            if let state = experiment.cycleState, state > 15 { throw invalid }
            if let probes = experiment.allocationProbes, probes != 0 && !(4...7).contains(probes) { throw invalid }
        }
        for row in r.rows {
            guard DebugWatch.valid(row.id), row.task.priority < 256,
                  [row.task.name,row.task.detail,row.reason,row.resource].allSatisfy({ $0.utf8.count <= 4096 }),
                  row.address.map({ DebugWatch.valid($0) }) ?? true else { throw invalid }
            if let owner = row.owner {
                guard tasks.contains(owner),row.address != nil,row.task.state == .blocked else { throw invalid }
            }
        }
        guard RTOSDiagnosis.findCycles(r.rows) == r.cycles else { throw invalid }
        if let heap = r.heap {
            guard let first = heap.blocks.first, first.id % 8 == 0,
                  FlashComparison.validBuffer(first.id,count: heap.capacity),
                  (0...heap.capacity).contains(heap.free), (0...heap.free).contains(heap.minimumFree),
                  heap.blocks.count <= heap.capacity/16 else { throw invalid }
            var offset = 0, free = 0, lastFree = false
            for b in heap.blocks {
                guard b.id == first.id+UInt32(offset), b.size >= 16, b.size % 8 == 0,
                      b.size <= heap.capacity-offset, !(lastFree && b.free) else { throw invalid }
                offset += b.size
                if b.free { free += b.size }
                lastFree = b.free
            }
            guard free == heap.free, offset == heap.capacity else { throw invalid }
        }
    }
}
