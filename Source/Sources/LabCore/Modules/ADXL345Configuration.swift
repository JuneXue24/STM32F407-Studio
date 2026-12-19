import Foundation

/// ADXL345 量程档位（±2g / ±4g / ±8g / ±16g）。
public enum ADXL345Range: Int, CaseIterable, Codable, Identifiable, Sendable {
    case g2 = 2
    case g4 = 4
    case g8 = 8
    case g16 = 16

    public var id: Int { rawValue }
    public var rangeBits: UInt8 {
        switch self {
        case .g2: return 0
        case .g4: return 1
        case .g8: return 2
        case .g16: return 3
        }
    }
    public var title: String { "±\(rawValue)g" }
}

/// ADXL345 FIFO 工作模式（Bypass / FIFO / Stream / Trigger）。
public enum ADXL345FIFOMode: Int, CaseIterable, Codable, Identifiable, Sendable {
    case bypass = 0
    case fifo = 1
    case stream = 2
    case trigger = 3

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .bypass: return "Bypass 直通"
        case .fifo: return "FIFO 满停"
        case .stream: return "Stream 循环"
        case .trigger: return "Trigger 触发"
        }
    }
}

/// 振动模拟作用轴。
public enum ADXL345VibAxis: Int, CaseIterable, Codable, Identifiable, Sendable {
    case z = 0
    case x = 1
    case y = 2
    case xyz = 3

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .z: return "Z 轴"
        case .x: return "X 轴"
        case .y: return "Y 轴"
        case .xyz: return "三轴复合"
        }
    }
}

/// ADXL345 寄存器分辨率与三轴加速度编解码工具。
public enum ADXL345Codec {
    /// 每 LSB 对应的毫重力加速度（mg/LSB）。FULL_RES=1 时固定 3.90625 mg/LSB (256 LSB/g)。
    public static func lsbPerG(range: ADXL345Range, fullResolution: Bool) -> Double {
        if fullResolution { return 256.0 }
        switch range {
        case .g2: return 256.0
        case .g4: return 128.0
        case .g8: return 64.0
        case .g16: return 32.0
        }
    }

    public static func encodeAxis(mg: Int, range: ADXL345Range, fullResolution: Bool) -> Int16 {
        let maxMG = range.rawValue * 1000
        let clamped = max(-maxMG, min(maxMG, mg))
        let scale = lsbPerG(range: range, fullResolution: fullResolution)
        let raw = Int((Double(clamped) * scale / 1000.0).rounded())
        let limit = fullResolution ? (range.rawValue * 256 - 1) : 511
        let minLim = fullResolution ? -(range.rawValue * 256) : -512
        return Int16(max(minLim, min(limit, raw)))
    }

    public static func decodeAxisMG(raw: Int16, range: ADXL345Range, fullResolution: Bool) -> Double {
        Double(raw) * 1000.0 / lsbPerG(range: range, fullResolution: fullResolution)
    }

    public static func magnitudeG(axMG: Int, ayMG: Int, azMG: Int) -> Double {
        let x = Double(axMG) / 1000.0
        let y = Double(ayMG) / 1000.0
        let z = Double(azMG) / 1000.0
        return (x * x + y * y + z * z).squareRoot()
    }
}

