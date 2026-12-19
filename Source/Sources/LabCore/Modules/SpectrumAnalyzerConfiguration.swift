import Foundation

public enum SpectrumSignalSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case audioI2S = "audio_i2s"
    case vibrationAccel = "vibration_accel"
    case testSynth = "test_synth"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .audioI2S: return "音频 I²S 频谱"
        case .vibrationAccel: return "振动加速度频谱"
        case .testSynth: return "合成测试信号"
        }
    }
    public var shortLabel: String {
        switch self {
        case .audioI2S: return "音频 I²S"
        case .vibrationAccel: return "振动加速度"
        case .testSynth: return "合成源"
        }
    }
    public var isVibration: Bool { self == .vibrationAccel }
}

public enum SpectrumFFTSize: Int, Codable, CaseIterable, Identifiable, Sendable {
    case n256 = 256
    case n512 = 512
    case n1024 = 1024
    case n2048 = 2048

    public var id: Int { rawValue }
    public var title: String { "\(rawValue) 点" }
}

public enum SpectrumWindowFunction: String, Codable, CaseIterable, Identifiable, Sendable {
    case hann = "hann"
    case hamming = "hamming"
    case blackman = "blackman"
    case rectangular = "rectangular"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .hann: return "Hann (汉宁窗)"
        case .hamming: return "Hamming (海明窗)"
        case .blackman: return "Blackman (布莱克曼窗)"
        case .rectangular: return "Rectangular (矩形窗)"
        }
    }
    public var shortLabel: String {
        switch self {
        case .hann: return "Hann"
        case .hamming: return "Hamming"
        case .blackman: return "Blackman"
        case .rectangular: return "Rect"
        }
    }
}

public struct SpectrumAnalyzerConfiguration: Codable, Equatable, Sendable {
    public var analyzerName: String = "FFT-Spectrum-0"
    public var source: SpectrumSignalSource = .audioI2S
    public var i2sBus: I2SBus = .i2s3
    public var fftSize: SpectrumFFTSize = .n512
    public var windowFunction: SpectrumWindowFunction = .hann
    public var sampleRateHz: Int = 48_000
    public var primaryFreqHz: Double = 1000.0
    public var secondaryFreqHz: Double = 3000.0
    public var harmonicRatioPermille: Int = 250
    public var noiseFloorDb: Double = -80.0
    public var peakHoldEnabled: Bool = true

    public init() {}

    public var binResolutionHz: Double {
        Double(sampleRateHz) / Double(fftSize.rawValue)
    }

    public var nyquistHz: Double {
        Double(sampleRateHz) / 2.0
    }

    public func checked() throws -> Self {
        var copy = self
        copy.analyzerName = analyzerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(copy.analyzerName.count),
              !copy.analyzerName.contains(","),
              !copy.analyzerName.contains("|"),
              !copy.analyzerName.contains(";") else {
            throw LabFailure("频谱分析仪名称须为 1–40 个字符，且不能包含逗号、分号或竖线。")
        }
        guard (100...96_000).contains(copy.sampleRateHz) else {
            throw LabFailure("频谱分析仪采样率须在 100–96,000 Hz 之间。")
        }
        let nyquist = Double(copy.sampleRateHz) / 2.0
        guard copy.primaryFreqHz >= 1.0 && copy.primaryFreqHz <= nyquist else {
            throw LabFailure(String(format: "主频须在 1.0–%.1f Hz（奈奎斯特频率）之间。", nyquist))
        }
        guard copy.secondaryFreqHz >= 0.0 && copy.secondaryFreqHz <= nyquist else {
            throw LabFailure(String(format: "次频/谐波频率须在 0.0–%.1f Hz 之间。", nyquist))
        }
        guard (0...1000).contains(copy.harmonicRatioPermille) else {
            throw LabFailure("谐波/次频幅值比例须在 0–1000‰ 之间。")
        }
        guard (-120.0 ... -20.0).contains(copy.noiseFloorDb) else {
            throw LabFailure("本底噪声电平须在 -120.0 至 -20.0 dBFS 之间。")
        }
        return copy
    }
}

