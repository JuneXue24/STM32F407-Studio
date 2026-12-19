import Foundation

/// 直流减速电机挂载的 TB6612FNG 输出通道。
public enum DCMotorChannel: Int, CaseIterable, Codable, Identifiable, Sendable {
    case channelA = 0
    case channelB = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .channelA: return "通道 A (AO1 / AO2)"
        case .channelB: return "通道 B (BO1 / BO2)"
        }
    }

    public var shortLabel: String {
        self == .channelA ? "通道 A" : "通道 B"
    }
}

/// 直流减速电机运行阶段。
public enum DCMotorPhase: String, CaseIterable, Codable, Identifiable, Sendable {
    case idle
    case starting
    case running
    case braking
    case coasting
    case stalled

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .idle: return "静止"
        case .starting: return "启动加速"
        case .running: return "稳态运行"
        case .braking: return "能耗制动"
        case .coasting: return "惯性滑行"
        case .stalled: return "机械堵转"
        }
    }
}

/// 常用直流减速电机参数预设。
public enum DCMotorPreset: String, CaseIterable, Identifiable, Sendable {
    case ga25_370
    case n20_micro
    case jgb37_520

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ga25_370: return "GA25-370（12V · 30:1 · 330 RPM）"
        case .n20_micro: return "N20 微型（6V · 50:1 · 200 RPM）"
        case .jgb37_520: return "JGB37-520（12V · 30:1 · 330 RPM · 高扭矩）"
        }
    }

    public func makeConfiguration(channel: DCMotorChannel = .channelA) -> DCMotorConfiguration {
        switch self {
        case .ga25_370:
            return DCMotorConfiguration(
                channel: channel,
                ratedVoltageMV: 12_000,
                noLoadRPM: 330,
                gearRatio: 30,
                armatureResistanceMilliOhm: 4_000,
                noLoadCurrentMA: 80,
                stallTorqueMilliNm: 500,
                timeConstantMS: 120,
                loadTorqueMilliNm: 50,
                stalled: false
            )
        case .n20_micro:
            return DCMotorConfiguration(
                channel: channel,
                ratedVoltageMV: 6_000,
                noLoadRPM: 200,
                gearRatio: 50,
                armatureResistanceMilliOhm: 10_000,
                noLoadCurrentMA: 40,
                stallTorqueMilliNm: 180,
                timeConstantMS: 80,
                loadTorqueMilliNm: 20,
                stalled: false
            )
        case .jgb37_520:
            return DCMotorConfiguration(
                channel: channel,
                ratedVoltageMV: 12_000,
                noLoadRPM: 330,
                gearRatio: 30,
                armatureResistanceMilliOhm: 2_500,
                noLoadCurrentMA: 150,
                stallTorqueMilliNm: 1_200,
                timeConstantMS: 180,
                loadTorqueMilliNm: 120,
                stalled: false
            )
        }
    }
}

/// 直流减速电机机电物理模型（与 Renode 端 XYDDCGearedMotor 保持一致）。
public enum DCMotorModel {
    /// 额定电压下的理论堵转电流（mA）：I_stall = V_rated / R_a。
    public static func stallCurrentMA(ratedVoltageMV: Int, armatureResistanceMilliOhm: Int) -> Int {
        guard ratedVoltageMV > 0, armatureResistanceMilliOhm > 0 else { return 0 }
        return Int((Double(ratedVoltageMV) * 1000.0 / Double(armatureResistanceMilliOhm)).rounded())
    }

    /// 计算给定输出轴转速对应的反电动势（mV，带符号）。
    public static func backEmfMV(outputRPM: Double, ratedVoltageMV: Int, noLoadRPM: Int) -> Int {
        guard ratedVoltageMV > 0, noLoadRPM > 0 else { return 0 }
        let ke = Double(ratedVoltageMV) / Double(noLoadRPM)
        return Int((ke * outputRPM).rounded())
    }

    /// 计算稳态输出轴目标转速（RPM，带符号）。
    public static func steadyStateRPM(appliedMV: Int, ratedVoltageMV: Int, noLoadRPM: Int,
                                      stallTorqueMilliNm: Int, loadTorqueMilliNm: Int, stalled: Bool) -> Double {
        guard !stalled, appliedMV != 0, ratedVoltageMV > 0, noLoadRPM > 0, stallTorqueMilliNm > 0 else { return 0 }
        let sign = appliedMV >= 0 ? 1.0 : -1.0
        let voltageRatio = abs(Double(appliedMV)) / Double(ratedVoltageMV)
        let availableStallTorque = Double(stallTorqueMilliNm) * voltageRatio
        guard availableStallTorque > 0 else { return 0 }
        let loadRatio = Double(max(0, loadTorqueMilliNm)) / availableStallTorque
        if loadRatio >= 1.0 { return 0 }
        return sign * voltageRatio * Double(noLoadRPM) * (1.0 - loadRatio)
    }

