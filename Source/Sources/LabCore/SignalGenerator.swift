import Foundation

public struct WaveSettings: Sendable, Equatable {
    public enum Shape: Int, CaseIterable, Sendable {
        case dc, sine, triangle, square, saw
        public var title: String { ["直流", "正弦波", "三角波", "方波", "锯齿波"][rawValue] }
    }
    public static let rates = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
    public var shape: Shape = .sine
    public var low = 330
    public var high = 2970
    public var hz = 50
    public var duty = 50
    public var steps: Int { shape == .square ? 100 : 32 }

    // Preview uses the same discrete phases and voltage rounding as the Renode AO model.
    public func sample(_ index: Int) -> Int {
        guard valid else { return 0 }
        let phase = max(0, index) % steps
        let t = Double(phase) / Double(steps)
        let fraction: Double
        switch shape {
        case .dc: return low
        case .sine: fraction = 0.5 + 0.5 * sin(2 * Double.pi * t)
        case .triangle: fraction = 1 - abs(2 * t - 1)
        case .square: fraction = phase < duty ? 1 : 0
        case .saw: fraction = Double(phase) / 31
        }
        return low + Int((Double(high - low) * fraction).rounded())
    }
    public var valid: Bool {
        (shape != .square || (1...99).contains(duty)) && (0...3300).contains(low) && (shape == .dc || ((0...3300).contains(high) && high > low && Self.rates.contains(hz)))
    }
    public var description: String {
        let suffix = shape == .square ? " · \(duty)%" : ""
        return shape == .dc ? "直流  \(low) mV" : "\(shape.title)  \(hz) Hz · \(low)–\(high) mV" + suffix
    }
    public init() {}
}

extension LabSession {
    public func configureWave(_ id: UUID, settings wave: WaveSettings?, restoreLevel: Int) throws {
        guard let module = settings.lessons.first(where: { $0.id == id && $0.kind.isAnalog }),
              (0...100).contains(restoreLevel), wave?.valid != false else { throw LabFailure("请检查模拟通道与电压范围。") }
        let resume = running
        try pause()
        do {
            let name = "sysbus.\(module.device)wave"
            if let wave {
                let dc = wave.shape == .dc
                try command("\(name) Configure \(wave.shape.rawValue) \(wave.low) \(dc ? wave.low : wave.high) \(dc ? 1 : wave.hz) \(wave.shape == .square ? wave.duty : 50)")
            } else {
                try command("\(name) Reset")
                try setAnalogLevel(id, level: restoreLevel)
            }
        } catch {
            if resume { try? start() }
            throw error
        }
        if resume { try start() }
    }
}

extension LabSession {
    // Freeze a finite burst before resuming the CPU, so a short signal cannot scroll away.
    public func captureBurst(pin: Pin, idleHigh: Bool, widthUS: Int, gapUS: Int, count: Int) throws
        -> (TraceConfig, TraceFrame, TraceArchive) {
        let resume = running
        try pause()
        var config = TraceConfig(sources: [.gpio(pin)])
        config.windowNS = 20_000_000_000
        do {
            try armTrace(config)
            try advanceUS(min(1000, max(1, gapUS)))
            try generatePulseTrain(pin: pin, idleHigh: idleHigh, widthUS: widthUS, gapUS: gapUS, count: count)
            try stopTrace()
            guard let frame = try traceFrame() else { throw LabFailure("未收到脉冲采集结果。") }
            let archive = try archiveTrace()
            if resume { try start() }
            return (config, frame, archive)
        } catch {
            try? stopTrace()
            if resume { try? start() }
            throw error
        }
    }
}
