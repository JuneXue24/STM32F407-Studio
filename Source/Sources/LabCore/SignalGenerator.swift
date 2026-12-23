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

// MARK: - v0.40.2 Signal Generator 2.0 (Virtual-Time Driven)

public enum GeneratorSignalDomain: String, Codable, Sendable, Equatable {
    case analog
    case digital
}

public struct GeneratorAnalogLimits: Sendable, Equatable {
    public var minMillivolts: Int
    public var maxMillivolts: Int
    public var maxFrequencyHz: Double
    public var maxCSVPoints: Int

    public init(
        minMillivolts: Int = 0,
        maxMillivolts: Int = 3300,
        maxFrequencyHz: Double = 50_000,
        maxCSVPoints: Int = 65_536
    ) {
        self.minMillivolts = minMillivolts
        self.maxMillivolts = maxMillivolts
        self.maxFrequencyHz = maxFrequencyHz
        self.maxCSVPoints = maxCSVPoints
    }

    public static let `default` = GeneratorAnalogLimits()
}

public enum GeneratorDigitalDriveMode: String, Codable, CaseIterable, Sendable, Equatable {
    case pushPull
    case openDrain

    public var title: String {
        switch self {
        case .pushPull: return "推挽驱动"
        case .openDrain: return "开漏驱动"
        }
    }
}

public struct GeneratorDigitalLimits: Sendable, Equatable {
    public var minPulseWidthNS: Int64
    public var maxFrequencyHz: Double
    public var maxBurstEvents: Int
    public var maxTotalDurationNS: Int64

    public init(
        minPulseWidthNS: Int64 = 1_000,
        maxFrequencyHz: Double = 500_000,
        maxBurstEvents: Int = 4_096,
        maxTotalDurationNS: Int64 = 10_000_000_000
    ) {
        self.minPulseWidthNS = minPulseWidthNS
        self.maxFrequencyHz = maxFrequencyHz
        self.maxBurstEvents = maxBurstEvents
        self.maxTotalDurationNS = maxTotalDurationNS
    }

    public static let `default` = GeneratorDigitalLimits()
}

public enum GeneratorValidationError: Error, LocalizedError, Equatable, Sendable {
    case voltageOutOfRange(minMV: Double, maxMV: Double, allowedMin: Int, allowedMax: Int)
    case frequencyTooHigh(requestedHz: Double, maxHz: Double)
    case invalidFrequency(Double)
    case invalidDuty(Double)
    case invalidPhase(Double)
    case invalidDuration(Int64)
    case pulseTooNarrow(widthNS: Int64, minWidthNS: Int64)
    case burstLimitExceeded(count: Int, maxCount: Int)
    case totalDurationExceeded(durationNS: Int64, maxDurationNS: Int64)
    case emptyCSV
    case malformedCSVRow(line: Int, detail: String)
    case nonMonotonicTimestamp(line: Int, previousNS: Int64, currentNS: Int64)
    case invalidDigitalLevel(line: Int, value: String)
    case csvPointLimitExceeded(count: Int, maxCount: Int)
    case pushPullContention(pin: String, existingOwner: String)
    case channelAlreadyDriven(channelID: String)
    case domainMismatch(expected: GeneratorSignalDomain, actual: GeneratorSignalDomain)
    case invalidRestoreState(String)

    public var errorDescription: String? {
        switch self {
        case let .voltageOutOfRange(minMV, maxMV, aMin, aMax):
            return String(format: "模拟输出电压超出量程（%.1f–%.1f mV，允许 %d–%d mV）。", minMV, maxMV, aMin, aMax)
        case let .frequencyTooHigh(req, maxHz):
            return String(format: "请求频率 %.2f Hz 超出上限 %.2f Hz。", req, maxHz)
        case let .invalidFrequency(hz):
            return String(format: "非法频率值：%.3f Hz（须为有限正数）。", hz)
        case let .invalidDuty(duty):
            return String(format: "非法占空比：%.2f%%（须在 1%%–99%% 之间）。", duty)
        case let .invalidPhase(deg):
            return "非法相位值：\(deg)°（须为有限实数）。"
        case let .invalidDuration(ns):
            return "非法持续时长：\(ns) ns（须大于 0）。"
        case let .pulseTooNarrow(widthNS, minWidthNS):
            return "数字脉宽 \(widthNS) ns 低于下限 \(minWidthNS) ns。"
        case let .burstLimitExceeded(count, maxCount):
            return "突发事件数 \(count) 超出上限 \(maxCount)。"
        case let .totalDurationExceeded(durationNS, maxDurationNS):
            return "突发总时长 \(durationNS / 1_000_000) ms 超出上限 \(maxDurationNS / 1_000_000) ms。"
        case .emptyCSV:
            return "CSV 数据为空，未解析到有效采样点。"
        case let .malformedCSVRow(line, detail):
            return "CSV 第 \(line) 行格式错误：\(detail)"
        case let .nonMonotonicTimestamp(line, prev, curr):
            return "CSV 第 \(line) 行时间戳非单调递增（前值 \(prev) ns，当前 \(curr) ns）。"
        case let .invalidDigitalLevel(line, value):
            return "CSV 第 \(line) 行数字电平非法：\"\(value)\"（仅允许 0 或 1）。"
        case let .csvPointLimitExceeded(count, maxCount):
            return "CSV 点数 \(count) 超出上限 \(maxCount)。"
        case let .pushPullContention(pin, owner):
            return "引脚 \(pin) 存在推挽争用：当前已由「\(owner)」推挽驱动。"
        case let .channelAlreadyDriven(channelID):
            return "通道 \(channelID) 已处于信号发生器激活状态，请先停止当前输出。"
        case let .domainMismatch(expected, actual):
            return "信号域不匹配：需要 \(expected.rawValue)，实际为 \(actual.rawValue)。"
        case let .invalidRestoreState(detail):
            return "无效的接入前恢复状态：\(detail)"
        }
    }
}

public enum GeneratorSweepMode: String, Codable, CaseIterable, Sendable, Equatable {
    case linear
    case logarithmic

    public var title: String {
        switch self {
        case .linear: return "线性扫频"
        case .logarithmic: return "对数扫频"
        }
    }
}

