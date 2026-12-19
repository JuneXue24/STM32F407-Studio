import Foundation

/// INA219 寄存器与物理量换算工具（与 Renode 端 XYDINA219 完全一致）。
public enum INA219Model {
    /// 采样电压寄存器（0x01，有符号 16 位，10 µV/LSB，默认 ±320 mV 满量程）。
    public static func shuntVoltageReg(currentMA: Int, shuntMilliOhm: Int, configReg: UInt16 = 0x399F) -> Int16 {
        let uv = Int64(currentMA) * Int64(shuntMilliOhm)
        let pg = Int((configReg >> 11) & 0x03)
        let limit: Int64 = pg == 0 ? 4000 : pg == 1 ? 8000 : pg == 2 ? 16000 : 32000
        let raw = Int64((Double(uv) / 10.0).rounded())
        return Int16(max(-limit, min(limit, raw)))
    }

    /// 总线电压计数（4 mV/LSB，16 V 上限 4000 / 32 V 上限 8000）。
    public static func busVoltageCounts(busVoltageMV: Int, configReg: UInt16 = 0x399F) -> Int {
        let maxCounts = (configReg & 0x2000) != 0 ? 8000 : 4000
        return max(0, min(maxCounts, Int((Double(busVoltageMV) / 4.0).rounded())))
    }

    /// 电流寄存器（0x04，Current = ShuntVoltageReg * Calibration / 4096）。
    public static func currentReg(shuntReg: Int16, calibration: UInt16) -> (value: Int16, overflow: Bool) {
        let cal = calibration & 0xFFFE
        guard cal != 0 else { return (0, false) }
        let raw = (Int64(shuntReg) * Int64(cal)) / 4096
        if raw > Int64(Int16.max) || raw < Int64(Int16.min) {
            return (Int16(max(Int64(Int16.min), min(Int64(Int16.max), raw))), true)
        }
        return (Int16(raw), false)
    }

    /// 功率寄存器（0x03，Power = |CurrentReg| * BusCounts / 5000）。
    public static func powerReg(currentReg: Int16, busCounts: Int) -> (value: UInt16, overflow: Bool) {
        let raw = (abs(Int64(currentReg)) * Int64(busCounts)) / 5000
        if raw > Int64(UInt16.max) {
            return (UInt16.max, true)
        }
        return (UInt16(raw), false)
    }

    /// 实际负载功率（mW）：P = V_bus(V) × |I(mA)|。
    public static func busPowerMW(busVoltageMV: Int, currentMA: Int) -> Double {
        Double(busVoltageMV) * Double(abs(currentMA)) / 1000.0
    }

    /// 采样压降（mV）：V_shunt = I(mA) × R_shunt(mΩ) / 1000。
    public static func shuntVoltageMV(currentMA: Int, shuntMilliOhm: Int) -> Double {
        Double(currentMA) * Double(shuntMilliOhm) / 1000.0
    }
}

/// INA219 I²C 电压/电流/功率传感器配置（挂载于板载 J11 I²C2：PB10/SCL、PB11/SDA）。
public struct INA219Configuration: Codable, Equatable, Sendable {
    /// 7 位 I²C 地址（0x40–0x4F，默认 0x40）。
    public var address: Int = 0x40
    /// 初始总线电压（mV，0–32,000 mV，默认 12,000 mV = 12.00 V）。
    public var busVoltageMV: Int = 12_000
    /// 初始负载电流（mA，支持双向 -32,000–32,000 mA，默认 500 mA）。
    public var currentMA: Int = 500
    /// 采样电阻阻值（mΩ，1–10,000 mΩ，默认 100 mΩ = 0.1 Ω）。
    public var shuntMilliOhm: Int = 100
    /// 初始校准寄存器 0x05（默认 4096 = 0x1000，对应 0.1 Ω 下 Current_LSB = 100 µA / Power_LSB = 2 mW）。
    public var calibration: Int = 4096

    public static let legalAddresses = Array(0x40...0x4F)

    public init(address: Int = 0x40, busVoltageMV: Int = 12_000, currentMA: Int = 500,
                shuntMilliOhm: Int = 100, calibration: Int = 4096) {
        self.address = address
        self.busVoltageMV = busVoltageMV
        self.currentMA = currentMA
        self.shuntMilliOhm = shuntMilliOhm
        self.calibration = calibration
    }

