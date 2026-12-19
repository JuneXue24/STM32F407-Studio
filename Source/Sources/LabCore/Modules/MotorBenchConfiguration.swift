import Foundation

/// 电机综合实验台联锁故障原因。
public enum MotorBenchFaultReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case overcurrent
    case overtemp
    case vibration

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "正常"
        case .overcurrent: return "过流保护"
        case .overtemp: return "过温保护"
        case .vibration: return "强振动告警"
        }
    }
}

/// 电机综合实验台 PID 闭环、温升、过流与振动联动数学模型（与 Renode 端 XYDMotorBench 保持一致）。
public enum MotorBenchModel {
    public struct PIDState: Equatable, Sendable {
        public var integral: Double = 0
        public var lastError: Double = 0
        public init(integral: Double = 0, lastError: Double = 0) {
            self.integral = integral
            self.lastError = lastError
        }
    }

    /// 离散位置式 PID（带积分抗饱和限幅），返回 [-1000, +1000] ‰ PWM 指令。
    public static func stepPID(targetRPM: Double,
                               measuredRPM: Double,
                               dtSec: Double,
                               kpMilli: Int,
                               kiMilli: Int,
                               kdMilli: Int,
                               state: inout PIDState) -> Int {
        guard dtSec > 0 else { return 0 }
        let kp = Double(kpMilli) / 1000.0
        let ki = Double(kiMilli) / 1000.0
        let kd = Double(kdMilli) / 1000.0
        let err = targetRPM - measuredRPM
        let nextIntegral = state.integral + err * dtSec
        let maxIntegral = ki > 1e-6 ? 1000.0 / ki : 0.0
        state.integral = min(maxIntegral, max(-maxIntegral, nextIntegral))
        let deriv = (err - state.lastError) / dtSec
        state.lastError = err
        let raw = kp * err + ki * state.integral + kd * deriv
        return Int(min(1000.0, max(-1000.0, raw)).rounded())
    }

    /// 一阶热模型推进（°C）：根据电枢电流焦耳热与转速机械损耗更新电机壳温。
    public static func stepTemperatureC(currentTempC: Double,
                                        ambientTempC: Double,
                                        currentMA: Int,
                                        outputRPM: Double,
                                        thermalResistanceCPerW: Double,
                                        thermalTauSec: Double,
                                        dtSec: Double) -> Double {
        let iAmp = Double(abs(currentMA)) / 1000.0
        let heatW = iAmp * iAmp * 4.0 + (abs(outputRPM) / 330.0) * 0.4
        let equilibriumC = ambientTempC + heatW * max(0.5, thermalResistanceCPerW)
        guard dtSec > 0 else { return currentTempC }
        let alpha = 1.0 - exp(-dtSec / max(1.0, thermalTauSec))
        return currentTempC + (equilibriumC - currentTempC) * alpha
    }

    /// 机械振动估算（幅值 mg 与基频 Hz）：随转速平方增长，不平衡故障下放大 2.5 倍。
    public static func estimateVibration(outputRPM: Double,
                                         baseGainMG: Int,
                                         imbalanceFault: Bool) -> (amplitudeMG: Int, freqHz: Int) {
        let speed = abs(outputRPM)
        guard speed >= 1.0 else { return (0, 1) }
        let ratio = speed / 300.0
        let factor = imbalanceFault ? 2.5 : 1.0
        let amp = Int(min(12_000.0, Double(max(0, baseGainMG)) * ratio * ratio * factor).rounded())
        let freq = max(5, min(250, Int((speed / 6.0).rounded())))
        return (amp, freq)
    }
}

