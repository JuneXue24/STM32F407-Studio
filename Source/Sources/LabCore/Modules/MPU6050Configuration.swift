import Foundation

/// MPU6050 加速度计量程（±2g / ±4g / ±8g / ±16g）。
public enum MPU6050AccelRange: Int, CaseIterable, Codable, Identifiable, Sendable {
    case g2 = 2
    case g4 = 4
    case g8 = 8
    case g16 = 16

    public var id: Int { rawValue }
    public var fsSel: UInt8 {
        switch self {
        case .g2: return 0
        case .g4: return 1
        case .g8: return 2
        case .g16: return 3
        }
    }
    public var lsbPerG: Double {
        switch self {
        case .g2: return 16_384.0
        case .g4: return 8_192.0
        case .g8: return 4_096.0
        case .g16: return 2_048.0
        }
    }
    public var title: String { "±\(rawValue)g" }
}

/// MPU6050 陀螺仪量程（±250 / ±500 / ±1000 / ±2000 °/s）。
public enum MPU6050GyroRange: Int, CaseIterable, Codable, Identifiable, Sendable {
    case dps250 = 250
    case dps500 = 500
    case dps1000 = 1000
    case dps2000 = 2000

    public var id: Int { rawValue }
    public var fsSel: UInt8 {
        switch self {
        case .dps250: return 0
        case .dps500: return 1
        case .dps1000: return 2
        case .dps2000: return 3
        }
    }
    public var lsbPerDPS: Double {
        switch self {
        case .dps250: return 131.0
        case .dps500: return 65.5
        case .dps1000: return 32.8
        case .dps2000: return 16.4
        }
    }
    public var title: String { "±\(rawValue)°/s" }
}

/// MPU6050 六轴物理姿态投影与大端寄存器编解码工具。
public enum MPU6050Codec {
    /// 由俯仰角（Pitch）与横滚角（Roll）计算静态重力加速度在三轴的投影（mg）。
    /// 水平静置（0°, 0°）对应 (0, 0, +1000 mg)。
    public static func gravityFromAttitude(pitchDeg: Double, rollDeg: Double) -> (axMG: Int, ayMG: Int, azMG: Int) {
        let p = pitchDeg * .pi / 180.0
        let r = rollDeg * .pi / 180.0
        let ax = Int((-sin(p) * 1000.0).rounded())
        let ay = Int((sin(r) * cos(p) * 1000.0).rounded())
        let az = Int((cos(r) * cos(p) * 1000.0).rounded())
        return (ax, ay, az)
    }

    public static func encodeAccel(mg: Int, range: MPU6050AccelRange) -> Int16 {
        let raw = Int((Double(mg) * range.lsbPerG / 1000.0).rounded())
        return Int16(max(Int(Int16.min), min(Int(Int16.max), raw)))
    }

    public static func encodeGyro(deciDPS: Int, range: MPU6050GyroRange) -> Int16 {
        let raw = Int((Double(deciDPS) / 10.0 * range.lsbPerDPS).rounded())
        return Int16(max(Int(Int16.min), min(Int(Int16.max), raw)))
    }

    /// MPU-6050 温度寄存器公式：Temp(°C) = RAW / 340.0 + 36.53。
    public static func encodeTemperature(deciC: Int) -> Int16 {
        let tempC = Double(deciC) / 10.0
        let raw = Int(((tempC - 36.53) * 340.0).rounded())
        return Int16(max(Int(Int16.min), min(Int(Int16.max), raw)))
    }

    public static func decodeTemperatureC(raw: Int16) -> Double {
        Double(raw) / 340.0 + 36.53
    }
}

