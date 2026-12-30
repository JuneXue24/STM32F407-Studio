import Foundation
import LabCore

/// All matches are source indices. A closed range includes every switch on either boundary.
struct SmartLockSwitchFilter: Equatable {
    static let tasks = ["Start", "First", "Second", "IDLE"]
    var task = ""
    var start = ""
    var end = ""

    static func tick(_ text: String) -> Int? {
        guard let tick = Int(text), (0...740).contains(tick), String(tick) == text else { return nil }
        return tick
    }

    var range: ClosedRange<Int>? {
        guard let lower = Self.tick(start.isEmpty ? "0" : start),
              let upper = Self.tick(end.isEmpty ? "740" : end), lower <= upper else { return nil }
        return lower...upper
    }

    func matches(_ row: SmartLockRTOSImport.Switch) -> Bool {
        (task.isEmpty || row.task == task) && range?.contains(row.tick) == true
    }

    func indices(in rows: [SmartLockRTOSImport.Switch]) -> [Int] {
        guard let range else { return [] }
        return rows.indices.filter { range.contains(rows[$0].tick) && (task.isEmpty || rows[$0].task == task) }
    }
}

/// Enter a scenario and select its source row in a single view-state update.
struct SmartLockScheduleCursor {
    struct Mark: Equatable {
        let group: Int
        let row: Int
        let mode: String
        let tick: Int
        let task: String

        var label: String { "\(mode) #\(row + 1) · \(task) · \(tick) tick" }
    }

    var a: Mark?
    var b: Mark?

    func mark(_ groups: [SmartLockRTOSImport.Scenario], row: Int) -> Mark? {
        guard groups.indices.contains(selected), groups[selected].rows.indices.contains(row) else { return nil }
        let entry = groups[selected].rows[row]
        return Mark(group: selected, row: row, mode: groups[selected].mode, tick: entry.tick, task: entry.task)
    }

    mutating func jump(_ groups: [SmartLockRTOSImport.Scenario], to mark: Mark) {
        guard groups.indices.contains(mark.group), groups[mark.group].mode == mark.mode,
              groups[mark.group].rows.indices.contains(mark.row) else { return }
        let row = groups[mark.group].rows[mark.row]
        guard row.tick == mark.tick, row.task == mark.task else { return }
        show(groups, group: mark.group, row: mark.row)
    }

    var selected = 0
    var index = 0
    var query = ""
    var compare = false
    var differenceIndex = 0
    var differenceQuery = ""
    var filter = SmartLockSwitchFilter()
    private(set) var excludedModes: Set<String> = []

    func comparisonIndices(_ groups: [SmartLockRTOSImport.Scenario]) -> [Int] {
        groups.indices.filter { !excludedModes.contains(groups[$0].mode) }
    }

    mutating func include(_ mode: String, enabled: Bool, in groups: [SmartLockRTOSImport.Scenario]) {
        guard groups.contains(where: { $0.mode == mode }) else { return }
        if enabled {
            guard excludedModes.remove(mode) != nil else { return }
        } else {
            guard comparisonIndices(groups).count > 2, excludedModes.insert(mode).inserted else { return }
        }
        differenceIndex = 0
        differenceQuery = ""
    }

    mutating func includeAll() {
        excludedModes.removeAll()
        differenceIndex = 0
        differenceQuery = ""
    }

    mutating func selectScenario(_ groups: [SmartLockRTOSImport.Scenario], at source: Int) {
        guard groups.indices.contains(source) else { return }
        selected = source
        index = filter.indices(in: groups[source].rows).first ?? 0
        query = ""
    }

    mutating func show(_ groups: [SmartLockRTOSImport.Scenario], group: Int, row: Int) {
        guard groups.indices.contains(group), groups[group].rows.indices.contains(row) else { return }
        if !filter.matches(groups[group].rows[row]) { filter = SmartLockSwitchFilter() }
        selected = group
        index = row
        query = String(groups[group].rows[row].tick)
        compare = false
    }
}

/// Local teaching exports only. Never mix an imported trace with the current bench session.
struct SmartLockRTOSImport {
    struct Switch: Equatable {
        let tick: Int
        let task: String
        let priority: Int
    }

    struct Scenario: Equatable {
        let mode: String
        var rows: [Switch] = []

        /// The first row at or after this tick, including the first of any simultaneous switches.
        func locate(_ text: String) -> Int? {
            guard let tick = SmartLockSwitchFilter.tick(text) else { return nil }
            return rows.firstIndex { $0.tick >= tick }
        }

        func firstTick(_ task: String) -> String {
            guard let row = rows.first(where: { $0.task == task }) else { return "未切入" }
            return String(row.tick)
        }
    }

    enum Kind: String, CaseIterable {
        case schedule = "任务切入"
        case sync = "同步"
        case stack = "栈"
    }

    enum Trace: Equatable {
        case schedule([Scenario])
        case sync([SyncPoint])
        case stack([StackPoint])

        var kind: Kind {
            switch self {
            case .schedule: .schedule
            case .sync: .sync
            case .stack: .stack
            }
        }
    }