/// 电机综合实验台配置（零额外 GPIO 占用，自动联动 TB6612FNG、直流减速电机、编码器、电源与 TMP102/INA180/INA219/ADXL345）。
public struct MotorBenchConfiguration: Codable, Equatable, Sendable {
    /// 关联的电机通道（通道 A / 通道 B）。
    public var channel: DCMotorChannel = .channelA
    /// 是否启用内置 PID 闭环调速（关闭时交由 STM32 固件自主控制，仍保留过流/温升/振动传感器联动）。
    public var pidEnabled: Bool = true
    /// 目标转速（RPM，-500–500，默认 200 RPM）。
    public var targetRPM: Int = 200
    /// 比例系数 Kp（千分位，默认 4000 = 4.000）。
    public var kpMilli: Int = 4_000
    /// 积分系数 Ki（千分位，默认 8000 = 8.000）。
    public var kiMilli: Int = 8_000
    /// 微分系数 Kd（千分位，默认 50 = 0.050）。
    public var kdMilli: Int = 50
    /// 过流告警阈值（mA，200–10,000，默认 1,800 mA）。
    public var overcurrentThresholdMA: Int = 1_800
    /// 过温告警阈值（0.1 °C，300–1500，默认 750 = 75.0 °C）。
    public var overtempThresholdDeciC: Int = 750
    /// 环境温度（0.1 °C，-200–600，默认 250 = 25.0 °C）。
    public var ambientDeciC: Int = 250
    /// 电机等效热阻（0.1 °C/W，10–500，默认 120 = 12.0 °C/W）。
    public var thermalResistanceDeciCPerW: Int = 120
    /// 电机热时间常数（s，1–300，默认 15 s）。
    public var thermalTauSec: Int = 15
    /// 300 RPM 基准振动幅值（mg，0–4,000，默认 400 mg）。
    public var vibrationGainMG: Int = 400
    /// 振动告警阈值（mg，100–12,000，默认 800 mg）。
    public var vibrationThresholdMG: Int = 800
    /// 故障发生时自动切断 PWM 并进入短接制动保护。
    public var autoCutoffOnFault: Bool = true

    public init(channel: DCMotorChannel = .channelA,
                pidEnabled: Bool = true,
                targetRPM: Int = 200,
                kpMilli: Int = 4_000,
                kiMilli: Int = 8_000,
                kdMilli: Int = 50,
                overcurrentThresholdMA: Int = 1_800,
                overtempThresholdDeciC: Int = 750,
                ambientDeciC: Int = 250,
                thermalResistanceDeciCPerW: Int = 120,
                thermalTauSec: Int = 15,
                vibrationGainMG: Int = 400,
                vibrationThresholdMG: Int = 800,
                autoCutoffOnFault: Bool = true) {
        self.channel = channel
        self.pidEnabled = pidEnabled
        self.targetRPM = targetRPM
        self.kpMilli = kpMilli
        self.kiMilli = kiMilli
        self.kdMilli = kdMilli
        self.overcurrentThresholdMA = overcurrentThresholdMA
        self.overtempThresholdDeciC = overtempThresholdDeciC
        self.ambientDeciC = ambientDeciC
        self.thermalResistanceDeciCPerW = thermalResistanceDeciCPerW
        self.thermalTauSec = thermalTauSec
        self.vibrationGainMG = vibrationGainMG
        self.vibrationThresholdMG = vibrationThresholdMG
        self.autoCutoffOnFault = autoCutoffOnFault
    }

    public func checked() throws -> Self {
        guard (-500...500).contains(targetRPM) else {
            throw LabFailure("综合实验台目标转速须在 -500–500 RPM 之间。")
        }
        guard (0...50_000).contains(kpMilli), (0...50_000).contains(kiMilli), (0...10_000).contains(kdMilli) else {
            throw LabFailure("PID 系数超出有效范围（Kp/Ki: 0–50.0，Kd: 0–10.0）。")
        }
        guard (200...10_000).contains(overcurrentThresholdMA) else {
            throw LabFailure("过流保护阈值须在 200–10,000 mA 之间。")
        }
        guard (300...1_500).contains(overtempThresholdDeciC), (-200...600).contains(ambientDeciC), ambientDeciC < overtempThresholdDeciC else {
            throw LabFailure("环境温度与过温阈值无效（须满足环境温度 < 过温阈值 ≤ 150.0 °C）。")
        }
        guard (10...500).contains(thermalResistanceDeciCPerW), (1...300).contains(thermalTauSec) else {
            throw LabFailure("热阻（1.0–50.0 °C/W）或热时间常数（1–300 s）超出范围。")
        }
        guard (0...4_000).contains(vibrationGainMG), (100...12_000).contains(vibrationThresholdMG) else {
            throw LabFailure("振动基准增益或告警阈值超出范围。")
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case channel, pidEnabled, targetRPM, kpMilli, kiMilli, kdMilli
        case overcurrentThresholdMA, overtempThresholdDeciC, ambientDeciC
        case thermalResistanceDeciCPerW, thermalTauSec, vibrationGainMG, vibrationThresholdMG, autoCutoffOnFault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channel = try c.decodeIfPresent(DCMotorChannel.self, forKey: .channel) ?? .channelA
        pidEnabled = try c.decodeIfPresent(Bool.self, forKey: .pidEnabled) ?? true
        targetRPM = try c.decodeIfPresent(Int.self, forKey: .targetRPM) ?? 200
        kpMilli = try c.decodeIfPresent(Int.self, forKey: .kpMilli) ?? 4_000
        kiMilli = try c.decodeIfPresent(Int.self, forKey: .kiMilli) ?? 8_000
        kdMilli = try c.decodeIfPresent(Int.self, forKey: .kdMilli) ?? 50
        overcurrentThresholdMA = try c.decodeIfPresent(Int.self, forKey: .overcurrentThresholdMA) ?? 1_800
        overtempThresholdDeciC = try c.decodeIfPresent(Int.self, forKey: .overtempThresholdDeciC) ?? 750
        ambientDeciC = try c.decodeIfPresent(Int.self, forKey: .ambientDeciC) ?? 250
        thermalResistanceDeciCPerW = try c.decodeIfPresent(Int.self, forKey: .thermalResistanceDeciCPerW) ?? 120
        thermalTauSec = try c.decodeIfPresent(Int.self, forKey: .thermalTauSec) ?? 15
        vibrationGainMG = try c.decodeIfPresent(Int.self, forKey: .vibrationGainMG) ?? 400
        vibrationThresholdMG = try c.decodeIfPresent(Int.self, forKey: .vibrationThresholdMG) ?? 800
        autoCutoffOnFault = try c.decodeIfPresent(Bool.self, forKey: .autoCutoffOnFault) ?? true
    }
}

/// 传入 Renode 会话的电机综合实验台挂载描述。
public struct MotorBenchAttachment: Sendable {
    public let id: UUID
    public let config: MotorBenchConfiguration

