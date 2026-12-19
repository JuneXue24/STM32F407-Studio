import Foundation

public enum WM8978InputSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case mic = "mic"
    case lineIn = "line_in"
    case aux = "aux"
    case dacLoopback = "dac_loopback"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mic: return "板载麦克风 (LIP/LIN)"
        case .lineIn: return "线路输入 (L2/R2)"
        case .aux: return "辅助输入 (AUXL/AUXR)"
        case .dacLoopback: return "DAC 内部环回"
        }
    }
}

public enum WM8978AudioFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case philips = "philips"
    case msb = "msb"
    case lsb = "lsb"
    case pcm = "pcm"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .philips: return "Philips I²S"
        case .msb: return "MSB 左对齐"
        case .lsb: return "LSB 右对齐"
        case .pcm: return "DSP / PCM"
        }
    }

    public var r4FmtBits: UInt16 {
        switch self {
        case .lsb: return 0
        case .msb: return 1
        case .philips: return 2
        case .pcm: return 3
        }
    }
}

public enum WM8978WordLength: Int, Codable, CaseIterable, Identifiable, Sendable {
    case bits16 = 16
    case bits20 = 20
    case bits24 = 24
    case bits32 = 32

    public var id: Int { rawValue }
    public var title: String { "\(rawValue)-bit" }

    public var r4WlBits: UInt16 {
        switch self {
        case .bits16: return 0
        case .bits20: return 1
        case .bits24: return 2
        case .bits32: return 3
        }
    }
}

public struct WM8978Configuration: Codable, Equatable, Sendable {
    public var codecName: String
    public var bus: I2SBus
    public var i2cAddress: Int
    public var audioFormat: WM8978AudioFormat
    public var wordLength: WM8978WordLength
    public var dacEnabled: Bool
    public var adcEnabled: Bool
    public var headphoneEnabled: Bool
    public var speakerEnabled: Bool
    public var headphoneVolume: Int
    public var speakerVolume: Int
    public var micGain: Int
    public var inputSource: WM8978InputSource
    public var eqBandDb: [Int]
    public var threeDDepth: Int
    public var loopbackEnabled: Bool
    public var muted: Bool

    public init(
        codecName: String = "WM8978-Codec",
        bus: I2SBus = .i2s3,
        i2cAddress: Int = 0x1A,
        audioFormat: WM8978AudioFormat = .philips,
        wordLength: WM8978WordLength = .bits16,
        dacEnabled: Bool = true,
        adcEnabled: Bool = true,
        headphoneEnabled: Bool = true,
        speakerEnabled: Bool = true,
        headphoneVolume: Int = 45,
        speakerVolume: Int = 40,
        micGain: Int = 35,
        inputSource: WM8978InputSource = .mic,
        eqBandDb: [Int] = [0, 0, 0, 0, 0],
        threeDDepth: Int = 0,
        loopbackEnabled: Bool = false,
        muted: Bool = false
    ) {
        self.codecName = codecName
        self.bus = bus
        self.i2cAddress = i2cAddress
        self.audioFormat = audioFormat
        self.wordLength = wordLength
        self.dacEnabled = dacEnabled
        self.adcEnabled = adcEnabled
        self.headphoneEnabled = headphoneEnabled
        self.speakerEnabled = speakerEnabled
        self.headphoneVolume = headphoneVolume
        self.speakerVolume = speakerVolume
        self.micGain = micGain
        self.inputSource = inputSource
        self.eqBandDb = eqBandDb
        self.threeDDepth = threeDDepth
        self.loopbackEnabled = loopbackEnabled
        self.muted = muted
    }

    public func checked() throws -> WM8978Configuration {
        var copy = self
        copy.codecName = codecName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(copy.codecName.count) else {
            throw LabFailure("WM8978 编解码器名称须为 1–40 个字符。")
        }
        guard i2cAddress == 0x1A else {
            throw LabFailure("WM8978 固定 7 位 I²C 地址为 0x1A（8 位写地址 0x34）。")
        }
        guard (0...63).contains(headphoneVolume) else {
            throw LabFailure("WM8978 耳机音量 (LOUT1/ROUT1) 须在 0–63 之间（-57 dB 至 +6 dB）。")
        }
        guard (0...63).contains(speakerVolume) else {
            throw LabFailure("WM8978 扬声器音量 (LOUT2/ROUT2) 须在 0–63 之间（-57 dB 至 +6 dB）。")
        }
        guard (0...63).contains(micGain) else {
            throw LabFailure("WM8978 麦克风输入 PGA 增益须在 0–63 之间（-12 dB 至 +35.25 dB）。")
        }
        guard eqBandDb.count == 5, eqBandDb.allSatisfy({ (-12...12).contains($0) }) else {
            throw LabFailure("WM8978 5 段均衡器增益均须在 -12 dB 至 +12 dB 之间。")
        }
        guard (0...15).contains(threeDDepth) else {
            throw LabFailure("WM8978 3D 环绕音效深度须在 0–15 之间。")
        }
        return copy
    }
}

