import Foundation

/// 可调直流电源工作模式。
public enum DCPowerSupplyMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case cv
    case cc
    case ocp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "输出关闭 (OFF)"
        case .cv: return "恒压输出 (CV)"
        case .cc: return "恒流限流 (CC)"
        case .ocp: return "过流保护 (OCP)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .off: return "OFF"
        case .cv: return "CV"
        case .cc: return "CC"
        case .ocp: return "OCP"
        }
    }
}

/// 常用实验电源电压/限流预设。
public enum DCPowerSupplyPreset: String, CaseIterable, Identifiable, Sendable {
    case logic5V = "5.0V · 1.0A"
    case lipo2S = "7.4V · 2.0A"
    case motor12V = "12.0V · 2.0A"
    case industrial24V = "24.0V · 3.0A"

    public var id: String { rawValue }

    public var voltageMV: Int {
        switch self {
        case .logic5V: return 5_000
        case .lipo2S: return 7_400
        case .motor12V: return 12_000
        case .industrial24V: return 24_000
        }
    }

    public var currentLimitMA: Int {
        switch self {
        case .logic5V: return 1_000
        case .lipo2S: return 2_000
        case .motor12V: return 2_000
        case .industrial24V: return 3_000
        }
    }
}

/// 可调直流电源 CV/CC/OCP 与功耗数学模型（与 Renode 端 XYDDCPowerSupply 保持一致）。
public enum DCPowerSupplyModel {
    public struct Evaluation: Equatable, Sendable {
        public let mode: DCPowerSupplyMode
        public let actualVoltageMV: Int
        public let actualCurrentMA: Int
        public let powerMW: Int
    }

    /// 计算瞬时输出模式（OFF / CV / CC / OCP）、实际输出电压、实际电流与瞬时功率。
    public static func evaluate(setVoltageMV: Int,
                                currentLimitMA: Int,
                                demandCurrentMA: Int,
                                outputEnabled: Bool,
                                ocpEnabled: Bool,
                                ocpTripped: Bool) -> Evaluation {
        guard outputEnabled else {
            return Evaluation(mode: .off, actualVoltageMV: 0, actualCurrentMA: 0, powerMW: 0)
        }
        guard !ocpTripped else {
            return Evaluation(mode: .ocp, actualVoltageMV: 0, actualCurrentMA: 0, powerMW: 0)
        }
        let vSet = max(0, setVoltageMV)
        let iLim = max(1, currentLimitMA)
        let demand = max(0, demandCurrentMA)

        if demand > iLim {
            if ocpEnabled {
                return Evaluation(mode: .ocp, actualVoltageMV: 0, actualCurrentMA: 0, powerMW: 0)
            }
            let foldedV = Int((Double(vSet) * Double(iLim) / Double(demand)).rounded())
            let pMW = Int((Double(foldedV) * Double(iLim) / 1000.0).rounded())
            return Evaluation(mode: .cc, actualVoltageMV: foldedV, actualCurrentMA: iLim, powerMW: pMW)
        }

        let pMW = Int((Double(vSet) * Double(demand) / 1000.0).rounded())
        return Evaluation(mode: .cv, actualVoltageMV: vSet, actualCurrentMA: demand, powerMW: pMW)
    }

    /// 计算在功率 `powerMW` 持续 `dtMS` 毫秒后的累计电能增量（单位：微瓦时 µWh）。
    public static func energyIncrementMicroWh(powerMW: Int, dtMS: Double) -> Double {
        guard powerMW > 0, dtMS > 0 else { return 0 }
        return Double(powerMW) * dtMS / 3_600.0
    }
}

/// 虚拟可调电源从关闭或保护态恢复时的上电策略。
public enum PowerSupplyRecoveryPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    case immediate
    case softRamp
    case manualResetRequired

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .immediate: return "立即上电"
        case .softRamp: return "斜坡软启动"
        case .manualResetRequired: return "需手动确认后上电"
        }
    }
}