    public init(id: UUID, config: MotorBenchConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "mbench_" + id.uuidString.prefix(8).lowercased() }
}

/// 电机综合实验台只读诊断快照（15 字段 MBENCH_ 协议）。
public struct MotorBenchSnapshot: Equatable, Sendable {
    public let channel: DCMotorChannel
    public let pidEnabled: Bool
    public let targetRPMDeci: Int
    public let measuredRPMDeci: Int
    public let pidOutputPermille: Int
    public let currentMA: Int
    public let tempDeciC: Int
    public let vibrationAmpMG: Int
    public let vibrationFreqHz: Int
    public let overcurrentActive: Bool
    public let overtempActive: Bool
    public let highVibrationActive: Bool
    public let faultLatched: Bool
    public let faultReason: MotorBenchFaultReason
    public let updates: Int

    public var targetRPM: Double { Double(targetRPMDeci) / 10.0 }
    public var measuredRPM: Double { Double(measuredRPMDeci) / 10.0 }
    public var temperatureC: Double { Double(tempDeciC) / 10.0 }
    public var temperatureText: String { String(format: "%.1f °C", temperatureC) }
    public var speedText: String { String(format: "%+.1f / %+.1f RPM", measuredRPM, targetRPM) }

    public static func parse(_ raw: String) throws -> Self {
        let f = raw.split(separator: " ")
        guard f.count == 15,
              let chRaw = Int(f[0]), let ch = DCMotorChannel(rawValue: chRaw),
              let pidEn = Int(f[1]),
              let tgtDeci = Int(f[2]),
              let measDeci = Int(f[3]),
              let pidOut = Int(f[4]),
              let curMA = Int(f[5]),
              let tmpDeci = Int(f[6]),
              let vibAmp = Int(f[7]),
              let vibFreq = Int(f[8]),
              let oc = Int(f[9]),
              let ot = Int(f[10]),
              let hv = Int(f[11]),
              let latch = Int(f[12]),
              let reason = MotorBenchFaultReason(rawValue: String(f[13])),
              let upd = Int(f[14]) else {
            throw LabFailure("电机综合实验台状态快照格式无效。")
        }
        return MotorBenchSnapshot(
            channel: ch,
            pidEnabled: pidEn == 1,
            targetRPMDeci: tgtDeci,
            measuredRPMDeci: measDeci,
            pidOutputPermille: pidOut,
            currentMA: curMA,
            tempDeciC: tmpDeci,
            vibrationAmpMG: vibAmp,
            vibrationFreqHz: vibFreq,
            overcurrentActive: oc == 1,
            overtempActive: ot == 1,
            highVibrationActive: hv == 1,
            faultLatched: latch == 1,
            faultReason: reason,
            updates: upd
        )
    }
}
