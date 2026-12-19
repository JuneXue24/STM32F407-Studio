import Foundation

public enum I2SBus: Int, Codable, CaseIterable, Identifiable, Sendable {
    case i2s2 = 2
    case i2s3 = 3

    public var id: Int { rawValue }
    public var title: String { self == .i2s2 ? "I²S2 (SPI2 / AF5)" : "I²S3 (SPI3 / AF6)" }
    public var shortLabel: String { "I²S\(rawValue)" }
    public var baseAddressHex: String { self == .i2s2 ? "0x40003800" : "0x40003C00" }
    public var dmaTxStream: String { self == .i2s2 ? "DMA1 Stream4 Ch0" : "DMA1 Stream5 Ch0" }
    public var dmaRxStream: String { self == .i2s2 ? "DMA1 Stream3 Ch0" : "DMA1 Stream0 Ch0" }
    public var defaultPins: (ws: String, ck: String, sd: String, mck: String) {
        self == .i2s2 ? ("PB12", "PB13", "PC3", "PA8") : ("PA15", "PC10", "PC12", "PC9")
    }
}

public enum I2SMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case masterTx = "master_tx"
    case masterRx = "master_rx"
    case slaveTx = "slave_tx"
    case slaveRx = "slave_rx"
    case fullDuplex = "full_duplex"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .masterTx: return "主机发送 (Master TX)"
        case .masterRx: return "主机接收 (Master RX)"
        case .slaveTx: return "从机发送 (Slave TX)"
        case .slaveRx: return "从机接收 (Slave RX)"
        case .fullDuplex: return "全双工 (I2Sext)"
        }
    }
    public var isMaster: Bool { self == .masterTx || self == .masterRx || self == .fullDuplex }
    public var supportsTx: Bool { self == .masterTx || self == .slaveTx || self == .fullDuplex }
    public var supportsRx: Bool { self == .masterRx || self == .slaveRx || self == .fullDuplex }
}

public enum I2SStandard: String, Codable, CaseIterable, Identifiable, Sendable {
    case philips = "philips"
    case msb = "msb"
    case lsb = "lsb"
    case pcmShort = "pcm_short"
    case pcmLong = "pcm_long"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .philips: return "Philips I²S"
        case .msb: return "左对齐 (MSB)"
        case .lsb: return "右对齐 (LSB)"
        case .pcmShort: return "PCM 短帧"
        case .pcmLong: return "PCM 长帧"
        }
    }
}

public enum I2SDataFormat: Int, Codable, CaseIterable, Identifiable, Sendable {
    case bits16 = 16
    case bits16Extended = 17
    case bits24 = 24
    case bits32 = 32

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .bits16: return "16-bit (16位帧)"
        case .bits16Extended: return "16-bit (32位帧)"
        case .bits24: return "24-bit (32位帧)"
        case .bits32: return "32-bit (32位帧)"
        }
    }
    public var channelBits: Int { self == .bits16 ? 16 : 32 }
    public var sampleBytes: Int { self == .bits16 ? 2 : 4 }
}

public enum I2SSampleRate: Int, Codable, CaseIterable, Identifiable, Sendable {
    case hz8000 = 8000
    case hz16000 = 16000
    case hz22050 = 22050
    case hz32000 = 32000
    case hz44100 = 44100
    case hz48000 = 48000
    case hz96000 = 96000

    public var id: Int { rawValue }
    public var title: String {
        if rawValue % 1000 == 0 { return "\(rawValue / 1000) kHz" }
        return String(format: "%.2f kHz", Double(rawValue) / 1000.0)
    }
}

public enum I2SDMAMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal = "normal"
    case circular = "circular"

    public var id: String { rawValue }
    public var title: String { self == .normal ? "单次传输 (Normal)" : "循环双缓冲 (Circular)" }
}

public enum I2STestTone: String, Codable, CaseIterable, Identifiable, Sendable {
    case sine = "sine"
    case square = "square"
    case sawtooth = "sawtooth"
    case impulse = "impulse"
    case silence = "silence"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .sine: return "正弦波"
        case .square: return "方波"
        case .sawtooth: return "锯齿波"
        case .impulse: return "脉冲"
        case .silence: return "静音"
        }
    }
}

