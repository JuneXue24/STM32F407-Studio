import Foundation

/// STM32F407 GPIO_MODER 两位模式编码。
public enum PinMode: Int, Codable, Sendable {
    case input = 0
    case output = 1
    case alternate = 2
    case analog = 3

    public var label: String {
        switch self {
        case .input: return "输入"
        case .output: return "输出"
        case .alternate: return "复用"
        case .analog: return "模拟"
        }
    }
}

/// STM32F407 GPIO_OTYPER 输出类型。
public enum PinOutputType: Int, Codable, Sendable {
    case pushPull = 0
    case openDrain = 1

    public var label: String {
        switch self {
        case .pushPull: return "推挽"
        case .openDrain: return "开漏"
        }
    }
}

/// STM32F407 GPIO_PUPDR 上下拉配置（及外部上拉/下拉模型）。
public enum PinPull: Int, Codable, Sendable {
    case none = 0
    case pullUp = 1
    case pullDown = 2
    case reserved = 3

    public var label: String {
        switch self {
        case .none: return "无上下拉"
        case .pullUp: return "上拉"
        case .pullDown: return "下拉"
        case .reserved: return "保留"
        }
    }

    public init(signedPull value: Int) {
        if value > 0 { self = .pullUp }
        else if value < 0 { self = .pullDown }
        else { self = .none }
    }
}

/// 单个驱动端（MCU 或外部器件）对信号线的驱动状态。
public enum PinDriveState: String, Codable, Sendable {
    case highZ = "hi_z"
    case driveLow = "low"
    case driveHigh = "high"

    public var label: String {
        switch self {
        case .highZ: return "高阻释放"
        case .driveLow: return "拉低"
        case .driveHigh: return "驱动高"
        }
    }

    public init(signedDrive value: Int) {
        if value > 0 { self = .driveHigh }
        else if value < 0 { self = .driveLow }
        else { self = .highZ }
    }
}

/// 综合 MCU 输出、外部驱动与上下拉电阻后的实际物理线电平状态。
public enum PinLineState: String, Codable, Sendable {
    case low = "low"
    case high = "high"
    case floating = "floating"
    case conflict = "conflict"
    case analog = "analog"

    public var label: String {
        switch self {
        case .low: return "低电平 (0)"
        case .high: return "高电平 (1)"
        case .floating: return "浮空 (悬空未定义)"
        case .conflict: return "推挽冲突"
        case .analog: return "模拟高阻"
        }
    }
}

/// 引脚电气总线解析结果：严格区分 MCU 锁存、外设驱动、上下拉与实际线电平。
public struct PinElectricalResolution: Equatable, Sendable {
    public let mcuDrive: PinDriveState
    public let externalDrive: PinDriveState
    public let internalPull: PinPull
    public let externalPull: PinPull
    public let lineState: PinLineState
    public let effectiveHigh: Bool
    public let isFloating: Bool
    public let isPushPullConflict: Bool
    public let diagnostic: String?