/// MPU6050 六轴运动传感器配置（挂载于板载 J11 I²C2：PB10/SCL、PB11/SDA）。
public struct MPU6050Configuration: Codable, Equatable, Sendable {
    /// 7 位 I²C 地址：0x68 (AD0=LOW) 或 0x69 (AD0=HIGH)。
    public var address: Int = 0x68
    public var accelRange: MPU6050AccelRange = .g2
    public var gyroRange: MPU6050GyroRange = .dps250
    /// 初始欧拉角姿态（Pitch -90°..90°，Roll/Yaw -180°..180°）。
    public var pitchDeg: Int = 0
    public var rollDeg: Int = 0
    public var yawDeg: Int = 0
    /// 初始三轴角速度（0.1 °/s，±2000.0 °/s）。
    public var gxDeciDPS: Int = 0
    public var gyDeciDPS: Int = 0
    public var gzDeciDPS: Int = 0
    /// 芯片内部温度（0.1 °C，默认 25.0 °C）。
    public var temperatureDeciC: Int = 250
    /// 运动检测中断阈值（mg，0–8160 mg，对应 MOT_THR 32 mg/LSB）。
    public var motionThresholdMG: Int = 200
    /// 可选 INT 中断引脚（默认 PB4，留空表示仅使用 I²C 轮询）。
    public var intPin: String = "PB4"

    public static let legalAddresses = [0x68, 0x69]

    public init(address: Int = 0x68, accelRange: MPU6050AccelRange = .g2, gyroRange: MPU6050GyroRange = .dps250,
                pitchDeg: Int = 0, rollDeg: Int = 0, yawDeg: Int = 0,
                gxDeciDPS: Int = 0, gyDeciDPS: Int = 0, gzDeciDPS: Int = 0,
                temperatureDeciC: Int = 250, motionThresholdMG: Int = 200, intPin: String = "PB4") {
        self.address = address
        self.accelRange = accelRange
        self.gyroRange = gyroRange
        self.pitchDeg = pitchDeg
        self.rollDeg = rollDeg
        self.yawDeg = yawDeg
        self.gxDeciDPS = gxDeciDPS
        self.gyDeciDPS = gyDeciDPS
        self.gzDeciDPS = gzDeciDPS
        self.temperatureDeciC = temperatureDeciC
        self.motionThresholdMG = motionThresholdMG
        self.intPin = intPin
    }

    public func checked() throws -> Self {
        guard Self.legalAddresses.contains(address) else {
            throw LabFailure("MPU6050 的 7 位 I²C 地址须为 0x68 或 0x69。")
        }
        guard (-90...90).contains(pitchDeg), (-180...180).contains(rollDeg), (-180...180).contains(yawDeg) else {
            throw LabFailure("MPU6050 姿态角须满足 Pitch ∈ [-90°, 90°]，Roll/Yaw ∈ [-180°, 180°]。")
        }
        guard (-20_000...20_000).contains(gxDeciDPS), (-20_000...20_000).contains(gyDeciDPS), (-20_000...20_000).contains(gzDeciDPS) else {
            throw LabFailure("MPU6050 陀螺仪角速度须在 ±2000.0 °/s 之间。")
        }
        guard (-400...850).contains(temperatureDeciC) else {
            throw LabFailure("MPU6050 芯片温度须在 -40.0 °C 至 85.0 °C 之间。")
        }
        guard (0...8_160).contains(motionThresholdMG) else {
            throw LabFailure("MPU6050 运动检测阈值须在 0–8,160 mg 之间。")
        }
        let trimmed = intPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPin: String
        if trimmed.isEmpty {
            normalizedPin = ""
        } else {
            guard let pin = Pin(trimmed) else {
                throw LabFailure("MPU6050 的 INT 引脚格式无效，例如 PB4。")
            }
            normalizedPin = pin.description
        }
        return MPU6050Configuration(
            address: address,
            accelRange: accelRange,
            gyroRange: gyroRange,
            pitchDeg: pitchDeg,
            rollDeg: rollDeg,
            yawDeg: yawDeg,
            gxDeciDPS: gxDeciDPS,
            gyDeciDPS: gyDeciDPS,
            gzDeciDPS: gzDeciDPS,
            temperatureDeciC: temperatureDeciC,
            motionThresholdMG: motionThresholdMG,
            intPin: normalizedPin
        )
    }