    enum Source: String {
        case example = "内置示例"
        case file = "单份文件"
        case batch = "多份文件"
        case folder = "教学目录"
    }

    struct Document: Identifiable {
        let id = UUID()
        let source: Source
        let batch: Int
        let name: String
        let trace: Trace
        var bookmarks: [Bookmark] = []
    }

    // Per-document state survives a tab or window change, never replacement of its source.
    enum SyncIssue: String, CaseIterable {
        case priority = "优先级"
        case peer = "对端状态"
        case value = "事件值"
        case wait = "等待间隔"
    }

    struct SyncMarks: Equatable {
        var a: Int?
        var b: Int?

        var label: String {
            let start = a.map { "#\($0 + 1)" } ?? "—"
            let end = b.map { "#\($0 + 1)" } ?? "—"
            return "A \(start) · B \(end)"
        }

        mutating func exchange() {
            (a, b) = (b, a)
        }
    }

    struct SyncCursor {
        var showExpectations = false
        var task = ""
        var reason: SyncIssue?
        var issuesOnly = false
        var span: WaitSpan?
        var current: Int?
        var marks = SyncMarks()
    }

    struct StackCursor {
        var reference = 0
        var focus = 0
        var bytes = false
        var compareDepth = false
    }

    var scheduleCursor = SmartLockScheduleCursor()
    var syncCursor = SyncCursor()
    var stackCursor = StackCursor()

    mutating func resetView(_ kind: Kind) {
        switch kind {
        case .schedule: scheduleCursor = SmartLockScheduleCursor()
        case .sync: syncCursor = SyncCursor()
        case .stack: stackCursor = StackCursor()
        }
    }

    private struct Snapshot {
        let id = UUID()
        let kinds: [Kind]
        let documents: [Kind: Document]
        let selection: Kind
        let schedule: SmartLockScheduleCursor
        let sync: SyncCursor
        let stack: StackCursor
    }

    private var previous: Snapshot?
    private var following: Snapshot?
    var undoKinds: [Kind] { previous?.kinds ?? [] }
    var redoKinds: [Kind] { following?.kinds ?? [] }

    struct HistoryPreview: Identifiable {
        struct Change: Identifiable {
            let id: Kind
            let current: Document?
            let target: Document?
        }
        let id: UUID
        let undo: Bool
        let selection: Kind?
        let changes: [Change]

        var action: String { undo ? "撤销" : "重做" }
    }

    var historyPreview: HistoryPreview? {
        guard let target = previous ?? following else { return nil }
        let changes = target.kinds.map { kind in
            HistoryPreview.Change(id: kind, current: documents[kind], target: target.documents[kind])
        }
        return HistoryPreview(id: target.id, undo: previous != nil,
                              selection: target.documents[target.selection] == nil ? nil : target.selection,
                              changes: changes)
    }

    private func snapshot(_ kinds: [Kind]) -> Snapshot {
        Snapshot(kinds: kinds, documents: documents, selection: selection,
                 schedule: scheduleCursor, sync: syncCursor, stack: stackCursor)
    }

    private mutating func checkpoint(_ kinds: [Kind]) {
        previous = snapshot(kinds)
        following = nil
    }

    private mutating func restore(_ state: Snapshot) {
        for kind in state.kinds {
            documents[kind] = state.documents[kind]
            switch kind {
            case .schedule: scheduleCursor = state.schedule
            case .sync: syncCursor = state.sync
            case .stack: stackCursor = state.stack
            }
        }
        selection = state.selection
        discardObsoleteViews()
        revision += 1
        notice = ""
    }

    mutating func undoLoad() {
        guard let previous else { return }
        following = snapshot(previous.kinds)
        restore(previous)
        self.previous = nil
    }

    mutating func redoLoad() {
        guard let following else { return }
        previous = snapshot(following.kinds)
        restore(following)
        self.following = nil
    }

    mutating func forgetHistory() {
        previous = nil
        following = nil
    }

    private var documents: [Kind: Document] = [:]
    private var backViews: [Visit] = []
    private var forwardViews: [Visit] = []
    private(set) var selection = Kind.schedule
    private(set) var notice = ""
    private(set) var revision = 0
    var kinds: [Kind] { Kind.allCases.filter { documents[$0] != nil } }
    var entries: [Document] { kinds.compactMap { documents[$0] } }
    var mixedBatches: Bool { Set(entries.map(\.batch)).count > 1 }
    var trace: Trace? { documents[selection]?.trace }
    var filename: String? { documents[selection]?.name }

    mutating func select(_ kind: Kind) {
        guard documents[kind] != nil else { return }
        selection = kind
    }

    mutating func dismissNotice() { notice = "" }

    mutating func removeCurrent() {
        guard documents[selection] != nil else { return }
        checkpoint([selection])
        documents.removeValue(forKey: selection)
        resetView(selection)
        selection = kinds.first ?? .schedule
        discardObsoleteViews()
        revision += 1
        notice = ""
    }

