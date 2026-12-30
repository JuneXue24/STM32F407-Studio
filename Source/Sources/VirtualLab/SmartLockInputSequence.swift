import Foundation
import LabCore

/// A bounded lesson script, independent of measured firmware time and of the current image.
struct SmartLockInputSequence {
    enum Action: Equatable {
        case finger(MG200Mode)
        case card(RC522Mode)
        case keys(KeypadMode)
        case voice(NV400Mode)

        var probe: SmartLockBench.Probe {
            switch self {
            case .finger: .mg200
            case .card: .rc522
            case .keys: .keypad
            case .voice: .voice
            }
        }

        var label: String {
            switch self {
            case .finger(let mode): "指纹 · " + mode.title
            case .card(let mode): "读卡 · " + mode.title
            case .keys(let mode): "键盘 · " + mode.title
            case .voice(let mode): "语音 · " + mode.title
            }
        }

        var available: Bool {
            switch self {
            case .finger(let mode): mode != .off
            case .card(let mode): mode != .off
            case .keys(let mode): mode != .off
            case .voice(let mode): mode != .off
            }
        }
    }

    struct Step: Identifiable, Equatable {
        let id: Int
        let ms: Int
        let action: Action
    }

    struct State {
        var finger: MG200Mode?
        var card: RC522Mode?
        var keys: KeypadMode?
        var voice: NV400Mode?
    }

    enum Rate: String, CaseIterable {
        case half = "0.5×", normal = "1×", double = "2×", quadruple = "4×"

        func waitMicroseconds(_ ms: Int) -> Int {
            switch self {
            case .half: ms * 2000
            case .normal: ms * 1000
            case .double: ms * 500
            case .quadruple: ms * 250
            }
        }
    }

    static let limit = 64
    static let delays = [0, 100, 250, 500, 1000, 2000]
    private(set) var steps: [Step] = []
    private(set) var cursor = 0
    var current: Step? { steps.indices.contains(cursor) ? steps[cursor] : nil }
    var full: Bool { steps.count >= Self.limit }

    var state: State {
        var result = State()
        for step in steps.prefix(cursor + 1) {
            switch step.action {
            case .finger(let value): result.finger = value
            case .card(let value): result.card = value
            case .keys(let value): result.keys = value
            case .voice(let value): result.voice = value
            }
        }
        return result
    }

    mutating func append(_ action: Action, delay: Int) {
        guard !full, action.available, Self.delays.contains(delay) else { return }
        let time = steps.last.map { $0.ms + delay } ?? 0
        cursor = steps.count
        steps.append(Step(id: cursor, ms: time, action: action))
    }

    var currentDelay: Int {
        guard let current, cursor > 0 else { return 0 }
        return current.ms - steps[cursor - 1].ms
    }

    // Each interval belongs to the following action. Moving only swaps actions between slots.
    private var timeline: [(action: Action, delay: Int)] {
        steps.map { ($0.action, $0.id == 0 ? 0 : $0.ms - steps[$0.id - 1].ms) }
    }

    private mutating func rebuild(_ entries: [(action: Action, delay: Int)], at index: Int) {
        var result = Self()
        for entry in entries { result.append(entry.action, delay: entry.delay) }
        result.seek(min(index, max(0, result.steps.count - 1)))
        self = result
    }

    mutating func insertAfterCurrent(_ action: Action, delay: Int) {
        guard !full, action.available, Self.delays.contains(delay) else { return }
        var entries = timeline
        let index = current == nil ? 0 : cursor + 1
        entries.insert((action, delay), at: index)
        rebuild(entries, at: index)
    }

    func fragment(_ indices: ClosedRange<Int>) -> Self? {
        guard steps.indices.contains(indices.lowerBound), steps.indices.contains(indices.upperBound) else { return nil }
        var result = Self()
        result.rebuild(Array(timeline[indices]), at: 0)
        return result
    }

    /// Destination refers to the original step numbers. nil means before the first step.
    func moving(_ range: ClosedRange<Int>, after destination: Int?, delay: Int) -> (script: Self, origins: [Int])? {
        guard steps.indices.contains(range.lowerBound), steps.indices.contains(range.upperBound),
              Self.delays.contains(delay) else { return nil }
        var origins = steps.indices.filter { !range.contains($0) }
        let insertion: Int
        if let destination {
            guard let offset = origins.firstIndex(of: destination) else { return nil }
            insertion = offset + 1
        } else {
            insertion = 0
        }
        guard insertion != range.lowerBound else { return nil }
        origins.insert(contentsOf: range, at: insertion)
        let source = timeline
        var entries = origins.map { source[$0] }
        // Moving to the head makes the previous first step follow the moved block.
        entries[insertion == 0 ? range.count : insertion].delay = delay
        var result = Self()
        result.rebuild(entries, at: insertion)
        return (result, origins)
    }

