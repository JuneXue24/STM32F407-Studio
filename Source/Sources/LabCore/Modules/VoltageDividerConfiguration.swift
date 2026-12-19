import Foundation

/// 电压分压模块常用电阻组合预设。
public enum VoltageDividerPreset: String, CaseIterable, Identifiable, Sendable {
    case ratio2to1 = "2:1"
    case ratio5to1 = "5:1"
    case ratio10to1 = "10:1"
    case ratio16to1 = "16:1"

    public var id: String { rawValue }
    public var r1Ohm: Int {
        switch self {
        case .ratio2to1: return 10_000
        case .ratio5to1: return 30_000
        case .ratio10to1: return 90_000
        case .ratio16to1: return 150_000
        }
    }
    public var r2Ohm: Int {
        switch self {
        case .ratio2to1: return 10_000
        case .ratio5to1: return 7_500
        case .ratio10to1: return 10_000
        case .ratio16to1: return 10_000
        }
    }
    public var title: String {
        switch self {
        case .ratio2to1: return "2:1 (10k / 10k)"
        case .ratio5to1: return "5:1 (30k / 7.5k)"
        case .ratio10to1: return "10:1 (90k / 10k)"
        case .ratio16to1: return "16:1 (150k / 10k)"
        }
    }
}

/// 电压分压模块物理换算工具（与 Renode 端 XYDVoltageDivider 保持完全一致）。
public enum VoltageDividerModel {
    /// 分压衰减系数 k = R2 / (R1 + R2)。
    public static func attenuationRatio(r1Ohm: Int, r2Ohm: Int) -> Double {
        let total = Double(max(1, r1Ohm) + max(1, r2Ohm))
        return Double(max(1, r2Ohm)) / total
    }

    /// 电压还原倍率 M = (R1 + R2) / R2。
    public static func scaleFactor(r1Ohm: Int, r2Ohm: Int) -> Double {
        let r2 = Double(max(1, r2Ohm))
        return Double(max(1, r1Ohm) + max(1, r2Ohm)) / r2
    }

    /// 理想分压输出电压（mV）：V_out = V_in × R2 / (R1 + R2)。
    public static func idealOutputMV(inputVoltageMV: Int, r1Ohm: Int, r2Ohm: Int) -> Double {
        Double(inputVoltageMV) * attenuationRatio(r1Ohm: r1Ohm, r2Ohm: r2Ohm)
    }

    /// 是否超过 ADC 参考电压上限（触发钳位/过压警告）。
    public static func isOverVoltage(inputVoltageMV: Int, r1Ohm: Int, r2Ohm: Int, vrefMV: Int = 3300) -> Bool {
        idealOutputMV(inputVoltageMV: inputVoltageMV, r1Ohm: r1Ohm, r2Ohm: r2Ohm) >= Double(vrefMV)
    }

    /// 限幅后的模拟输出电压（mV，0...vrefMV）。
    public static func outputMV(inputVoltageMV: Int, r1Ohm: Int, r2Ohm: Int, vrefMV: Int = 3300) -> Int {
        let ideal = idealOutputMV(inputVoltageMV: inputVoltageMV, r1Ohm: r1Ohm, r2Ohm: r2Ohm)
        let clamped = max(0.0, min(Double(vrefMV), ideal))
        return Int(clamped.rounded())
    }

    /// 对应的 STM32F407 12 位 ADC 原始读数（0...4095）。
    public static func adcRaw12Bit(outputMV: Int, vrefMV: Int = 3300) -> Int {
        guard vrefMV > 0 else { return 0 }
        return max(0, min(4095, Int((Double(outputMV) * 4095.0 / Double(vrefMV)).rounded())))
    }

    /// 分压支路电流（µA）：I = V_in / (R1 + R2)。
    public static func dividerCurrentUA(inputVoltageMV: Int, r1Ohm: Int, r2Ohm: Int) -> Int {
        let total = max(1, r1Ohm + r2Ohm)
        return Int((Int64(max(0, inputVoltageMV)) * 1000) / Int64(total))
    }