    /// 依据 STM32F407 GPIO 电气模型解析实际线电平（与 `XYDPortB` 保持 1:1 一致）。
    public static func resolve(
        mode: PinMode,
        outputType: PinOutputType,
        internalPull: PinPull,
        outputHigh: Bool,
        externalDrive: PinDriveState = .highZ,
        externalPull: PinPull = .none
    ) -> PinElectricalResolution {
        if mode == .analog {
            return PinElectricalResolution(
                mcuDrive: .highZ,
                externalDrive: externalDrive,
                internalPull: .none,
                externalPull: externalPull,
                lineState: .analog,
                effectiveHigh: false,
                isFloating: false,
                isPushPullConflict: false,
                diagnostic: nil
            )
        }

        let mcuDrive: PinDriveState
        switch mode {
        case .input, .analog:
            mcuDrive = .highZ
        case .output, .alternate:
            if outputType == .openDrain {
                // 开漏模式下 ODR=1 表示释放为高阻，仅 ODR=0 主动拉低。
                mcuDrive = outputHigh ? .highZ : .driveLow
            } else {
                mcuDrive = outputHigh ? .driveHigh : .driveLow
            }
        }

        // 1. 检测推挽冲突：MCU 与外部器件以相反极性强驱动同一信号线。
        if (mcuDrive == .driveHigh && externalDrive == .driveLow)
            || (mcuDrive == .driveLow && externalDrive == .driveHigh) {
            return PinElectricalResolution(
                mcuDrive: mcuDrive,
                externalDrive: externalDrive,
                internalPull: internalPull,
                externalPull: externalPull,
                lineState: .conflict,
                effectiveHigh: false,
                isFloating: false,
                isPushPullConflict: true,
                diagnostic: "推挽总线冲突：MCU \(mcuDrive.label) 与外部器件 \(externalDrive.label) 同时强驱动"
            )
        }

        // 2. 任一端主动强拉低（线与 / 推挽低）。
        if mcuDrive == .driveLow || externalDrive == .driveLow {
            return PinElectricalResolution(
                mcuDrive: mcuDrive,
                externalDrive: externalDrive,
                internalPull: internalPull,
                externalPull: externalPull,
                lineState: .low,
                effectiveHigh: false,
                isFloating: false,
                isPushPullConflict: false,
                diagnostic: nil
            )
        }

        // 3. 任一端主动强驱高（推挽高）。
        if mcuDrive == .driveHigh || externalDrive == .driveHigh {
            return PinElectricalResolution(
                mcuDrive: mcuDrive,
                externalDrive: externalDrive,
                internalPull: internalPull,
                externalPull: externalPull,
                lineState: .high,
                effectiveHigh: true,
                isFloating: false,
                isPushPullConflict: false,
                diagnostic: nil
            )
        }

        // 4. 两端均释放为高阻态：由外部与内部上下拉电阻决定线电平。
        let hasUp = externalPull == .pullUp || internalPull == .pullUp
        let hasDown = externalPull == .pullDown || internalPull == .pullDown
        if hasUp && !hasDown {
            return PinElectricalResolution(
                mcuDrive: mcuDrive,
                externalDrive: externalDrive,
                internalPull: internalPull,
                externalPull: externalPull,
                lineState: .high,
                effectiveHigh: true,
                isFloating: false,
                isPushPullConflict: false,
                diagnostic: nil
            )
        }
        if hasDown && !hasUp {
            return PinElectricalResolution(
                mcuDrive: mcuDrive,
                externalDrive: externalDrive,
                internalPull: internalPull,
                externalPull: externalPull,
                lineState: .low,
                effectiveHigh: false,
                isFloating: false,
                isPushPullConflict: false,
                diagnostic: nil
            )
        }

        // 5. 无任何驱动且无有效上下拉（或上下拉对顶）：标记为浮空，禁止界面覆盖为高电平。
        let note = (hasUp && hasDown)
            ? "上下拉对顶，总线电平不确定（浮空）"
            : (mode == .output && outputType == .openDrain
                ? "开漏已释放但缺少外部/内部上拉，总线处于浮空态"
                : "输入引脚未启用上下拉且无外部驱动，处于浮空态")
        return PinElectricalResolution(
            mcuDrive: mcuDrive,
            externalDrive: externalDrive,
            internalPull: internalPull,
            externalPull: externalPull,
            lineState: .floating,
            effectiveHigh: false,
            isFloating: true,
            isPushPullConflict: false,
            diagnostic: note
        )
    }
}

/// 从 Renode `XYDPortB.PinWireSnapshot(pin)` 返回的权威线电平与冲突快照。
public struct PinWireSnapshot: Equatable, Sendable {
    public let pinNumber: Int
    public let mode: PinMode
    public let outputType: PinOutputType
    public let internalPull: PinPull
    public let outputHigh: Bool
    public let inputHigh: Bool
    public let alternate: Int
    public let mcuDrive: PinDriveState
    public let externalDrive: PinDriveState
    public let externalPull: PinPull
    public let lineState: PinLineState
    public let conflictCount: Int