    func removing(_ range: ClosedRange<Int>) -> Self? {
        guard steps.indices.contains(range.lowerBound), steps.indices.contains(range.upperBound) else { return nil }
        var retained = timeline
        retained.removeSubrange(range)
        var result = Self()
        result.rebuild(retained, at: range.lowerBound)
        return result
    }

    func inserting(_ fragment: Self, delay: Int) -> Self? {
        guard let current, !fragment.steps.isEmpty, Self.delays.contains(delay),
              steps.count + fragment.steps.count <= Self.limit else { return nil }
        let index = current.id + 1
        var entries = timeline
        var inserted = fragment.timeline
        inserted[0].delay = delay
        entries.insert(contentsOf: inserted, at: index)
        var result = Self()
        result.rebuild(entries, at: index)
        return result
    }

    mutating func setInterval(_ delay: Int) {
        guard cursor > 0, current != nil, Self.delays.contains(delay) else { return }
        var entries = timeline
        entries[cursor].delay = delay
        rebuild(entries, at: cursor)
    }

    mutating func moveCurrent(by offset: Int) {
        guard current != nil, offset == -1 || offset == 1, steps.indices.contains(cursor + offset) else { return }
        let destination = cursor + offset
        var entries = timeline
        let action = entries[cursor].action
        entries[cursor].action = entries[destination].action
        entries[destination].action = action
        rebuild(entries, at: destination)
    }

    mutating func removeCurrent() {
        guard current != nil else { return }
        var entries = timeline
        entries.remove(at: cursor)
        rebuild(entries, at: cursor)
    }

    func matches(_ step: Step) -> Bool {
        steps.indices.contains(step.id) && steps[step.id] == step
    }

    mutating func seek(_ i: Int) {
        if steps.indices.contains(i) { cursor = i }
    }

    mutating func undo() {
        _ = steps.popLast()
        cursor = min(cursor, max(0, steps.count - 1))
    }

    static var example: Self {
        var value = Self()
        for action in [Action.finger(.normal), .finger(.absent), .card(.card), .card(.absent),
                       .keys(.combo), .voice(.normal)] {
            value.append(action, delay: 500)
        }
        value.seek(0)
        return value
    }
}

extension SmartLockBench {
    func previewInputs(through end: Int? = nil, rate: SmartLockInputSequence.Rate = .normal,
                       active: @MainActor () -> Bool = { true }) async {
        let plan = sequence.steps
        let last = end ?? (plan.count - 1)
        guard plan.indices.contains(last) else { return }
        while let step = sequence.current, step.id < last, plan.indices.contains(step.id + 1) {
            let next = plan[step.id + 1]
            do { try await Task.sleep(for: .microseconds(rate.waitMicroseconds(next.ms - step.ms))) }
            catch { return }
            guard !Task.isCancelled, active(), sequence.steps == plan, sequence.current == step else { return }
            sequence.seek(next.id)
        }
    }

    /// Only a matching bundled probe can receive a single preset. Never dispatch on seek.
    @discardableResult
    func prepareInputStep() -> Bool {
        guard !busy, let step = sequence.current, probe == step.action.probe else { return false }
        switch step.action {
        case .finger(let mode): fingerprint = mode
        case .card(let mode): reader = mode
        case .keys(let mode): keypad = mode
        case .voice(let mode): voice = mode
        }
        return true
    }
}

/// A closed CSV vocabulary, separate from emulator traces and CPU evidence.
extension SmartLockInputSequence {
    private static let header = "smartlock_input_v1,delay_ms,module,preset"
    private static let byteLimit = 4096

    private static let presets: [(String, String, Action)] = [
        ("finger", "normal", .finger(.normal)), ("finger", "absent", .finger(.absent)),
        ("finger", "stale", .finger(.stale)), ("finger", "checksum", .finger(.checksum)),
        ("finger", "timeout", .finger(.timeout)),
        ("card", "card", .card(.card)), ("card", "absent", .card(.absent)),
        ("card", "bcc", .card(.bcc)), ("card", "timeout", .card(.timeout)),
        ("keys", "sweep", .keys(.sweep)), ("keys", "combo", .keys(.combo)),
        ("keys", "absent", .keys(.absent)), ("keys", "lesson", .keys(.lesson)),
        ("voice", "normal", .voice(.normal)), ("voice", "inverted", .voice(.inverted)),
        ("voice", "stuck", .voice(.stuck)), ("voice", "silent", .voice(.silent))
    ]