public struct SpectrumAnalyzerAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: SpectrumAnalyzerConfiguration

    public var device: String { "spectrum_" + id.uuidString.prefix(8).lowercased() }

    public init(id: UUID, name: String, config: SpectrumAnalyzerConfiguration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct SpectrumPeak: Equatable, Sendable, Identifiable {
    public let rank: Int
    public let freqHz: Double
    public let magnitudeDb: Double

    public var id: Int { rank }

    public init(rank: Int, freqHz: Double, magnitudeDb: Double) {
        self.rank = rank
        self.freqHz = freqHz
        self.magnitudeDb = magnitudeDb
    }
}

public struct SpectrumEventRecord: Equatable, Sendable, Identifiable {
    public let sequence: Int
    public let eventType: String
    public let detail: String

    public var id: Int { sequence }

    public init(sequence: Int, eventType: String, detail: String) {
        self.sequence = sequence
        self.eventType = eventType
        self.detail = detail
    }
}

public struct SpectrumFFTResult: Equatable, Sendable {
    public let sampleRateHz: Int
    public let fftSize: Int
    public let binResolutionHz: Double
    public let magnitudesDb: [Double]
    public let dominantFreqHz: Double
    public let peakDb: Double
    public let thdPercent: Double
    public let snrDb: Double
    public let spectralCentroidHz: Double
    public let lowBandDb: Double
    public let midBandDb: Double
    public let highBandDb: Double
    public let topPeaks: [SpectrumPeak]
}

public enum SpectrumFFTProcessor {
    public static func windowWeight(_ window: SpectrumWindowFunction, index: Int, count: Int) -> Double {
        guard count > 1 else { return 1.0 }
        let n = Double(index)
        let denom = Double(count - 1)
        switch window {
        case .rectangular:
            return 1.0
        case .hann:
            return 0.5 * (1.0 - cos(2.0 * Double.pi * n / denom))
        case .hamming:
            return 0.54 - 0.46 * cos(2.0 * Double.pi * n / denom)
        case .blackman:
            return 0.42 - 0.5 * cos(2.0 * Double.pi * n / denom) + 0.08 * cos(4.0 * Double.pi * n / denom)
        }
    }

    /// In-place radix-2 Cooley-Tukey FFT. `real.count` and `imag.count` must be the same power of 2.
    public static func fft(real: inout [Double], imag: inout [Double]) {
        let n = real.count
        guard n > 1, imag.count == n, (n & (n - 1)) == 0 else { return }

        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while (j & bit) != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                real.swapAt(i, j)
                imag.swapAt(i, j)
            }
        }

        var len = 2
        while len <= n {
            let half = len >> 1
            let angle = -2.0 * Double.pi / Double(len)
            let wLenRe = cos(angle)
            let wLenIm = sin(angle)
            var start = 0
            while start < n {
                var wRe = 1.0
                var wIm = 0.0
                for k in 0..<half {
                    let uIdx = start + k
                    let vIdx = uIdx + half
                    let uRe = real[uIdx]
                    let uIm = imag[uIdx]
                    let vRe = real[vIdx] * wRe - imag[vIdx] * wIm
                    let vIm = real[vIdx] * wIm + imag[vIdx] * wRe
                    real[uIdx] = uRe + vRe
                    imag[uIdx] = uIm + vIm
                    real[vIdx] = uRe - vRe
                    imag[vIdx] = uIm - vIm
                    let nextRe = wRe * wLenRe - wIm * wLenIm
                    let nextIm = wRe * wLenIm + wIm * wLenRe
                    wRe = nextRe
                    wIm = nextIm
                }
                start += len
            }
            len <<= 1
        }
    }

    public static func synthesizeTestSignal(
        sampleRateHz: Int,
        count: Int,
        primaryFreqHz: Double,
        secondaryFreqHz: Double = 0.0,
        harmonicRatioPermille: Int = 0,
        noiseFloorDb: Double = -120.0
    ) -> [Double] {
        guard count > 0, sampleRateHz > 0 else { return [] }
        let ratio = Double(max(0, min(1000, harmonicRatioPermille))) / 1000.0
        let norm = 1.0 + ratio
        let primaryAmp = 0.85 / norm
        let secondaryAmp = 0.85 * ratio / norm
        let noiseAmp = noiseFloorDb <= -115.0 ? 0.0 : pow(10.0, noiseFloorDb / 20.0)
        var rng: UInt64 = 0x51A7_E123_9B4D_2026
        var samples = [Double](repeating: 0.0, count: count)
        let sr = Double(sampleRateHz)
        for i in 0..<count {
            let t = Double(i) / sr
            var v = primaryAmp * sin(2.0 * Double.pi * primaryFreqHz * t)
            if secondaryFreqHz > 0.0 && secondaryAmp > 0.0 {
                v += secondaryAmp * sin(2.0 * Double.pi * secondaryFreqHz * t)
            }
            if noiseAmp > 0.0 {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let u = Double((rng >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
                v += (u * 2.0 - 1.0) * noiseAmp
            }
            samples[i] = max(-1.0, min(1.0, v))
        }
        return samples
    }

    public static func analyze(
        samples: [Double],
        sampleRateHz: Int,
        window: SpectrumWindowFunction,
        isVibration: Bool = false
    ) -> SpectrumFFTResult {
        var n = 1
        while n * 2 <= samples.count && n < 2048 { n *= 2 }
        if n < 16 { n = 16 }
        let sr = max(100, sampleRateHz)

        var real = [Double](repeating: 0.0, count: n)
        var imag = [Double](repeating: 0.0, count: n)
        var windowSum = 0.0
        for i in 0..<n {
            let w = windowWeight(window, index: i, count: n)
            windowSum += w
            let s = i < samples.count ? samples[i] : 0.0
            real[i] = s * w
        }
        let coherentGain = max(1e-9, windowSum / Double(n))
        fft(real: &real, imag: &imag)

        let half = n / 2
        let binHz = Double(sr) / Double(n)
        var mags = [Double](repeating: 0.0, count: half)
        var magsDb = [Double](repeating: -120.0, count: half)

        for k in 0..<half {
            let scale = (k == 0) ? 1.0 : 2.0
            let amp = (hypot(real[k], imag[k]) / (Double(n) * coherentGain)) * scale
            mags[k] = amp
            magsDb[k] = max(-120.0, 20.0 * log10(max(amp, 1e-6)))
        }

        // Dominant bin (skip DC bin 0)
        var peakIdx = 1
        for k in 2..<half {
            if mags[k] > mags[peakIdx] { peakIdx = k }
        }
        var refinedFreq = Double(peakIdx) * binHz
        if peakIdx > 1 && peakIdx + 1 < half {
            let alpha = magsDb[peakIdx - 1]
            let beta = magsDb[peakIdx]
            let gamma = magsDb[peakIdx + 1]
            let denom = alpha - 2.0 * beta + gamma
            if abs(denom) > 1e-9 {
                let delta = max(-0.5, min(0.5, 0.5 * (alpha - gamma) / denom))
                refinedFreq = (Double(peakIdx) + delta) * binHz
            }
        }
        let peakDb = magsDb[peakIdx]

        // Top 5 local maxima
        var candidates: [(idx: Int, db: Double)] = []
        for k in 1..<(half - 1) {
            if magsDb[k] >= magsDb[k - 1] && magsDb[k] >= magsDb[k + 1] && magsDb[k] > -115.0 {
                candidates.append((k, magsDb[k]))
            }
        }
        candidates.sort { $0.db > $1.db }
        let topPeaks = candidates.prefix(5).enumerated().map { idx, item in
            SpectrumPeak(rank: idx + 1, freqHz: Double(item.idx) * binHz, magnitudeDb: item.db)
        }

        // THD (harmonics 2..5) & SNR
        let fundPower = max(1e-12, mags[peakIdx] * mags[peakIdx])
        var harmonicPower = 0.0
        var signalBins = Set<Int>([max(1, peakIdx - 1), peakIdx, min(half - 1, peakIdx + 1)])
        for h in 2...5 {
            let hBin = Int((Double(peakIdx) * Double(h)).rounded())
            if hBin >= 2 && hBin < half {
                var best = mags[hBin]
                for offset in -1...1 where hBin + offset >= 1 && hBin + offset < half {
                    best = max(best, mags[hBin + offset])
                    signalBins.insert(hBin + offset)
                }
                harmonicPower += best * best
            }
        }
        let thdPercent = min(100.0, sqrt(harmonicPower / fundPower) * 100.0)

        var noisePower = 0.0
        var centroidNum = 0.0
        var centroidDen = 0.0
        for k in 1..<half {
            let p = mags[k] * mags[k]
            if !signalBins.contains(k) { noisePower += p }
            centroidNum += (Double(k) * binHz) * mags[k]
            centroidDen += mags[k]
        }
        let snrDb = max(-20.0, min(110.0, 10.0 * log10(fundPower / max(noisePower, 1e-12))))
        let centroidHz = centroidDen > 1e-9 ? (centroidNum / centroidDen) : 0.0

        // 3-band energy breakdown
        let (lowRange, midRange, highRange): (ClosedRange<Double>, ClosedRange<Double>, ClosedRange<Double>) = isVibration
            ? (1.0...30.0, 30.0...150.0, 150.0...Double(sr) / 2.0)
            : (20.0...250.0, 250.0...4000.0, 4000.0...Double(sr) / 2.0)

        func bandDb(_ range: ClosedRange<Double>) -> Double {
            var sumSq = 0.0
            for k in 1..<half {
                let f = Double(k) * binHz
                if range.contains(f) { sumSq += mags[k] * mags[k] }
            }
            return max(-120.0, 10.0 * log10(max(sumSq, 1e-12)))
        }

        return SpectrumFFTResult(
            sampleRateHz: sr,
            fftSize: n,
            binResolutionHz: binHz,
            magnitudesDb: magsDb,
            dominantFreqHz: refinedFreq,
            peakDb: peakDb,
            thdPercent: thdPercent,
            snrDb: snrDb,
            spectralCentroidHz: centroidHz,
            lowBandDb: bandDb(lowRange),
            midBandDb: bandDb(midRange),
            highBandDb: bandDb(highRange),
            topPeaks: topPeaks
        )
    }

    public static func filterEvents(
        _ events: [SpectrumEventRecord],
        typeFilter: String = "",
        keyword: String = ""
    ) -> [SpectrumEventRecord] {
        let tf = typeFilter.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return events.filter { ev in
            if !tf.isEmpty && ev.eventType.uppercased() != tf { return false }
            if !kw.isEmpty {
                let hay = "\(ev.eventType) \(ev.detail)".lowercased()
                if !hay.contains(kw) { return false }
            }
            return true
        }
    }
}

public struct SpectrumAnalyzerSnapshot: Equatable, Sendable {
    public let analyzerName: String
    public let source: SpectrumSignalSource
    public let i2sBus: I2SBus
    public let linkedToI2S: Bool
    public let fftSize: SpectrumFFTSize
    public let windowFunction: SpectrumWindowFunction
    public let sampleRateHz: Int
    public let peakHoldEnabled: Bool
    public let analyzedFrames: Int
    public let dominantFreqHz: Double
    public let peakDb: Double
    public let thdPercent: Double
    public let snrDb: Double
    public let spectralCentroidHz: Double
    public let lowBandDb: Double
    public let midBandDb: Double
    public let highBandDb: Double
    public let primaryFreqHz: Double
    public let secondaryFreqHz: Double
    public let spectrumBarsDb: [Double]
    public let peakHoldBarsDb: [Double]
    public let topPeaks: [SpectrumPeak]
    public let events: [SpectrumEventRecord]

    public var binResolutionHz: Double {
        Double(sampleRateHz) / Double(fftSize.rawValue)
    }

    public static func parse(_ raw: String) throws -> SpectrumAnalyzerSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = trimmed.hasPrefix("SPEC_") ? String(trimmed.dropFirst(5)) : trimmed
        let sections = payload.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 5 else {
            throw LabFailure("频谱分析仪状态快照格式无效（分段数 \(sections.count)）。")
        }
        let f = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count == 19,
              let source = SpectrumSignalSource(rawValue: f[1]),
              let busRaw = Int(f[2]), let i2sBus = I2SBus(rawValue: busRaw),
              let linkedInt = Int(f[3]),
              let fftRaw = Int(f[4]), let fftSize = SpectrumFFTSize(rawValue: fftRaw),
              let window = SpectrumWindowFunction(rawValue: f[5]),
              let sampleRate = Int(f[6]),
              let peakHoldInt = Int(f[7]),
              let frames = Int(f[8]),
              let domDeciHz = Int(f[9]),
              let peakDeciDb = Int(f[10]),
              let thdBps = Int(f[11]),
              let snrDeciDb = Int(f[12]),
              let centDeciHz = Int(f[13]),
              let lowDeciDb = Int(f[14]),
              let midDeciDb = Int(f[15]),
              let highDeciDb = Int(f[16]),
              let primDeciHz = Int(f[17]),
              let secDeciHz = Int(f[18]) else {
            throw LabFailure("频谱分析仪状态快照头部字段解析失败。")
        }

        func parseBars(_ sec: Substring) -> [Double] {
            guard sec != "-" && !sec.isEmpty else { return [] }
            return sec.split(separator: ";").compactMap { Int($0).map { Double($0) / 10.0 } }
        }

        var peaks: [SpectrumPeak] = []
        if sections[3] != "-" && !sections[3].isEmpty {
            for (idx, item) in sections[3].split(separator: ";").enumerated() {
                let parts = item.split(separator: ":")
                if parts.count == 2, let fDeci = Int(parts[0]), let dbDeci = Int(parts[1]) {
                    peaks.append(SpectrumPeak(rank: idx + 1, freqHz: Double(fDeci) / 10.0, magnitudeDb: Double(dbDeci) / 10.0))
                }
            }
        }

        var events: [SpectrumEventRecord] = []
        if sections[4] != "-" && !sections[4].isEmpty {
            for item in sections[4].split(separator: ";") {
                let parts = item.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3, let seq = Int(parts[0]) {
                    events.append(SpectrumEventRecord(sequence: seq, eventType: String(parts[1]), detail: String(parts[2])))
                }
            }
        }

        return SpectrumAnalyzerSnapshot(
            analyzerName: f[0],
            source: source,
            i2sBus: i2sBus,
            linkedToI2S: linkedInt != 0,
            fftSize: fftSize,
            windowFunction: window,
            sampleRateHz: sampleRate,
            peakHoldEnabled: peakHoldInt != 0,
            analyzedFrames: frames,
            dominantFreqHz: Double(domDeciHz) / 10.0,
            peakDb: Double(peakDeciDb) / 10.0,
            thdPercent: Double(thdBps) / 100.0,
            snrDb: Double(snrDeciDb) / 10.0,
            spectralCentroidHz: Double(centDeciHz) / 10.0,
            lowBandDb: Double(lowDeciDb) / 10.0,
            midBandDb: Double(midDeciDb) / 10.0,
            highBandDb: Double(highDeciDb) / 10.0,
            primaryFreqHz: Double(primDeciHz) / 10.0,
            secondaryFreqHz: Double(secDeciHz) / 10.0,
            spectrumBarsDb: parseBars(sections[1]),
            peakHoldBarsDb: parseBars(sections[2]),
            topPeaks: peaks,
            events: events
        )
    }
}