    static let scheduleExample = """
    mode,sequence,tick_5000hz,task,priority
    normal,1,0,Start,3
    normal,2,4,First,2
    normal,3,4,Second,1
    normal,4,5,IDLE,0
    silent,1,0,Start,3
    silent,2,740,IDLE,0
    """

    static let syntheticSync = """
        sequence,tick_5000hz,task,priority,peer,event,value
        1,0,Consume,3,ready,wait_queue,0
        2,0,Produce,1,blocked,mutex_owned,0
        3,0,Consume,3,ready,received,42
        4,0,Produce,3,blocked,priority_inherited,0
        5,2,Consume,3,ready,mutex_acquired,0
        6,2,Produce,1,blocked,priority_restored,0
        7,2,Consume,3,ready,event_received,4
        8,2,Produce,1,blocked,event_cleared,0
        9,2,Consume,3,ready,semaphore_taken,0
        10,2,Produce,1,blocked,queue_empty,0
        11,7,Consume,3,suspended,receive_timeout,5
        """

    static let syntheticStack = """
        sequence,depth,capacity_words,local_words,psp_free_words,min_free_words
        1,0,384,24,350,332
        2,1,384,24,320,302
        3,2,384,24,290,272
        4,3,384,24,260,242
        5,2,384,24,290,242
        6,1,384,24,320,242
        7,0,384,24,350,242
        """

    enum Example: String, CaseIterable {
        case schedule = "同节拍切入"
        case sync = "同步 · 正常"
        case deviations = "同步 · 三处偏差"
        case stack = "栈余量 · 嵌套调用"

        var kind: Kind {
            switch self {
            case .schedule: .schedule
            case .sync, .deviations: .sync
            case .stack: .stack
            }
        }

        var csv: String {
            switch self {
            case .schedule: scheduleExample
            case .sync: syntheticSync
            case .stack: syntheticStack
            case .deviations:
                syntheticSync
                    .replacingOccurrences(of: "Produce,3,blocked,priority_inherited", with: "Produce,1,blocked,priority_inherited")
                    .replacingOccurrences(of: "event_received,4", with: "event_received,0")
                    .replacingOccurrences(of: "11,7,Consume", with: "11,6,Consume")
            }
        }
    }

    mutating func loadExample(_ example: Example) {
        guard documents[example.kind] == nil else { return }
        do {
            let trace = try Self.decode(Data(example.csv.utf8))
            guard trace.kind == example.kind else { throw LabFailure("示例类型错误") }
            let document = Document(source: .example, batch: revision + 1,
                                    name: "合成示例 · " + example.rawValue, trace: trace)
            commit([example.kind: document], selecting: example.kind)
        } catch {
            notice = "内置教学示例无法读取。"
        }
    }

    mutating func load(_ url: URL) { load([url]) }

    /// Validate the entire selection before replacing any of the three independent documents.
    mutating func load(_ urls: [URL]) {
        guard let preview = previewFiles(urls) else { return }
        apply(preview, including: Set(preview.order))
    }

    mutating func previewFiles(_ urls: [URL]) -> BatchPreview? {
        guard !urls.isEmpty else { return nil }
        do {
            let result = try BatchPreview(urls: urls, baseRevision: revision)
            notice = ""
            return result
        } catch {
            notice = error.localizedDescription + (documents.isEmpty ? "" : " 已保留原有记录。")
            return nil
        }
    }

    private mutating func commit(_ incoming: [Kind: Document], selecting first: Kind) {
        checkpoint(Kind.allCases.filter { incoming[$0] != nil })
        for kind in incoming.keys { resetView(kind) }
        documents.merge(incoming) { _, new in new }
        selection = first
        discardObsoleteViews()
        revision += 1
        notice = ""
    }

    private static func read(_ url: URL) throws -> Trace {
        let invalid = LabFailure("请选择本地普通 CSV 文件，最大 256 KiB。")
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              url.pathExtension.lowercased() == "csv" else { throw invalid }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              (1...limit).contains(size) else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count == size else { throw invalid }
        return try decode(data)
    }

    private static let limit = 256 * 1024

    static func decode(_ data: Data) throws -> Trace {
        let invalid = LabFailure("需要教学脚本导出的完整 UTF-8 CSV。")
        guard data.count <= limit, var text = String(data: data, encoding: .utf8) else { throw invalid }
        if text.first == "\u{feff}" { text.removeFirst() }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        guard (2...4737).contains(lines.count) else { throw invalid }
        let header = lines.removeFirst()
        let rows = lines.map { $0.components(separatedBy: ",") }
        switch header {
        case "mode,sequence,tick_5000hz,task,priority":
            return .schedule(try schedule(rows))
        case "sequence,tick_5000hz,task,priority,peer,event,value":
            return .sync(try sync(rows))
        case "sequence,depth,capacity_words,local_words,psp_free_words,min_free_words":
            return .stack(try stack(rows))
        default: throw invalid
        }
    }

    private static func number(_ field: String, max: Int) -> Int? {
        guard let value = Int(field), (0...max).contains(value), String(value) == field else { return nil }
        return value
    }