/// ADXL345 三轴加速度计配置（挂载于板载 J11 I²C2：PB10/SCL、PB11/SDA）。
public struct ADXL345Configuration: Codable, Equatable, Sendable {
    /// 7 位 I²C 地址：0x53 (ALT=LOW) 或 0x1D (ALT=HIGH)。
    public var address: Int = 0x53
    /// 测量量程（±2g / ±4g / ±8g / ±16g）。
    public var range: ADXL345Range = .g4
    /// 全分辨率模式（FULL_RES=1，保持 3.9 mg/LSB）。
    public var fullResolution: Bool = true
    /// 32 槽位 FIFO 工作模式。
    public var fifoMode: ADXL345FIFOMode = .stream
    /// FIFO 水位阈值（1–31）。
    public var watermark: Int = 16
    /// 初始静态三轴加速度（mg，默认水平静置 0, 0, +1000 mg）。
    public var axMG: Int = 0
    public var ayMG: Int = 0
    public var azMG: Int = 1000
    /// 振动模拟幅值（mg，0–16,000 mg，0 表示关闭振动）。
    public var vibrationAmplitudeMG: Int = 0
    /// 振动频率（Hz，1–400 Hz）。
    public var vibrationFreqHz: Int = 25
    /// 振动作用轴。
    public var vibrationAxis: ADXL345VibAxis = .z
    /// 可选 INT1 中断引脚（默认 PB5，留空表示仅使用 I²C 轮询）。
    public var int1Pin: String = "PB5"

    public static let legalAddresses = [0x53, 0x1D]

    public init(address: Int = 0x53, range: ADXL345Range = .g4, fullResolution: Bool = true,
                fifoMode: ADXL345FIFOMode = .stream, watermark: Int = 16,
                axMG: Int = 0, ayMG: Int = 0, azMG: Int = 1000,
                vibrationAmplitudeMG: Int = 0, vibrationFreqHz: Int = 25,
                vibrationAxis: ADXL345VibAxis = .z, int1Pin: String = "PB5") {
        self.address = address
        self.range = range
        self.fullResolution = fullResolution
        self.fifoMode = fifoMode
        self.watermark = watermark
        self.axMG = axMG
        self.ayMG = ayMG
        self.azMG = azMG
        self.vibrationAmplitudeMG = vibrationAmplitudeMG
        self.vibrationFreqHz = vibrationFreqHz
        self.vibrationAxis = vibrationAxis
        self.int1Pin = int1Pin
    }

    public func checked() throws -> Self {
        guard Self.legalAddresses.contains(address) else {
            throw LabFailure("ADXL345 的 7 位 I²C 地址须为 0x53 或 0x1D。")
        }
        guard (1...31).contains(watermark) else {
            throw LabFailure("ADXL345 FIFO 水位阈值须在 1–31 之间。")
        }
        guard (-16_000...16_000).contains(axMG), (-16_000...16_000).contains(ayMG), (-16_000...16_000).contains(azMG) else {
            throw LabFailure("ADXL345 三轴加速度须在 -16,000–16,000 mg（±16g）之间。")
        }
        guard (0...16_000).contains(vibrationAmplitudeMG) else {
            throw LabFailure("ADXL345 振动幅值须在 0–16,000 mg 之间。")
        }
        guard (1...400).contains(vibrationFreqHz) else {
            throw LabFailure("ADXL345 振动频率须在 1–400 Hz 之间。")
        }
        let trimmed = int1Pin.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPin: String
        if trimmed.isEmpty {
            normalizedPin = ""
        } else {
            guard let pin = Pin(trimmed) else {
                throw LabFailure("ADXL345 的 INT1 引脚格式无效，例如 PB5。")
            }
            normalizedPin = pin.description
        }
        return ADXL345Configuration(
            address: address,
            range: range,
            fullResolution: fullResolution,
            fifoMode: fifoMode,
            watermark: watermark,
            axMG: axMG,
            ayMG: ayMG,
            azMG: azMG,
            vibrationAmplitudeMG: vibrationAmplitudeMG,
            vibrationFreqHz: vibrationFreqHz,
            vibrationAxis: vibrationAxis,
            int1Pin: normalizedPin
        )
    }