    public static func parse(_ raw: String) throws -> PinWireSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("WIRE_") ? String(trimmed.dropFirst(5)) : trimmed
        let parts = body.split(separator: " ")
        guard parts.count == 12,
              let pin = Int(parts[0]), (0...15).contains(pin),
              let modeRaw = Int(parts[1]), let mode = PinMode(rawValue: modeRaw),
              let otypeRaw = Int(parts[2]), let otype = PinOutputType(rawValue: otypeRaw),
              let pupdRaw = Int(parts[3]), let pupd = PinPull(rawValue: pupdRaw),
              let odr = Int(parts[4]),
              let idr = Int(parts[5]),
              let af = Int(parts[6]), (0...15).contains(af),
              let mcuDrv = Int(parts[7]),
              let extDrv = Int(parts[8]),
              let extPull = Int(parts[9]),
              let state = PinLineState(rawValue: String(parts[10])),
              let conflicts = Int(parts[11]) else {
            throw LabFailure("GPIO 线电平快照格式无效。")
        }
        return PinWireSnapshot(
            pinNumber: pin,
            mode: mode,
            outputType: otype,
            internalPull: pupd,
            outputHigh: odr != 0,
            inputHigh: idr != 0,
            alternate: af,
            mcuDrive: PinDriveState(signedDrive: mcuDrv),
            externalDrive: PinDriveState(signedDrive: extDrv),
            externalPull: PinPull(signedPull: extPull),
            lineState: state,
            conflictCount: conflicts
        )
    }
}

public struct PinInspection: Sendable {
    public let mode: Int
    public let outputType: PinOutputType
    public let pull: PinPull
    public let inputHigh: Bool
    public let outputHigh: Bool
    public let alternate: Int
    public let afValidation: AlternateFunctionValidation
    public let resolution: PinElectricalResolution
    public let wireSnapshot: PinWireSnapshot?
    public let signal: LessonSignal?

    public var pinMode: PinMode { PinMode(rawValue: mode) ?? .input }

    public var warnings: [String] {
        var list: [String] = []
        if let afWarn = afValidation.warning { list.append(afWarn) }
        if case .valid(let option) = afValidation, option.openDrainRecommended, outputType != .openDrain {
            list.append("\(option.label) 建议使用开漏输出（当前为推挽）")
        }
        if let diag = resolution.diagnostic { list.append(diag) }
        return list
    }

    public init(
        mode: Int,
        outputType: PinOutputType = .pushPull,
        pull: PinPull = .none,
        inputHigh: Bool,
        outputHigh: Bool,
        alternate: Int,
        afValidation: AlternateFunctionValidation = .notApplicable,
        resolution: PinElectricalResolution? = nil,
        wireSnapshot: PinWireSnapshot? = nil,
        signal: LessonSignal? = nil
    ) {
        self.mode = mode
        self.outputType = outputType
        self.pull = pull
        self.inputHigh = inputHigh
        self.outputHigh = outputHigh
        self.alternate = alternate
        self.afValidation = afValidation
        let resolvedMode = PinMode(rawValue: mode) ?? .input
        self.resolution = resolution ?? PinElectricalResolution.resolve(
            mode: resolvedMode,
            outputType: outputType,
            internalPull: pull,
            outputHigh: outputHigh,
            externalDrive: wireSnapshot?.externalDrive ?? .highZ,
            externalPull: wireSnapshot?.externalPull ?? .none
        )
        self.wireSnapshot = wireSnapshot
        self.signal = signal
    }

    public var summary: String {
        let lineTag: String
        switch resolution.lineState {
        case .conflict: lineTag = "线电平 冲突"
        case .floating: lineTag = "线电平 浮空"
        case .analog: lineTag = "模拟高阻"
        case .high, .low: lineTag = "IDR " + (inputHigh ? "1 高" : "0 低")
        }
        let pullTag = pull == .none ? "" : " · \(pull.label)"
        switch mode {
        case 0:
            return "输入\(pullTag) · \(lineTag)"
        case 1:
            return "输出(\(outputType.label)\(pullTag)) · ODR \(outputHigh ? "1 高" : "0 低") · \(lineTag)"
        case 2:
            let afLabel: String
            if case .valid(let opt) = afValidation { afLabel = opt.label }
            else { afLabel = "AF\(alternate)" }
            return "复用 \(afLabel)(\(outputType.label)\(pullTag)) · \(lineTag)"
        default:
            return "模拟模式"
        }
    }
}