    public func checked() throws -> Self {
        guard Self.legalAddresses.contains(address) else {
            throw LabFailure("INA219 的 7 位 I²C 地址须在 0x40–0x4F 之间。")
        }
        guard (0...32_000).contains(busVoltageMV) else {
            throw LabFailure("INA219 总线电压须在 0–32,000 mV（0–32 V）之间。")
        }
        guard (-32_000...32_000).contains(currentMA) else {
            throw LabFailure("INA219 双向电流须在 -32,000–32,000 mA（±32 A）之间。")
        }
        guard (1...10_000).contains(shuntMilliOhm) else {
            throw LabFailure("INA219 采样电阻须在 1–10,000 mΩ 之间。")
        }
        guard (0...0xFFFE).contains(calibration) else {
            throw LabFailure("INA219 校准寄存器 0x05 须在 0x0000–0xFFFE 之间。")
        }
        return INA219Configuration(
            address: address,
            busVoltageMV: busVoltageMV,
            currentMA: currentMA,
            shuntMilliOhm: shuntMilliOhm,
            calibration: calibration & 0xFFFE
        )
    }

    private enum CodingKeys: String, CodingKey {
        case address, busVoltageMV, currentMA, shuntMilliOhm, calibration
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decodeIfPresent(Int.self, forKey: .address) ?? 0x40
        busVoltageMV = try c.decodeIfPresent(Int.self, forKey: .busVoltageMV) ?? 12_000
        currentMA = try c.decodeIfPresent(Int.self, forKey: .currentMA) ?? 500
        shuntMilliOhm = try c.decodeIfPresent(Int.self, forKey: .shuntMilliOhm) ?? 100
        calibration = try c.decodeIfPresent(Int.self, forKey: .calibration) ?? 4096
    }
}

/// 传入 Renode 会话的 INA219 挂载描述。
public struct INA219Attachment: Sendable {
    public let id: UUID
    public let config: INA219Configuration

    public init(id: UUID, config: INA219Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "ina219_" + id.uuidString.prefix(8).lowercased() }
}

/// INA219 只读诊断快照。
public struct INA219Snapshot: Equatable, Sendable {
    public let busVoltageMV: Int
    public let currentMA: Int
    public let shuntMilliOhm: Int
    public let configRegister: UInt16
    public let calibrationRegister: UInt16
    public let shuntRegister: Int16
    public let busRegister: UInt16
    public let currentRegister: Int16
    public let powerRegister: UInt16
    public let mathOverflow: Bool
    public let readCount: Int
    public let writeCount: Int

    public var busVoltageText: String {
        String(format: "%.2f V", Double(busVoltageMV) / 1000.0)
    }

    public var currentText: String {
        if abs(currentMA) >= 1000 {
            return String(format: "%.3f A", Double(currentMA) / 1000.0)
        }
        return "\(currentMA) mA"
    }

    public var powerMW: Double {
        INA219Model.busPowerMW(busVoltageMV: busVoltageMV, currentMA: currentMA)
    }

    public var powerText: String {
        if powerMW >= 1000.0 {
            return String(format: "%.2f W", powerMW / 1000.0)
        }
        return String(format: "%.1f mW", powerMW)
    }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 12,
              let busMV = Int(fields[0]),
              let curMA = Int(fields[1]),
              let shunt = Int(fields[2]),
              let cfg = UInt16(fields[3], radix: 16),
              let cal = UInt16(fields[4], radix: 16),
              let shuntReg = Int16(fields[5]),
              let busReg = UInt16(fields[6], radix: 16),
              let curReg = Int16(fields[7]),
              let pwrReg = UInt16(fields[8]),
              let ovf = Int(fields[9]),
              let reads = Int(fields[10]),
              let writes = Int(fields[11]) else {
            throw LabFailure("INA219 状态快照格式无效。")
        }
        return INA219Snapshot(
            busVoltageMV: busMV,
            currentMA: curMA,
            shuntMilliOhm: shunt,
            configRegister: cfg,
            calibrationRegister: cal,
            shuntRegister: shuntReg,
            busRegister: busReg,
            currentRegister: curReg,
            powerRegister: pwrReg,
            mathOverflow: ovf == 1,
            readCount: reads,
            writeCount: writes
        )
    }
}
