import Foundation

/// v0.26.0 驱动库变体：覆盖同一接线与输入下的四套最小工程实现。
public enum FirmwareLibraryFlavor: String, CaseIterable, Codable, Sendable, Hashable {
    case register = "REG"
    case spl = "SPL"
    case hal = "HAL"
    case ll = "LL"

    public var displayName: String {
        switch self {
        case .register: return "寄存器版 (REG)"
        case .spl: return "标准外设库 (SPL)"
        case .hal: return "HAL 库 (HAL)"
        case .ll: return "LL 底层库 (LL)"
        }
    }

    public var flavorCode: UInt32 {
        switch self {
        case .register: return 1
        case .spl: return 2
        case .hal: return 3
        case .ll: return 4
        }
    }

    public static func from(code: UInt32) -> FirmwareLibraryFlavor? {
        allCases.first { $0.flavorCode == code }
    }
}

/// v0.26.0 交叉验证的四项核心外设功能。
public enum CompatibilityFeature: String, CaseIterable, Codable, Sendable, Hashable {
    case led = "LED"
    case uart = "UART"
    case adcDMA = "ADC_DMA"
    case pwm = "PWM"

    public var displayName: String {
        switch self {
        case .led: return "LED"
        case .uart: return "串口"
        case .adcDMA: return "ADC DMA"
        case .pwm: return "PWM"
        }
    }
}

/// 分段探针阶段：按启动、时钟切换、外设初始化、中断和业务输出五段追踪。
public enum CompatibilityProbeStage: String, CaseIterable, Codable, Sendable, Hashable {
    case startup
    case clockSwitch
    case peripheralInit
    case interrupt
    case businessOutput

    public var bitMask: UInt32 {
        switch self {
        case .startup: return 1 << 0
        case .clockSwitch: return 1 << 1
        case .peripheralInit: return 1 << 2
        case .interrupt: return 1 << 3
        case .businessOutput: return 1 << 4
        }
    }

    public var displayName: String {
        switch self {
        case .startup: return "启动"
        case .clockSwitch: return "时钟切换"
        case .peripheralInit: return "外设初始化"
        case .interrupt: return "中断"
        case .businessOutput: return "业务输出"
        }
    }

    public static let allMask: UInt32 = 0x1F
}

/// 链接布局摘要（可直接由 ELF/AXF 固件头解析生成）。
public struct LinkerLayoutSummary: Codable, Sendable, Equatable {
    public let flashOrigin: UInt32
    public let flashSizeBytes: UInt32
    public let ramOrigin: UInt32
    public let ramSizeBytes: UInt32
    public let vectorTableAddress: UInt32
    public let initialSP: UInt32
    public let resetVector: UInt32
    public let loadBytes: Int

    public init(
        flashOrigin: UInt32 = 0x0800_0000,
        flashSizeBytes: UInt32 = 1_048_576,
        ramOrigin: UInt32 = 0x2000_0000,
        ramSizeBytes: UInt32 = 131_072,
        vectorTableAddress: UInt32,
        initialSP: UInt32,
        resetVector: UInt32,
        loadBytes: Int
    ) {
        self.flashOrigin = flashOrigin
        self.flashSizeBytes = flashSizeBytes
        self.ramOrigin = ramOrigin
        self.ramSizeBytes = ramSizeBytes
        self.vectorTableAddress = vectorTableAddress
        self.initialSP = initialSP
        self.resetVector = resetVector
        self.loadBytes = loadBytes
    }

    public static func from(firmware: Firmware) -> LinkerLayoutSummary {
        LinkerLayoutSummary(
            flashOrigin: firmware.profile.flash.lowerBound,
            flashSizeBytes: firmware.profile.flash.upperBound - firmware.profile.flash.lowerBound,
            ramOrigin: firmware.profile.sram.lowerBound,
            ramSizeBytes: firmware.profile.sram.upperBound - firmware.profile.sram.lowerBound,
            vectorTableAddress: firmware.vectorAddress,
            initialSP: firmware.stackPointer,
            resetVector: firmware.resetVector,
            loadBytes: firmware.loadBytes
        )
    }
}

