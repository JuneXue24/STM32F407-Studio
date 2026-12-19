import Foundation

/// 电机测速/位置反馈传感器类型。
public enum MotorEncoderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case abQuadrature
    case hallSingle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .abQuadrature: return "AB 相正交编码器（4 倍频）"
        case .hallSingle: return "单路霍尔测速传感器"
        }
    }

    public var shortLabel: String {
        self == .abQuadrature ? "AB 相正交" : "单路霍尔"
    }
}

/// 编码器/霍尔识别出的转向状态。
public enum MotorEncoderDirection: String, CaseIterable, Codable, Identifiable, Sendable {
    case stopped
    case cw
    case ccw
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stopped: return "静止"
        case .cw: return "正转 (A 超前 B)"
        case .ccw: return "反转 (B 超前 A)"
        case .unknown: return "旋转中（无方向）"
        }
    }
}

/// AB 相编码器与霍尔测速数学模型（与 Renode 端 XYDMotorEncoder 保持一致）。
public enum MotorEncoderModel {
    /// 计算折合到输出轴的等效每圈脉冲数（PPR）。
    public static func effectivePPR(pulsesPerRev: Int, gearRatio: Int, mountedOnRotor: Bool) -> Int {
        let base = max(1, pulsesPerRev)
        return mountedOnRotor ? base * max(1, gearRatio) : base
    }

    /// 每输出轴一圈的计数增量（AB 相 4 倍频为 4×PPR，单路霍尔为 1×PPR）。
    public static func countsPerOutputRev(kind: MotorEncoderKind, effectivePPR: Int) -> Int {
        let ppr = max(1, effectivePPR)
        return kind == .abQuadrature ? ppr * 4 : ppr
    }

    /// 单相脉冲频率（Hz）：f = |RPM| / 60 * PPR。
    public static func pulseFrequencyHz(outputRPM: Double, effectivePPR: Int) -> Double {
        abs(outputRPM) / 60.0 * Double(max(1, effectivePPR))
    }

    /// M 法测速：由时间窗口 dtMS 内的计数值变化反推输出轴转速（RPM）。
    public static func rpmFromCounts(deltaCounts: Int, dtMS: Double, countsPerRev: Int) -> Double {
        guard dtMS > 0, countsPerRev > 0 else { return 0 }
        return (Double(deltaCounts) / Double(countsPerRev)) * (60_000.0 / dtMS)
    }

    /// 4 相格雷码正交电平表：0:(0,0) -> 1:(1,0) -> 2:(1,1) -> 3:(0,1)。
    public static func quadratureLevels(phase: Int) -> (a: Bool, b: Bool) {
        let p = ((phase % 4) + 4) % 4
        switch p {
        case 0: return (false, false)
        case 1: return (true, false)
        case 2: return (true, true)
        default: return (false, true)
        }
    }

    /// 根据相邻两个正交相态解码方向步进（+1 正转，-1 反转，0 无变化或非法跳变）。
    public static func decodeQuadratureStep(from: Int, to: Int) -> Int {
        let a = ((from % 4) + 4) % 4
        let b = ((to % 4) + 4) % 4
        let diff = (b - a + 4) % 4
        if diff == 1 { return 1 }
        if diff == 3 { return -1 }
        return 0
    }
}

/// 电机 AB 相编码器 / 霍尔传感器配置。
public struct MotorEncoderConfiguration: Codable, Equatable, Sendable {
    /// 关联的直流减速电机通道（通道 A / 通道 B）。
    public var channel: DCMotorChannel = .channelA
    /// 传感器类型（AB 相正交编码器 / 单路霍尔测速）。
    public var sensorKind: MotorEncoderKind = .abQuadrature
    /// A 相 / 霍尔信号输出引脚（默认 PB8）。
    public var pinA: String = "PB8"
    /// B 相输出引脚（AB 相模式必填，默认 PB9；单路霍尔可留空）。
    public var pinB: String = "PB9"
    /// Z 相零位索引脉冲引脚（选填，留空禁用）。
    public var pinZ: String = ""
    /// 码盘/磁环基础线数（PPR，1–2,048，默认 11 PPR 对应 GA25-370 霍尔磁环）。
    public var pulsesPerRev: Int = 11
    /// 是否安装于电机转子端（true 时输出轴等效 PPR = pulsesPerRev × 减速比）。
    public var mountedOnRotor: Bool = true
    /// 交换 A/B 相序以反转方向极性。
    public var invertDirection: Bool = false

    public init(channel: DCMotorChannel = .channelA,
                sensorKind: MotorEncoderKind = .abQuadrature,
                pinA: String = "PB8",
                pinB: String = "PB9",
                pinZ: String = "",
                pulsesPerRev: Int = 11,
                mountedOnRotor: Bool = true,
                invertDirection: Bool = false) {
        self.channel = channel
        self.sensorKind = sensorKind
        self.pinA = pinA
        self.pinB = pinB
        self.pinZ = pinZ
        self.pulsesPerRev = pulsesPerRev
        self.mountedOnRotor = mountedOnRotor
        self.invertDirection = invertDirection
    }