public enum I2SFaultType: String, Codable, CaseIterable, Identifiable, Sendable {
    case underrun = "underrun"
    case overrun = "overrun"

    public var id: String { rawValue }
    public var title: String { self == .underrun ? "TX 下溢 (UDR)" : "RX 溢出 (OVR)" }
}

public struct I2SConfiguration: Codable, Equatable, Sendable {
    public var controllerName: String
    public var bus: I2SBus
    public var mode: I2SMode
    public var standard: I2SStandard
    public var dataFormat: I2SDataFormat
    public var sampleRate: I2SSampleRate
    public var mckEnabled: Bool
    public var wsPin: String
    public var ckPin: String
    public var sdPin: String
    public var mckPin: String
    public var dmaEnabled: Bool
    public var dmaMode: I2SDMAMode
    public var dmaBufferFrames: Int
    public var dmaBufferAddress: UInt32
    public var autoStart: Bool

    public init(
        controllerName: String = "I2S3-Audio",
        bus: I2SBus = .i2s3,
        mode: I2SMode = .masterTx,
        standard: I2SStandard = .philips,
        dataFormat: I2SDataFormat = .bits16,
        sampleRate: I2SSampleRate = .hz48000,
        mckEnabled: Bool = false,
        wsPin: String = "PA15",
        ckPin: String = "PC10",
        sdPin: String = "PC12",
        mckPin: String = "PC9",
        dmaEnabled: Bool = true,
        dmaMode: I2SDMAMode = .circular,
        dmaBufferFrames: Int = 256,
        dmaBufferAddress: UInt32 = 0x20004000,
        autoStart: Bool = true
    ) {
        self.controllerName = controllerName
        self.bus = bus
        self.mode = mode
        self.standard = standard
        self.dataFormat = dataFormat
        self.sampleRate = sampleRate
        self.mckEnabled = mckEnabled
        self.wsPin = wsPin
        self.ckPin = ckPin
        self.sdPin = sdPin
        self.mckPin = mckPin
        self.dmaEnabled = dmaEnabled
        self.dmaMode = dmaMode
        self.dmaBufferFrames = dmaBufferFrames
        self.dmaBufferAddress = dmaBufferAddress
        self.autoStart = autoStart
    }

    /// Total SRAM bytes for a stereo DMA buffer (2 channels × 2 bytes per PCM16 sample in host preview/DMA).
    public var dmaBufferBytes: Int { dmaBufferFrames * 4 }

    public func checked() throws -> I2SConfiguration {
        var copy = self
        copy.controllerName = controllerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(copy.controllerName.count) else {
            throw LabFailure("I²S 控制器名称须为 1–40 个字符。")
        }
        guard let ws = Pin(wsPin), let ck = Pin(ckPin), let sd = Pin(sdPin) else {
            throw LabFailure("I²S 的 WS / CK / SD 引脚无效，请填写有效的 STM32F407 引脚（例如 PA15 / PC10 / PC12）。")
        }
        copy.wsPin = ws.description
        copy.ckPin = ck.description
        copy.sdPin = sd.description

        var usedPins: [Pin] = [ws, ck, sd]
        let trimmedMck = mckPin.trimmingCharacters(in: .whitespacesAndNewlines)
        if mckEnabled {
            guard let mck = Pin(trimmedMck) else {
                throw LabFailure("已开启 MCK 主时钟输出，请填写有效的 MCK 引脚（例如 PC9 或 PA8）。")
            }
            copy.mckPin = mck.description
            usedPins.append(mck)
        } else {
            copy.mckPin = trimmedMck.isEmpty ? "" : (Pin(trimmedMck)?.description ?? "")
        }
        guard Set(usedPins).count == usedPins.count else {
            throw LabFailure("I²S 控制器内部引脚（WS / CK / SD / MCK）不能重复。")
        }
        guard (16...4096).contains(dmaBufferFrames), dmaBufferFrames.isMultiple(of: 2) else {
            throw LabFailure("I²S DMA 缓冲帧数须为 16–4096 之间的偶数（用于半传输/全传输双缓冲）。")
        }
        guard dmaBufferAddress.isMultiple(of: 4),
              Board.sram.contains(dmaBufferAddress),
              UInt64(dmaBufferAddress) + UInt64(copy.dmaBufferBytes) <= UInt64(Board.sram.upperBound) else {
            throw LabFailure("I²S DMA 缓冲基址须 4 字节对齐且完整落入 SRAM (0x20000000–0x2001FFFF)。")
        }
        return copy
    }
}