public struct WM8978Attachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: WM8978Configuration
    public var device: String { "wm8978_\(config.bus.rawValue)" }

    public init(id: UUID, name: String, config: WM8978Configuration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public enum WM8978RegisterCodec {
    public static let fixedI2CAddress: Int = 0x1A
    public static let registerCount: Int = 58
    public static let eqBandLabels: [String] = ["80Hz", "250Hz", "1kHz", "3.5kHz", "12kHz"]

    /// Encode a WM8978 7-bit register address + 9-bit data word into the 2-byte I²C payload:
    /// Byte 0 = (reg << 1) | ((value >> 8) & 1), Byte 1 = value & 0xFF.
    public static func encodeI2CWrite(register: Int, value: UInt16) -> Data {
        let reg = UInt8(register & 0x7F)
        let b0 = (reg << 1) | UInt8((value >> 8) & 0x01)
        let b1 = UInt8(value & 0xFF)
        return Data([b0, b1])
    }

    /// Decode a 2-byte WM8978 I²C write transaction into (register, 9-bit value).
    public static func decodeI2CWrite(_ data: Data) -> (register: Int, value: UInt16)? {
        guard data.count >= 2 else { return nil }
        let b0 = data[data.startIndex]
        let b1 = data[data.startIndex + 1]
        let reg = Int((b0 >> 1) & 0x7F)
        let val = (UInt16(b0 & 0x01) << 8) | UInt16(b1)
        return (reg, val)
    }

    /// Convert 6-bit headphone/speaker volume step (0..63) to dB (-57 dB .. +6 dB).
    public static func outputVolumeDb(step: Int) -> Int {
        max(0, min(63, step)) - 57
    }

    /// Convert 6-bit input PGA gain step (0..63) to dB (-12.0 dB .. +35.25 dB, 0.75 dB/step).
    public static func micGainDb(step: Int) -> Double {
        -12.0 + Double(max(0, min(63, step))) * 0.75
    }

    /// Convert EQ gain (-12..+12 dB) to WM8978 5-bit EQxG field (0=+12 dB, 12=0 dB, 24=-12 dB).
    public static func eqRegField(db: Int) -> Int {
        12 - max(-12, min(12, db))
    }

    /// Convert WM8978 5-bit EQxG field back to signed dB (-12..+12 dB).
    public static func eqDbFromRegField(_ field: Int) -> Int {
        let clamped = max(0, min(24, field & 0x1F))
        return 12 - clamped
    }

    /// Encode WM8978 R4 (Audio Interface Control) 9-bit register word.
    public static func encodeR4(format: WM8978AudioFormat, wordLength: WM8978WordLength) -> UInt16 {
        (wordLength.r4WlBits << 5) | (format.r4FmtBits << 3)
    }

    public static func filterEvents(_ events: [WM8978EventRecord], eventType: String? = nil, query: String = "") -> [WM8978EventRecord] {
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

public struct WM8978EventRecord: Identifiable, Equatable, Sendable {
    public let sequence: Int
    public let eventType: String
    public let detail: String
    public var id: Int { sequence }
}

public struct WM8978Snapshot: Equatable, Sendable {
    public let codecName: String
    public let bus: I2SBus
    public let i2cAddress: Int
    public let linkedToI2S: Bool
    public let sampleRateHz: Int
    public let dacEnabled: Bool
    public let adcEnabled: Bool
    public let headphoneEnabled: Bool
    public let speakerEnabled: Bool
    public let headphoneVolume: Int
    public let speakerVolume: Int
    public let micGain: Int
    public let inputSource: WM8978InputSource
    public let loopbackEnabled: Bool
    public let muted: Bool
    public let threeDDepth: Int
    public let eqBandDb: [Int]
    public let i2cWrites: Int
    public let playedFrames: Int
    public let recordedFrames: Int
    public let dacPeakLeft: Int
    public let dacPeakRight: Int
    public let adcPeakLeft: Int
    public let adcPeakRight: Int
    public let keyRegisters: [Int: UInt16]
    public let events: [WM8978EventRecord]

    public var headphoneDbText: String {
        muted || !headphoneEnabled ? "静音" : "\(WM8978RegisterCodec.outputVolumeDb(step: headphoneVolume)) dB"
    }

    public var speakerDbText: String {
        muted || !speakerEnabled ? "静音" : "\(WM8978RegisterCodec.outputVolumeDb(step: speakerVolume)) dB"
    }

    public var micGainDbText: String {
        String(format: "%+.2f dB", WM8978RegisterCodec.micGainDb(step: micGain))
    }

    public static func parse(_ raw: String) throws -> WM8978Snapshot {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 3 else {
            throw LabFailure("WM8978 状态快照格式无效。")
        }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 24,
              let busRaw = Int(h[1]), let bus = I2SBus(rawValue: busRaw),
              let addr = Int(h[2]),
              let linkedRaw = Int(h[3]),
              let sr = Int(h[4]),
              let dacRaw = Int(h[5]),
              let adcRaw = Int(h[6]),
              let hpEnRaw = Int(h[7]),
              let spkEnRaw = Int(h[8]),
              let hpVol = Int(h[9]),
              let spkVol = Int(h[10]),
              let micGain = Int(h[11]),
              let src = WM8978InputSource(rawValue: h[12]),
              let loopRaw = Int(h[13]),
              let muteRaw = Int(h[14]),
              let depth3d = Int(h[15]),
              let i2cWrites = Int(h[17]),
              let played = Int(h[18]),
              let recorded = Int(h[19]),
              let dacPeakL = Int(h[20]),
              let dacPeakR = Int(h[21]),
              let adcPeakL = Int(h[22]),
              let adcPeakR = Int(h[23]) else {
            throw LabFailure("WM8978 头部字段解析失败。")
        }

        let eqParts = h[16].split(separator: "/").compactMap { Int($0) }
        guard eqParts.count == 5 else {
            throw LabFailure("WM8978 EQ 字段解析失败。")
        }

        var keyRegs: [Int: UInt16] = [:]
        let regStr = String(sections[1])
        if !regStr.isEmpty && regStr != "-" {
            for item in regStr.split(separator: ";") {
                let kv = item.split(separator: "=")
                if kv.count == 2,
                   kv[0].hasPrefix("R"),
                   let regIdx = Int(kv[0].dropFirst()),
                   let regVal = UInt16(kv[1], radix: 16) {
                    keyRegs[regIdx] = regVal & 0x1FF
                }
            }
        }

        var events: [WM8978EventRecord] = []
        let evStr = String(sections[2])
        if !evStr.isEmpty && evStr != "-" {
            for item in evStr.split(separator: ";") {
                let parts = item.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                if parts.count == 3, let seq = Int(parts[0]) {
                    events.append(WM8978EventRecord(sequence: seq, eventType: parts[1], detail: parts[2]))
                }
            }
        }

        return WM8978Snapshot(
            codecName: h[0],
            bus: bus,
            i2cAddress: addr,
            linkedToI2S: linkedRaw != 0,
            sampleRateHz: sr,
            dacEnabled: dacRaw != 0,
            adcEnabled: adcRaw != 0,
            headphoneEnabled: hpEnRaw != 0,
            speakerEnabled: spkEnRaw != 0,
            headphoneVolume: hpVol,
            speakerVolume: spkVol,
            micGain: micGain,
            inputSource: src,
            loopbackEnabled: loopRaw != 0,
            muted: muteRaw != 0,
            threeDDepth: depth3d,
            eqBandDb: eqParts,
            i2cWrites: i2cWrites,
            playedFrames: played,
            recordedFrames: recorded,
            dacPeakLeft: dacPeakL,
            dacPeakRight: dacPeakR,
            adcPeakLeft: adcPeakL,
            adcPeakRight: adcPeakR,
            keyRegisters: keyRegs,
            events: events
        )
    }
}