/// 固件构建与库版本记录；明确保留不同驱动库的初始化顺序标签。
public struct FirmwareBuildMetadata: Codable, Sendable, Equatable {
    public let compiler: String
    public let libraryFlavor: FirmwareLibraryFlavor
    public let libraryVersion: String
    public let optimizationLevel: String
    public let initSequenceTag: String
    public let firmwareName: String
    public let linkerLayout: LinkerLayoutSummary

    public init(
        compiler: String,
        libraryFlavor: FirmwareLibraryFlavor,
        libraryVersion: String,
        optimizationLevel: String,
        initSequenceTag: String,
        firmwareName: String,
        linkerLayout: LinkerLayoutSummary
    ) {
        self.compiler = compiler
        self.libraryFlavor = libraryFlavor
        self.libraryVersion = libraryVersion
        self.optimizationLevel = optimizationLevel
        self.initSequenceTag = initSequenceTag
        self.firmwareName = firmwareName
        self.linkerLayout = linkerLayout
    }
}

/// 单个探针阶段的实测记录。
public struct StageProbeRecord: Codable, Sendable, Equatable {
    public let stage: CompatibilityProbeStage
    public let reached: Bool
    public let virtualTimeUS: UInt64
    public let pc: UInt32
    public let detail: String

    public init(
        stage: CompatibilityProbeStage,
        reached: Bool,
        virtualTimeUS: UInt64 = 0,
        pc: UInt32 = 0,
        detail: String = ""
    ) {
        self.stage = stage
        self.reached = reached
        self.virtualTimeUS = virtualTimeUS
        self.pc = pc
        self.detail = detail
    }
}

/// 跨库或硬件对照中发现的首个差异。
public struct BehaviorDifference: Codable, Sendable, Equatable {
    public let field: String
    public let expected: String
    public let actual: String
    public let stage: CompatibilityProbeStage
    public let summary: String

    public init(
        field: String,
        expected: String,
        actual: String,
        stage: CompatibilityProbeStage,
        summary: String
    ) {
        self.field = field
        self.expected = expected
        self.actual = actual
        self.stage = stage
        self.summary = summary
    }
}

/// 任意版本卡住时的强制诊断信息（最后 PC、等待标志、超时时间、首个差异）。
public struct StallDiagnostics: Codable, Sendable, Equatable {
    public let lastPC: UInt32
    public let waitingFlag: String
    public let timeoutMS: Int
    public let stuckStage: CompatibilityProbeStage
    public let firstDifference: BehaviorDifference

    public init(
        lastPC: UInt32,
        waitingFlag: String,
        timeoutMS: Int,
        stuckStage: CompatibilityProbeStage,
        firstDifference: BehaviorDifference
    ) {
        self.lastPC = lastPC
        self.waitingFlag = waitingFlag
        self.timeoutMS = timeoutMS
        self.stuckStage = stuckStage
        self.firstDifference = firstDifference
    }
}

/// 独立于固件库名的外部可观察硬件行为快照。
public struct ObservableBehaviorSnapshot: Codable, Sendable, Equatable {
    public let ledStates: [Bool]
    public let uartBootBytes: [UInt8]
    public let uartEchoBytes: [UInt8]
    public let adcSamples: [UInt16]
    public let adcHalfTransfers: Int
    public let adcFullTransfers: Int
    public let pwmPeriodUS: Double
    public let pwmDutyPercent: Double
    public let pwmEnabled: Bool
    public let irqCount: Int
    /// 固件在 SRAM 中自报的“通过”标志（仅用于反作弊检测，绝不作为通过依据）。
    public let selfReportedPass: Bool

    public init(
        ledStates: [Bool],
        uartBootBytes: [UInt8],
        uartEchoBytes: [UInt8],
        adcSamples: [UInt16],
        adcHalfTransfers: Int,
        adcFullTransfers: Int,
        pwmPeriodUS: Double,
        pwmDutyPercent: Double,
        pwmEnabled: Bool,
        irqCount: Int,
        selfReportedPass: Bool = false
    ) {
        self.ledStates = ledStates
        self.uartBootBytes = uartBootBytes
        self.uartEchoBytes = uartEchoBytes
        self.adcSamples = adcSamples
        self.adcHalfTransfers = adcHalfTransfers
        self.adcFullTransfers = adcFullTransfers
        self.pwmPeriodUS = pwmPeriodUS
        self.pwmDutyPercent = pwmDutyPercent
        self.pwmEnabled = pwmEnabled
        self.irqCount = irqCount
        self.selfReportedPass = selfReportedPass
    }
}

