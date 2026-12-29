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
