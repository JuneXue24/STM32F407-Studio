import Foundation

/// INA180 四档固定增益型号（A1=20, A2=50, A3=100, A4=200 V/V）。
public enum INA180Gain: Int, CaseIterable, Codable, Identifiable, Sendable {
    case a1 = 20
    case a2 = 50
    case a3 = 100
    case a4 = 200

    public var id: Int { rawValue }
    public var modelCode: String {
        switch self {
        case .a1: return "INA180A1"
        case .a2: return "INA180A2"
        case .a3: return "INA180A3"
        case .a4: return "INA180A4"
        }
    }
    public var title: String { "\(modelCode) · \(rawValue) V/V" }
    public var shortLabel: String { "\(rawValue) V/V" }
}

/// INA180 物理换算工具（与 Renode 端 XYDINA180 保持完全一致）。
public enum INA180Model {
    /// 采样电阻两端压降（µV）：V_shunt = I(mA) × R_shunt(mΩ)。
    public static func shuntMicrovolts(currentMA: Int, shuntMilliOhm: Int) -> Int64 {
        Int64(currentMA) * Int64(shuntMilliOhm)
    }

    /// 理想放大输出电压（mV）：V_out = V_shunt × Gain。
    public static func idealOutputMV(currentMA: Int, shuntMilliOhm: Int, gain: INA180Gain) -> Double {
        Double(shuntMicrovolts(currentMA: currentMA, shuntMilliOhm: shuntMilliOhm)) * Double(gain.rawValue) / 1000.0
    }

    /// 是否达到供电/参考电压饱和上限。
    public static func isSaturated(currentMA: Int, shuntMilliOhm: Int, gain: INA180Gain, vrefMV: Int = 3300) -> Bool {
        idealOutputMV(currentMA: currentMA, shuntMilliOhm: shuntMilliOhm, gain: gain) >= Double(vrefMV)
    }

    /// 限幅后的实际输出电压（mV，0...vrefMV）。
    public static func outputMV(currentMA: Int, shuntMilliOhm: Int, gain: INA180Gain, vrefMV: Int = 3300) -> Int {
        let clamped = max(0.0, min(Double(vrefMV), idealOutputMV(currentMA: currentMA, shuntMilliOhm: shuntMilliOhm, gain: gain)))
        return Int(clamped.rounded())
    }

    /// 对应的 STM32F407 12 位 ADC 原始读数（0...4095）。
    public static func adcRaw12Bit(outputMV: Int, vrefMV: Int = 3300) -> Int {
        guard vrefMV > 0 else { return 0 }
        return max(0, min(4095, Int((Double(outputMV) * 4095.0 / Double(vrefMV)).rounded())))
    }

    /// 采样电阻功耗（mW）：P = I² × R。
    public static func shuntPowerMW(currentMA: Int, shuntMilliOhm: Int) -> Double {
        let amps = Double(currentMA) / 1000.0
        let ohms = Double(shuntMilliOhm) / 1000.0
        return amps * amps * ohms * 1000.0
    }

    /// 线性满量程电流上限（mA）：I_max = V_ref / (Gain × R_shunt)。
    public static func maxLinearCurrentMA(shuntMilliOhm: Int, gain: INA180Gain, vrefMV: Int = 3300) -> Int {
        let denom = Double(gain.rawValue * max(1, shuntMilliOhm))
        return Int((Double(vrefMV) * 1000.0 / denom).rounded(.down))
    }
}

/// INA180 电流检测放大器配置（输出直连 STM32F407 ADC1 通道）。
public struct INA180Configuration: Codable, Equatable, Sendable {
    /// 模拟输出引脚（须为 ADC1 支持的通道引脚，默认 PA4 / ADC1_IN4）。
    public var outputPin: String = "PA4"
    /// 器件增益档位（A1=20, A2=50, A3=100, A4=200 V/V）。
    public var gain: INA180Gain = .a1
    /// 采样电阻阻值（mΩ，1–10,000 mΩ，默认 100 mΩ = 0.1 Ω）。
    public var shuntMilliOhm: Int = 100
    /// 初始负载电流（mA，0–50,000 mA，默认 500 mA = 0.50 A）。
    public var currentMA: Int = 500
    /// 供电与 ADC 参考电压（mV，1800–3300 mV，默认 3300 mV）。
    public var vrefMV: Int = 3300

    public init(outputPin: String = "PA4", gain: INA180Gain = .a1, shuntMilliOhm: Int = 100,
                currentMA: Int = 500, vrefMV: Int = 3300) {
        self.outputPin = outputPin
        self.gain = gain
        self.shuntMilliOhm = shuntMilliOhm
        self.currentMA = currentMA
        self.vrefMV = vrefMV
    }