/// 可调直流电源配置（零额外 GPIO 占用，可独立运行或自动联动 TB6612FNG 与直流减速电机供电）。
public struct DCPowerSupplyConfiguration: Codable, Equatable, Sendable {
    /// 设定输出电压（mV，0–30,000 mV，默认 12,000 mV）。
    public var setVoltageMV: Int = 12_000
    /// 限流阈值（mA，50–5,000 mA，默认 2,000 mA）。
    public var currentLimitMA: Int = 2_000
    /// 上电时默认开启输出。
    public var outputEnabled: Bool = true
    /// 过流时启用 OCP 关断锁存（false 时为恒流限流降压 CC 模式）。
    public var ocpEnabled: Bool = false
    /// 额外实验台虚拟负载电流（mA，0–10,000 mA，默认 0 mA）。
    public var benchLoadMA: Int = 0
    /// 电压斜坡速率（mV/ms，0 表示立即阶跃，范围 0–50,000 mV/ms）。
    public var rampRateMVPerMS: Int = 0
    /// 欠压告警阈值（mV，0–30,000 mV，0 表示关闭欠压检测，默认 9,000 mV）。
    public var underVoltageThresholdMV: Int = 9_000
    /// 恢复供电时的上电策略（默认斜坡软启动）。
    public var recoveryPolicy: PowerSupplyRecoveryPolicy = .softRamp
    /// 按网络绑定的供电域名称（默认 "VM_RAIL"）。
    public var boundNetName: String = "VM_RAIL"

    public init(setVoltageMV: Int = 12_000,
                currentLimitMA: Int = 2_000,
                outputEnabled: Bool = true,
                ocpEnabled: Bool = false,
                benchLoadMA: Int = 0,
                rampRateMVPerMS: Int = 0,
                underVoltageThresholdMV: Int = 9_000,
                recoveryPolicy: PowerSupplyRecoveryPolicy = .softRamp,
                boundNetName: String = "VM_RAIL") {
        self.setVoltageMV = setVoltageMV
        self.currentLimitMA = currentLimitMA
        self.outputEnabled = outputEnabled
        self.ocpEnabled = ocpEnabled
        self.benchLoadMA = benchLoadMA
        self.rampRateMVPerMS = rampRateMVPerMS
        self.underVoltageThresholdMV = underVoltageThresholdMV
        self.recoveryPolicy = recoveryPolicy
        self.boundNetName = boundNetName
    }

    public func checked() throws -> Self {
        guard (0...30_000).contains(setVoltageMV) else {
            throw LabFailure("可调直流电源设定电压须在 0–30.0 V (0–30000 mV) 之间。")
        }
        guard (50...5_000).contains(currentLimitMA) else {
            throw LabFailure("可调直流电源限流阈值须在 50–5,000 mA 之间。")
        }
        guard (0...10_000).contains(benchLoadMA) else {
            throw LabFailure("额外实验台负载电流须在 0–10,000 mA 之间。")
        }
        guard (0...50_000).contains(rampRateMVPerMS) else {
            throw LabFailure("可调直流电源斜坡速率须在 0–50,000 mV/ms 之间。")
        }
        guard (0...30_000).contains(underVoltageThresholdMV) else {
            throw LabFailure("可调直流电源欠压阈值须在 0–30.0 V (0–30000 mV) 之间。")
        }
        guard !boundNetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LabFailure("可调直流电源绑定的供电域网络名不能为空。")
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case setVoltageMV, currentLimitMA, outputEnabled, ocpEnabled, benchLoadMA
        case rampRateMVPerMS, underVoltageThresholdMV, recoveryPolicy, boundNetName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        setVoltageMV = try c.decodeIfPresent(Int.self, forKey: .setVoltageMV) ?? 12_000
        currentLimitMA = try c.decodeIfPresent(Int.self, forKey: .currentLimitMA) ?? 2_000
        outputEnabled = try c.decodeIfPresent(Bool.self, forKey: .outputEnabled) ?? true
        ocpEnabled = try c.decodeIfPresent(Bool.self, forKey: .ocpEnabled) ?? false
        benchLoadMA = try c.decodeIfPresent(Int.self, forKey: .benchLoadMA) ?? 0
        rampRateMVPerMS = try c.decodeIfPresent(Int.self, forKey: .rampRateMVPerMS) ?? 0
        underVoltageThresholdMV = try c.decodeIfPresent(Int.self, forKey: .underVoltageThresholdMV) ?? 9_000
        recoveryPolicy = try c.decodeIfPresent(PowerSupplyRecoveryPolicy.self, forKey: .recoveryPolicy) ?? .softRamp
        boundNetName = try c.decodeIfPresent(String.self, forKey: .boundNetName) ?? "VM_RAIL"
    }
}