    /// 戴维南等效输出阻抗（Ω）：R_th = (R1 × R2) / (R1 + R2)。
    public static func theveninImpedanceOhm(r1Ohm: Int, r2Ohm: Int) -> Int {
        let r1 = Double(max(1, r1Ohm))
        let r2 = Double(max(1, r2Ohm))
        return Int(((r1 * r2) / (r1 + r2)).rounded())
    }

    /// 分压电阻总功耗（mW）：P = V_in² / (R1 + R2)。
    public static func totalPowerMW(inputVoltageMV: Int, r1Ohm: Int, r2Ohm: Int) -> Double {
        let volts = Double(max(0, inputVoltageMV)) / 1000.0
        let totalOhm = Double(max(1, r1Ohm + r2Ohm))
        return (volts * volts / totalOhm) * 1000.0
    }

    /// 线性满量程输入电压上限（mV）：V_in,max = V_ref × (R1 + R2) / R2。
    public static func maxLinearInputMV(r1Ohm: Int, r2Ohm: Int, vrefMV: Int = 3300) -> Int {
        Int((Double(vrefMV) * scaleFactor(r1Ohm: r1Ohm, r2Ohm: r2Ohm)).rounded(.down))
    }

    /// 格式化电阻阻值（如 7.5 kΩ、30 kΩ、1.0 MΩ）。
    public static func formatResistance(_ ohm: Int) -> String {
        if ohm >= 1_000_000 {
            let m = Double(ohm) / 1_000_000.0
            return m.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(m)) MΩ" : String(format: "%.2f MΩ", m)
        } else if ohm >= 1_000 {
            let k = Double(ohm) / 1_000.0
            return k.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(k)) kΩ" : String(format: "%.1f kΩ", k)
        }
        return "\(ohm) Ω"
    }
}

/// 电压分压模块配置（电阻分压网络输出直连 STM32F407 ADC1 通道）。
public struct VoltageDividerConfiguration: Codable, Equatable, Sendable {
    /// 模拟输出引脚（须为 ADC1 支持的通道引脚，默认 PA1 / ADC1_IN1，与 INA180 默认 PA4 零冲突）。
    public var outputPin: String = "PA1"
    /// 上拉分压电阻 R1（Ω，100–10,000,000 Ω，默认 30,000 Ω = 30 kΩ）。
    public var r1Ohm: Int = 30_000
    /// 下拉接地电阻 R2（Ω，100–10,000,000 Ω，默认 7,500 Ω = 7.5 kΩ，组成标准 5:1 分压）。
    public var r2Ohm: Int = 7_500
    /// 被测输入电压 V_in（mV，0–100,000 mV = 0–100 V，默认 12,000 mV = 12.00 V）。
    public var inputVoltageMV: Int = 12_000
    /// ADC 参考与钳位保护电压 V_ref（mV，1,800–3,300 mV，默认 3,300 mV）。
    public var vrefMV: Int = 3300

    public init(outputPin: String = "PA1", r1Ohm: Int = 30_000, r2Ohm: Int = 7_500,
                inputVoltageMV: Int = 12_000, vrefMV: Int = 3300) {
        self.outputPin = outputPin
        self.r1Ohm = r1Ohm
        self.r2Ohm = r2Ohm
        self.inputVoltageMV = inputVoltageMV
        self.vrefMV = vrefMV
    }