    /// 一阶转动惯量离散步进：rpm(t + dt) = rpm(t) + (target - rpm(t)) * (1 - exp(-dt / tau))。
    public static func stepRPM(currentRPM: Double, targetRPM: Double, dtMS: Double, timeConstantMS: Double) -> Double {
        guard dtMS > 0 else { return currentRPM }
        let tau = max(1.0, timeConstantMS)
        let alpha = 1.0 - exp(-dtMS / tau)
        let next = currentRPM + (targetRPM - currentRPM) * alpha
        return abs(next) < 0.05 && targetRPM == 0 ? 0 : next
    }

    /// 计算电枢电流（mA，带符号）：I_a = (V_app - V_emf) / R_a。
    public static func armatureCurrentMA(appliedMV: Int, backEmfMV: Int, armatureResistanceMilliOhm: Int,
                                         driverMode: TB6612ChannelMode) -> Int {
        guard armatureResistanceMilliOhm > 0 else { return 0 }
        switch driverMode {
        case .cw, .ccw:
            return Int((Double(appliedMV - backEmfMV) * 1000.0 / Double(armatureResistanceMilliOhm)).rounded())
        case .brake:
            // 短接制动时电枢两端短接，反电动势驱动能耗制动电流
            return Int((Double(-backEmfMV) * 1000.0 / Double(armatureResistanceMilliOhm)).rounded())
        case .stop, .standby:
            return 0
        }
    }

    /// 输出轴机械功率（mW）：P_mech = tau(N·m) * omega(rad/s) * 1000。
    public static func mechanicalPowerMW(outputRPM: Double, loadTorqueMilliNm: Int) -> Int {
        let omega = abs(outputRPM) * 2.0 * Double.pi / 60.0
        return Int((Double(max(0, loadTorqueMilliNm)) * omega).rounded())
    }

    /// 电功率（mW）：P_elec = |V_app * I_a| / 1000。
    public static func electricalPowerMW(appliedMV: Int, currentMA: Int) -> Int {
        return Int((abs(Double(appliedMV) * Double(currentMA)) / 1000.0).rounded())
    }
}

/// 直流减速电机模块配置。
public struct DCMotorConfiguration: Codable, Equatable, Sendable {
    /// 挂载的 TB6612FNG 输出通道（通道 A / 通道 B）。
    public var channel: DCMotorChannel = .channelA
    /// 额定电压（mV，3,000–24,000 mV，默认 12,000 mV）。
    public var ratedVoltageMV: Int = 12_000
    /// 额定电压下输出轴空载转速（RPM，10–3,000 RPM，默认 330 RPM）。
    public var noLoadRPM: Int = 330
    /// 齿轮减速比（1–1,000，默认 30 表示 30:1）。
    public var gearRatio: Int = 30
    /// 电枢绕组内阻（mΩ，500–50,000 mΩ，默认 4,000 mΩ = 4.0 Ω）。
    public var armatureResistanceMilliOhm: Int = 4_000
    /// 空载电流（mA，10–1,000 mA，默认 80 mA）。
    public var noLoadCurrentMA: Int = 80
    /// 额定电压下输出轴堵转扭矩（mN·m，10–10,000 mN·m，默认 500 mN·m）。
    public var stallTorqueMilliNm: Int = 500
    /// 机电惯性时间常数 τ_m（ms，10–5,000 ms，默认 120 ms）。
    public var timeConstantMS: Int = 120
    /// 外部机械负载扭矩（mN·m，0–10,000 mN·m，默认 50 mN·m）。
    public var loadTorqueMilliNm: Int = 50
    /// 机械卡死/堵转故障注入开关。
    public var stalled: Bool = false

    public init(channel: DCMotorChannel = .channelA,
                ratedVoltageMV: Int = 12_000,
                noLoadRPM: Int = 330,
                gearRatio: Int = 30,
                armatureResistanceMilliOhm: Int = 4_000,
                noLoadCurrentMA: Int = 80,
                stallTorqueMilliNm: Int = 500,
                timeConstantMS: Int = 120,
                loadTorqueMilliNm: Int = 50,
                stalled: Bool = false) {
        self.channel = channel
        self.ratedVoltageMV = ratedVoltageMV
        self.noLoadRPM = noLoadRPM
        self.gearRatio = gearRatio
        self.armatureResistanceMilliOhm = armatureResistanceMilliOhm
        self.noLoadCurrentMA = noLoadCurrentMA
        self.stallTorqueMilliNm = stallTorqueMilliNm
        self.timeConstantMS = timeConstantMS
        self.loadTorqueMilliNm = loadTorqueMilliNm
        self.stalled = stalled
    }

