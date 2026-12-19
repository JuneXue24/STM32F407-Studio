import Foundation

/// TMP102 12 位 / 13 位温度寄存器编解码工具（每 LSB = 0.0625 °C）。
public enum TMP102Codec {
    public static func encodeTemperature(deciC: Int, extended: Bool) -> UInt16 {
        let tempC = Double(deciC) / 10.0
        var counts = Int((tempC / 0.0625).rounded())
        if extended {
            counts = max(-4096, min(4095, counts))
            return UInt16(((counts & 0x1FFF) << 3) | 0x0001)
        }
        counts = max(-2048, min(2047, counts))
        return UInt16((counts & 0x0FFF) << 4)
    }

    public static func decodeTemperature(raw: UInt16, extended: Bool) -> Double {
        var signed: Int
        if extended {
            signed = Int((raw >> 3) & 0x1FFF)
            if (signed & 0x1000) != 0 { signed -= 0x2000 }
        } else {
            signed = Int((raw >> 4) & 0x0FFF)
            if (signed & 0x0800) != 0 { signed -= 0x1000 }
        }
        return Double(signed) * 0.0625
    }
}

/// TMP102 I²C 数字温度传感器配置（挂载于板载 J11 I²C2：PB10/SCL、PB11/SDA）。
public struct TMP102Configuration: Codable, Equatable, Sendable {
    /// TMP102 ADD0 引脚决定的 7 位 I²C 地址（0x48–0x4B）。
    public var address: Int = 0x48
    /// 初始温度（0.1 °C 单位，如 250 = 25.0 °C，量程 -55.0 °C 至 150.0 °C）。
    public var temperatureDeciC: Int = 250
    /// 低温迟滞恢复阈值 T_LOW（0.1 °C 单位，默认 30.0 °C）。
    public var lowThresholdDeciC: Int = 300
    /// 高温告警触发阈值 T_HIGH（0.1 °C 单位，默认 40.0 °C）。
    public var highThresholdDeciC: Int = 400
    /// true = 13 位扩展模式（EM=1），false = 标准 12 位模式（EM=0）。
    public var extendedMode: Bool = false
    /// false = 低电平有效（POL=0，默认开漏），true = 高电平有效（POL=1）。
    public var alertActiveHigh: Bool = false
    /// 可选 ALERT 告警引脚（连接至 STM32 GPIO，留空表示仅使用 I²C 读取）。
    public var alertPin: String = "PE1"

    public static let legalAddresses = [0x48, 0x49, 0x4A, 0x4B]

    public init(address: Int = 0x48, temperatureDeciC: Int = 250, lowThresholdDeciC: Int = 300,
                highThresholdDeciC: Int = 400, extendedMode: Bool = false,
                alertActiveHigh: Bool = false, alertPin: String = "PE1") {
        self.address = address
        self.temperatureDeciC = temperatureDeciC
        self.lowThresholdDeciC = lowThresholdDeciC
        self.highThresholdDeciC = highThresholdDeciC
        self.extendedMode = extendedMode
        self.alertActiveHigh = alertActiveHigh
        self.alertPin = alertPin
    }

    public func checked() throws -> Self {
        guard Self.legalAddresses.contains(address) else {
            throw LabFailure("TMP102 的 7 位 I²C 地址须为 0x48、0x49、0x4A 或 0x4B。")
        }
        guard (-550...1500).contains(temperatureDeciC) else {
            throw LabFailure("TMP102 温度范围须在 -55.0 °C 至 150.0 °C 之间。")
        }
        guard (-550...1500).contains(lowThresholdDeciC), (-550...1500).contains(highThresholdDeciC),
              lowThresholdDeciC < highThresholdDeciC else {
            throw LabFailure("TMP102 阈值须满足 -55.0 °C ≤ T_LOW < T_HIGH ≤ 150.0 °C。")
        }
        let trimmedPin = alertPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPin: String
        if trimmedPin.isEmpty {
            normalizedPin = ""
        } else {
            guard let parsed = Pin(trimmedPin) else {
                throw LabFailure("TMP102 的 ALERT 引脚格式无效，例如 PE1。")
            }
            normalizedPin = parsed.description
        }
        return TMP102Configuration(
            address: address,
            temperatureDeciC: temperatureDeciC,
            lowThresholdDeciC: lowThresholdDeciC,
            highThresholdDeciC: highThresholdDeciC,
            extendedMode: extendedMode,
            alertActiveHigh: alertActiveHigh,
            alertPin: normalizedPin
        )
    }

    private enum CodingKeys: String, CodingKey {
        case address, temperatureDeciC, lowThresholdDeciC, highThresholdDeciC, extendedMode, alertActiveHigh, alertPin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decodeIfPresent(Int.self, forKey: .address) ?? 0x48
        temperatureDeciC = try c.decodeIfPresent(Int.self, forKey: .temperatureDeciC) ?? 250
        lowThresholdDeciC = try c.decodeIfPresent(Int.self, forKey: .lowThresholdDeciC) ?? 300
        highThresholdDeciC = try c.decodeIfPresent(Int.self, forKey: .highThresholdDeciC) ?? 400
        extendedMode = try c.decodeIfPresent(Bool.self, forKey: .extendedMode) ?? false
        alertActiveHigh = try c.decodeIfPresent(Bool.self, forKey: .alertActiveHigh) ?? false
        alertPin = try c.decodeIfPresent(String.self, forKey: .alertPin) ?? "PE1"
    }
}

/// 传入 Renode 会话的 TMP102 挂载描述。
public struct TMP102Attachment: Sendable {
    public let id: UUID
    public let config: TMP102Configuration

    public init(id: UUID, config: TMP102Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "tmp102_" + id.uuidString.prefix(8).lowercased() }
}

/// TMP102 只读诊断快照。
public struct TMP102Snapshot: Equatable, Sendable {
    public let temperatureDeciC: Int
    public let lowThresholdDeciC: Int
    public let highThresholdDeciC: Int
    public let configRegister: UInt16
    public let alertActive: Bool
    public let alertPinHigh: Bool
    public let extendedMode: Bool
    public let interruptMode: Bool
    public let readCount: Int
    public let writeCount: Int
    public let alertTransitions: Int

    public var temperatureText: String {
        String(format: "%.1f °C", Double(temperatureDeciC) / 10.0)
    }

    public var thresholdText: String {
        String(format: "T_LOW %.1f °C / T_HIGH %.1f °C", Double(lowThresholdDeciC) / 10.0, Double(highThresholdDeciC) / 10.0)
    }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 11,
              let temp = Int(fields[0]),
              let tLow = Int(fields[1]),
              let tHigh = Int(fields[2]),
              let cfg = UInt16(fields[3], radix: 16),
              let alert = Int(fields[4]),
              let pinHi = Int(fields[5]),
              let ext = Int(fields[6]),
              let intMode = Int(fields[7]),
              let reads = Int(fields[8]),
              let writes = Int(fields[9]),
              let trans = Int(fields[10]) else {
            throw LabFailure("TMP102 状态快照格式无效。")
        }
        return TMP102Snapshot(
            temperatureDeciC: temp,
            lowThresholdDeciC: tLow,
            highThresholdDeciC: tHigh,
            configRegister: cfg,
            alertActive: alert == 1,
            alertPinHigh: pinHi == 1,
            extendedMode: ext == 1,
            interruptMode: intMode == 1,
            readCount: reads,
            writeCount: writes,
            alertTransitions: trans
        )
    }
}
