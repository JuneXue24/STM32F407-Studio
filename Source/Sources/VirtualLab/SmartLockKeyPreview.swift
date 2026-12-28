import LabCore

/// Expected input from the selected teaching preset, relative to the first status read.
/// The public report contains counters only. Never use these steps as measured events.
struct SmartLockKeyPreview {
    struct Press {
        let keys: [String]
        let startMS: Int
        let durationMS: Int

        var mask: Int {
            keys.reduce(0) { bits, key in
                guard let channel = channels[key] else { return bits }
                return bits | (1 << channel)
            }
        }
    }

    static let layout = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
    private static let channels = Dictionary(uniqueKeysWithValues: zip(layout, [3, 4, 8, 2, 5, 9, 0, 7, 11, 1, 6, 10]))
    let steps: [Press]

    init(_ mode: KeypadMode) {
        switch mode {
        case .off, .absent:
            steps = []
        case .sweep:
            steps = Self.layout.enumerated().map { Press(keys: [$1], startMS: $0 * 10, durationMS: 5) }
        case .combo:
            steps = [Press(keys: ["7", "9"], startMS: 0, durationMS: 5)]
        case .lesson:
            let taps = [["5"], ["*"], ["5"], ["8"], ["0"], ["#"], ["7", "9"]]
            steps = [Press(keys: ["2"], startMS: 0, durationMS: 520)] + taps.enumerated().map {
                Press(keys: $1, startMS: 540 + $0 * 40, durationMS: 20)
            }
        }
    }

    func next(_ key: String, after index: Int) -> Int? {
        let hits = steps.indices.filter { steps[$0].keys.contains(key) }
        return hits.first { $0 > index } ?? hits.first
    }
}