    public func checked() throws -> Self {
        guard (3_000...24_000).contains(ratedVoltageMV) else {
            throw LabFailure("直流减速电机额定电压须在 3.0–24.0 V（3,000–24,000 mV）之间。")
        }
        guard (10...3_000).contains(noLoadRPM) else {
            throw LabFailure("输出轴空载转速须在 10–3,000 RPM 之间。")
        }
        guard (1...1_000).contains(gearRatio) else {
            throw LabFailure("减速比须在 1:1–1000:1 之间。")
        }
        guard (500...50_000).contains(armatureResistanceMilliOhm) else {
            throw LabFailure("电枢绕组电阻须在 0.5–50.0 Ω（500–50,000 mΩ）之间。")
        }
        guard (10...1_000).contains(noLoadCurrentMA) else {
            throw LabFailure("空载电流须在 10–1,000 mA 之间。")
        }
        guard (10...10_000).contains(stallTorqueMilliNm) else {
            throw LabFailure("堵转扭矩须在 10–10,000 mN·m 之间。")
        }
        guard (10...5_000).contains(timeConstantMS) else {
            throw LabFailure("机电惯性时间常数须在 10–5,000 ms 之间。")
        }
        guard (0...10_000).contains(loadTorqueMilliNm) else {
            throw LabFailure("外部负载扭矩须在 0–10,000 mN·m 之间。")
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case channel, ratedVoltageMV, noLoadRPM, gearRatio, armatureResistanceMilliOhm
        case noLoadCurrentMA, stallTorqueMilliNm, timeConstantMS, loadTorqueMilliNm, stalled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channel = try c.decodeIfPresent(DCMotorChannel.self, forKey: .channel) ?? .channelA
        ratedVoltageMV = try c.decodeIfPresent(Int.self, forKey: .ratedVoltageMV) ?? 12_000
        noLoadRPM = try c.decodeIfPresent(Int.self, forKey: .noLoadRPM) ?? 330
        gearRatio = try c.decodeIfPresent(Int.self, forKey: .gearRatio) ?? 30
        armatureResistanceMilliOhm = try c.decodeIfPresent(Int.self, forKey: .armatureResistanceMilliOhm) ?? 4_000
        noLoadCurrentMA = try c.decodeIfPresent(Int.self, forKey: .noLoadCurrentMA) ?? 80
        stallTorqueMilliNm = try c.decodeIfPresent(Int.self, forKey: .stallTorqueMilliNm) ?? 500
        timeConstantMS = try c.decodeIfPresent(Int.self, forKey: .timeConstantMS) ?? 120
        loadTorqueMilliNm = try c.decodeIfPresent(Int.self, forKey: .loadTorqueMilliNm) ?? 50
        stalled = try c.decodeIfPresent(Bool.self, forKey: .stalled) ?? false
    }
}

/// 传入 Renode 会话的直流减速电机挂载描述。
public struct DCMotorAttachment: Sendable {
    public let id: UUID
    public let config: DCMotorConfiguration

    public init(id: UUID, config: DCMotorConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "dcmotor_" + id.uuidString.prefix(8).lowercased() }
}

/// 直流减速电机实时机电快照。
public struct DCMotorSnapshot: Equatable, Sendable {
    public let channel: DCMotorChannel
    public let driverMode: TB6612ChannelMode
    public let appliedMV: Int
    public let backEmfMV: Int
    public let outputRPMDeci: Int
    public let rotorRPM: Int
    public let currentMA: Int
    public let peakInrushMA: Int
    public let loadTorqueMilliNm: Int
    public let mechanicalPowerMW: Int
    public let electricalPowerMW: Int
    public let stalled: Bool
    public let phase: DCMotorPhase
    public let revolutionsMilli: Int
    public let updates: Int

    public var outputRPM: Double { Double(outputRPMDeci) / 10.0 }

    public var outputRPMText: String {
        String(format: "%+.1f RPM", outputRPM)
    }

    public var currentText: String {
        abs(currentMA) >= 1000
            ? String(format: "%+.2f A", Double(currentMA) / 1000.0)
            : String(format: "%+d mA", currentMA)
    }

    public var peakInrushText: String {
        peakInrushMA >= 1000
            ? String(format: "%.2f A", Double(peakInrushMA) / 1000.0)
            : "\(peakInrushMA) mA"
    }

    public var revolutionsText: String {
        String(format: "%+.2f 圈", Double(revolutionsMilli) / 1000.0)
    }

    public static func parse(_ raw: String) throws -> Self {
        let f = raw.split(separator: " ")
        guard f.count == 15,
              let chRaw = Int(f[0]), let ch = DCMotorChannel(rawValue: chRaw),
              let drv = TB6612ChannelMode(rawValue: String(f[1])),
              let app = Int(f[2]),
              let emf = Int(f[3]),
              let outDeci = Int(f[4]),
              let rotor = Int(f[5]),
              let cur = Int(f[6]),
              let peak = Int(f[7]),
              let load = Int(f[8]),
              let pMech = Int(f[9]),
              let pElec = Int(f[10]),
              let stall = Int(f[11]),
              let ph = DCMotorPhase(rawValue: String(f[12])),
              let rev = Int(f[13]),
              let upd = Int(f[14]) else {
            throw LabFailure("直流减速电机状态快照格式无效。")
        }
        return DCMotorSnapshot(
            channel: ch,
            driverMode: drv,
            appliedMV: app,
            backEmfMV: emf,
            outputRPMDeci: outDeci,
            rotorRPM: rotor,
            currentMA: cur,
            peakInrushMA: peak,
            loadTorqueMilliNm: load,
            mechanicalPowerMW: pMech,
            electricalPowerMW: pElec,
            stalled: stall == 1,
            phase: ph,
            revolutionsMilli: rev,
            updates: upd
        )
    }
}
