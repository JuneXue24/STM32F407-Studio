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
    func previewInputs() async {
        let plan = sequence.steps
        while let step = sequence.current, plan.indices.contains(step.id + 1) {
            let next = plan[step.id + 1]
            do { try await Task.sleep(for: .milliseconds(next.ms - step.ms)) }
            catch { return }
            guard !Task.isCancelled, sequence.steps == plan, sequence.current == step else { return }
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