    public func checked() throws -> Self {
        guard let pin = Pin(outputPin.trimmingCharacters(in: .whitespacesAndNewlines)),
              LessonConfiguration.adc1Channel(for: pin) != nil else {
            throw LabFailure("电压分压模块的 VOUT 引脚须为 STM32F407 ADC1 支持的引脚（PA0–PA7、PB0–PB1、PC0–PC5）。")
        }
        guard (100...10_000_000).contains(r1Ohm) else {
            throw LabFailure("上电阻 R1 须在 100 Ω–10 MΩ 之间。")
        }
        guard (100...10_000_000).contains(r2Ohm) else {
            throw LabFailure("下电阻 R2 须在 100 Ω–10 MΩ 之间。")
        }
        guard (0...100_000).contains(inputVoltageMV) else {
            throw LabFailure("被测输入电压 V_in 须在 0–100,000 mV（0–100 V）之间。")
        }
        guard (1800...3300).contains(vrefMV) else {
            throw LabFailure("参考电压 V_ref 须在 1,800–3,300 mV 之间。")
        }
        return VoltageDividerConfiguration(
            outputPin: pin.description,
            r1Ohm: r1Ohm,
            r2Ohm: r2Ohm,
            inputVoltageMV: inputVoltageMV,
            vrefMV: vrefMV
        )
    }

    private enum CodingKeys: String, CodingKey {
        case outputPin, r1Ohm, r2Ohm, inputVoltageMV, vrefMV
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outputPin = try c.decodeIfPresent(String.self, forKey: .outputPin) ?? "PA1"
        r1Ohm = try c.decodeIfPresent(Int.self, forKey: .r1Ohm) ?? 30_000
        r2Ohm = try c.decodeIfPresent(Int.self, forKey: .r2Ohm) ?? 7_500
        inputVoltageMV = try c.decodeIfPresent(Int.self, forKey: .inputVoltageMV) ?? 12_000
        vrefMV = try c.decodeIfPresent(Int.self, forKey: .vrefMV) ?? 3300
    }
}

/// 传入 Renode 会话的电压分压模块挂载描述。
public struct VoltageDividerAttachment: Sendable {
    public let id: UUID
    public let config: VoltageDividerConfiguration

    public init(id: UUID, config: VoltageDividerConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "vdiv_" + id.uuidString.prefix(8).lowercased() }
}

/// 电压分压模块只读诊断快照（不读取 STM32 ADC_DR，避免清除 EOC 标志）。
public struct VoltageDividerSnapshot: Equatable, Sendable {
    public let inputVoltageMV: Int
    public let r1Ohm: Int
    public let r2Ohm: Int
    public let vrefMV: Int
    public let outputMV: Int
    public let adcRaw: Int
    public let dividerCurrentUA: Int
    public let theveninOhm: Int
    public let overVoltage: Bool
    public let updates: Int

    public var inputVoltageText: String {
        String(format: "%.2f V", Double(inputVoltageMV) / 1000.0)
    }

    public var outputVoltageText: String {
        String(format: "%.3f V", Double(outputMV) / 1000.0)
    }

    public var scaleFactorText: String {
        String(format: "%.2f×", VoltageDividerModel.scaleFactor(r1Ohm: r1Ohm, r2Ohm: r2Ohm))
    }

    public var totalPowerText: String {
        String(format: "%.2f mW", VoltageDividerModel.totalPowerMW(inputVoltageMV: inputVoltageMV, r1Ohm: r1Ohm, r2Ohm: r2Ohm))
    }

    public static func parse(_ raw: String) throws -> Self {
        let fields = raw.split(separator: " ")
        guard fields.count == 10,
              let inMV = Int(fields[0]),
              let r1 = Int(fields[1]),
              let r2 = Int(fields[2]),
              let vref = Int(fields[3]),
              let outMV = Int(fields[4]),
              let adc = Int(fields[5]),
              let curUA = Int(fields[6]),
              let rth = Int(fields[7]),
              let ov = Int(fields[8]),
              let upd = Int(fields[9]) else {
            throw LabFailure("电压分压模块状态快照格式无效。")
        }
        return VoltageDividerSnapshot(
            inputVoltageMV: inMV,
            r1Ohm: r1,
            r2Ohm: r2,
            vrefMV: vref,
            outputMV: outMV,
            adcRaw: adc,
            dividerCurrentUA: curUA,
            theveninOhm: rth,
            overVoltage: ov == 1,
            updates: upd
        )
    }
}
