import Foundation

/// TB6612FNG 单路 H 桥工作状态（严格对应东芝 TB6612FNG 真值表）。
public enum TB6612ChannelMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case standby
    case stop
    case cw
    case ccw
    case brake

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standby: return "待机 (Hi-Z)"
        case .stop: return "自由停止"
        case .cw: return "正转 (CW)"
        case .ccw: return "反转 (CCW)"
        case .brake: return "短接制动"
        }
    }

    public var shortLabel: String {
        switch self {
        case .standby: return "待机"
        case .stop: return "停止"
        case .cw: return "正转"
        case .ccw: return "反转"
        case .brake: return "制动"
        }
    }
}

/// TB6612FNG 逻辑真值表与等效电压计算（与 Renode 端 XYDTB6612FNG 保持一致）。
public enum TB6612Model {
    /// 根据 STBY、IN1、IN2 及 PWM 占空比（0–1000‰）解算 H 桥工作模式。
    public static func evaluateMode(stbyHigh: Bool, in1: Bool, in2: Bool, dutyPermille: Int) -> TB6612ChannelMode {
        guard stbyHigh else { return .standby }
        let clampedDuty = max(0, min(1000, dutyPermille))
        switch (in1, in2) {
        case (true, true): return .brake
        case (false, false): return .stop
        case (true, false): return clampedDuty > 0 ? .cw : .brake
        case (false, true): return clampedDuty > 0 ? .ccw : .brake
        }
    }

    /// 计算有效输出端电压（mV，正转 > 0、反转 < 0、制动/停止/待机 = 0）。
    public static func effectiveVoltageMV(mode: TB6612ChannelMode, dutyPermille: Int, supplyMV: Int) -> Int {
        let duty = max(0, min(1000, dutyPermille))
        let mag = Int((Double(max(0, supplyMV)) * Double(duty) / 1000.0).rounded())
        switch mode {
        case .cw: return mag
        case .ccw: return -mag
        case .standby, .stop, .brake: return 0
        }
    }
}

/// TB6612FNG 双路直流电机驱动模块配置。
public struct TB6612Configuration: Codable, Equatable, Sendable {
    /// 电机供电电压 VM（mV，2,500–15,000 mV，默认 12,000 mV = 12.0 V）。
    public var supplyMV: Int = 12_000
    /// A 路 PWM 输入引脚（默认 PD12 / TIM4_CH1）。
    public var pwmaPin: String = "PD12"
    /// A 路方向引脚 AIN1（默认 PD3）。
    public var ain1Pin: String = "PD3"
    /// A 路方向引脚 AIN2（默认 PD6）。
    public var ain2Pin: String = "PD6"
    /// B 路 PWM 输入引脚（默认 PD13 / TIM4_CH2）。
    public var pwmbPin: String = "PD13"
    /// B 路方向引脚 BIN1（默认 PC2）。
    public var bin1Pin: String = "PC2"
    /// B 路方向引脚 BIN2（默认 PC3）。
    public var bin2Pin: String = "PC3"
    /// 待机使能引脚 STBY（高电平工作，留空表示硬件拉高常使能，默认 PA8）。
    public var stbyPin: String = "PA8"
    /// 单路持续电流额定上限（mA，500–3,200 mA，默认 1,200 mA）。
    public var currentLimitMA: Int = 1_200

    public init(supplyMV: Int = 12_000,
                pwmaPin: String = "PD12", ain1Pin: String = "PD3", ain2Pin: String = "PD6",
                pwmbPin: String = "PD13", bin1Pin: String = "PC2", bin2Pin: String = "PC3",
                stbyPin: String = "PA8", currentLimitMA: Int = 1_200) {
        self.supplyMV = supplyMV
        self.pwmaPin = pwmaPin
        self.ain1Pin = ain1Pin
        self.ain2Pin = ain2Pin
        self.pwmbPin = pwmbPin
        self.bin1Pin = bin1Pin
        self.bin2Pin = bin2Pin
        self.stbyPin = stbyPin
        self.currentLimitMA = currentLimitMA
    }