    func csvData() throws -> Data {
        guard !steps.isEmpty else { throw LabFailure("请先添加步骤。") }
        var lines = [Self.header]
        for (index, entry) in timeline.enumerated() {
            guard let preset = Self.presets.first(where: { $0.2 == entry.action }) else {
                throw LabFailure("当前预设不支持导出。")
            }
            lines.append("\(index + 1),\(entry.delay),\(preset.0),\(preset.1)")
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    static func readCSV(_ url: URL) throws -> Self {
        let invalid = LabFailure("请选择 4 KiB 以内的本地普通 CSV 文件。")
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              url.pathExtension.lowercased() == "csv" else { throw invalid }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, (1...byteLimit).contains(size) else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: byteLimit + 1), data.count == size,
              let text = String(data: data, encoding: .utf8) else { throw invalid }
        return try parseCSV(text)
    }

    static func parseCSV(_ text: String) throws -> Self {
        guard text.utf8.count <= byteLimit else { throw LabFailure("文件超过 4 KiB。") }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        guard lines.first == header else { throw LabFailure("需要输入时间轴 v1 表头。") }
        guard (1...limit).contains(lines.count - 1) else { throw LabFailure("练习须包含 1 至 64 步。") }
        var result = Self()
        for (index, line) in lines.dropFirst().enumerated() {
            let fields = line.components(separatedBy: ",")
            guard fields.count == 4, fields[0] == String(index + 1),
                  let delay = delays.first(where: { String($0) == fields[1] }),
                  index > 0 || delay == 0,
                  let preset = presets.first(where: { $0.0 == fields[2] && $0.1 == fields[3] }) else {
                throw LabFailure("第 \(index + 2) 行序号、间隔或预设无效。首步间隔须为 0。")
            }
            result.append(preset.2, delay: delay)
        }
        result.seek(0)
        return result
    }
}

extension SmartLockInputSequence {
    struct ModuleReview: Identifiable {
        let id: String
        let previous: Step?
        let events: [Step]

        var changes: [Step] {
            var last = previous?.action
            return events.filter { event in
                defer { last = event.action }
                return event.action != last
            }
        }

        var final: Step? { events.last ?? previous }
    }

    func review(_ range: ClosedRange<Int>) -> [ModuleReview] {
        guard steps.indices.contains(range.lowerBound), steps.indices.contains(range.upperBound) else { return [] }
        let modules: [(String, SmartLockBench.Probe)] = [
            ("指纹", .mg200), ("读卡", .rc522), ("键盘", .keypad), ("语音", .voice)
        ]
        return modules.map { name, probe in
            let previous = steps.prefix(range.lowerBound).last { $0.action.probe == probe }
            let events = steps[range].filter { $0.action.probe == probe }
            return ModuleReview(id: name, previous: previous, events: events)
        }
    }
}

extension SmartLockInputSequence {
    enum Lesson: String, CaseIterable {
        case finger = "指纹 · 应答与异常"
        case card = "读卡 · 放卡和移卡"
        case keys = "键盘 · 单键与组合"
        case voice = "语音 · 四种忙闲预设"

        var prompt: String {
            switch self {
            case .finger: "找出正常应答之后的旧应答、校验异常和超时，比较最后一次正常预设。"
            case .card: "区分移卡、校验异常与无完成标志。观察相邻两次放卡是否改变预设。"
            case .keys: "辨认逐键、组合、长按练习与设备断开。每项都是独立教学预设。"
            case .voice: "比较两种忙闲极性、持续忙与无应答。这里的间隔只控制预览。"
            }
        }

        var sequence: SmartLockInputSequence {
            let actions: [Action]
            switch self {
            case .finger:
                actions = [.finger(.absent), .finger(.normal), .finger(.stale),
                           .finger(.checksum), .finger(.timeout), .finger(.normal)]
            case .card:
                actions = [.card(.absent), .card(.card), .card(.card), .card(.absent),
                           .card(.bcc), .card(.timeout), .card(.card)]
            case .keys:
                actions = [.keys(.sweep), .keys(.combo), .keys(.lesson), .keys(.absent), .keys(.sweep)]
            case .voice:
                actions = [.voice(.normal), .voice(.inverted), .voice(.stuck), .voice(.silent), .voice(.normal)]
            }
            var script = SmartLockInputSequence()
            for action in actions { script.append(action, delay: 1000) }
            script.seek(0)
            return script
        }
    }
}