/// 交叉表单元格执行状态。
public enum CompatibilityCellStatus: String, Codable, Sendable, Equatable {
    case passed = "PASS"
    case failed = "FAIL"
    case stalled = "STALLED"
    case notExecuted = "NOT_EXECUTED"

    public var chineseLabel: String {
        switch self {
        case .passed: return "通过"
        case .failed: return "失败"
        case .stalled: return "卡住"
        case .notExecuted: return "未执行"
        }
    }
}

/// 4×4 兼容矩阵中的单个单元格记录。
public struct CompatibilityMatrixCell: Codable, Sendable, Equatable {
    public let feature: CompatibilityFeature
    public let flavor: FirmwareLibraryFlavor
    public let status: CompatibilityCellStatus
    public let metadata: FirmwareBuildMetadata?
    public let stages: [StageProbeRecord]
    public let behavior: ObservableBehaviorSnapshot?
    public let stall: StallDiagnostics?
    public let firstDifference: BehaviorDifference?
    public let missingReason: String?

    public init(
        feature: CompatibilityFeature,
        flavor: FirmwareLibraryFlavor,
        status: CompatibilityCellStatus,
        metadata: FirmwareBuildMetadata? = nil,
        stages: [StageProbeRecord] = [],
        behavior: ObservableBehaviorSnapshot? = nil,
        stall: StallDiagnostics? = nil,
        firstDifference: BehaviorDifference? = nil,
        missingReason: String? = nil
    ) {
        self.feature = feature
        self.flavor = flavor
        self.status = status
        self.metadata = metadata
        self.stages = stages
        self.behavior = behavior
        self.stall = stall
        self.firstDifference = firstDifference
        self.missingReason = missingReason
    }
}

/// 可观察行为比对容差配置。
public struct CompatibilityTolerances: Codable, Sendable, Equatable {
    public let adcSampleToleranceLSB: Int
    public let pwmPeriodToleranceUS: Double
    public let pwmDutyTolerancePercent: Double

    public init(
        adcSampleToleranceLSB: Int = 64,
        pwmPeriodToleranceUS: Double = 25.0,
        pwmDutyTolerancePercent: Double = 1.5
    ) {
        self.adcSampleToleranceLSB = adcSampleToleranceLSB
        self.pwmPeriodToleranceUS = pwmPeriodToleranceUS
        self.pwmDutyTolerancePercent = pwmDutyTolerancePercent
    }
}

/// 统一探针 SRAM 布局常量（与四套最小探针汇编固件共享）。
public enum CompatibilityProbeMemory {
    public static let base: UInt32 = 0x2000_0400
    public static let magic: UInt32 = 0x4D41_5458 // "MATX"
    public static let magicAddress: UInt32 = base + 0x00
    public static let flavorAddress: UInt32 = base + 0x04
    public static let stageMaskAddress: UInt32 = base + 0x08
    public static let initOrderAddress: UInt32 = base + 0x0C
    public static let irqCountAddress: UInt32 = base + 0x10
    public static let faultCmdAddress: UInt32 = base + 0x14
    public static let waitFlagCodeAddress: UInt32 = base + 0x18
    public static let selfReportAddress: UInt32 = base + 0x1C
    public static let adcBufferBase: UInt32 = base + 0x20
    public static let adcBufferHalfwords: Int = 16
}

