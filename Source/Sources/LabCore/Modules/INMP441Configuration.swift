import Foundation

public enum INMP441Channel: String, Codable, CaseIterable, Identifiable, Sendable {
    case left = "left"
    case right = "right"

    public var id: String { rawValue }
    public var title: String { self == .left ? "左声道 (L/R = GND)" : "右声道 (L/R = VDD)" }
    public var shortLabel: String { self == .left ? "L" : "R" }
}

public enum INMP441SignalSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case sine = "sine"
    case dualTone = "dual_tone"
    case chirp = "chirp"
    case speech = "speech"
    case whiteNoise = "white_noise"
    case impulse = "impulse"
    case silence = "silence"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .sine: return "单频正弦波"
        case .dualTone: return "双音合成"
        case .chirp: return "线性扫频"
        case .speech: return "模拟人声"
        case .whiteNoise: return "环境白噪声"
        case .impulse: return "敲击脉冲"
        case .silence: return "静音 (仅本底噪声)"
        }
    }
}

public struct INMP441Configuration: Codable, Equatable, Sendable {
    public var micName: String
    public var bus: I2SBus
    public var channel: INMP441Channel
    public var source: INMP441SignalSource
    public var splDb: Double
    public var frequencyHz: Int
    public var secondaryFrequencyHz: Int
    public var digitalGainDb: Double
    public var noiseFloorEnabled: Bool
    public var highPassEnabled: Bool
    public var muted: Bool

    public init(
        micName: String = "INMP441-L",
        bus: I2SBus = .i2s3,
        channel: INMP441Channel = .left,
        source: INMP441SignalSource = .sine,
        splDb: Double = 94.0,
        frequencyHz: Int = 1000,
        secondaryFrequencyHz: Int = 2500,
        digitalGainDb: Double = 0.0,
        noiseFloorEnabled: Bool = true,
        highPassEnabled: Bool = true,
        muted: Bool = false
    ) {
        self.micName = micName
        self.bus = bus
        self.channel = channel
        self.source = source
        self.splDb = splDb
        self.frequencyHz = frequencyHz
        self.secondaryFrequencyHz = secondaryFrequencyHz
        self.digitalGainDb = digitalGainDb
        self.noiseFloorEnabled = noiseFloorEnabled
        self.highPassEnabled = highPassEnabled
        self.muted = muted
    }

    public func checked() throws -> INMP441Configuration {
        var copy = self
        copy.micName = micName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(copy.micName.count) else {
            throw LabFailure("INMP441 麦克风名称须为 1–40 个字符。")
        }
        guard (30.0...125.0).contains(splDb) else {
            throw LabFailure("INMP441 声压级 (SPL) 须在 30–125 dB SPL 之间（AOP 声学过载点为 120 dB SPL）。")
        }
        guard (60...15000).contains(frequencyHz) else {
            throw LabFailure("INMP441 主频率须在有效频响 60–15000 Hz 之间。")
        }
        guard (60...15000).contains(secondaryFrequencyHz) else {
            throw LabFailure("INMP441 辅助频率须在有效频响 60–15000 Hz 之间。")
        }
        guard (-12.0...24.0).contains(digitalGainDb) else {
            throw LabFailure("INMP441 数字增益须在 -12 dB 至 +24 dB 之间。")
        }
        return copy
    }
}