extension LabSession {
    public func inspectPin(_ pin: Pin, profile: BoardProfile = .xyd407) throws -> PinInspection {
        let base = pin.gpioBase, n = pin.number
        let words = try readWords([base, base + 4, base + 12, base + 16, base + 20, base + (n < 8 ? 32 : 36)])
        let mode = Int((words[0] >> (2 * n)) & 3)
        let otype = PinOutputType(rawValue: Int((words[1] >> n) & 1)) ?? .pushPull
        let pull = PinPull(rawValue: Int((words[2] >> (2 * n)) & 3)) ?? .none
        let inputHigh = (words[3] & (1 << n)) != 0
        let outputHigh = (words[4] & (1 << n)) != 0
        let af = Int((words[5] >> (4 * (n % 8))) & 15)

        let afValidation: AlternateFunctionValidation = (mode == 2)
            ? PinAlternateFunctions.validate(pin: pin, af: af, profile: profile)
            : .notApplicable

        // Port B 挂载了 XYDPortB 电气解析模型，直接读取权威线电平快照（禁止界面覆写总线结果）。
        let wire: PinWireSnapshot?
        if pin.port == "B" {
            wire = try? pinWireSnapshot(port: "B", pin: n)
        } else {
            wire = nil
        }

        let resolution: PinElectricalResolution
        if let wire {
            resolution = PinElectricalResolution.resolve(
                mode: wire.mode,
                outputType: wire.outputType,
                internalPull: wire.internalPull,
                outputHigh: wire.outputHigh,
                externalDrive: wire.externalDrive,
                externalPull: wire.externalPull
            )
        } else {
            // 对未挂载 XYDPortB 的端口，按板载按键/上拉已知电路结合实测 IDR 推断外部驱动。
            let boardExtPull: PinPull = (pin.description == "PE2" || pin.description == "PE3" || pin.description == "PE4") ? .pullUp : .none
            let inferredExtDrive: PinDriveState
            if mode == 0 && pull == .none && boardExtPull == .none {
                inferredExtDrive = inputHigh ? .driveHigh : .highZ
            } else {
                inferredExtDrive = .highZ
            }
            resolution = PinElectricalResolution.resolve(
                mode: PinMode(rawValue: mode) ?? .input,
                outputType: otype,
                internalPull: pull,
                outputHigh: outputHigh,
                externalDrive: inferredExtDrive,
                externalPull: boardExtPull
            )
        }

        var signal: LessonSignal?
        // Use the existing module decoder, which checks output mode before reading CCR.
        if mode == 1 || mode == 2,
           let module = settings.lessons.first(where: {
               ($0.kind == .rgb || $0.kind == .servo) && $0.config.pins.contains(pin.description)
           }), let index = module.config.pins.firstIndex(of: pin.description),
           let samples = try lessonReadings(only: module.id)[module.id]?.signals,
           samples.indices.contains(index) {
            signal = samples[index]
        }
        return PinInspection(
            mode: mode,
            outputType: otype,
            pull: pull,
            inputHigh: wire?.inputHigh ?? inputHigh,
            outputHigh: outputHigh,
            alternate: af,
            afValidation: afValidation,
            resolution: resolution,
            wireSnapshot: wire,
            signal: signal
        )
    }

    /// 读取 `XYDPortB` 的权威引脚电气线电平与冲突快照。
    public func pinWireSnapshot(port: String = "B", pin: Int) throws -> PinWireSnapshot {
        guard port == "B", (0...15).contains(pin) else {
            throw LabFailure("仅支持查询 GPIOB (0–15) 的电气线电平快照。")
        }
        let raw = try tagged("sysbus.gpioPortB PinWireSnapshot \(pin)", "WIRE_")
        return try PinWireSnapshot.parse(raw)
    }

    /// 调整 `XYDPortB` 指定引脚的外部上下拉（+1 上拉 / 0 撤除 / -1 下拉，例如测试撤掉 PB7 I²C 上拉）。
    public func setExternalPull(port: String = "B", pin: Int, pull: Int) throws {
        guard port == "B", (0...15).contains(pin), (-1...1).contains(pull) else {
            throw LabFailure("外部上下拉参数无效。")
        }
        try command("sysbus.gpioPortB SetExternalPull \(pin) \(pull)")
    }

    /// 调整 `XYDPortB` 指定引脚的外部强驱动（+1 强驱高 / 0 高阻释放 / -1 强拉低，用于测试单端拉低与推挽冲突）。
    public func setExternalDrive(port: String = "B", pin: Int, drive: Int) throws {
        guard port == "B", (0...15).contains(pin), (-1...1).contains(drive) else {
            throw LabFailure("外部驱动参数无效。")
        }
        try command("sysbus.gpioPortB SetExternalDrive \(pin) \(drive)")
    }
}
