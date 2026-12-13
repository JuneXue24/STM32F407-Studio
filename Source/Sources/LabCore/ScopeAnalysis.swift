import Foundation

public struct ScopeSpectrum: Sendable {
    public let amplitudes: [Double]
    public let spacingHz: Double
    public let meanVolts: Double
    public var peak: Int? {
        guard let index = amplitudes.indices.dropFirst().max(by: { amplitudes[$0] < amplitudes[$1] }),
              amplitudes[index] > 1e-8 else { return nil }
        return index
    }
}

public struct VoltagePair: Equatable, Sendable {
    public let x: Double
    public let y: Double
}

public extension TraceFrame {
    private func checkWindow(_ interval: ClosedRange<Int64>) throws {
        guard omitted == 0, interval.lowerBound >= max(start, availableFrom), interval.upperBound <= end else {
            throw LabFailure("窗口含缺失数据，请缩短采集时间或增大缓冲区。")
        }
        guard interval.upperBound > interval.lowerBound else { throw LabFailure("请选择有效时间窗口。") }
    }

    /// Integrate each held level over its exact share of a uniform sample interval.
    func spectrum(_ source: TraceSource, window: ClosedRange<Int64>) throws -> ScopeSpectrum {
        try checkWindow(window)
        let count = 2048
        let duration = window.upperBound - window.lowerBound
        guard !source.isBus, duration >= Int64(count) else { throw LabFailure("请选择电压通道，窗口至少为 2.048 µs。") }
        let signal = series(source)
        guard var level = signal.value(at: window.lowerBound) else { throw LabFailure("缺少起始电平。") }
        let step = Double(duration) / Double(count)
        let factor = source.isAnalog ? 0.001 : 3.3
        var real = [Double](repeating: 0, count: count)
        var position = 0
        var elapsed = 0.0
        while position < signal.events.count && signal.events[position].time <= window.lowerBound { position += 1 }
        for i in 0..<count {
            let boundary = Double(i+1) * step
            var area = 0.0
            while position < signal.events.count {
                let event = signal.events[position]
                let next = Double(event.time - window.lowerBound)
                if next >= boundary { break }
                area += Double(level) * (next - elapsed)
                elapsed = next
                guard event.value != Int32.min else { throw LabFailure("信号中断，无法计算频谱。") }
                level = event.value
                position += 1
            }
            real[i] = (area + Double(level) * (boundary - elapsed)) * factor / step
            elapsed = boundary
        }
        let mean = real.reduce(0, +) / Double(count)
        for i in real.indices {
            let hann = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(count))
            real[i] = (real[i] - mean) * hann
        }
        // Iterative radix-2 FFT. The periodic Hann window has coherent gain 1/2.
        var imag = [Double](repeating: 0, count: count)
        var reversed = 0
        for i in 1..<count {
            var bit = count >> 1
            while reversed & bit != 0 { reversed ^= bit; bit >>= 1 }
            reversed ^= bit
            if i < reversed { real.swapAt(i, reversed) }
        }
        var length = 2
        while length <= count {
            let half = length / 2
            for j in 0..<half {
                let phase = -2 * Double.pi * Double(j) / Double(length)
                let c = cos(phase), s = sin(phase)
                for a in stride(from: j, to: count, by: length) {
                    let b = a + half
                    let re = c * real[b] - s * imag[b]
                    let im = s * real[b] + c * imag[b]
                    real[b] = real[a] - re
                    imag[b] = imag[a] - im
                    real[a] += re
                    imag[a] += im
                }
            }
            length *= 2
        }
        var bins = (0...count/2).map { hypot(real[$0], imag[$0]) * 4 / Double(count) }
        bins[0] = 0
        bins[count/2] *= 0.5
        return ScopeSpectrum(amplitudes: bins, spacingHz: 1e9 / Double(duration), meanVolts: mean)
    }

    /// Pair the held X and Y values at the union of both channels' transition times.
    func xy(_ x: TraceSource, _ y: TraceSource, window: ClosedRange<Int64>) throws -> [VoltagePair] {
        try checkWindow(window)
        guard x != y, !x.isBus, !y.isBus else { throw LabFailure("请添加两路不同的电压探针。") }
        let a = series(x), b = series(y)
        var result: [VoltagePair] = []
        func append(_ time: Int64) throws {
            guard let vx = a.value(at: time), let vy = b.value(at: time) else { throw LabFailure("两路信号缺少同步电平。") }
            let point = VoltagePair(x: Double(vx) * (x.isAnalog ? 0.001 : 3.3),
                                    y: Double(vy) * (y.isAnalog ? 0.001 : 3.3))
            if result.last != point { result.append(point) }
        }
        try append(window.lowerBound)
        var previous = window.lowerBound
        for event in events where event.source == x.id || event.source == y.id {
            if event.time > window.upperBound { break }
            if event.time <= previous { continue }
            try append(event.time)
            previous = event.time
        }
        return result
    }
}

public extension TraceFrame {
    func alignmentShift(from other: TraceFrame, preferTrigger: Bool) -> Int64 {
        if preferTrigger, let trigger, let old = other.trigger { return trigger - old }
        return start - other.start
    }
}

extension TraceFrame {
    package static func analysisFixture() -> TraceFrame {
        let events = (1...16).map { i in
            TraceEvent(time: Int64(i) * 500_000, source: i % 2, value: Int32((i+1)/2 % 2))
        }
        return TraceFrame(state: .complete, start: 0, end: 10_000_000, trigger: nil, overwritten: 0,
                          availableFrom: 0, omitted: 0, initial: Array(repeating: 0, count: 262), events: events)
    }
}