/// 传入 Renode 会话的可调直流电源挂载描述。
public struct DCPowerSupplyAttachment: Sendable {
    public let id: UUID
    public let config: DCPowerSupplyConfiguration

    public init(id: UUID, config: DCPowerSupplyConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "psu_" + id.uuidString.prefix(8).lowercased() }
}

/// 可调直流电源只读诊断快照（14 字段 PSU_ 协议）。
public struct DCPowerSupplySnapshot: Equatable, Sendable {
    public let setVoltageMV: Int
    public let actualVoltageMV: Int
    public let currentLimitMA: Int
    public let actualCurrentMA: Int
    public let motorCurrentMA: Int
    public let benchLoadMA: Int
    public let powerMW: Int
    public let peakCurrentMA: Int
    public let peakPowerMW: Int
    public let energyDeciMWh: Int
    public let mode: DCPowerSupplyMode
    public let outputEnabled: Bool
    public let ocpEnabled: Bool
    public let updates: Int

    public var setVoltageText: String { String(format: "%.2f V", Double(setVoltageMV) / 1000.0) }
    public var actualVoltageText: String { String(format: "%.2f V", Double(actualVoltageMV) / 1000.0) }
    public var actualCurrentText: String { String(format: "%.3f A", Double(actualCurrentMA) / 1000.0) }
    public var currentLimitText: String { String(format: "%.2f A", Double(currentLimitMA) / 1000.0) }
    public var powerText: String { String(format: "%.2f W", Double(powerMW) / 1000.0) }
    public var energyText: String { String(format: "%.1f mWh", Double(energyDeciMWh) / 10.0) }

    public static func parse(_ raw: String) throws -> Self {
        let f = raw.split(separator: " ")
        guard f.count == 14,
              let vSet = Int(f[0]),
              let vAct = Int(f[1]),
              let iLim = Int(f[2]),
              let iAct = Int(f[3]),
              let iMot = Int(f[4]),
              let iBench = Int(f[5]),
              let pMW = Int(f[6]),
              let pkI = Int(f[7]),
              let pkP = Int(f[8]),
              let eDeci = Int(f[9]),
              let mode = DCPowerSupplyMode(rawValue: String(f[10])),
              let outEn = Int(f[11]),
              let ocpEn = Int(f[12]),
              let upd = Int(f[13]) else {
            throw LabFailure("可调直流电源状态快照格式无效。")
        }
        return DCPowerSupplySnapshot(
            setVoltageMV: vSet,
            actualVoltageMV: vAct,
            currentLimitMA: iLim,
            actualCurrentMA: iAct,
            motorCurrentMA: iMot,
            benchLoadMA: iBench,
            powerMW: pMW,
            peakCurrentMA: pkI,
            peakPowerMW: pkP,
            energyDeciMWh: eDeci,
            mode: mode,
            outputEnabled: outEn == 1,
            ocpEnabled: ocpEn == 1,
            updates: upd
        )
    }
}