    public func checked() throws -> Self {
        guard (1...2_048).contains(pulsesPerRev) else {
            throw LabFailure("编码器/霍尔每圈脉冲数（PPR）须在 1–2,048 之间。")
        }
        let trimA = pinA.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pA = Pin(trimA) else {
            throw LabFailure("编码器 A 相 / 霍尔引脚「\(pinA)」无效，例如 PB8。")
        }
        var pins = [pA.description]
        let resolvedB: String
        if sensorKind == .abQuadrature {
            let trimB = pinB.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pB = Pin(trimB) else {
                throw LabFailure("AB 相编码器的 B 相引脚「\(pinB)」无效，例如 PB9。")
            }
            resolvedB = pB.description
            pins.append(resolvedB)
        } else {
            resolvedB = ""
        }
        let trimZ = pinZ.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedZ: String
        if trimZ.isEmpty {
            resolvedZ = ""
        } else {
            guard let pZ = Pin(trimZ) else {
                throw LabFailure("编码器 Z 相索引引脚「\(pinZ)」无效，可留空或输入有效 GPIO。")
            }
            resolvedZ = pZ.description
            pins.append(resolvedZ)
        }
        guard Set(pins).count == pins.count else {
            throw LabFailure("编码器内部 A/B/Z 引脚不可重复。")
        }
        return MotorEncoderConfiguration(
            channel: channel,
            sensorKind: sensorKind,
            pinA: pA.description,
            pinB: resolvedB,
            pinZ: resolvedZ,
            pulsesPerRev: pulsesPerRev,
            mountedOnRotor: mountedOnRotor,
            invertDirection: invertDirection
        )
    }

    private enum CodingKeys: String, CodingKey {
        case channel, sensorKind, pinA, pinB, pinZ, pulsesPerRev, mountedOnRotor, invertDirection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channel = try c.decodeIfPresent(DCMotorChannel.self, forKey: .channel) ?? .channelA
        sensorKind = try c.decodeIfPresent(MotorEncoderKind.self, forKey: .sensorKind) ?? .abQuadrature
        pinA = try c.decodeIfPresent(String.self, forKey: .pinA) ?? "PB8"
        pinB = try c.decodeIfPresent(String.self, forKey: .pinB) ?? "PB9"
        pinZ = try c.decodeIfPresent(String.self, forKey: .pinZ) ?? ""
        pulsesPerRev = try c.decodeIfPresent(Int.self, forKey: .pulsesPerRev) ?? 11
        mountedOnRotor = try c.decodeIfPresent(Bool.self, forKey: .mountedOnRotor) ?? true
        invertDirection = try c.decodeIfPresent(Bool.self, forKey: .invertDirection) ?? false
    }
}

/// 传入 Renode 会话的电机编码器/霍尔挂载描述。
public struct MotorEncoderAttachment: Sendable {
    public let id: UUID
    public let config: MotorEncoderConfiguration

    public init(id: UUID, config: MotorEncoderConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "menc_" + id.uuidString.prefix(8).lowercased() }
}

/// 电机 AB 相编码器 / 霍尔传感器只读诊断快照。
public struct MotorEncoderSnapshot: Equatable, Sendable {
    public let channel: DCMotorChannel
    public let sensorKind: MotorEncoderKind
    public let aHigh: Bool
    public let bHigh: Bool
    public let zHigh: Bool
    public let direction: MotorEncoderDirection
    public let signedCount: Int
    public let indexCount: Int
    public let frequencyHz: Int
    public let measuredRPMDeci: Int
    public let effectivePPR: Int
    public let motorRPMDeci: Int
    public let updates: Int

    public var measuredRPM: Double { Double(measuredRPMDeci) / 10.0 }
    public var motorRPM: Double { Double(motorRPMDeci) / 10.0 }

    public var measuredRPMText: String {
        String(format: "%+.1f RPM", measuredRPM)
    }

    public static func parse(_ raw: String) throws -> Self {
        let f = raw.split(separator: " ")
        guard f.count == 13,
              let chRaw = Int(f[0]), let ch = DCMotorChannel(rawValue: chRaw),
              let kind = MotorEncoderKind(rawValue: String(f[1])),
              let a = Int(f[2]),
              let b = Int(f[3]),
              let z = Int(f[4]),
              let dir = MotorEncoderDirection(rawValue: String(f[5])),
              let cnt = Int(f[6]),
              let zCnt = Int(f[7]),
              let freq = Int(f[8]),
              let measDeci = Int(f[9]),
              let ppr = Int(f[10]),
              let motDeci = Int(f[11]),
              let upd = Int(f[12]) else {
            throw LabFailure("电机编码器/霍尔传感器状态快照格式无效。")
        }
        return MotorEncoderSnapshot(
            channel: ch,
            sensorKind: kind,
            aHigh: a == 1,
            bHigh: b == 1,
            zHigh: z == 1,
            direction: dir,
            signedCount: cnt,
            indexCount: zCnt,
            frequencyHz: freq,
            measuredRPMDeci: measDeci,
            effectivePPR: ppr,
            motorRPMDeci: motDeci,
            updates: upd
        )
    }
}