public struct I2SAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: I2SConfiguration
    public var device: String { "i2s\(config.bus.rawValue)Ctrl" }

    public init(id: UUID, name: String, config: I2SConfiguration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct I2SPrescalerResult: Equatable, Sendable {
    public let i2sdiv: Int
    public let odd: Bool
    public let actualRateHz: Double
    public let errorPercent: Double
    public let bclkHz: Int
    public let mclkHz: Int
    public let i2sprRegister: UInt16
}

public enum I2SClockModel {
    /// STM32F407 RM0090 §28.4.4 I2S clock generator (typical PLLI2S = 86 MHz).
    public static func computePrescaler(
        i2sClkHz: Int = 86_000_000,
        sampleRateHz: Int,
        channelBits: Int,
        mckEnabled: Bool
    ) -> I2SPrescalerResult {
        let safeClk = max(1_000_000, i2sClkHz)
        let safeFs = max(1_000, sampleRateHz)
        let factor = mckEnabled ? 256 : (channelBits * 2)
        // Target 2 * I2SDIV + ODD = round(I2SCLK / (factor * Fs))
        let rawDiv = Int((Double(safeClk) / Double(factor * safeFs)).rounded())
        let clampedDiv = max(4, min(511, rawDiv))
        let i2sdiv = clampedDiv / 2
        let odd = (clampedDiv % 2) != 0
        let actualRate = Double(safeClk) / Double(factor * (2 * i2sdiv + (odd ? 1 : 0)))
        let errorPct = abs(actualRate - Double(safeFs)) / Double(safeFs) * 100.0
        let bclk = safeFs * channelBits * 2
        let mclk = mckEnabled ? safeFs * 256 : 0
        let reg = UInt16((mckEnabled ? 0x0200 : 0) | (odd ? 0x0100 : 0) | (i2sdiv & 0xFF))
        return I2SPrescalerResult(
            i2sdiv: i2sdiv,
            odd: odd,
            actualRateHz: actualRate,
            errorPercent: errorPct,
            bclkHz: bclk,
            mclkHz: mclk,
            i2sprRegister: reg
        )
    }

    /// Encode STM32F407 SPI_I2SCFGR register (RM0090 §28.5.8).
    public static func encodeI2SCFGR(
        mode: I2SMode,
        standard: I2SStandard,
        dataFormat: I2SDataFormat,
        enabled: Bool
    ) -> UInt16 {
        var reg: UInt16 = 1 << 11 // I2SMOD = 1
        if enabled { reg |= (1 << 10) } // I2SE
        let cfgBits: UInt16
        switch mode {
        case .slaveTx: cfgBits = 0
        case .slaveRx: cfgBits = 1
        case .masterTx, .fullDuplex: cfgBits = 2
        case .masterRx: cfgBits = 3
        }
        reg |= (cfgBits << 8)
        let stdBits: UInt16
        switch standard {
        case .philips: stdBits = 0
        case .msb: stdBits = 1
        case .lsb: stdBits = 2
        case .pcmShort: stdBits = 3
        case .pcmLong:
            stdBits = 3
            reg |= (1 << 7) // PCMSYNC = 1
        }
        reg |= (stdBits << 4)
        switch dataFormat {
        case .bits16:
            break // DATLEN=00, CHLEN=0
        case .bits16Extended:
            reg |= 1 // DATLEN=00, CHLEN=1
        case .bits24:
            reg |= (1 << 1) | 1 // DATLEN=01, CHLEN=1
        case .bits32:
            reg |= (2 << 1) | 1 // DATLEN=10, CHLEN=1
        }
        return reg
    }
}

public struct I2SAudioMetrics: Equatable, Sendable {
    public let rmsLeft: Double
    public let rmsRight: Double
    public let peakLeft: Int
    public let peakRight: Int
    public let dbfsLeft: Double
    public let dbfsRight: Double
}

public enum I2SAudioCodec {
    /// Generate interleaved stereo Int16 PCM samples ([L0, R0, L1, R1, ...]).
    public static func generateStereoPCM16(
        tone: I2STestTone,
        freqHz: Int,
        sampleRateHz: Int,
        frames: Int,
        amplitudePermille: Int = 800
    ) -> [Int16] {
        guard frames > 0 else { return [] }
        let sr = max(1000, sampleRateHz)
        let freq = max(1, freqHz)
        let amp = Double(max(0, min(1000, amplitudePermille))) / 1000.0 * 32767.0
        var out = [Int16]()
        out.reserveCapacity(frames * 2)
        for i in 0..<frames {
            let phase = (Double(i) * Double(freq) / Double(sr)).truncatingRemainder(dividingBy: 1.0)
            let sampleDouble: Double
            switch tone {
            case .sine:
                sampleDouble = sin(2.0 * Double.pi * phase) * amp
            case .square:
                sampleDouble = (phase < 0.5 ? 1.0 : -1.0) * amp
            case .sawtooth:
                sampleDouble = (2.0 * phase - 1.0) * amp
            case .impulse:
                sampleDouble = (i == 0) ? amp : 0.0
            case .silence:
                sampleDouble = 0.0
            }
            let clamped = Int16(max(-32768, min(32767, Int(sampleDouble.rounded()))))
            out.append(clamped)
            out.append(clamped)
        }
        return out
    }

    public static func encodeInterleavedLE(_ samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for s in samples {
            let u = UInt16(bitPattern: s)
            data.append(UInt8(u & 0xFF))
            data.append(UInt8((u >> 8) & 0xFF))
        }
        return data
    }

    public static func decodeInterleavedLE(_ data: Data) -> [Int16] {
        let count = data.count / 2
        var samples = [Int16]()
        samples.reserveCapacity(count)
        for i in 0..<count {
            let lo = UInt16(data[i * 2])
            let hi = UInt16(data[i * 2 + 1])
            samples.append(Int16(bitPattern: lo | (hi << 8)))
        }
        return samples
    }

    public static func computeMetrics(interleavedStereo samples: [Int16]) -> I2SAudioMetrics {
        let frames = samples.count / 2
        guard frames > 0 else {
            return I2SAudioMetrics(rmsLeft: 0, rmsRight: 0, peakLeft: 0, peakRight: 0, dbfsLeft: -96, dbfsRight: -96)
        }
        var sumL = 0.0, sumR = 0.0
        var peakL = 0, peakR = 0
        for i in 0..<frames {
            let l = Int(samples[i * 2])
            let r = Int(samples[i * 2 + 1])
            sumL += Double(l * l)
            sumR += Double(r * r)
            peakL = max(peakL, abs(l))
            peakR = max(peakR, abs(r))
        }
        let rmsL = sqrt(sumL / Double(frames))
        let rmsR = sqrt(sumR / Double(frames))
        let dbfsL = rmsL > 0.5 ? max(-96.0, 20.0 * log10(rmsL / 32767.0)) : -96.0
        let dbfsR = rmsR > 0.5 ? max(-96.0, 20.0 * log10(rmsR / 32767.0)) : -96.0
        return I2SAudioMetrics(
            rmsLeft: rmsL,
            rmsRight: rmsR,
            peakLeft: peakL,
            peakRight: peakR,
            dbfsLeft: dbfsL,
            dbfsRight: dbfsR
        )
    }

    public static func filterEvents(_ events: [I2SEventRecord], eventType: String? = nil, query: String = "") -> [I2SEventRecord] {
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

public struct I2SEventRecord: Identifiable, Equatable, Sendable {
    public let sequence: Int
    public let eventType: String
    public let frames: Int
    public let detail: String
    public var id: Int { sequence }
}

public struct I2SStereoSample: Equatable, Sendable {
    public let left: Int16
    public let right: Int16
}

public struct I2SSnapshot: Equatable, Sendable {
    public let controllerName: String
    public let bus: I2SBus
    public let mode: I2SMode
    public let standard: I2SStandard
    public let dataFormat: I2SDataFormat
    public let sampleRate: Int
    public let mckEnabled: Bool
    public let streaming: Bool
    public let dmaEnabled: Bool
    public let dmaMode: I2SDMAMode
    public let dmaBufferAddress: UInt32
    public let dmaBufferFrames: Int
    public let dmaCurrentHalf: Int
    public let i2scfgr: UInt16
    public let i2spr: UInt16
    public let txFrames: Int
    public let rxFrames: Int
    public let dmaHalfCount: Int
    public let dmaCompleteCount: Int
    public let underrunCount: Int
    public let overrunCount: Int
    public let peakLeft: Int
    public let peakRight: Int
    public let rmsLeft: Int
    public let rmsRight: Int
    public let previewSamples: [I2SStereoSample]
    public let events: [I2SEventRecord]

    public var dbfsLeft: Double {
        rmsLeft > 0 ? max(-96.0, 20.0 * log10(Double(rmsLeft) / 32767.0)) : -96.0
    }
    public var dbfsRight: Double {
        rmsRight > 0 ? max(-96.0, 20.0 * log10(Double(rmsRight) / 32767.0)) : -96.0
    }
    public var dmaHalfLabel: String { dmaCurrentHalf == 0 ? "前半区 (HT)" : "后半区 (TC)" }

    public static func parse(_ raw: String) throws -> I2SSnapshot {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 3 else {
            throw LabFailure("I²S 控制器状态快照格式无效。")
        }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 25,
              let busRaw = Int(h[1]), let bus = I2SBus(rawValue: busRaw),
              let mode = I2SMode(rawValue: h[2]),
              let standard = I2SStandard(rawValue: h[3]),
              let fmtRaw = Int(h[4]), let dataFormat = I2SDataFormat(rawValue: fmtRaw),
              let sampleRate = Int(h[5]),
              let mckRaw = Int(h[6]),
              let streamingRaw = Int(h[7]),
              let dmaEnRaw = Int(h[8]),
              let dmaMode = I2SDMAMode(rawValue: h[9]),
              let dmaAddr = UInt32(h[10], radix: 16),
              let dmaFrames = Int(h[11]),
              let dmaHalf = Int(h[12]),
              let cfgr = UInt16(h[13], radix: 16),
              let pr = UInt16(h[14], radix: 16),
              let txFrames = Int(h[15]),
              let rxFrames = Int(h[16]),
              let htCnt = Int(h[17]),
              let tcCnt = Int(h[18]),
              let udr = Int(h[19]),
              let ovr = Int(h[20]),
              let pL = Int(h[21]),
              let pR = Int(h[22]),
              let rL = Int(h[23]),
              let rR = Int(h[24]) else {
            throw LabFailure("I²S 控制器头部字段解析失败。")
        }

        var preview: [I2SStereoSample] = []
        let sampleStr = String(sections[1])
        if !sampleStr.isEmpty && sampleStr != "-" {
            for pair in sampleStr.split(separator: ";") {
                let lr = pair.split(separator: ":")
                if lr.count == 2, let l = Int16(lr[0]), let r = Int16(lr[1]) {
                    preview.append(I2SStereoSample(left: l, right: r))
                }
            }
        }

        var events: [I2SEventRecord] = []
        let evStr = String(sections[2])
        if !evStr.isEmpty && evStr != "-" {
            for item in evStr.split(separator: ";") {
                let parts = item.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                if parts.count == 4, let seq = Int(parts[0]), let frames = Int(parts[2]) {
                    events.append(I2SEventRecord(sequence: seq, eventType: parts[1], frames: frames, detail: parts[3]))
                }
            }
        }

        return I2SSnapshot(
            controllerName: h[0],
            bus: bus,
            mode: mode,
            standard: standard,
            dataFormat: dataFormat,
            sampleRate: sampleRate,
            mckEnabled: mckRaw != 0,
            streaming: streamingRaw != 0,
            dmaEnabled: dmaEnRaw != 0,
            dmaMode: dmaMode,
            dmaBufferAddress: dmaAddr,
            dmaBufferFrames: dmaFrames,
            dmaCurrentHalf: dmaHalf,
            i2scfgr: cfgr,
            i2spr: pr,
            txFrames: txFrames,
            rxFrames: rxFrames,
            dmaHalfCount: htCnt,
            dmaCompleteCount: tcCnt,
            underrunCount: udr,
            overrunCount: ovr,
            peakLeft: pL,
            peakRight: pR,
            rmsLeft: rL,
            rmsRight: rR,
            previewSamples: preview,
            events: events
        )
    }
}