/// SPL / HAL / LL / 寄存器兼容矩阵评估器与诊断器。
public enum CompatibilityMatrixEvaluator {
    /// 根据固件轮询标志码及实际外设寄存器值识别卡死时正在等待的硬件标志。
    public static func identifyWaitingFlag(
        waitFlagCode: UInt32,
        rccCR: UInt32 = 0,
        rccCFGR: UInt32 = 0,
        usartSR: UInt32 = 0,
        dmaLISR: UInt32 = 0,
        timSR: UInt32 = 0,
        adcSR: UInt32 = 0
    ) -> String {
        switch waitFlagCode {
        case 1: return "RCC_CR.HSERDY (bit17, CR=\(hex(rccCR)))"
        case 2: return "RCC_CR.PLLRDY (bit25, CR=\(hex(rccCR)))"
        case 3: return "RCC_CFGR.SWS==PLL (bits3:2, CFGR=\(hex(rccCFGR)))"
        case 4: return "USART1_SR.TXE (bit7, SR=\(hex(usartSR)))"
        case 5: return "USART1_SR.RXNE (bit5, SR=\(hex(usartSR)))"
        case 6: return "DMA2_LISR.TCIF0 (bit5, LISR=\(hex(dmaLISR)))"
        case 7: return "TIM4_SR.UIF (bit0, SR=\(hex(timSR)))"
        case 8: return "ADC1_SR.EOC (bit1, SR=\(hex(adcSR)))"
        case 9: return "RCC_CR.PLLI2SRDY (bit27, CR=\(hex(rccCR)))"
        default:
            if (rccCR & (1 << 16)) != 0 && (rccCR & (1 << 17)) == 0 {
                return "RCC_CR.HSERDY (bit17, CR=\(hex(rccCR)))"
            }
            if (rccCR & (1 << 24)) != 0 && (rccCR & (1 << 25)) == 0 {
                return "RCC_CR.PLLRDY (bit25, CR=\(hex(rccCR)))"
            }
            if (rccCFGR & 0x03) == 0x02 && ((rccCFGR >> 2) & 0x03) != 0x02 {
                return "RCC_CFGR.SWS==PLL (bits3:2, CFGR=\(hex(rccCFGR)))"
            }
            if (usartSR & 0x80) == 0 {
                return "USART1_SR.TXE (bit7, SR=\(hex(usartSR)))"
            }
            if (dmaLISR & 0x20) == 0 {
                return "DMA2_LISR.TCIF0 (bit5, LISR=\(hex(dmaLISR)))"
            }
            return "UNKNOWN_WAIT_FLAG (code=\(waitFlagCode), TIM_SR=\(hex(timSR)), ADC_SR=\(hex(adcSR)))"
        }
    }

    /// 根据探针阶段位图构造五段记录；返回首个未到达的阶段（若全到达返回 nil）。
    public static func buildStageRecords(
        stageMask: UInt32,
        virtualTimeUS: UInt64,
        lastPC: UInt32,
        initSequenceTag: String
    ) -> (records: [StageProbeRecord], firstMissing: CompatibilityProbeStage?) {
        var records: [StageProbeRecord] = []
        var firstMissing: CompatibilityProbeStage?
        for stage in CompatibilityProbeStage.allCases {
            let reached = (stageMask & stage.bitMask) != 0
            if !reached && firstMissing == nil {
                firstMissing = stage
            }
            let detail: String
            if stage == .peripheralInit && reached {
                detail = "初始化顺序: \(initSequenceTag)"
            } else {
                detail = reached ? "已到达" : "未到达"
            }
            records.append(StageProbeRecord(
                stage: stage,
                reached: reached,
                virtualTimeUS: reached ? virtualTimeUS : 0,
                pc: reached ? lastPC : 0,
                detail: detail
            ))
        }
        return (records, firstMissing)
    }