    private enum CodingKeys: String, CodingKey {
        case address, range, fullResolution, fifoMode, watermark, axMG, ayMG, azMG,
             vibrationAmplitudeMG, vibrationFreqHz, vibrationAxis, int1Pin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decodeIfPresent(Int.self, forKey: .address) ?? 0x53
        range = try c.decodeIfPresent(ADXL345Range.self, forKey: .range) ?? .g4
        fullResolution = try c.decodeIfPresent(Bool.self, forKey: .fullResolution) ?? true
        fifoMode = try c.decodeIfPresent(ADXL345FIFOMode.self, forKey: .fifoMode) ?? .stream
        watermark = try c.decodeIfPresent(Int.self, forKey: .watermark) ?? 16
        axMG = try c.decodeIfPresent(Int.self, forKey: .axMG) ?? 0
        ayMG = try c.decodeIfPresent(Int.self, forKey: .ayMG) ?? 0
        azMG = try c.decodeIfPresent(Int.self, forKey: .azMG) ?? 1000
        vibrationAmplitudeMG = try c.decodeIfPresent(Int.self, forKey: .vibrationAmplitudeMG) ?? 0
        vibrationFreqHz = try c.decodeIfPresent(Int.self, forKey: .vibrationFreqHz) ?? 25
        vibrationAxis = try c.decodeIfPresent(ADXL345VibAxis.self, forKey: .vibrationAxis) ?? .z
        int1Pin = try c.decodeIfPresent(String.self, forKey: .int1Pin) ?? "PB5"
    }
}

/// 传入 Renode 会话的 ADXL345 挂载描述。
public struct ADXL345Attachment: Sendable {
    public let id: UUID
    public let config: ADXL345Configuration

    public init(id: UUID, config: ADXL345Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "adxl345_" + id.uuidString.prefix(8).lowercased() }
}

/// ADXL345 只读诊断快照。
public struct ADXL345Snapshot: Equatable, Sendable {
    public let axMG: Int
    public let ayMG: Int
    public let azMG: Int
    public let range: ADXL345Range
    public let fullResolution: Bool
    public let measuring: Bool
    public let fifoMode: ADXL345FIFOMode
    public let fifoEntries: Int
    public let watermark: Int
    public let intSource: UInt8
    public let int1High: Bool
    public let vibrationAmplitudeMG: Int
    public let vibrationFreqHz: Int
    public let vibrationAxis: ADXL345VibAxis
    public let readCount: Int
    public let writeCount: Int
    public let overrunCount: Int

    public var watermarkReached: Bool { (intSource & 0x02) != 0 }
    public var overrunFlag: Bool { (intSource & 0x01) != 0 }
    public var magnitudeG: Double { ADXL345Codec.magnitudeG(axMG: axMG, ayMG: ayMG, azMG: azMG) }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 17,
              let ax = Int(fields[0]),
              let ay = Int(fields[1]),
              let az = Int(fields[2]),
              let rangeRaw = Int(fields[3]),
              let range = ADXL345Range(rawValue: rangeRaw),
              let fullRes = Int(fields[4]),
              let meas = Int(fields[5]),
              let fModeRaw = Int(fields[6]),
              let fMode = ADXL345FIFOMode(rawValue: fModeRaw),
              let entries = Int(fields[7]),
              let wm = Int(fields[8]),
              let intSrc = UInt8(fields[9], radix: 16),
              let intPin = Int(fields[10]),
              let vAmp = Int(fields[11]),
              let vFreq = Int(fields[12]),
              let vAxisRaw = Int(fields[13]),
              let vAxis = ADXL345VibAxis(rawValue: vAxisRaw),
              let reads = Int(fields[14]),
              let writes = Int(fields[15]),
              let overruns = Int(fields[16]) else {
            throw LabFailure("ADXL345 状态快照格式无效。")
        }
        return ADXL345Snapshot(
            axMG: ax,
            ayMG: ay,
            azMG: az,
            range: range,
            fullResolution: fullRes == 1,
            measuring: meas == 1,
            fifoMode: fMode,
            fifoEntries: entries,
            watermark: wm,
            intSource: intSrc,
            int1High: intPin == 1,
            vibrationAmplitudeMG: vAmp,
            vibrationFreqHz: vFreq,
            vibrationAxis: vAxis,
            readCount: reads,
            writeCount: writes,
            overrunCount: overruns
        )
    }
}