public struct GeneratorSweepSpec: Codable, Sendable, Equatable {
    public var startHz: Double
    public var endHz: Double
    public var durationNS: Int64
    public var mode: GeneratorSweepMode
    public var repeatSweep: Bool

    public init(
        startHz: Double = 10,
        endHz: Double = 500,
        durationNS: Int64 = 100_000_000,
        mode: GeneratorSweepMode = .linear,
        repeatSweep: Bool = true
    ) {
        self.startHz = startHz
        self.endHz = endHz
        self.durationNS = durationNS
        self.mode = mode
        self.repeatSweep = repeatSweep
    }

    public func validate(maxFrequencyHz: Double) throws {
        guard startHz.isFinite && startHz > 0 else { throw GeneratorValidationError.invalidFrequency(startHz) }
        guard endHz.isFinite && endHz > 0 else { throw GeneratorValidationError.invalidFrequency(endHz) }
        if startHz > maxFrequencyHz { throw GeneratorValidationError.frequencyTooHigh(requestedHz: startHz, maxHz: maxFrequencyHz) }
        if endHz > maxFrequencyHz { throw GeneratorValidationError.frequencyTooHigh(requestedHz: endHz, maxHz: maxFrequencyHz) }
        guard durationNS > 0 else { throw GeneratorValidationError.invalidDuration(durationNS) }
    }

    /// 连续相位积分（单位：周期数 cycles），确保扫频过程中相位严格连续、无跳变。
    public func phaseCycles(atNS timeNS: Int64) -> Double {
        guard durationNS > 0 else { return 0 }
        let clampedNS: Int64
        if repeatSweep {
            let rem = timeNS % durationNS
            clampedNS = rem < 0 ? rem + durationNS : rem
        } else {
            clampedNS = min(max(0, timeNS), durationNS)
        }
        let t = Double(clampedNS) / 1_000_000_000.0
        let T = Double(durationNS) / 1_000_000_000.0
        switch mode {
        case .linear:
            let slope = (endHz - startHz) / T
            return startHz * t + 0.5 * slope * t * t
        case .logarithmic:
            if abs(endHz - startHz) < 1e-9 {
                return startHz * t
            }
            let ratio = endHz / startHz
            let lnRatio = log(ratio)
            return startHz * T * (pow(ratio, t / T) - 1.0) / lnRatio
        }
    }

    public func instantaneousFrequencyHz(atNS timeNS: Int64) -> Double {
        guard durationNS > 0 else { return startHz }
        let clampedNS: Int64
        if repeatSweep {
            let rem = timeNS % durationNS
            clampedNS = rem < 0 ? rem + durationNS : rem
        } else {
            clampedNS = min(max(0, timeNS), durationNS)
        }
        let u = Double(clampedNS) / Double(durationNS)
        switch mode {
        case .linear:
            return startHz + (endHz - startHz) * u
        case .logarithmic:
            return startHz * pow(endHz / startHz, u)
        }
    }
}

public struct GeneratorAnalogBurstSpec: Codable, Sendable, Equatable {
    public var cycles: Int
    public var idleMillivolts: Int
    public var repeatCount: Int
    public var interBurstGapNS: Int64

    public init(cycles: Int = 3, idleMillivolts: Int = 0, repeatCount: Int = 1, interBurstGapNS: Int64 = 0) {
        self.cycles = cycles
        self.idleMillivolts = idleMillivolts
        self.repeatCount = repeatCount
        self.interBurstGapNS = interBurstGapNS
    }

    public func validate(limits: GeneratorAnalogLimits) throws {
        guard cycles >= 1 && cycles <= 10_000 else {
            throw GeneratorValidationError.burstLimitExceeded(count: cycles, maxCount: 10_000)
        }
        guard repeatCount >= 1 && repeatCount <= 1_000 else {
            throw GeneratorValidationError.burstLimitExceeded(count: repeatCount, maxCount: 1_000)
        }
        guard interBurstGapNS >= 0 else {
            throw GeneratorValidationError.invalidDuration(interBurstGapNS)
        }
        if idleMillivolts < limits.minMillivolts || idleMillivolts > limits.maxMillivolts {
            throw GeneratorValidationError.voltageOutOfRange(
                minMV: Double(idleMillivolts), maxMV: Double(idleMillivolts),
                allowedMin: limits.minMillivolts, allowedMax: limits.maxMillivolts
            )
        }
    }
}

public struct GeneratorDigitalBurstSpec: Codable, Sendable, Equatable {
    public var idleHigh: Bool
    public var widthNS: Int64
    public var gapNS: Int64
    public var pulseCount: Int
    public var driveMode: GeneratorDigitalDriveMode
    public var repeatCount: Int
    public var interBurstGapNS: Int64

    public init(
        idleHigh: Bool = false,
        widthNS: Int64 = 10_000,
        gapNS: Int64 = 90_000,
        pulseCount: Int = 4,
        driveMode: GeneratorDigitalDriveMode = .pushPull,
        repeatCount: Int = 1,
        interBurstGapNS: Int64 = 0
    ) {
        self.idleHigh = idleHigh
        self.widthNS = widthNS
        self.gapNS = gapNS
        self.pulseCount = pulseCount
        self.driveMode = driveMode
        self.repeatCount = repeatCount
        self.interBurstGapNS = interBurstGapNS
    }

    public var periodNS: Int64 { widthNS + gapNS }

    public var frequencyHz: Double {
        guard periodNS > 0 else { return 0 }
        return 1_000_000_000.0 / Double(periodNS)
    }

    public var totalDurationNS: Int64 {
        let oneBurst = Int64(pulseCount) * (widthNS + gapNS)
        return Int64(repeatCount) * oneBurst + Int64(max(0, repeatCount - 1)) * interBurstGapNS
    }