    /// 独立校验单个功能的外部可观察行为（绝不凭库名或 selfReportedPass 注入成功标志）。
    public static func validateFeatureBehavior(
        feature: CompatibilityFeature,
        behavior: ObservableBehaviorSnapshot,
        expectedLEDs: [Bool] = [true, false, true, false],
        expectedUARTBoot: [UInt8] = Array("SYNC-OK\n".utf8),
        expectedUARTEcho: [UInt8] = Array("PING".utf8),
        expectedPWMPeriodUS: Double = 1000.0,
        expectedPWMDutyPercent: Double = 50.0,
        tolerances: CompatibilityTolerances = CompatibilityTolerances()
    ) -> BehaviorDifference? {
        switch feature {
        case .led:
            if behavior.ledStates != expectedLEDs {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "ledStates",
                    expected: "\(expectedLEDs)",
                    actual: "\(behavior.ledStates)",
                    stage: .businessOutput,
                    summary: "PC4–PC7 外部引脚观测与预期 LED 状态不符\(spoofNote)"
                )
            }
            return nil

        case .uart:
            if behavior.uartBootBytes != expectedUARTBoot {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "uartBootBytes",
                    expected: String(decoding: expectedUARTBoot, as: UTF8.self),
                    actual: String(decoding: behavior.uartBootBytes, as: UTF8.self),
                    stage: .businessOutput,
                    summary: "USART1 启动帧线上字节不匹配\(spoofNote)"
                )
            }
            if behavior.uartEchoBytes != expectedUARTEcho {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "uartEchoBytes",
                    expected: String(decoding: expectedUARTEcho, as: UTF8.self),
                    actual: String(decoding: behavior.uartEchoBytes, as: UTF8.self),
                    stage: .interrupt,
                    summary: "USART1 中断回显线上字节不匹配\(spoofNote)"
                )
            }
            return nil

        case .adcDMA:
            if behavior.adcSamples.count < CompatibilityProbeMemory.adcBufferHalfwords {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "adcSamples.count",
                    expected: ">=\(CompatibilityProbeMemory.adcBufferHalfwords)",
                    actual: "\(behavior.adcSamples.count)",
                    stage: .businessOutput,
                    summary: "ADC DMA SRAM 缓冲区样本数量不足\(spoofNote)"
                )
            }
            if behavior.adcHalfTransfers < 1 || behavior.adcFullTransfers < 1 {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "adcDMA.ht_tc",
                    expected: "HT>=1, TC>=1",
                    actual: "HT=\(behavior.adcHalfTransfers), TC=\(behavior.adcFullTransfers)",
                    stage: .interrupt,
                    summary: "ADC DMA 未完成至少一轮半传输与全传输中断\(spoofNote)"
                )
            }
            let ch0 = stride(from: 0, to: behavior.adcSamples.count, by: 2).map { behavior.adcSamples[$0] }
            let ch1 = stride(from: 1, to: behavior.adcSamples.count, by: 2).map { behavior.adcSamples[$0] }
            let allZero = behavior.adcSamples.allSatisfy { $0 == 0 }
            if allZero || ch0.isEmpty || ch1.isEmpty {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "adcSamples.nonzero",
                    expected: "双通道有效非零采样",
                    actual: "全零或通道缺失",
                    stage: .businessOutput,
                    summary: "ADC DMA 缓冲区未观察到有效双通道采样\(spoofNote)"
                )
            }
            return nil

        case .pwm:
            if !behavior.pwmEnabled {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "pwmEnabled",
                    expected: "true",
                    actual: "false",
                    stage: .businessOutput,
                    summary: "TIM4 CH1 PWM 未使能输出\(spoofNote)"
                )
            }
            if abs(behavior.pwmPeriodUS - expectedPWMPeriodUS) > tolerances.pwmPeriodToleranceUS {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "pwmPeriodUS",
                    expected: String(format: "%.1f µs (±%.1f)", expectedPWMPeriodUS, tolerances.pwmPeriodToleranceUS),
                    actual: String(format: "%.1f µs", behavior.pwmPeriodUS),
                    stage: .businessOutput,
                    summary: "TIM4 PWM 周期超出容差\(spoofNote)"
                )
            }
            if abs(behavior.pwmDutyPercent - expectedPWMDutyPercent) > tolerances.pwmDutyTolerancePercent {
                let spoofNote = behavior.selfReportedPass ? "（拒绝固件自报成功标志）" : ""
                return BehaviorDifference(
                    field: "pwmDutyPercent",
                    expected: String(format: "%.1f%% (±%.1f%%)", expectedPWMDutyPercent, tolerances.pwmDutyTolerancePercent),
                    actual: String(format: "%.1f%%", behavior.pwmDutyPercent),
                    stage: .businessOutput,
                    summary: "TIM4 PWM 占空比超出容差\(spoofNote)"
                )
            }
            return nil
        }
    }

    /// 跨库行为对照：只比较指定功能的可观察行为，保留不同初始化顺序。
    public static func compareBehavior(
        feature: CompatibilityFeature,
        reference: ObservableBehaviorSnapshot,
        candidate: ObservableBehaviorSnapshot,
        tolerances: CompatibilityTolerances = CompatibilityTolerances()
    ) -> BehaviorDifference? {
        switch feature {
        case .led:
            guard reference.ledStates == candidate.ledStates else {
                return BehaviorDifference(
                    field: "ledStates",
                    expected: "\(reference.ledStates)",
                    actual: "\(candidate.ledStates)",
                    stage: .businessOutput,
                    summary: "LED 引脚电平与参考版本不一致"
                )
            }
            return nil

        case .uart:
            if reference.uartBootBytes != candidate.uartBootBytes {
                return BehaviorDifference(
                    field: "uartBootBytes",
                    expected: String(decoding: reference.uartBootBytes, as: UTF8.self),
                    actual: String(decoding: candidate.uartBootBytes, as: UTF8.self),
                    stage: .businessOutput,
                    summary: "USART1 启动发送字节与参考版本不一致"
                )
            }
            if reference.uartEchoBytes != candidate.uartEchoBytes {
                return BehaviorDifference(
                    field: "uartEchoBytes",
                    expected: String(decoding: reference.uartEchoBytes, as: UTF8.self),
                    actual: String(decoding: candidate.uartEchoBytes, as: UTF8.self),
                    stage: .interrupt,
                    summary: "USART1 回显字节与参考版本不一致"
                )
            }
            return nil

        case .adcDMA:
            guard reference.adcSamples.count == candidate.adcSamples.count else {
                return BehaviorDifference(
                    field: "adcSamples.count",
                    expected: "\(reference.adcSamples.count)",
                    actual: "\(candidate.adcSamples.count)",
                    stage: .businessOutput,
                    summary: "ADC DMA 样本长度与参考版本不一致"
                )
            }
            for idx in 0..<reference.adcSamples.count {
                let diff = abs(Int(reference.adcSamples[idx]) - Int(candidate.adcSamples[idx]))
                if diff > tolerances.adcSampleToleranceLSB {
                    return BehaviorDifference(
                        field: "adcSamples[\(idx)]",
                        expected: "\(reference.adcSamples[idx]) (±\(tolerances.adcSampleToleranceLSB))",
                        actual: "\(candidate.adcSamples[idx])",
                        stage: .businessOutput,
                        summary: "ADC DMA 槽位 \(idx) 采样值与参考版本偏差超过容差"
                    )
                }
            }
            return nil

        case .pwm:
            if reference.pwmEnabled != candidate.pwmEnabled {
                return BehaviorDifference(
                    field: "pwmEnabled",
                    expected: "\(reference.pwmEnabled)",
                    actual: "\(candidate.pwmEnabled)",
                    stage: .businessOutput,
                    summary: "PWM 使能状态与参考版本不一致"
                )
            }
            if abs(reference.pwmPeriodUS - candidate.pwmPeriodUS) > tolerances.pwmPeriodToleranceUS {
                return BehaviorDifference(
                    field: "pwmPeriodUS",
                    expected: String(format: "%.1f µs", reference.pwmPeriodUS),
                    actual: String(format: "%.1f µs", candidate.pwmPeriodUS),
                    stage: .businessOutput,
                    summary: "PWM 周期与参考版本偏差超出容差"
                )
            }
            if abs(reference.pwmDutyPercent - candidate.pwmDutyPercent) > tolerances.pwmDutyTolerancePercent {
                return BehaviorDifference(
                    field: "pwmDutyPercent",
                    expected: String(format: "%.1f%%", reference.pwmDutyPercent),
                    actual: String(format: "%.1f%%", candidate.pwmDutyPercent),
                    stage: .businessOutput,
                    summary: "PWM 占空比与参考版本偏差超出容差"
                )
            }
            return nil
        }
    }

    /// 评估单个单元格：处理缺失工程、超时卡死（输出最后 PC/等待标志/超时/首个差异）、独立硬件行为与跨库一致性。
    public static func evaluateCell(
        feature: CompatibilityFeature,
        flavor: FirmwareLibraryFlavor,
        metadata: FirmwareBuildMetadata?,
        stageMask: UInt32,
        virtualTimeUS: UInt64,
        lastPC: UInt32,
        timeoutMS: Int,
        timedOut: Bool,
        waitingFlag: String?,
        behavior: ObservableBehaviorSnapshot?,
        referenceBehavior: ObservableBehaviorSnapshot? = nil,
        tolerances: CompatibilityTolerances = CompatibilityTolerances(),
        missingReason: String? = nil
    ) -> CompatibilityMatrixCell {
        guard let metadata, let behavior else {
            return CompatibilityMatrixCell(
                feature: feature,
                flavor: flavor,
                status: .notExecuted,
                metadata: metadata,
                missingReason: missingReason ?? "缺少 \(flavor.displayName) 的 \(feature.displayName) 最小工程"
            )
        }

        let built = buildStageRecords(
            stageMask: stageMask,
            virtualTimeUS: virtualTimeUS,
            lastPC: lastPC,
            initSequenceTag: metadata.initSequenceTag
        )

        if timedOut || built.firstMissing != nil {
            let stuckStage = built.firstMissing ?? .businessOutput
            let flagText = waitingFlag ?? "UNKNOWN_WAIT_FLAG"
            let diff = BehaviorDifference(
                field: "stage.\(stuckStage.rawValue)",
                expected: "到达全部 5 段探针 (0x1F)",
                actual: "卡在「\(stuckStage.displayName)」(mask=\(hex(stageMask)), PC=\(hex(lastPC)), 等待=\(flagText))",
                stage: stuckStage,
                summary: "\(flavor.displayName) 在 \(timeoutMS) ms 内卡于「\(stuckStage.displayName)」"
            )
            let stall = StallDiagnostics(
                lastPC: lastPC,
                waitingFlag: flagText,
                timeoutMS: timeoutMS,
                stuckStage: stuckStage,
                firstDifference: diff
            )
            return CompatibilityMatrixCell(
                feature: feature,
                flavor: flavor,
                status: .stalled,
                metadata: metadata,
                stages: built.records,
                behavior: behavior,
                stall: stall,
                firstDifference: diff
            )
        }

        if let hwDiff = validateFeatureBehavior(feature: feature, behavior: behavior, tolerances: tolerances) {
            return CompatibilityMatrixCell(
                feature: feature,
                flavor: flavor,
                status: .failed,
                metadata: metadata,
                stages: built.records,
                behavior: behavior,
                firstDifference: hwDiff
            )
        }

        if let ref = referenceBehavior,
           let parityDiff = compareBehavior(feature: feature, reference: ref, candidate: behavior, tolerances: tolerances) {
            return CompatibilityMatrixCell(
                feature: feature,
                flavor: flavor,
                status: .failed,
                metadata: metadata,
                stages: built.records,
                behavior: behavior,
                firstDifference: parityDiff
            )
        }

        return CompatibilityMatrixCell(
            feature: feature,
            flavor: flavor,
            status: .passed,
            metadata: metadata,
            stages: built.records,
            behavior: behavior
        )
    }
}