public struct INMP441Attachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: INMP441Configuration
    public var device: String { "inmp441_\(config.bus.rawValue)_\(config.channel.rawValue)" }

    public init(id: UUID, name: String, config: INMP441Configuration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct INMP441AcousticMetrics: Equatable, Sendable {
    public let dbfs: Double
    public let estimatedSplDb: Double
    public let peak24Bit: Int32
    public let peak16Bit: Int
    public let clipped: Bool
}

public enum INMP441AcousticModel {
    /// INMP441 datasheet nominal constants:
    /// Sensitivity = -26 dBFS @ 94 dB SPL (1 Pa, 1 kHz), AOP = 120 dB SPL, SNR = 61 dBA.
    public static let referenceSplDb: Double = 94.0
    public static let sensitivityDbfs: Double = -26.0
    public static let acousticOverloadPointSplDb: Double = 120.0
    public static let noiseFloorDbfs: Double = -87.0

    /// Convert acoustic SPL (dB SPL) + optional digital gain to RMS dBFS (clamped at 0 dBFS).
    public static func splToDbfs(splDb: Double, digitalGainDb: Double = 0.0) -> Double {
        let raw = sensitivityDbfs + (splDb - referenceSplDb) + digitalGainDb
        return min(0.0, max(-96.0, raw))
    }

    /// Inverse mapping: RMS dBFS -> estimated dB SPL (at given digital gain).
    public static func dbfsToSpl(dbfs: Double, digitalGainDb: Double = 0.0) -> Double {
        referenceSplDb + (dbfs - sensitivityDbfs - digitalGainDb)
    }

    /// True if acoustic input exceeds INMP441 AOP (120 dB SPL) or digital gain pushes peak above 0 dBFS.
    public static func isOverloaded(splDb: Double, digitalGainDb: Double = 0.0) -> Bool {
        splDb > acousticOverloadPointSplDb || (sensitivityDbfs + (splDb - referenceSplDb) + digitalGainDb) > -0.1
    }

    /// Pack a 24-bit signed PCM sample into a 32-bit MSB-first I²S slot word (bits [31:8], lower 8 bits = 0).
    public static func pack24BitI2SWord(_ sample24: Int32) -> UInt32 {
        let clamped = max(-8_388_608, min(8_388_607, Int(sample24)))
        return UInt32(bitPattern: Int32(clamped)) << 8
    }

    /// Unpack a 32-bit MSB-first I²S slot word back to sign-extended 24-bit signed integer.
    public static func unpack24BitI2SWord(_ word: UInt32) -> Int32 {
        Int32(bitPattern: word) >> 8
    }

    /// Convert a 24-bit signed sample to 16-bit PCM (top 16 bits).
    public static func toPCM16(_ sample24: Int32) -> Int16 {
        let scaled = Int(sample24) >> 8
        return Int16(max(-32768, min(32767, scaled)))
    }

    /// Synthesize mono 24-bit PCM samples for offline verification / preview.
    public static func synthesize24Bit(
        source: INMP441SignalSource,
        splDb: Double,
        frequencyHz: Int,
        secondaryFrequencyHz: Int = 2500,
        digitalGainDb: Double = 0.0,
        sampleRateHz: Int = 16000,
        frames: Int = 256,
        noiseFloorEnabled: Bool = false,
        muted: Bool = false
    ) -> [Int32] {
        guard frames > 0 else { return [] }
        let sr = Double(max(8000, sampleRateHz))
        let dbfs = splToDbfs(splDb: splDb, digitalGainDb: digitalGainDb)
        // Peak amplitude for sine wave = RMS * sqrt(2)
        let peakLinear = min(1.0, pow(10.0, dbfs / 20.0) * sqrt(2.0))
        let max24 = 8_388_607.0
        let noiseLinear = pow(10.0, noiseFloorDbfs / 20.0)
        var rng: UInt32 = 0x12345678
        func nextNoise() -> Double {
            rng = rng &* 1664525 &+ 1013904223
            let u = Double(Int32(bitPattern: rng)) / Double(Int32.max)
            return u * noiseLinear
        }

        var out: [Int32] = []
        out.reserveCapacity(frames)
        for i in 0..<frames {
            let t = Double(i) / sr
            var v = 0.0
            if !muted {
                switch source {
                case .sine:
                    v = sin(2.0 * .pi * Double(frequencyHz) * t) * peakLinear
                case .dualTone:
                    v = 0.5 * (sin(2.0 * .pi * Double(frequencyHz) * t) + sin(2.0 * .pi * Double(secondaryFrequencyHz) * t)) * peakLinear
                case .chirp:
                    let progress = Double(i) / Double(max(1, frames - 1))
                    let f0 = Double(frequencyHz)
                    let f1 = Double(secondaryFrequencyHz)
                    let instPhase = 2.0 * .pi * (f0 * t + 0.5 * (f1 - f0) * progress * t)
                    v = sin(instPhase) * peakLinear
                case .speech:
                    let env = 0.5 + 0.5 * sin(2.0 * .pi * 4.0 * t)
                    let f = Double(frequencyHz)
                    v = env * (0.55 * sin(2.0 * .pi * f * t) + 0.30 * sin(2.0 * .pi * f * 2.5 * t) + 0.15 * sin(2.0 * .pi * f * 4.0 * t)) * peakLinear
                case .whiteNoise:
                    rng = rng &* 1664525 &+ 1013904223
                    let u = Double(Int32(bitPattern: rng)) / Double(Int32.max)
                    v = u * peakLinear
                case .impulse:
                    v = (i == 0) ? peakLinear : (i < 12 ? peakLinear * exp(-Double(i) * 0.45) : 0.0)
                case .silence:
                    v = 0.0
                }
            }
            if noiseFloorEnabled {
                v += nextNoise()
            }
            let clamped = max(-1.0, min(1.0, v))
            out.append(Int32(max(-8_388_608, min(8_388_607, Int((clamped * max24).rounded())))))
        }
        return out
    }

    /// Compute acoustic metrics from 24-bit signed PCM samples.
    public static func computeMetrics(_ samples: [Int32], digitalGainDb: Double = 0.0) -> INMP441AcousticMetrics {
        guard !samples.isEmpty else {
            return INMP441AcousticMetrics(dbfs: -96, estimatedSplDb: 24, peak24Bit: 0, peak16Bit: 0, clipped: false)
        }
        var sumSq = 0.0
        var peak: Int32 = 0
        var clipped = false
        for s in samples {
            let absVal = s == Int32.min ? 8_388_608 : abs(s)
            if absVal > peak { peak = absVal }
            if absVal >= 8_380_000 { clipped = true }
            let norm = Double(s) / 8_388_608.0
            sumSq += norm * norm
        }
        let rms = sqrt(sumSq / Double(samples.count))
        let dbfs = rms > 1e-5 ? max(-96.0, 20.0 * log10(rms)) : -96.0
        let estSpl = dbfsToSpl(dbfs: dbfs, digitalGainDb: digitalGainDb)
        return INMP441AcousticMetrics(
            dbfs: dbfs,
            estimatedSplDb: estSpl,
            peak24Bit: peak,
            peak16Bit: Int(peak >> 8),
            clipped: clipped
        )
    }

    public static func filterEvents(_ events: [INMP441EventRecord], eventType: String? = nil, query: String = "") -> [INMP441EventRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return events.filter { rec in
            if let t = eventType, !t.isEmpty, rec.eventType != t { return false }
            if !q.isEmpty {
                let hay = "\(rec.sequence) \(rec.eventType) \(rec.detail)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }
}

public struct INMP441EventRecord: Identifiable, Equatable, Sendable {
    public let sequence: Int
    public let eventType: String
    public let frames: Int
    public let detail: String
    public var id: Int { sequence }
}

public struct INMP441Snapshot: Equatable, Sendable {
    public let micName: String
    public let bus: I2SBus
    public let channel: INMP441Channel
    public let source: INMP441SignalSource
    public let splDeciDb: Int
    public let frequencyHz: Int
    public let secondaryFrequencyHz: Int
    public let digitalGainDeciDb: Int
    public let noiseFloorEnabled: Bool
    public let highPassEnabled: Bool
    public let muted: Bool
    public let linkedToI2S: Bool
    public let sampleRateHz: Int
    public let capturedFrames: Int
    public let clippedSamples: Int
    public let peak24Bit: Int32
    public let rms24Bit: Int32
    public let dbfsDeci: Int
    public let estimatedSplDeci: Int
    public let lastWordHex: String
    public let previewSamples: [Int16]
    public let events: [INMP441EventRecord]

    public var splDb: Double { Double(splDeciDb) / 10.0 }
    public var digitalGainDb: Double { Double(digitalGainDeciDb) / 10.0 }
    public var dbfs: Double { Double(dbfsDeci) / 10.0 }
    public var estimatedSplDb: Double { Double(estimatedSplDeci) / 10.0 }
    public var isOverloaded: Bool { clippedSamples > 0 || splDb > INMP441AcousticModel.acousticOverloadPointSplDb }

    public static func parse(_ raw: String) throws -> INMP441Snapshot {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 3 else {
            throw LabFailure("INMP441 状态快照格式无效。")
        }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 20,
              let busRaw = Int(h[1]), let bus = I2SBus(rawValue: busRaw),
              let channel = INMP441Channel(rawValue: h[2]),
              let source = INMP441SignalSource(rawValue: h[3]),
              let splDeci = Int(h[4]),
              let freq = Int(h[5]),
              let secFreq = Int(h[6]),
              let gainDeci = Int(h[7]),
              let noiseRaw = Int(h[8]),
              let hpfRaw = Int(h[9]),
              let muteRaw = Int(h[10]),
              let linkedRaw = Int(h[11]),
              let sr = Int(h[12]),
              let capFrames = Int(h[13]),
              let clipped = Int(h[14]),
              let peak24 = Int32(h[15]),
              let rms24 = Int32(h[16]),
              let dbfsDeci = Int(h[17]),
              let estSplDeci = Int(h[18]) else {
            throw LabFailure("INMP441 头部字段解析失败。")
        }

        var preview: [Int16] = []
        let prevStr = String(sections[1])
        if !prevStr.isEmpty && prevStr != "-" {
            for tok in prevStr.split(separator: ";") {
                if let val = Int16(tok) { preview.append(val) }
            }
        }

        var events: [INMP441EventRecord] = []
        let evStr = String(sections[2])
        if !evStr.isEmpty && evStr != "-" {
            for item in evStr.split(separator: ";") {
                let parts = item.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                if parts.count == 4, let seq = Int(parts[0]), let frames = Int(parts[2]) {
                    events.append(INMP441EventRecord(sequence: seq, eventType: parts[1], frames: frames, detail: parts[3]))
                }
            }
        }

        return INMP441Snapshot(
            micName: h[0],
            bus: bus,
            channel: channel,
            source: source,
            splDeciDb: splDeci,
            frequencyHz: freq,
            secondaryFrequencyHz: secFreq,
            digitalGainDeciDb: gainDeci,
            noiseFloorEnabled: noiseRaw != 0,
            highPassEnabled: hpfRaw != 0,
            muted: muteRaw != 0,
            linkedToI2S: linkedRaw != 0,
            sampleRateHz: sr,
            capturedFrames: capFrames,
            clippedSamples: clipped,
            peak24Bit: peak24,
            rms24Bit: rms24,
            dbfsDeci: dbfsDeci,
            estimatedSplDeci: estSplDeci,
            lastWordHex: h[19],
            previewSamples: preview,
            events: events
        )
    }
}