    public func validate(limits: GeneratorDigitalLimits = .default) throws {
        guard widthNS >= limits.minPulseWidthNS else {
            throw GeneratorValidationError.pulseTooNarrow(widthNS: widthNS, minWidthNS: limits.minPulseWidthNS)
        }
        guard gapNS >= limits.minPulseWidthNS else {
            throw GeneratorValidationError.pulseTooNarrow(widthNS: gapNS, minWidthNS: limits.minPulseWidthNS)
        }
        guard pulseCount >= 1 else {
            throw GeneratorValidationError.burstLimitExceeded(count: pulseCount, maxCount: limits.maxBurstEvents / 2)
        }
        guard repeatCount >= 1 else {
            throw GeneratorValidationError.burstLimitExceeded(count: repeatCount, maxCount: limits.maxBurstEvents / 2)
        }
        guard interBurstGapNS >= 0 else {
            throw GeneratorValidationError.invalidDuration(interBurstGapNS)
        }
        let totalEdges = pulseCount * repeatCount * 2
        if totalEdges > limits.maxBurstEvents {
            throw GeneratorValidationError.burstLimitExceeded(count: totalEdges, maxCount: limits.maxBurstEvents)
        }
        if frequencyHz > limits.maxFrequencyHz {
            throw GeneratorValidationError.frequencyTooHigh(requestedHz: frequencyHz, maxHz: limits.maxFrequencyHz)
        }
        if totalDurationNS > limits.maxTotalDurationNS {
            throw GeneratorValidationError.totalDurationExceeded(durationNS: totalDurationNS, maxDurationNS: limits.maxTotalDurationNS)
        }
    }

    /// 生成以 `startTimeNS` 为起点的确定性虚拟时间数字边沿事件列表。
    public func buildEdgeSchedule(startTimeNS: Int64 = 0) -> [(timeNS: Int64, high: Bool)] {
        var edges: [(Int64, Bool)] = []
        edges.reserveCapacity(pulseCount * repeatCount * 2)
        var t = startTimeNS
        for b in 0..<repeatCount {
            for _ in 0..<pulseCount {
                edges.append((t, !idleHigh))
                t += widthNS
                edges.append((t, idleHigh))
                t += gapNS
            }
            if b + 1 < repeatCount && interBurstGapNS > 0 {
                t += interBurstGapNS
            }
        }
        return edges
    }
}

public struct GeneratorCSVPoint: Codable, Sendable, Equatable {
    public let timeNS: Int64
    public let millivolts: Int
    public let digitalHigh: Bool

    public init(timeNS: Int64, millivolts: Int, digitalHigh: Bool) {
        self.timeNS = timeNS
        self.millivolts = millivolts
        self.digitalHigh = digitalHigh
    }
}

public struct GeneratorCSVWaveform: Codable, Sendable, Equatable {
    public let domain: GeneratorSignalDomain
    public let points: [GeneratorCSVPoint]
    public let interpolate: Bool
    public let loop: Bool
    public let sourceName: String

    public init(
        domain: GeneratorSignalDomain,
        points: [GeneratorCSVPoint],
        interpolate: Bool = true,
        loop: Bool = false,
        sourceName: String = "imported.csv"
    ) {
        self.domain = domain
        self.points = points
        self.interpolate = interpolate
        self.loop = loop
        self.sourceName = sourceName
    }

    public var durationNS: Int64 {
        guard let first = points.first, let last = points.last else { return 0 }
        return max(0, last.timeNS - first.timeNS)
    }

    public func evaluateMillivolts(atNS timeNS: Int64) -> Int {
        guard let first = points.first, let last = points.last else { return 0 }
        if points.count == 1 { return first.millivolts }
        let span = last.timeNS - first.timeNS
        let queryNS: Int64
        if loop && span > 0 {
            let offset = (timeNS - first.timeNS) % span
            queryNS = first.timeNS + (offset < 0 ? offset + span : offset)
        } else {
            queryNS = min(max(first.timeNS, timeNS), last.timeNS)
        }
        // 二分查找最后一个 <= queryNS 的点
        var lo = 0, hi = points.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if points[mid].timeNS <= queryNS { lo = mid } else { hi = mid - 1 }
        }
        if !interpolate || domain == .digital || lo == points.count - 1 {
            return points[lo].millivolts
        }
        let p0 = points[lo], p1 = points[lo + 1]
        let dt = p1.timeNS - p0.timeNS
        guard dt > 0 else { return p0.millivolts }
        let frac = Double(queryNS - p0.timeNS) / Double(dt)
        return Int((Double(p0.millivolts) + Double(p1.millivolts - p0.millivolts) * frac).rounded())
    }

    public func evaluateDigital(atNS timeNS: Int64) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        if points.count == 1 { return first.digitalHigh }
        let span = last.timeNS - first.timeNS
        let queryNS: Int64
        if loop && span > 0 {
            let offset = (timeNS - first.timeNS) % span
            queryNS = first.timeNS + (offset < 0 ? offset + span : offset)
        } else {
            queryNS = min(max(first.timeNS, timeNS), last.timeNS)
        }
        var lo = 0, hi = points.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if points[mid].timeNS <= queryNS { lo = mid } else { hi = mid - 1 }
        }
        return points[lo].digitalHigh
    }
}

public enum GeneratorCSVParser {
    public enum TimeUnit: Double, Sendable {
        case ns = 1.0
        case us = 1_000.0
        case ms = 1_000_000.0
        case s = 1_000_000_000.0
    }

    public enum ValueUnit: Sendable {
        case millivolts
        case volts
        case logic
    }

