import Foundation

public struct LogicPulse: Equatable, Sendable {
    public let start: Int64
    public let end: Int64
    public let high: Bool
    public var width: Int64 { end - start }
}

public extension TraceSeries {
    // A window boundary is not an edge. Only include intervals bounded by two transitions.
    func pulses() -> [LogicPulse] {
        var result: [LogicPulse] = []
        var level = initial
        var edge: Int64?
        for event in events where event.value != level {
            let valid = (0...1).contains(event.value) && (0...1).contains(level)
            if valid, let edge, event.time > edge {
                result.append(LogicPulse(start: edge, end: event.time, high: level == 1))
            }
            edge = valid ? event.time : nil
            level = event.value
        }
        return result
    }

    // Rising midpoint crossings with 10% hysteresis on each side. Ignore unknown intervals.
    func analogPeriodNS() -> Int64? {
        var low = Int32.max, high = Int32.min
        func include(_ mv: Int32) {
            guard mv != Int32.min else { return }
            low = min(low, mv)
            high = max(high, mv)
        }
        include(initial)
        for event in events { include(event.value) }
        let span = Double(high) - Double(low)
        guard span >= 10 else { return nil }
        let mid = Double(low) + span / 2
        var armed = initial != Int32.min && Double(initial) <= mid - span * 0.1
        var previous: Int64?
        var pending: Int64?
        var periods: [Int64] = []
        for event in events {
            if event.value == Int32.min {
                armed = false
                pending = nil
                previous = nil
                continue
            }
            let value = Double(event.value)
            if value <= mid - span * 0.1 { armed = true; pending = nil }
            if armed && value >= mid && pending == nil { pending = event.time }
            if armed, let crossing = pending, value >= mid + span * 0.1 {
                if let previous, crossing > previous { periods.append(crossing - previous) }
                previous = crossing
                armed = false
                pending = nil
            }
        }
        guard !periods.isEmpty else { return nil }
        periods.sort()
        return periods[periods.count / 2]
    }
}