    private static func schedule(_ rows: [[String]]) throws -> [Scenario] {
        let priorities = ["Start": 3, "First": 2, "Second": 1, "IDLE": 0]
        var groups: [Scenario] = []
        for (index, f) in rows.enumerated() {
            let invalid = LabFailure("第 \(index + 2) 行的场景、切入序号、节拍或优先级无效。")
            guard f.count == 5, ["normal", "inverted", "silent", "stuck"].contains(f[0]),
                  let tick = number(f[2], max: 740), let priority = priorities[f[3]],
                  f[4] == String(priority) else { throw invalid }
            if groups.last?.mode != f[0] {
                guard !groups.contains(where: { $0.mode == f[0] }) else { throw invalid }
                groups.append(Scenario(mode: f[0]))
            }
            let i = groups.count - 1
            let sequence = groups[i].rows.count + 1
            guard sequence <= 37 * 32, f[1] == String(sequence),
                  tick >= (groups[i].rows.last?.tick ?? 0) else { throw invalid }
            groups[i].rows.append(Switch(tick: tick, task: f[3], priority: priority))
        }
        for group in groups {
            let names = group.rows.map(\.task)
            let invalid = LabFailure("任务切入与教学场景不符，或缺少首尾记录。")
            guard names.first == "Start", names.last == "IDLE" else { throw invalid }
            if group.mode == "normal" || group.mode == "inverted" {
                guard let a = names.firstIndex(of: "First"), let b = names.firstIndex(of: "Second"),
                      a < b else { throw invalid }
            } else if names.contains("First") || names.contains("Second") {
                throw invalid
            }
        }
        return groups
    }
}

extension SmartLockRTOSImport {
    struct SyncPoint: Equatable {
        let tick, priority, value: Int
        let task, peer, event: String
        struct Expectation: Equatable {
            let priority: Int
            let peer: String
            let value: Int
        }

        let expected: Expectation

        struct Finding: Equatable {
            let reason: SyncIssue
            let message: String
        }

        let findings: [Finding]
        var issues: [String] { findings.map(\.message) }
    }

    /// Bounds in the teaching export, not timestamps of RTOS API calls.
    struct WaitSpan: Identifiable {
        let start, end, minimumTicks: Int
        let title: String
        var id: Int { end }

        static let spans = [
            Self(start: 3, end: 4, minimumTicks: 2, title: "互斥量"),
            Self(start: 8, end: 10, minimumTicks: 5, title: "队列")
        ]

        func elapsed(_ points: [SyncPoint]) -> Int? {
            guard points.indices.contains(start), points.indices.contains(end) else { return nil }
            return points[end].tick - points[start].tick
        }
    }

    private static func sync(_ rows: [[String]]) throws -> [SyncPoint] {
        // Only these synthetic event names and tasks are valid. Show deviations in measured fields.
        let plan: [(name: String, label: String, priority: Int, peer: String, value: Int)] = [
            ("wait_queue", "等待队列", 3, "就绪", 0),
            ("mutex_owned", "持有互斥量", 1, "阻塞", 0),
            ("received", "收到字节", 3, "就绪", 42),
            ("priority_inherited", "继承优先级", 3, "阻塞", 0),
            ("mutex_acquired", "取得互斥量", 3, "就绪", 0),
            ("priority_restored", "恢复优先级", 1, "阻塞", 0),
            ("event_received", "收到事件位", 3, "就绪", 4),
            ("event_cleared", "事件位清除", 1, "阻塞", 0),
            ("semaphore_taken", "取得信号量", 3, "就绪", 0),
            ("queue_empty", "队列为空", 1, "阻塞", 0),
            ("receive_timeout", "接收超时", 3, "挂起", 5)
        ]
        let states = ["ready": "就绪", "blocked": "阻塞", "suspended": "挂起"]
        guard rows.count == plan.count else { throw LabFailure("需要完整的 11 个同步观察点。") }
        var points: [SyncPoint] = []
        for (i, f) in rows.enumerated() {
            let expected = plan[i]
            guard f.count == 7, f[0] == String(i + 1), let tick = number(f[1], max: 5000),
                  tick >= (points.last?.tick ?? 0), f[2] == (i.isMultiple(of: 2) ? "Consume" : "Produce"),
                  let priority = number(f[3], max: 4), let peer = states[f[4]],
                  f[5] == expected.name, let value = number(f[6], max: 255) else {
                throw LabFailure("第 \(i + 2) 行同步事件格式或顺序错误。")
            }
            var findings: [SyncPoint.Finding] = []
            if priority != expected.priority {
                findings.append(.init(reason: .priority, message: "优先级应为 \(expected.priority)"))
            }
            if peer != expected.peer {
                findings.append(.init(reason: .peer, message: "对端应为" + expected.peer))
            }
            if value != expected.value {
                findings.append(.init(reason: .value, message: "值应为 \(expected.value)"))
            }
            if let span = WaitSpan.spans.first(where: { $0.end == i }),
               tick - points[span.start].tick < span.minimumTicks {
                findings.append(.init(reason: .wait, message: span.title + "等待不足 \(span.minimumTicks) 节拍"))
            }
            points.append(SyncPoint(tick: tick, priority: priority, value: value,
                                    task: f[2], peer: peer, event: expected.label,
                                    expected: .init(priority: expected.priority, peer: expected.peer,
                                                    value: expected.value), findings: findings))
        }
        return points
    }
}