    public static func parse(
        _ text: String,
        domain: GeneratorSignalDomain,
        defaultTimeUnit: TimeUnit = .us,
        defaultValueUnit: ValueUnit? = nil,
        interpolate: Bool = true,
        loop: Bool = false,
        sourceName: String = "imported.csv",
        analogLimits: GeneratorAnalogLimits = .default,
        digitalLimits: GeneratorDigitalLimits = .default
    ) throws -> GeneratorCSVWaveform {
        var timeUnit = defaultTimeUnit
        var valueUnit = defaultValueUnit ?? (domain == .analog ? .millivolts : .logic)
        var points: [GeneratorCSVPoint] = []
        var sawHeader = false

        let rawLines = text.components(separatedBy: .newlines)
        for (idx, rawLine) in rawLines.enumerated() {
            let lineNo = idx + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("//") { continue }
            let cols = trimmed.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard cols.count >= 2 else {
                throw GeneratorValidationError.malformedCSVRow(line: lineNo, detail: "至少需要两列（时间, 数值）。")
            }
            // 检测首行表头并自动识别单位
            if !sawHeader && points.isEmpty && Double(cols[0]) == nil {
                sawHeader = true
                let h0 = cols[0].lowercased()
                let h1 = cols[1].lowercased()
                if h0.contains("ns") { timeUnit = .ns }
                else if h0.contains("us") || h0.contains("µs") { timeUnit = .us }
                else if h0.contains("ms") { timeUnit = .ms }
                else if h0.hasSuffix("_s") || h0 == "s" || h0.contains("(s)") { timeUnit = .s }

                if domain == .analog {
                    if h1.contains("mv") { valueUnit = .millivolts }
                    else if h1.contains("v") { valueUnit = .volts }
                } else {
                    valueUnit = .logic
                }
                continue
            }

            guard let rawT = Double(cols[0]), rawT.isFinite, rawT >= 0 else {
                throw GeneratorValidationError.malformedCSVRow(line: lineNo, detail: "无效时间列 \"\(cols[0])\"。")
            }
            let timeNS = Int64((rawT * timeUnit.rawValue).rounded())
            if let prev = points.last {
                if timeNS <= prev.timeNS {
                    throw GeneratorValidationError.nonMonotonicTimestamp(line: lineNo, previousNS: prev.timeNS, currentNS: timeNS)
                }
                if domain == .digital && (timeNS - prev.timeNS) < digitalLimits.minPulseWidthNS {
                    throw GeneratorValidationError.pulseTooNarrow(widthNS: timeNS - prev.timeNS, minWidthNS: digitalLimits.minPulseWidthNS)
                }
            }

            if domain == .analog {
                guard let rawV = Double(cols[1]), rawV.isFinite else {
                    throw GeneratorValidationError.malformedCSVRow(line: lineNo, detail: "无效模拟数值 \"\(cols[1])\"。")
                }
                let mvDouble = valueUnit == .volts ? rawV * 1000.0 : rawV
                if mvDouble < Double(analogLimits.minMillivolts) || mvDouble > Double(analogLimits.maxMillivolts) {
                    throw GeneratorValidationError.voltageOutOfRange(
                        minMV: mvDouble, maxMV: mvDouble,
                        allowedMin: analogLimits.minMillivolts, allowedMax: analogLimits.maxMillivolts
                    )
                }
                let mv = Int(mvDouble.rounded())
                points.append(GeneratorCSVPoint(timeNS: timeNS, millivolts: mv, digitalHigh: mv >= 1650))
            } else {
                let tok = cols[1].lowercased()
                let high: Bool
                if tok == "1" || tok == "high" || tok == "true" { high = true }
                else if tok == "0" || tok == "low" || tok == "false" { high = false }
                else {
                    throw GeneratorValidationError.invalidDigitalLevel(line: lineNo, value: cols[1])
                }
                points.append(GeneratorCSVPoint(timeNS: timeNS, millivolts: high ? 3300 : 0, digitalHigh: high))
            }

            if points.count > analogLimits.maxCSVPoints {
                throw GeneratorValidationError.csvPointLimitExceeded(count: points.count, maxCount: analogLimits.maxCSVPoints)
            }
        }

        guard !points.isEmpty else {
            throw GeneratorValidationError.emptyCSV
        }
        return GeneratorCSVWaveform(domain: domain, points: points, interpolate: interpolate, loop: loop, sourceName: sourceName)
    }
}

public struct GeneratorAnalogSpec: Sendable, Equatable {
    public var shape: WaveSettings.Shape
    public var offsetMillivolts: Double
    public var amplitudePeakToPeakMillivolts: Double
    public var frequencyHz: Double
    public var dutyPercent: Double
    public var phaseDegrees: Double
    public var sweep: GeneratorSweepSpec?
    public var burst: GeneratorAnalogBurstSpec?
    public var csv: GeneratorCSVWaveform?

    public init(
        shape: WaveSettings.Shape = .sine,
        offsetMillivolts: Double = 1650,
        amplitudePeakToPeakMillivolts: Double = 2640,
        frequencyHz: Double = 50,
        dutyPercent: Double = 50,
        phaseDegrees: Double = 0,
        sweep: GeneratorSweepSpec? = nil,
        burst: GeneratorAnalogBurstSpec? = nil,
        csv: GeneratorCSVWaveform? = nil
    ) {
        self.shape = shape
        self.offsetMillivolts = offsetMillivolts
        self.amplitudePeakToPeakMillivolts = amplitudePeakToPeakMillivolts
        self.frequencyHz = frequencyHz
        self.dutyPercent = dutyPercent
        self.phaseDegrees = phaseDegrees
        self.sweep = sweep
        self.burst = burst
        self.csv = csv
    }

    public init(legacy wave: WaveSettings, phaseDegrees: Double = 0) {
        self.shape = wave.shape
        if wave.shape == .dc {
            self.offsetMillivolts = Double(wave.low)
            self.amplitudePeakToPeakMillivolts = 0
        } else {
            self.offsetMillivolts = Double(wave.low + wave.high) / 2.0
            self.amplitudePeakToPeakMillivolts = Double(wave.high - wave.low)
        }
        self.frequencyHz = Double(wave.hz)
        self.dutyPercent = Double(wave.duty)
        self.phaseDegrees = phaseDegrees
        self.sweep = nil
        self.burst = nil
        self.csv = nil
    }

    public var minMillivolts: Double {
        shape == .dc ? offsetMillivolts : offsetMillivolts - amplitudePeakToPeakMillivolts / 2.0
    }

    public var maxMillivolts: Double {
        shape == .dc ? offsetMillivolts : offsetMillivolts + amplitudePeakToPeakMillivolts / 2.0
    }