/// 完整的 4×4 兼容矩阵报告。
public struct CompatibilityMatrixReport: Codable, Sendable, Equatable {
    public let cells: [CompatibilityMatrixCell]

    public init(cells: [CompatibilityMatrixCell]) {
        self.cells = cells
    }

    public func cell(feature: CompatibilityFeature, flavor: FirmwareLibraryFlavor) -> CompatibilityMatrixCell? {
        cells.first { $0.feature == feature && $0.flavor == flavor }
    }

    public var passedCount: Int { cells.filter { $0.status == .passed }.count }
    public var failedCount: Int { cells.filter { $0.status == .failed }.count }
    public var stalledCount: Int { cells.filter { $0.status == .stalled }.count }
    public var notExecutedCount: Int { cells.filter { $0.status == .notExecuted }.count }

    /// 输出可读的 Markdown 4×4 交叉表（缺失工程单列「未执行」，卡住附 PC 与等待标志）。
    public func markdownTable() -> String {
        var lines: [String] = []
        lines.append("| 功能 | 寄存器版 (REG) | 标准外设库 (SPL) | HAL 库 (HAL) | LL 底层库 (LL) |")
        lines.append("|---|---|---|---|---|")
        for feature in CompatibilityFeature.allCases {
            var cols: [String] = [feature.displayName]
            for flavor in FirmwareLibraryFlavor.allCases {
                if let c = cell(feature: feature, flavor: flavor) {
                    switch c.status {
                    case .passed:
                        cols.append("通过")
                    case .failed:
                        cols.append("失败 (\(c.firstDifference?.field ?? "diff"))")
                    case .stalled:
                        let pcStr = c.stall.map { hex($0.lastPC) } ?? "0x0"
                        let flagStr = c.stall?.waitingFlag ?? "?"
                        cols.append("卡住 (PC=\(pcStr), \(flagStr))")
                    case .notExecuted:
                        cols.append("未执行")
                    }
                } else {
                    cols.append("未执行")
                }
            }
            lines.append("| " + cols.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }
}