    public func checked() throws -> Self {
        guard let pin = Pin(outputPin.trimmingCharacters(in: .whitespacesAndNewlines)),
              LessonConfiguration.adc1Channel(for: pin) != nil else {
            throw LabFailure("INA180 的 OUT 引脚须为 STM32F407 ADC1 支持的引脚（PA0–PA7、PB0–PB1、PC0–PC5）。")
        }
        guard (1...10_000).contains(shuntMilliOhm) else {
            throw LabFailure("采样电阻 R_shunt 须在 1–10,000 mΩ（0.001–10 Ω）之间。")
        }
        guard (0...50_000).contains(currentMA) else {
            throw LabFailure("负载电流须在 0–50,000 mA（0–50 A）之间。")
        }
        guard (1800...3300).contains(vrefMV) else {
            throw LabFailure("供电与参考电压 V_ref 须在 1,800–3,300 mV 之间。")
        }
        return INA180Configuration(
            outputPin: pin.description,
            gain: gain,
            shuntMilliOhm: shuntMilliOhm,
            currentMA: currentMA,
            vrefMV: vrefMV
        )
    }

    private enum CodingKeys: String, CodingKey {
        case outputPin, gain, shuntMilliOhm, currentMA, vrefMV
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outputPin = try c.decodeIfPresent(String.self, forKey: .outputPin) ?? "PA4"
        gain = try c.decodeIfPresent(INA180Gain.self, forKey: .gain) ?? .a1
        shuntMilliOhm = try c.decodeIfPresent(Int.self, forKey: .shuntMilliOhm) ?? 100
        currentMA = try c.decodeIfPresent(Int.self, forKey: .currentMA) ?? 500
        vrefMV = try c.decodeIfPresent(Int.self, forKey: .vrefMV) ?? 3300
    }
}

/// 传入 Renode 会话的 INA180 挂载描述。
public struct INA180Attachment: Sendable {
    public let id: UUID
    public let config: INA180Configuration

    public init(id: UUID, config: INA180Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "ina180_" + id.uuidString.prefix(8).lowercased() }
}

/// INA180 只读诊断快照（不读取 STM32 ADC_DR，避免清除 EOC 标志）。
public struct INA180Snapshot: Equatable, Sendable {
    public let currentMA: Int
    public let gain: INA180Gain
    public let shuntMilliOhm: Int
    public let vrefMV: Int
    public let shuntUV: Int64
    public let outputMV: Int
    public let adcRaw: Int
    public let saturated: Bool
    public let updates: Int

    public var currentText: String {
        if currentMA >= 1000 {
            return String(format: "%.3f A", Double(currentMA) / 1000.0)
        }
        return "\(currentMA) mA"
    }

    public var shuntVoltageText: String {
        String(format: "%.2f mV", Double(shuntUV) / 1000.0)
    }

    public var shuntPowerText: String {
        String(format: "%.1f mW", INA180Model.shuntPowerMW(currentMA: currentMA, shuntMilliOhm: shuntMilliOhm))
    }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 9,
              let current = Int(fields[0]),
              let gainRaw = Int(fields[1]),
              let gain = INA180Gain(rawValue: gainRaw),
              let shunt = Int(fields[2]),
              let vref = Int(fields[3]),
              let sUV = Int64(fields[4]),
              let outMV = Int(fields[5]),
              let adc = Int(fields[6]),
              let sat = Int(fields[7]),
              let upd = Int(fields[8]) else {
            throw LabFailure("INA180 状态快照格式无效。")
        }
        return INA180Snapshot(
            currentMA: current,
            gain: gain,
            shuntMilliOhm: shunt,
            vrefMV: vref,
            shuntUV: sUV,
            outputMV: outMV,
            adcRaw: adc,
            saturated: sat == 1,
            updates: upd
        )
    }
}

extension INA180Snapshot {
    /// Static meter preview before the first sample from the engine.
    public static func initial(for cfg: INA180Configuration) -> Self {
        let outMV = INA180Model.outputMV(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm, gain: cfg.gain, vrefMV: cfg.vrefMV)
        return INA180Snapshot(
            currentMA: cfg.currentMA,
            gain: cfg.gain,
            shuntMilliOhm: cfg.shuntMilliOhm,
            vrefMV: cfg.vrefMV,
            shuntUV: INA180Model.shuntMicrovolts(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm),
            outputMV: outMV,
            adcRaw: INA180Model.adcRaw12Bit(outputMV: outMV, vrefMV: cfg.vrefMV),
            saturated: INA180Model.isSaturated(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm, gain: cfg.gain, vrefMV: cfg.vrefMV),
            updates: 0
        )
    }
}