    public func validate(limits: GeneratorAnalogLimits = .default) throws {
        if let csv {
            guard csv.domain == .analog else {
                throw GeneratorValidationError.domainMismatch(expected: .analog, actual: csv.domain)
            }
            guard !csv.points.isEmpty else { throw GeneratorValidationError.emptyCSV }
            for pt in csv.points {
                if pt.millivolts < limits.minMillivolts || pt.millivolts > limits.maxMillivolts {
                    throw GeneratorValidationError.voltageOutOfRange(
                        minMV: Double(pt.millivolts), maxMV: Double(pt.millivolts),
                        allowedMin: limits.minMillivolts, allowedMax: limits.maxMillivolts
                    )
                }
            }
            return
        }

        guard offsetMillivolts.isFinite && amplitudePeakToPeakMillivolts.isFinite && amplitudePeakToPeakMillivolts >= 0 else {
            throw GeneratorValidationError.voltageOutOfRange(
                minMV: minMillivolts, maxMV: maxMillivolts,
                allowedMin: limits.minMillivolts, allowedMax: limits.maxMillivolts
            )
        }
        guard phaseDegrees.isFinite else { throw GeneratorValidationError.invalidPhase(phaseDegrees) }

        if minMillivolts < Double(limits.minMillivolts) - 1e-6 || maxMillivolts > Double(limits.maxMillivolts) + 1e-6 {
            throw GeneratorValidationError.voltageOutOfRange(
                minMV: minMillivolts, maxMV: maxMillivolts,
                allowedMin: limits.minMillivolts, allowedMax: limits.maxMillivolts
            )
        }

        if shape != .dc {
            if amplitudePeakToPeakMillivolts <= 0 {
                throw GeneratorValidationError.voltageOutOfRange(
                    minMV: minMillivolts, maxMV: maxMillivolts,
                    allowedMin: limits.minMillivolts, allowedMax: limits.maxMillivolts
                )
            }
            if shape == .square && (!dutyPercent.isFinite || dutyPercent < 1.0 || dutyPercent > 99.0) {
                throw GeneratorValidationError.invalidDuty(dutyPercent)
            }
            if let sweep {
                try sweep.validate(maxFrequencyHz: limits.maxFrequencyHz)
            } else {
                guard frequencyHz.isFinite && frequencyHz > 0 else {
                    throw GeneratorValidationError.invalidFrequency(frequencyHz)
                }
                if frequencyHz > limits.maxFrequencyHz {
                    throw GeneratorValidationError.frequencyTooHigh(requestedHz: frequencyHz, maxHz: limits.maxFrequencyHz)
                }
            }
            if let burst {
                try burst.validate(limits: limits)
            }
        }
    }

    /// 按虚拟时间 `timeNS` 求值（mV）。若处于有限突发序列或非循环 CSV 结束之后，返回 `nil` 表示已结束。
    public func evaluateMillivolts(atNS timeNS: Int64) -> Int? {
        guard timeNS >= 0 else { return nil }
        if let csv {
            if !csv.loop, let last = csv.points.last, timeNS > last.timeNS { return nil }
            return csv.evaluateMillivolts(atNS: timeNS)
        }
        if shape == .dc {
            return Int(offsetMillivolts.rounded())
        }

        let phaseOffsetCycles = phaseDegrees / 360.0
        var activeCycles: Double

        if let sweep {
            if !sweep.repeatSweep && timeNS > sweep.durationNS { return nil }
            activeCycles = sweep.phaseCycles(atNS: timeNS) + phaseOffsetCycles
        } else if let burst {
            let periodNS = 1_000_000_000.0 / frequencyHz
            let oneBurstNS = periodNS * Double(burst.cycles)
            let strideNS = oneBurstNS + Double(burst.interBurstGapNS)
            let totalNS = Double(burst.repeatCount) * oneBurstNS + Double(max(0, burst.repeatCount - 1)) * Double(burst.interBurstGapNS)
            let t = Double(timeNS)
            if t > totalNS + 1e-3 { return nil }
            let burstIndex = strideNS > 0 ? min(burst.repeatCount - 1, Int(floor(t / strideNS))) : 0
            let localT = t - Double(burstIndex) * strideNS
            if localT > oneBurstNS + 1e-3 {
                return burst.idleMillivolts
            }
            activeCycles = (localT / periodNS) + phaseOffsetCycles
        } else {
            activeCycles = (Double(timeNS) / 1_000_000_000.0) * frequencyHz + phaseOffsetCycles
        }

        var frac = activeCycles.truncatingRemainder(dividingBy: 1.0)
        if frac < 0 { frac += 1.0 }

        let unit: Double
        switch shape {
        case .dc:
            return Int(offsetMillivolts.rounded())
        case .sine:
            unit = 0.5 + 0.5 * sin(2.0 * Double.pi * frac)
        case .triangle:
            unit = 1.0 - abs(2.0 * frac - 1.0)
        case .square:
            unit = frac < (dutyPercent / 100.0) ? 1.0 : 0.0
        case .saw:
            unit = frac
        }
        return Int((minMillivolts + amplitudePeakToPeakMillivolts * unit).rounded())
    }

    public var isFiniteDuration: Bool {
        if let csv { return !csv.loop }
        if let sweep { return !sweep.repeatSweep }
        return burst != nil
    }

    public var summaryDescription: String {
        if let csv {
            return "CSV(\(csv.points.count)点\(csv.loop ? "·循环" : ""))"
        }
        if shape == .dc {
            return String(format: "直流 %.0f mV", offsetMillivolts)
        }
        var parts: [String] = [shape.title]
        if let sweep {
            parts.append(String(format: "%@ %.0f→%.0f Hz/%.0f ms", sweep.mode.title, sweep.startHz, sweep.endHz, Double(sweep.durationNS) / 1_000_000.0))
        } else {
            parts.append(String(format: "%.0f Hz", frequencyHz))
        }
        parts.append(String(format: "%.0f–%.0f mV", minMillivolts, maxMillivolts))
        if abs(phaseDegrees.truncatingRemainder(dividingBy: 360.0)) > 0.01 {
            parts.append(String(format: "φ=%.0f°", phaseDegrees))
        }
        if let burst {
            parts.append("突发 \(burst.cycles)×\(burst.repeatCount)")
        }
        return parts.joined(separator: " · ")
    }
}

public enum GeneratorPreAttachState: Sendable, Equatable {
    case analog(restoreLevel: Int, millivolts: Int, wasWaveActive: Bool)
    case digital(pin: String, high: Bool, driveMode: GeneratorDigitalDriveMode, previousOwner: String?)
}