extension SmartLockRTOSImport {
    struct StackPoint: Equatable {
        let depth, free, minimum: Int
        static let capacity = 384
        static let local = 24
    }

    struct StackPair: Identifiable {
        let start, end: Int
        var id: Int { start }

        /// Match by observed depth. The innermost point has no second sample.
        static func pairs(_ points: [StackPoint]) -> [Self] {
            points.indices.compactMap { i in
                guard let j = points.lastIndex(where: { $0.depth == points[i].depth }), j > i else { return nil }
                return Self(start: i, end: j)
            }
        }
    }

    private static func stack(_ rows: [[String]]) throws -> [StackPoint] {
        let depths = [0, 1, 2, 3, 2, 1, 0]
        guard rows.count == depths.count else { throw LabFailure("需要七个完整的栈观察点。") }
        var points: [StackPoint] = []
        var positions: [Int: Int] = [:]
        for (i, f) in rows.enumerated() {
            let depth = depths[i]
            let invalid = LabFailure("第 \(i + 2) 行的调用深度、PSP 或栈余量不符合教学实验。")
            guard f.count == 6, f[0] == String(i + 1), f[1] == String(depth),
                  f[2] == String(StackPoint.capacity), f[3] == String(StackPoint.local),
                  let free = number(f[4], max: StackPoint.capacity - 1),
                  let minimum = number(f[5], max: free), minimum > 0,
                  minimum <= (points.last?.minimum ?? StackPoint.capacity),
                  (positions[depth] ?? free) == free else { throw invalid }
            if depth > 0 {
                guard let parent = positions[depth - 1], parent - free >= StackPoint.local else { throw invalid }
            }
            positions[depth] = free
            points.append(StackPoint(depth: depth, free: free, minimum: minimum))
        }
        guard points[3].minimum < points[0].minimum else { throw LabFailure("缺少嵌套调用降低最小余量的记录。") }
        return points
    }
}

extension SmartLockRTOSImport {
    /// A preview owns the parsed records. Confirmation never reopens a changed file.
    struct BatchPreview: Identifiable {
        let id = UUID()
        let baseRevision: Int
        let traces: [Kind: Trace]
        let names: [Kind: String]
        let source: Source
        let title: String
        let order: [Kind]

        func name(for kind: Kind) -> String {
            names[kind] ?? kind.exportFilename
        }

        init(urls: [URL], baseRevision: Int) throws {
            guard (1...Kind.allCases.count).contains(urls.count) else {
                throw LabFailure("一次最多选择三份不同类型的 CSV。")
            }
            var result: [Kind: Trace] = [:]
            var filenames: [Kind: String] = [:]
            var kinds: [Kind] = []
            for (index, url) in urls.enumerated() {
                let next: Trace
                do { next = try SmartLockRTOSImport.read(url) }
                catch {
                    let reason = (error as? LabFailure)?.localizedDescription ?? "读取教学跟踪失败。"
                    throw LabFailure("第 \(index + 1) 份 · " + reason)
                }
                guard result[next.kind] == nil else {
                    throw LabFailure("重复选择了“" + next.kind.rawValue + "”记录，每种只选一份。")
                }
                result[next.kind] = next
                filenames[next.kind] = url.lastPathComponent
                kinds.append(next.kind)
            }
            self.traces = result
            self.names = filenames
            self.order = kinds
            self.source = urls.count > 1 ? .batch : .file
            self.title = "教学跟踪 CSV"
            self.baseRevision = baseRevision
        }

        init(deviations: Bool, baseRevision: Int) throws {
            let chosen: [Example] = [.schedule, deviations ? .deviations : .sync, .stack]
            var result: [Kind: Trace] = [:]
            for example in chosen {
                let trace = try SmartLockRTOSImport.decode(Data(example.csv.utf8))
                guard trace.kind == example.kind else { throw LabFailure("示例类别错误。") }
                result[example.kind] = trace
            }
            self.traces = result
            self.names = Dictionary(uniqueKeysWithValues: chosen.map { ($0.kind, "合成示例 · " + $0.rawValue) })
            self.order = Kind.allCases
            self.source = .example
            self.title = deviations ? Example.deviations.rawValue : Example.sync.rawValue
            self.baseRevision = baseRevision
        }