    private enum CodingKeys: String, CodingKey {
        case address, accelRange, gyroRange, pitchDeg, rollDeg, yawDeg,
             gxDeciDPS, gyDeciDPS, gzDeciDPS, temperatureDeciC, motionThresholdMG, intPin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decodeIfPresent(Int.self, forKey: .address) ?? 0x68
        accelRange = try c.decodeIfPresent(MPU6050AccelRange.self, forKey: .accelRange) ?? .g2
        gyroRange = try c.decodeIfPresent(MPU6050GyroRange.self, forKey: .gyroRange) ?? .dps250
        pitchDeg = try c.decodeIfPresent(Int.self, forKey: .pitchDeg) ?? 0
        rollDeg = try c.decodeIfPresent(Int.self, forKey: .rollDeg) ?? 0
        yawDeg = try c.decodeIfPresent(Int.self, forKey: .yawDeg) ?? 0
        gxDeciDPS = try c.decodeIfPresent(Int.self, forKey: .gxDeciDPS) ?? 0
        gyDeciDPS = try c.decodeIfPresent(Int.self, forKey: .gyDeciDPS) ?? 0
        gzDeciDPS = try c.decodeIfPresent(Int.self, forKey: .gzDeciDPS) ?? 0
        temperatureDeciC = try c.decodeIfPresent(Int.self, forKey: .temperatureDeciC) ?? 250
        motionThresholdMG = try c.decodeIfPresent(Int.self, forKey: .motionThresholdMG) ?? 200
        intPin = try c.decodeIfPresent(String.self, forKey: .intPin) ?? "PB4"
    }
}

/// 传入 Renode 会话的 MPU6050 挂载描述。
public struct MPU6050Attachment: Sendable {
    public let id: UUID
    public let config: MPU6050Configuration

    public init(id: UUID, config: MPU6050Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "mpu6050_" + id.uuidString.prefix(8).lowercased() }
}

/// MPU6050 只读诊断快照。
public struct MPU6050Snapshot: Equatable, Sendable {
    public let axMG: Int
    public let ayMG: Int
    public let azMG: Int
    public let gxDeciDPS: Int
    public let gyDeciDPS: Int
    public let gzDeciDPS: Int
    public let temperatureDeciC: Int
    public let pitchDeg: Int
    public let rollDeg: Int
    public let yawDeg: Int
    public let accelRange: MPU6050AccelRange
    public let gyroRange: MPU6050GyroRange
    public let awake: Bool
    public let intStatus: UInt8
    public let intHigh: Bool
    public let readCount: Int
    public let writeCount: Int
    public let interruptCount: Int

    public var dataReady: Bool { (intStatus & 0x01) != 0 }
    public var motionDetected: Bool { (intStatus & 0x40) != 0 }
    public var temperatureText: String { String(format: "%.1f °C", Double(temperatureDeciC) / 10.0) }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 18,
              let ax = Int(fields[0]),
              let ay = Int(fields[1]),
              let az = Int(fields[2]),
              let gx = Int(fields[3]),
              let gy = Int(fields[4]),
              let gz = Int(fields[5]),
              let temp = Int(fields[6]),
              let pitch = Int(fields[7]),
              let roll = Int(fields[8]),
              let yaw = Int(fields[9]),
              let aRangeRaw = Int(fields[10]),
              let aRange = MPU6050AccelRange(rawValue: aRangeRaw),
              let gRangeRaw = Int(fields[11]),
              let gRange = MPU6050GyroRange(rawValue: gRangeRaw),
              let awakeVal = Int(fields[12]),
              let intStat = UInt8(fields[13], radix: 16),
              let intPinVal = Int(fields[14]),
              let reads = Int(fields[15]),
              let writes = Int(fields[16]),
              let ints = Int(fields[17]) else {
            throw LabFailure("MPU6050 状态快照格式无效。")
        }
        return MPU6050Snapshot(
            axMG: ax,
            ayMG: ay,
            azMG: az,
            gxDeciDPS: gx,
            gyDeciDPS: gy,
            gzDeciDPS: gz,
            temperatureDeciC: temp,
            pitchDeg: pitch,
            rollDeg: roll,
            yawDeg: yaw,
            accelRange: aRange,
            gyroRange: gRange,
            awake: awakeVal == 1,
            intStatus: intStat,
            intHigh: intPinVal == 1,
            readCount: reads,
            writeCount: writes,
            interruptCount: ints
        )
    }
}