public struct GeneratorOutputEvent: Sendable, Equatable {
    public let timeNS: Int64
    public let channelID: String
    public let domain: GeneratorSignalDomain
    public let millivolts: Int?
    public let digitalHigh: Bool?
    public let isRestoreEvent: Bool

    public init(
        timeNS: Int64,
        channelID: String,
        domain: GeneratorSignalDomain,
        millivolts: Int? = nil,
        digitalHigh: Bool? = nil,
        isRestoreEvent: Bool = false
    ) {
        self.timeNS = timeNS
        self.channelID = channelID
        self.domain = domain
        self.millivolts = millivolts
        self.digitalHigh = digitalHigh
        self.isRestoreEvent = isRestoreEvent
    }
}

public enum GeneratorChannelStatus: String, Sendable, Equatable {
    case idle
    case running
    case completed
    case stopped
    case cancelled
}

public struct GeneratorPinDriverClaim: Sendable, Equatable {
    public let pin: String
    public let owner: String
    public let driveMode: GeneratorDigitalDriveMode

    public init(pin: String, owner: String, driveMode: GeneratorDigitalDriveMode) {
        self.pin = pin.uppercased()
        self.owner = owner
        self.driveMode = driveMode
    }
}

/// 虚拟时间驱动的信号发生器调度引擎：
/// 统一约束模拟量范围、数字线驱动方式与争用冲突，支持扫频/相位/偏置/突发/CSV，
/// 并在停止、取消或有限序列结束时恢复接入前状态且不再遗留任何新事件。
public struct VirtualSignalGeneratorEngine: Sendable {
    public struct ActiveChannel: Sendable {
        public let channelID: String
        public let pin: String
        public let domain: GeneratorSignalDomain
        public let preAttachState: GeneratorPreAttachState
        public let startTimeNS: Int64
        public var status: GeneratorChannelStatus
        public var analogSpec: GeneratorAnalogSpec?
        public var analogSampleStepNS: Int64
        public var nextSampleTimeNS: Int64
        public var digitalSchedule: [(timeNS: Int64, high: Bool)]
        public var digitalCursor: Int
        public var driveMode: GeneratorDigitalDriveMode
    }

    public private(set) var currentVirtualTimeNS: Int64 = 0
    public private(set) var externalDrivers: [String: GeneratorPinDriverClaim] = [:]
    public private(set) var channels: [String: ActiveChannel] = [:]
    public private(set) var emittedEvents: [GeneratorOutputEvent] = []
    public private(set) var restoredStates: [String: GeneratorPreAttachState] = [:]
    public let analogLimits: GeneratorAnalogLimits
    public let digitalLimits: GeneratorDigitalLimits

    public init(
        analogLimits: GeneratorAnalogLimits = .default,
        digitalLimits: GeneratorDigitalLimits = .default
    ) {
        self.analogLimits = analogLimits
        self.digitalLimits = digitalLimits
    }

    public mutating func registerExternalDriver(pin: String, owner: String, driveMode: GeneratorDigitalDriveMode) {
        let key = pin.uppercased()
        externalDrivers[key] = GeneratorPinDriverClaim(pin: key, owner: owner, driveMode: driveMode)
    }

    public mutating func unregisterExternalDriver(pin: String) {
        externalDrivers.removeValue(forKey: pin.uppercased())
    }

    private func checkContention(pin: String, requestedDrive: GeneratorDigitalDriveMode) throws {
        let key = pin.uppercased()
        if let ext = externalDrivers[key] {
            if ext.driveMode == .pushPull || requestedDrive == .pushPull {
                throw GeneratorValidationError.pushPullContention(pin: key, existingOwner: ext.owner)
            }
        }
        for (_, ch) in channels where ch.status == .running && ch.pin == key {
            if ch.driveMode == .pushPull || requestedDrive == .pushPull {
                throw GeneratorValidationError.pushPullContention(pin: key, existingOwner: ch.channelID)
            }
        }
    }

    @discardableResult
    public mutating func startAnalog(
        channelID: String,
        pin: String,
        spec: GeneratorAnalogSpec,
        preAttachState: GeneratorPreAttachState,
        sampleStepNS: Int64 = 50_000
    ) throws -> GeneratorOutputEvent {
        if let existing = channels[channelID], existing.status == .running {
            throw GeneratorValidationError.channelAlreadyDriven(channelID: channelID)
        }
        guard case let .analog(restoreLevel, _, _) = preAttachState, (0...100).contains(restoreLevel) else {
            throw GeneratorValidationError.invalidRestoreState("模拟通道需要合法的接入前传感器电平 (0–100%)。")
        }
        guard sampleStepNS > 0 else { throw GeneratorValidationError.invalidDuration(sampleStepNS) }
        try spec.validate(limits: analogLimits)

        let firstMV = spec.evaluateMillivolts(atNS: 0) ?? Int(spec.offsetMillivolts.rounded())
        let firstEvent = GeneratorOutputEvent(
            timeNS: currentVirtualTimeNS,
            channelID: channelID,
            domain: .analog,
            millivolts: firstMV,
            digitalHigh: nil,
            isRestoreEvent: false
        )
        emittedEvents.append(firstEvent)
        channels[channelID] = ActiveChannel(
            channelID: channelID,
            pin: pin.uppercased(),
            domain: .analog,
            preAttachState: preAttachState,
            startTimeNS: currentVirtualTimeNS,
            status: .running,
            analogSpec: spec,
            analogSampleStepNS: sampleStepNS,
            nextSampleTimeNS: currentVirtualTimeNS + sampleStepNS,
            digitalSchedule: [],
            digitalCursor: 0,
            driveMode: .pushPull
        )
        return firstEvent
    }

    public mutating func startDigitalBurst(
        channelID: String,
        pin: String,
        burst: GeneratorDigitalBurstSpec,
        preAttachState: GeneratorPreAttachState
    ) throws {
        if let existing = channels[channelID], existing.status == .running {
            throw GeneratorValidationError.channelAlreadyDriven(channelID: channelID)
        }
        guard case .digital = preAttachState else {
            throw GeneratorValidationError.invalidRestoreState("数字通道需要数字接入前状态。")
        }
        try burst.validate(limits: digitalLimits)
        try checkContention(pin: pin, requestedDrive: burst.driveMode)

        let schedule = burst.buildEdgeSchedule(startTimeNS: currentVirtualTimeNS)
        channels[channelID] = ActiveChannel(
            channelID: channelID,
            pin: pin.uppercased(),
            domain: .digital,
            preAttachState: preAttachState,
            startTimeNS: currentVirtualTimeNS,
            status: .running,
            analogSpec: nil,
            analogSampleStepNS: 0,
            nextSampleTimeNS: 0,
            digitalSchedule: schedule,
            digitalCursor: 0,
            driveMode: burst.driveMode
        )
    }