        init(folder: URL, baseRevision: Int) throws {
            guard folder.isFileURL, (folder.host ?? "").isEmpty || folder.host == "localhost" else {
                throw LabFailure("请选择本地实验导出目录。")
            }
            let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else {
                throw LabFailure("请选择普通目录，不能使用符号链接。")
            }
            var result: [Kind: Trace] = [:]
            for kind in Kind.allCases {
                let name = kind.exportFilename
                let trace: Trace
                do {
                    trace = try SmartLockRTOSImport.read(folder.appendingPathComponent(name))
                } catch {
                    let reason = (error as? LabFailure)?.localizedDescription ?? "缺少文件或无法读取。"
                    throw LabFailure(name + " · " + reason)
                }
                guard trace.kind == kind else { throw LabFailure(name + " 的内容与文件类型不符。") }
                result[kind] = trace
            }
            self.traces = result
            self.names = [:]
            self.order = Kind.allCases
            self.source = .folder
            self.title = "教学跟踪目录"
            self.baseRevision = baseRevision
        }
    }

    mutating func previewExamples(deviations: Bool) -> BatchPreview? {
        do {
            let result = try BatchPreview(deviations: deviations, baseRevision: revision)
            notice = ""
            return result
        } catch {
            notice = "内置组合无法读取，已保留当前记录。"
            return nil
        }
    }

    mutating func preview(folder: URL) -> BatchPreview? {
        do {
            let result = try BatchPreview(folder: folder, baseRevision: revision)
            notice = ""
            return result
        } catch {
            notice = ((error as? LabFailure)?.localizedDescription ?? "无法读取教学目录。") + " 没有更改记录。"
            return nil
        }
    }

    mutating func apply(_ preview: BatchPreview, including selected: Set<Kind> = Set(Kind.allCases)) {
        guard preview.baseRevision == revision else {
            notice = "记录已有变化，请重新预览。"
            return
        }
        guard let first = preview.order.first(where: selected.contains),
              selected.isSubset(of: Set(preview.traces.keys)) else {
            notice = "请至少选择一类有效的教学记录。"
            return
        }
        let incoming = preview.traces.filter { selected.contains($0.key) }.mapValues {
            Document(source: preview.source, batch: revision + 1, name: preview.name(for: $0.kind), trace: $0)
        }
        commit(incoming, selecting: first)
    }
}

extension SmartLockRTOSImport.Kind {
    var exportFilename: String {
        switch self {
        case .schedule: "schedule.csv"
        case .sync: "sync.csv"
        case .stack: "stack.csv"
        }
    }
}

extension SmartLockRTOSImport.Trace {
    var overview: String {
        switch self {
        case .schedule(let groups):
            let count = groups.reduce(0) { $0 + $1.rows.count }
            let detail = groups.map { "\($0.mode) \($0.rows.count)" }.joined(separator: " · ")
            return "\(groups.count) 个场景，共 \(count) 次切入\n" + detail
        case .sync(let points):
            let deviations = points.filter { !$0.issues.isEmpty }.count
            return "\(points.count) 个观察点，\(deviations) 处偏差"
        case .stack(let points):
            guard let end = points.last else { return "暂无栈采样" }
            return "\(points.count) 个观察点，返回后历史最小余量 \(end.minimum) 字（\(end.minimum * 4) B）"
        }
    }
}

extension SmartLockRTOSImport {
    struct Delta {
        let name: String
        let amount: Int
        enum Unit { case tick, words, integer }
        let unit: Unit

        init(_ name: String, _ amount: Int, _ unit: Unit = .integer) {
            self.name = name
            self.amount = amount
            self.unit = unit
        }

        var label: String {
            func signed(_ n: Int) -> String { (n > 0 ? "+" : "") + String(n) }
            let base = name + " " + signed(amount)
            switch unit {
            case .tick: return base + " tick（" + signed(amount * 200) + " µs）"
            case .words: return base + " 字（" + signed(amount * 4) + " B）"
            case .integer: return base
            }
        }
    }

    struct Difference: Identifiable {
        let id: String
        let before: String?
        let after: String?
        var mode: String? = nil
        var fields: [String] = []
        var deltas: [Delta] = []

        var change: String { before == nil ? "新增" : (after == nil ? "移除" : "变化") }
    }