    public func checked() throws -> Self {
        guard (2_500...15_000).contains(supplyMV) else {
            throw LabFailure("TB6612FNG 电机供电电压 VM 须在 2,500–15,000 mV（2.5–15.0 V）之间。")
        }
        guard (500...3_200).contains(currentLimitMA) else {
            throw LabFailure("TB6612FNG 单路电流限值须在 500–3,200 mA 之间。")
        }
        let labels = [("PWMA", pwmaPin), ("AIN1", ain1Pin), ("AIN2", ain2Pin),
                      ("PWMB", pwmbPin), ("BIN1", bin1Pin), ("BIN2", bin2Pin)]
        var resolved = [String]()
        for (name, raw) in labels {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pin = Pin(trimmed) else {
                throw LabFailure("TB6612FNG 的 \(name) 引脚「\(raw)」无效，例如 PD12。")
            }
            resolved.append(pin.description)
        }
        let trimmedStby = stbyPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStby: String
        if trimmedStby.isEmpty {
            resolvedStby = ""
        } else {
            guard let pin = Pin(trimmedStby) else {
                throw LabFailure("TB6612FNG 的 STBY 引脚「\(stbyPin)」无效，可留空或输入有效 GPIO（例如 PA8）。")
            }
            resolvedStby = pin.description
        }
        let allPins = resolved + (resolvedStby.isEmpty ? [] : [resolvedStby])
        guard Set(allPins).count == allPins.count else {
            throw LabFailure("TB6612FNG 内部存在重复引脚分配，请确保 PWMA/B、AIN1/2、BIN1/2 与 STBY 互不重复。")
        }
        return TB6612Configuration(
            supplyMV: supplyMV,
            pwmaPin: resolved[0], ain1Pin: resolved[1], ain2Pin: resolved[2],
            pwmbPin: resolved[3], bin1Pin: resolved[4], bin2Pin: resolved[5],
            stbyPin: resolvedStby,
            currentLimitMA: currentLimitMA
        )
    }

    private enum CodingKeys: String, CodingKey {
        case supplyMV, pwmaPin, ain1Pin, ain2Pin, pwmbPin, bin1Pin, bin2Pin, stbyPin, currentLimitMA
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        supplyMV = try c.decodeIfPresent(Int.self, forKey: .supplyMV) ?? 12_000
        pwmaPin = try c.decodeIfPresent(String.self, forKey: .pwmaPin) ?? "PD12"
        ain1Pin = try c.decodeIfPresent(String.self, forKey: .ain1Pin) ?? "PD3"
        ain2Pin = try c.decodeIfPresent(String.self, forKey: .ain2Pin) ?? "PD6"
        pwmbPin = try c.decodeIfPresent(String.self, forKey: .pwmbPin) ?? "PD13"
        bin1Pin = try c.decodeIfPresent(String.self, forKey: .bin1Pin) ?? "PC2"
        bin2Pin = try c.decodeIfPresent(String.self, forKey: .bin2Pin) ?? "PC3"
        stbyPin = try c.decodeIfPresent(String.self, forKey: .stbyPin) ?? "PA8"
        currentLimitMA = try c.decodeIfPresent(Int.self, forKey: .currentLimitMA) ?? 1_200
    }
}

/// 传入 Renode 会话的 TB6612FNG 挂载描述。
public struct TB6612Attachment: Sendable {
    public let id: UUID
    public let config: TB6612Configuration

    public init(id: UUID, config: TB6612Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "tb6612_" + id.uuidString.prefix(8).lowercased() }
}

/// TB6612FNG 单路通道快照。
public struct TB6612ChannelSnapshot: Equatable, Sendable {
    public let mode: TB6612ChannelMode
    public let dutyPermille: Int
    public let pwmFreqHz: Int
    public let effectiveMV: Int
    public let overridden: Bool

    package static let idle = Self(mode: .stop, dutyPermille: 0, pwmFreqHz: 0, effectiveMV: 0, overridden: false)

    public var dutyPercentText: String {
        String(format: "%.1f%%", Double(dutyPermille) / 10.0)
    }

    public var effectiveVoltageText: String {
        String(format: "%+.2f V", Double(effectiveMV) / 1000.0)
    }
}

/// TB6612FNG 双路电机驱动只读诊断快照。
public struct TB6612Snapshot: Equatable, Sendable {
    public let supplyMV: Int
    public let standbyActive: Bool
    public let channelA: TB6612ChannelSnapshot
    public let channelB: TB6612ChannelSnapshot
    public let updates: Int

    public var supplyText: String {
        String(format: "%.2f V", Double(supplyMV) / 1000.0)
    }

    public static func parse(_ raw: String) throws -> Self {
        let f = raw.split(separator: " ")
        guard f.count == 13,
              let vm = Int(f[0]),
              let stby = Int(f[1]),
              let aMode = TB6612ChannelMode(rawValue: String(f[2])),
              let aDuty = Int(f[3]),
              let aFreq = Int(f[4]),
              let aEff = Int(f[5]),
              let aOvr = Int(f[6]),
              let bMode = TB6612ChannelMode(rawValue: String(f[7])),
              let bDuty = Int(f[8]),
              let bFreq = Int(f[9]),
              let bEff = Int(f[10]),
              let bOvr = Int(f[11]),
              let upd = Int(f[12]) else {
            throw LabFailure("TB6612FNG 状态快照格式无效。")
        }
        return TB6612Snapshot(
            supplyMV: vm,
            standbyActive: stby == 1,
            channelA: TB6612ChannelSnapshot(mode: aMode, dutyPermille: aDuty, pwmFreqHz: aFreq, effectiveMV: aEff, overridden: aOvr == 1),
            channelB: TB6612ChannelSnapshot(mode: bMode, dutyPermille: bDuty, pwmFreqHz: bFreq, effectiveMV: bEff, overridden: bOvr == 1),
            updates: upd
        )
    }
}