    public mutating func startDigitalCSV(
        channelID: String,
        pin: String,
        csv: GeneratorCSVWaveform,
        driveMode: GeneratorDigitalDriveMode = .pushPull,
        preAttachState: GeneratorPreAttachState
    ) throws {
        if let existing = channels[channelID], existing.status == .running {
            throw GeneratorValidationError.channelAlreadyDriven(channelID: channelID)
        }
        guard csv.domain == .digital else {
            throw GeneratorValidationError.domainMismatch(expected: .digital, actual: csv.domain)
        }
        guard !csv.points.isEmpty else { throw GeneratorValidationError.emptyCSV }
        guard case .digital = preAttachState else {
            throw GeneratorValidationError.invalidRestoreState("数字 CSV 通道需要数字接入前状态。")
        }
        try checkContention(pin: pin, requestedDrive: driveMode)

        let base = currentVirtualTimeNS
        let schedule = csv.points.map { (timeNS: base + $0.timeNS, high: $0.digitalHigh) }
        channels[channelID] = ActiveChannel(
            channelID: channelID,
            pin: pin.uppercased(),
            domain: .digital,
            preAttachState: preAttachState,
            startTimeNS: base,
            status: .running,
            analogSpec: nil,
            analogSampleStepNS: 0,
            nextSampleTimeNS: 0,
            digitalSchedule: schedule,
            digitalCursor: 0,
            driveMode: driveMode
        )
    }

    /// 按虚拟时间推进所有运行中的通道；已停止或取消的通道绝不产生任何新事件。
    @discardableResult
    public mutating func advance(toVirtualTimeNS targetTimeNS: Int64) -> [GeneratorOutputEvent] {
        guard targetTimeNS >= currentVirtualTimeNS else { return [] }
        var produced: [GeneratorOutputEvent] = []
        let activeIDs = channels.keys.sorted()

        for id in activeIDs {
            guard var ch = channels[id], ch.status == .running else { continue }
            switch ch.domain {
            case .analog:
                guard let spec = ch.analogSpec else { continue }
                while ch.nextSampleTimeNS <= targetTimeNS {
                    let relNS = ch.nextSampleTimeNS - ch.startTimeNS
                    if let mv = spec.evaluateMillivolts(atNS: relNS) {
                        let ev = GeneratorOutputEvent(
                            timeNS: ch.nextSampleTimeNS,
                            channelID: id,
                            domain: .analog,
                            millivolts: mv,
                            digitalHigh: nil,
                            isRestoreEvent: false
                        )
                        produced.append(ev)
                        ch.nextSampleTimeNS += ch.analogSampleStepNS
                    } else {
                        ch.status = .completed
                        let restore = makeRestoreEvent(channel: ch, atNS: ch.nextSampleTimeNS)
                        produced.append(restore)
                        restoredStates[id] = ch.preAttachState
                        break
                    }
                }
            case .digital:
                while ch.digitalCursor < ch.digitalSchedule.count {
                    let item = ch.digitalSchedule[ch.digitalCursor]
                    if item.timeNS > targetTimeNS { break }
                    let ev = GeneratorOutputEvent(
                        timeNS: item.timeNS,
                        channelID: id,
                        domain: .digital,
                        millivolts: nil,
                        digitalHigh: item.high,
                        isRestoreEvent: false
                    )
                    produced.append(ev)
                    ch.digitalCursor += 1
                }
                if ch.digitalCursor >= ch.digitalSchedule.count {
                    ch.status = .completed
                    let endTime = ch.digitalSchedule.last?.timeNS ?? targetTimeNS
                    let restore = makeRestoreEvent(channel: ch, atNS: endTime)
                    produced.append(restore)
                    restoredStates[id] = ch.preAttachState
                }
            }
            channels[id] = ch
        }

        currentVirtualTimeNS = targetTimeNS
        produced.sort { lhs, rhs in
            if lhs.timeNS != rhs.timeNS { return lhs.timeNS < rhs.timeNS }
            return lhs.channelID < rhs.channelID
        }
        emittedEvents.append(contentsOf: produced)
        return produced
    }

    @discardableResult
    public mutating func stop(channelID: String, atVirtualTimeNS timeNS: Int64? = nil) -> GeneratorOutputEvent? {
        terminate(channelID: channelID, finalStatus: .stopped, atVirtualTimeNS: timeNS)
    }

    @discardableResult
    public mutating func cancel(channelID: String, atVirtualTimeNS timeNS: Int64? = nil) -> GeneratorOutputEvent? {
        terminate(channelID: channelID, finalStatus: .cancelled, atVirtualTimeNS: timeNS)
    }

    private mutating func terminate(
        channelID: String,
        finalStatus: GeneratorChannelStatus,
        atVirtualTimeNS timeNS: Int64?
    ) -> GeneratorOutputEvent? {
        guard var ch = channels[channelID], ch.status == .running else { return nil }
        let stamp = max(currentVirtualTimeNS, timeNS ?? currentVirtualTimeNS)
        currentVirtualTimeNS = stamp
        ch.status = finalStatus
        ch.digitalCursor = ch.digitalSchedule.count
        channels[channelID] = ch
        let restore = makeRestoreEvent(channel: ch, atNS: stamp)
        emittedEvents.append(restore)
        restoredStates[channelID] = ch.preAttachState
        return restore
    }

    private func makeRestoreEvent(channel: ActiveChannel, atNS timeNS: Int64) -> GeneratorOutputEvent {
        switch channel.preAttachState {
        case let .analog(_, mv, _):
            return GeneratorOutputEvent(
                timeNS: timeNS, channelID: channel.channelID, domain: .analog,
                millivolts: mv, digitalHigh: nil, isRestoreEvent: true
            )
        case let .digital(_, high, _, _):
            return GeneratorOutputEvent(
                timeNS: timeNS, channelID: channel.channelID, domain: .digital,
                millivolts: nil, digitalHigh: high, isRestoreEvent: true
            )
        }
    }
}