    /// Compare parsed records by source ordinal within a scenario, not by an inferred event identity.
    static func differences(from old: Trace, to new: Trace) -> [Difference] {
        func aligned<T: Equatable>(_ a: [T], _ b: [T], mode: String? = nil,
                                   deltas: (T, T) -> [Delta],
                                   fields: (T, T) -> [String],
                                   describe: (T) -> String) -> [Difference] {
            (0..<max(a.count, b.count)).compactMap { index in
                let left = a.indices.contains(index) ? a[index] : nil
                let right = b.indices.contains(index) ? b[index] : nil
                guard left != right else { return nil }
                let prefix = mode.map { $0 + " " } ?? ""
                var row = Difference(id: "\(prefix)#\(index + 1)", before: left.map(describe),
                                     after: right.map(describe), mode: mode)
                if let left, let right {
                    row.fields = fields(left, right)
                    row.deltas = deltas(left, right).filter { $0.amount != 0 }
                }
                return row
            }
        }
        switch (old, new) {
        case (.schedule(let a), .schedule(let b)):
            let left = a.map(\.mode)
            let right = b.map(\.mode)
            var result: [Difference] = []
            if left != right {
                result.append(Difference(id: "场景顺序", before: left.joined(separator: " → "),
                                         after: right.joined(separator: " → "), fields: ["场景顺序"]))
            }
            for mode in left + right.filter({ !left.contains($0) }) {
                let before = a.first { $0.mode == mode }?.rows ?? []
                let after = b.first { $0.mode == mode }?.rows ?? []
                result += aligned(before, after, mode: mode, deltas: { a, b in
                    [Delta("节拍", b.tick - a.tick, .tick), Delta("优先级", b.priority - a.priority)]
                }, fields: { a, b in
                    var names: [String] = []
                    if a.tick != b.tick { names.append("节拍") }
                    if a.task != b.task { names.append("任务") }
                    if a.priority != b.priority { names.append("优先级") }
                    return names
                }) {
                    "\($0.tick) tick · \($0.task) · 优先级 \($0.priority)"
                }
            }
            return result
        case (.sync(let a), .sync(let b)):
            return aligned(a, b, deltas: { a, b in
                [Delta("节拍", b.tick - a.tick, .tick), Delta("优先级", b.priority - a.priority),
                 Delta("事件值", b.value - a.value)]
            }, fields: { a, b in
                var names: [String] = []
                if a.tick != b.tick { names.append("节拍") }
                if a.task != b.task { names.append("任务") }
                if a.priority != b.priority { names.append("优先级") }
                if a.peer != b.peer { names.append("对端") }
                if a.event != b.event { names.append("事件") }
                if a.value != b.value { names.append("事件值") }
                if a.expected != b.expected { names.append("教学预期") }
                if a.issues != b.issues { names.append("偏差说明") }
                return names
            }) {
                "\($0.tick) tick · \($0.task) · 优先级 \($0.priority) · 对端 \($0.peer) · \($0.event) · 值 \($0.value)" +
                    ($0.issues.isEmpty ? "" : " · " + $0.issues.joined(separator: "，"))
            }
        case (.stack(let a), .stack(let b)):
            return aligned(a, b, deltas: { a, b in
                [Delta("深度", b.depth - a.depth), Delta("PSP 余量", b.free - a.free, .words),
                 Delta("历史最低", b.minimum - a.minimum, .words)]
            }, fields: { a, b in
                var names: [String] = []
                if a.depth != b.depth { names.append("深度") }
                if a.free != b.free { names.append("PSP 余量") }
                if a.minimum != b.minimum { names.append("历史最低") }
                return names
            }) {
                "深度 \($0.depth) · PSP 余量 \($0.free) 字 · 历史最低 \($0.minimum) 字"
            }
        default:
            return []
        }
    }
}

extension SmartLockRTOSImport {
    /// Positions travel with the captured document during import undo and redo.
    struct Bookmark: Identifiable {
        enum Position {
            case schedule(SmartLockScheduleCursor)
            case sync(SyncCursor)
            case stack(StackCursor)
        }

        let id = UUID()
        let title: String
        let position: Position
    }

    static let bookmarkLimit = 6
    var bookmarks: [Bookmark] { documents[selection]?.bookmarks ?? [] }

    /// Compare with the retained cursor of this category, even when another tab is active.
    func viewChanges(for bookmark: Bookmark) -> [String] {
        var changes: [String] = []
        switch bookmark.position {
        case .schedule(let saved):
            let live = scheduleCursor
            if saved.selected != live.selected { changes.append("场景") }
            if saved.index != live.index { changes.append("切入序号") }
            if saved.filter != live.filter { changes.append("任务或节拍筛选") }
            if saved.compare != live.compare { changes.append("对照模式") }
            if saved.excludedModes != live.excludedModes { changes.append("对照场景") }
            if saved.differenceIndex != live.differenceIndex { changes.append("差异位置") }
            if saved.query != live.query || saved.differenceQuery != live.differenceQuery {
                changes.append("定位输入")
            }
            if saved.a != live.a || saved.b != live.b { changes.append("A/B") }
        case .sync(let saved):
            let live = syncCursor
            if saved.current != live.current { changes.append("观察点") }
            if saved.task != live.task { changes.append("任务") }
            if saved.reason != live.reason || saved.issuesOnly != live.issuesOnly { changes.append("偏差筛选") }
            if saved.span?.id != live.span?.id { changes.append("观察区间") }
            if saved.showExpectations != live.showExpectations { changes.append("教学期望") }
            if saved.marks != live.marks { changes.append("A/B") }
        case .stack(let saved):
            let live = stackCursor
            if saved.reference != live.reference { changes.append("参考点 A") }
            if saved.focus != live.focus { changes.append("观察点 B") }
            if saved.bytes != live.bytes { changes.append("显示单位") }
            if saved.compareDepth != live.compareDepth { changes.append("深度对照") }
        }
        return changes
    }

    var currentBookmark: Bookmark? {
        bookmarks.first { viewChanges(for: $0).isEmpty }
    }

    mutating func bookmarkCurrent() {
        guard let trace, bookmarks.count < Self.bookmarkLimit, currentBookmark == nil else { return }
        let bookmark: Bookmark
        switch trace {
        case .schedule(let groups):
            let cursor = scheduleCursor
            guard groups.indices.contains(cursor.selected) else { return }
            let group = groups[cursor.selected]
            let title: String
            if cursor.compare {
                title = "\(cursor.comparisonIndices(groups).count) 个场景对照 · 位置 \(cursor.differenceIndex + 1)"
            } else {
                let visible = cursor.filter.indices(in: group.rows)
                if let index = visible.contains(cursor.index) ? cursor.index : visible.first {
                    let row = group.rows[index]
                    title = "\(group.mode) · #\(index + 1) · \(row.task) · \(row.tick) tick"
                } else {
                    title = "\(group.mode) · 无可见记录"
                }
            }
            bookmark = Bookmark(title: title, position: .schedule(cursor))
        case .sync:
            let cursor = syncCursor
            let task = cursor.task.isEmpty ? "所有任务" : cursor.task
            if let span = cursor.span {
                bookmark = Bookmark(title: "\(span.title)区间 · #\(span.start + 1)–#\(span.end + 1)",
                                    position: .sync(cursor))
                break
            }
            let point = cursor.current
            let location = point.map { " · #\($0 + 1)" } ?? ""
            let reason = cursor.reason?.rawValue ?? (cursor.issuesOnly ? "仅偏差" : "全部事件")
            bookmark = Bookmark(title: task + " · " + reason + location, position: .sync(cursor))
        case .stack:
            let cursor = stackCursor
            let mode = cursor.compareDepth ? "深度对照" : "逐条查看"
            let units = cursor.bytes ? "字节" : "字"
            bookmark = Bookmark(title: "\(mode) · #\(cursor.reference + 1) → #\(cursor.focus + 1) · \(units)",
                                position: .stack(cursor))
        }
        documents[selection]?.bookmarks.append(bookmark)
    }

    private struct Visit {
        let documentID: UUID
        let kind: Kind
        let position: Bookmark.Position
    }

    private var liveView: Visit? {
        guard let document = documents[selection] else { return nil }
        let position: Bookmark.Position
        switch selection {
        case .schedule: position = .schedule(scheduleCursor)
        case .sync: position = .sync(syncCursor)
        case .stack: position = .stack(stackCursor)
        }
        return Visit(documentID: document.id, kind: selection, position: position)
    }

    var backKind: Kind? { backViews.last?.kind }
    var forwardKind: Kind? { forwardViews.last?.kind }

    private mutating func discardObsoleteViews() {
        let active = Set(documents.values.map(\.id))
        backViews.removeAll { !active.contains($0.documentID) }
        forwardViews.removeAll { !active.contains($0.documentID) }
    }

    private mutating func display(_ visit: Visit) {
        guard documents[visit.kind]?.id == visit.documentID else { return }
        selection = visit.kind
        switch visit.position {
        case .schedule(let cursor): scheduleCursor = cursor
        case .sync(let cursor): syncCursor = cursor
        case .stack(let cursor): stackCursor = cursor
        }
    }

    mutating func recallBookmark(_ id: UUID) {
        guard let source = entries.first(where: { $0.bookmarks.contains { $0.id == id } }),
              let bookmark = source.bookmarks.first(where: { $0.id == id }),
              let current = liveView,
              source.trace.kind != selection || !viewChanges(for: bookmark).isEmpty else { return }
        backViews.append(current)
        if backViews.count > 12 { backViews.removeFirst() }
        forwardViews.removeAll()
        display(Visit(documentID: source.id, kind: source.trace.kind, position: bookmark.position))
    }

    mutating func navigateBookmarkHistory(back: Bool) {
        guard let current = liveView else { return }
        if back {
            guard let destination = backViews.popLast() else { return }
            forwardViews.append(current)
            display(destination)
        } else {
            guard let destination = forwardViews.popLast() else { return }
            backViews.append(current)
            display(destination)
        }
    }

    mutating func clearBookmarkHistory() {
        backViews.removeAll()
        forwardViews.removeAll()
    }

    mutating func removeBookmark(_ id: UUID) {
        guard let source = entries.first(where: { $0.bookmarks.contains { $0.id == id } }) else { return }
        documents[source.trace.kind]?.bookmarks.removeAll { $0.id == id }
    }
}

extension SmartLockRTOSImport {
    struct TaskFindings: Identifiable {
        let id: String
        let observations: Int
        let affected: Int
        let findings: Int

        var summary: String {
            "\(id) · \(observations) 个观察点 · \(affected) 个点有偏差 · 共 \(findings) 项"
        }

        static func counts(_ points: ArraySlice<SyncPoint>) -> [Self] {
            ["Consume", "Produce"].map { task in
                let rows = points.filter { $0.task == task }
                return Self(id: task, observations: rows.count,
                            affected: rows.filter { !$0.findings.isEmpty }.count,
                            findings: rows.reduce(0) { $0 + $1.findings.count })
            }
        }
    }
}