/// 比较信号发生器输入设定与固件/仪器换算结果（ADC 12 位码或 TIM 输入捕获周期/脉宽）。
public struct GeneratorVerificationComparison: Sendable, Equatable {
    public let metricName: String
    public let expectedValue: Double
    public let observedValue: Double
    public let tolerance: Double
    public let passed: Bool

    public var delta: Double { abs(observedValue - expectedValue) }

    public static func compareADC(
        targetMillivolts: Int,
        observedRaw12Bit: UInt32,
        vrefMillivolts: Int = 3300,
        toleranceLSB: Int = 2
    ) -> GeneratorVerificationComparison {
        let expectedCode = Double((targetMillivolts * 4095 + vrefMillivolts / 2) / vrefMillivolts)
        let observed = Double(observedRaw12Bit)
        let tol = Double(toleranceLSB)
        return GeneratorVerificationComparison(
            metricName: "ADC 12-bit 换算",
            expectedValue: expectedCode,
            observedValue: observed,
            tolerance: tol,
            passed: abs(observed - expectedCode) <= tol
        )
    }

    public static func compareTIMCapture(
        expectedPeriodNS: Int64,
        observedPeriodNS: Int64,
        toleranceNS: Int64 = 1_000
    ) -> GeneratorVerificationComparison {
        let exp = Double(expectedPeriodNS)
        let obs = Double(observedPeriodNS)
        let tol = Double(toleranceNS)
        return GeneratorVerificationComparison(
            metricName: "TIM 输入捕获周期 (ns)",
            expectedValue: exp,
            observedValue: obs,
            tolerance: tol,
            passed: abs(obs - exp) <= tol
        )
    }
}

// MARK: - LabSession Integration (Backward Compatible + Extended)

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

    /// 配置信号发生器 2.0 扩展模拟模式（支持相位、偏置、扫频、突发序列及 CSV 任意波形；传入 `nil` 时停止并恢复接入前传感器电平）。
    public func configureExtendedAnalogGenerator(
        _ id: UUID,
        spec: GeneratorAnalogSpec?,
        restoreLevel: Int
    ) throws {
        guard let module = settings.lessons.first(where: { $0.id == id && $0.kind.isAnalog }),
              (0...100).contains(restoreLevel) else {
            throw LabFailure("请检查模拟通道与接入前恢复电平。")
        }
        if let spec {
            try spec.validate(limits: .default)
        }
        let resume = running
        try pause()
        do {
            let name = "sysbus.\(module.device)wave"
            if let spec {
                if let csv = spec.csv {
                    let csvPath = directory.appendingPathComponent("gen-\(module.device).csv")
                    let lines = csv.points.map { "\($0.timeNS),\($0.millivolts)" }.joined(separator: "\n")
                    try lines.write(to: csvPath, atomically: true, encoding: .utf8)
                    try command("\(name) LoadCustomSamples \"\(csvPath.path)\" \(csv.loop ? 1 : 0)")
                } else if let sweep = spec.sweep {
                    let low = Int(spec.minMillivolts.rounded())
                    let high = Int(spec.maxMillivolts.rounded())
                    let durUS = max(1, sweep.durationNS / 1_000)
                    let logMode = sweep.mode == .logarithmic ? 1 : 0
                    let rep = sweep.repeatSweep ? 1 : 0
                    let cmd = String(
                        format: "%@ ConfigureSweep %d %d %d %.3f %.3f %lld %d %.3f %d",
                        name, spec.shape.rawValue, low, high,
                        sweep.startHz, sweep.endHz, durUS, logMode, spec.phaseDegrees, rep
                    )
                    try command(cmd)
                } else {
                    let low = Int(spec.minMillivolts.rounded())
                    let high = spec.shape == .dc ? low : Int(spec.maxMillivolts.rounded())
                    let freq = spec.shape == .dc ? 1 : Int(spec.frequencyHz.rounded())
                    let duty = spec.shape == .square ? Int(spec.dutyPercent.rounded()) : 50
                    let burstCycles = spec.burst?.cycles ?? 0
                    let cmd = String(
                        format: "%@ ConfigureExtended %d %d %d %d %d %.3f %d",
                        name, spec.shape.rawValue, low, high, freq, duty, spec.phaseDegrees, burstCycles
                    )
                    try command(cmd)
                }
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

    /// 虚拟时间驱动的数字突发序列发生器：支持中途取消并在结束或取消后严格恢复接入前引脚电平。
    public func runDigitalGeneratorBurst(
        pin: Pin,
        spec: GeneratorDigitalBurstSpec,
        preAttachHigh: Bool,
        cancellation: DebugCancellationToken? = nil
    ) throws -> Bool {
        try spec.validate(limits: .default)
        let resume = running
        try pause()
        var cancelled = false
        do {
            let widthUS = max(1, Int(spec.widthNS / 1_000))
            let gapUS = max(1, Int(spec.gapNS / 1_000))
            let interGapUS = max(0, Int(spec.interBurstGapNS / 1_000))
            outer: for b in 0..<spec.repeatCount {
                for _ in 0..<spec.pulseCount {
                    if cancellation?.isCancelled == true {
                        cancelled = true
                        break outer
                    }
                    try drive(pin, high: !spec.idleHigh)
                    try advanceUS(widthUS)
                    if cancellation?.isCancelled == true {
                        cancelled = true
                        break outer
                    }
                    try drive(pin, high: spec.idleHigh)
                    try advanceUS(gapUS)
                }
                if b + 1 < spec.repeatCount && interGapUS > 0 {
                    if cancellation?.isCancelled == true {
                        cancelled = true
                        break outer
                    }
                    try advanceUS(interGapUS)
                }
            }
            // 结束或取消后严格恢复接入前状态
            try drive(pin, high: preAttachHigh)
        } catch {
            try? drive(pin, high: preAttachHigh)
            if resume { try? start() }
            throw error
        }
        if resume { try start() }
        return !cancelled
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
