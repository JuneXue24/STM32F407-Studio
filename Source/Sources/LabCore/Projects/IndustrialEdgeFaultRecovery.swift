import Foundation

// MARK: - Fault Kind (Reusing IndustrialTrial.swift 6 Faults)

public enum IndustrialEdgeFaultKind: String, Codable, CaseIterable, Sendable {
    case imbalance = "imbalance"
    case stall = "stall"
    case mqttOffline = "mqtt_offline"
    case plcBusy = "plc_busy"
    case plcDrop = "plc_drop"
    case plcBadProtocol = "plc_bad_protocol"

    package init(_ legacy: IndustrialFault) {
        switch legacy {
        case .imbalance: self = .imbalance
        case .stall: self = .stall
        case .mqttOffline: self = .mqttOffline
        case .plcBusy: self = .plcBusy
        case .plcDrop: self = .plcDrop
        case .plcBadProtocol: self = .plcBadProtocol
        }
    }

    package var legacyFault: IndustrialFault {
        switch self {
        case .imbalance: return .imbalance
        case .stall: return .stall
        case .mqttOffline: return .mqttOffline
        case .plcBusy: return .plcBusy
        case .plcDrop: return .plcDrop
        case .plcBadProtocol: return .plcBadProtocol
        }
    }

    public var title: String {
        switch self {
        case .imbalance: return "机械偏心"
        case .stall: return "电机堵转"
        case .mqttOffline: return "MQTT 异常断线"
        case .plcBusy: return "PLC 忙"
        case .plcDrop: return "PLC 丢包"
        case .plcBadProtocol: return "PLC 响应协议 ID 错误"
        }
    }

    public var defaultExpectedReaction: IndustrialEdgeFaultExpectedReaction {
        switch self {
        case .imbalance:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: false,
                expectedRetryIntervalMS: nil,
                expectsControlOutputCut: false,
                expectsDataIntegrityPreserved: true
            )
        case .stall:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: true,
                expectedRetryIntervalMS: nil,
                expectsControlOutputCut: true,
                expectsDataIntegrityPreserved: true
            )
        case .mqttOffline:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: false,
                expectedRetryIntervalMS: 100,
                expectsControlOutputCut: false,
                expectsDataIntegrityPreserved: true
            )
        case .plcBusy:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: false,
                expectedRetryIntervalMS: 50,
                expectsControlOutputCut: false,
                expectsDataIntegrityPreserved: true
            )
        case .plcDrop:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: false,
                expectedRetryIntervalMS: 80,
                expectsControlOutputCut: false,
                expectsDataIntegrityPreserved: true
            )
        case .plcBadProtocol:
            return IndustrialEdgeFaultExpectedReaction(
                expectsAlarm: true,
                requiresManualReset: false,
                expectedRetryIntervalMS: 60,
                expectsControlOutputCut: false,
                expectsDataIntegrityPreserved: true
            )
        }
    }

    public var defaultRecoveryCondition: IndustrialEdgeFaultRecoveryCondition {
        switch self {
        case .stall: return .manualResetAfterWithdraw
        case .mqttOffline: return .reconnectAfterWithdraw
        case .imbalance, .plcBusy, .plcDrop, .plcBadProtocol: return .autoOnWithdraw
        }
    }
}

// MARK: - Savable Plan & Six-Phase Lifecycle

public enum IndustrialEdgeFaultRecoveryCondition: String, Codable, Equatable, Sendable {
    case autoOnWithdraw = "auto_on_withdraw"
    case manualResetAfterWithdraw = "manual_reset_after_withdraw"
    case reconnectAfterWithdraw = "reconnect_after_withdraw"
}

public struct IndustrialEdgeFaultExpectedReaction: Codable, Equatable, Sendable {
    public let expectsAlarm: Bool
    public let requiresManualReset: Bool
    public let expectedRetryIntervalMS: Int?
    public let expectsControlOutputCut: Bool
    public let expectsDataIntegrityPreserved: Bool

    public init(
        expectsAlarm: Bool,
        requiresManualReset: Bool,
        expectedRetryIntervalMS: Int?,
        expectsControlOutputCut: Bool,
        expectsDataIntegrityPreserved: Bool
    ) {
        self.expectsAlarm = expectsAlarm
        self.requiresManualReset = requiresManualReset
        self.expectedRetryIntervalMS = expectedRetryIntervalMS
        self.expectsControlOutputCut = expectsControlOutputCut
        self.expectsDataIntegrityPreserved = expectsDataIntegrityPreserved
    }
}

public struct IndustrialEdgeFaultInjectionStep: Codable, Equatable, Sendable {
    public let fault: IndustrialEdgeFaultKind
    public let injectAtMS: Int
    public let durationMS: Int
    public let recoveryCondition: IndustrialEdgeFaultRecoveryCondition
    public let expectedReaction: IndustrialEdgeFaultExpectedReaction

    public init(
        fault: IndustrialEdgeFaultKind,
        injectAtMS: Int,
        durationMS: Int,
        recoveryCondition: IndustrialEdgeFaultRecoveryCondition? = nil,
        expectedReaction: IndustrialEdgeFaultExpectedReaction? = nil
    ) {
        self.fault = fault
        self.injectAtMS = injectAtMS
        self.durationMS = durationMS
        self.recoveryCondition = recoveryCondition ?? fault.defaultRecoveryCondition
        self.expectedReaction = expectedReaction ?? fault.defaultExpectedReaction
    }
}

/// 可保存（Codable JSON）的故障注入与恢复测试方案，支持单故障或按序叠加两种故障
public struct IndustrialEdgeFaultRecoveryPlan: Codable, Equatable, Sendable {
    public let planID: String
    public let steps: [IndustrialEdgeFaultInjectionStep]

    public init(planID: String, steps: [IndustrialEdgeFaultInjectionStep]) {
        self.planID = planID
        self.steps = steps
    }

    public static func single(_ fault: IndustrialEdgeFaultKind, injectAtMS: Int = 100, durationMS: Int = 200) -> IndustrialEdgeFaultRecoveryPlan {
        IndustrialEdgeFaultRecoveryPlan(
            planID: "single-\(fault.rawValue)",
            steps: [IndustrialEdgeFaultInjectionStep(fault: fault, injectAtMS: injectAtMS, durationMS: durationMS)]
        )
    }

    public static func orderedPair(
        first: IndustrialEdgeFaultKind,
        second: IndustrialEdgeFaultKind,
        firstAtMS: Int = 100,
        firstDurationMS: Int = 200,
        secondAtMS: Int = 180,
        secondDurationMS: Int = 200
    ) -> IndustrialEdgeFaultRecoveryPlan {
        IndustrialEdgeFaultRecoveryPlan(
            planID: "pair-\(first.rawValue)-then-\(second.rawValue)",
            steps: [
                IndustrialEdgeFaultInjectionStep(fault: first, injectAtMS: firstAtMS, durationMS: firstDurationMS),
                IndustrialEdgeFaultInjectionStep(fault: second, injectAtMS: secondAtMS, durationMS: secondDurationMS)
            ]
        )
    }
}

public enum IndustrialEdgeFaultPhase: String, Codable, CaseIterable, Sendable {
    case baseline = "baseline"
    case injected = "injected"
    case detected = "detected"
    case mitigated = "mitigated"
    case withdrawn = "withdrawn"
    case recovered = "recovered"
}

public enum IndustrialEdgeRackControlState: String, Codable, Equatable, Sendable {
    case running = "running"
    case degraded = "degraded"
    case faultLatched = "fault_latched"
}

public struct IndustrialEdgeFaultPhaseRecord: Codable, Equatable, Sendable {
    public let fault: IndustrialEdgeFaultKind
    public let phase: IndustrialEdgeFaultPhase
    public let virtualTimeMS: Int
    public let alarmActive: Bool
    public let faultLatched: Bool
    public let controlState: IndustrialEdgeRackControlState
    public let retryIntervalMS: Int?
    public let dataIntegrityValid: Bool
    public let detail: String
}

public struct IndustrialEdgeFaultExecutionTrace: Equatable, Sendable {
    public let fault: IndustrialEdgeFaultKind
    public let phases: [IndustrialEdgeFaultPhaseRecord]
    public let latchedHeldOnWithdraw: Bool
    public let passed: Bool
    public let diagnostics: [String]
}

public struct IndustrialEdgeFaultRecoveryReport: Equatable, Sendable {
    public let rackID: UUID
    public let planID: String
    public let rackDisposed: Bool
    public let traces: [IndustrialEdgeFaultExecutionTrace]

    public var allPassed: Bool {
        rackDisposed && !traces.isEmpty && traces.allSatisfy(\.passed)
    }
}

// MARK: - Isolated Ephemeral Rack & Six-Step Runner

public struct IndustrialEdgeTemporaryRack: Sendable {
    public let rackID: UUID = UUID()
    public private(set) var targetRPM: Double = 200.0
    public private(set) var measuredRPM: Double = 200.0
    public private(set) var baselineVibrationMG: Double = 40.0
    public private(set) var vibrationMG: Double = 40.0
    public private(set) var dutyPermille: Int = 720
    public private(set) var controlState: IndustrialEdgeRackControlState = .running
    public private(set) var activeAlarms: Set<IndustrialEdgeFaultKind> = []
    public private(set) var latchedFaults: Set<IndustrialEdgeFaultKind> = []
    public private(set) var hr19FaultBitSet: Bool = false
    public private(set) var dataIntegrityValid: Bool = true
    public private(set) var disposed: Bool = false

    public init() {}

    public mutating func executeStep(_ step: IndustrialEdgeFaultInjectionStep) -> IndustrialEdgeFaultExecutionTrace {
        var phases: [IndustrialEdgeFaultPhaseRecord] = []
        var diagnostics: [String] = []
        let fault = step.fault
        let expected = step.expectedReaction

        // 1. 基线（baseline）
        let tBase = max(0, step.injectAtMS - 20)
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .baseline,
                virtualTimeMS: tBase,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: nil,
                dataIntegrityValid: dataIntegrityValid,
                detail: "基线稳态：RPM=\(Int(measuredRPM)) vib=\(Int(vibrationMG))mg"
            )
        )

        // 2. 注入（injected）
        let tInject = step.injectAtMS
        switch fault {
        case .imbalance:
            vibrationMG = baselineVibrationMG * 2.5
        case .stall:
            measuredRPM = 0.0
        case .mqttOffline, .plcBusy, .plcDrop, .plcBadProtocol:
            break
        }
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .injected,
                virtualTimeMS: tInject,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: nil,
                dataIntegrityValid: dataIntegrityValid,
                detail: "注入故障 \(fault.title)"
            )
        )

        // 3. 检测（detected）
        let tDetect = tInject + 20
        activeAlarms.insert(fault)
        if expected.requiresManualReset {
            latchedFaults.insert(fault)
            hr19FaultBitSet = true
        }
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .detected,
                virtualTimeMS: tDetect,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: expected.expectedRetryIntervalMS,
                dataIntegrityValid: dataIntegrityValid,
                detail: "检测到 \(fault.title)，触发告警"
            )
        )

        // 4. 处置（mitigated）
        let tMitigate = tInject + 40
        if expected.expectsControlOutputCut {
            dutyPermille = 0
            controlState = .faultLatched
        } else if controlState == .running {
            controlState = .degraded
        }
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .mitigated,
                virtualTimeMS: tMitigate,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: expected.expectedRetryIntervalMS,
                dataIntegrityValid: dataIntegrityValid,
                detail: expected.expectsControlOutputCut
                    ? "过流锁存并切断控制输出（duty=0），HR19=0x8000"
                    : "进入降级/本地缓存与退避重试（间隔=\(expected.expectedRetryIntervalMS ?? 0)ms），保持数据完整"
            )
        )

        // 5. 撤销（withdrawn）
        let tWithdraw = tInject + step.durationMS
        if fault == .imbalance {
            vibrationMG = baselineVibrationMG
        }
        // 关键守卫：需要人工复位的锁存故障，撤销注入时绝不自动清除！
        if !expected.requiresManualReset {
            activeAlarms.remove(fault)
        }
        let latchedHeldOnWithdraw = expected.requiresManualReset
            ? (latchedFaults.contains(fault) && activeAlarms.contains(fault) && dutyPermille == 0)
            : true
        if expected.requiresManualReset && !latchedHeldOnWithdraw {
            diagnostics.append("锁存故障 \(fault.title) 在撤销注入时被意外自动清除")
        }
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .withdrawn,
                virtualTimeMS: tWithdraw,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: expected.expectedRetryIntervalMS,
                dataIntegrityValid: dataIntegrityValid,
                detail: expected.requiresManualReset
                    ? "物理故障已撤销，但锁存故障保持等待人工复位"
                    : "故障注入已撤销，等待恢复确认"
            )
        )

        // 6. 恢复（recovered）
        let tRecover = tWithdraw + (expected.expectedRetryIntervalMS ?? 40)
        if expected.requiresManualReset {
            // 显式人工复位消警并按序重启
            latchedFaults.remove(fault)
            activeAlarms.remove(fault)
            hr19FaultBitSet = false
        }
        if latchedFaults.isEmpty && activeAlarms.isEmpty {
            controlState = .running
            dutyPermille = 720
            measuredRPM = targetRPM
        }
        phases.append(
            IndustrialEdgeFaultPhaseRecord(
                fault: fault,
                phase: .recovered,
                virtualTimeMS: tRecover,
                alarmActive: activeAlarms.contains(fault),
                faultLatched: latchedFaults.contains(fault),
                controlState: controlState,
                retryIntervalMS: nil,
                dataIntegrityValid: dataIntegrityValid,
                detail: expected.requiresManualReset
                    ? "人工复位消警并按序重启，恢复稳态 \(Int(measuredRPM)) RPM"
                    : "自动恢复正常通信与控制状态"
            )
        )

        // 校验全部六步与预期反应
        let phaseSet = phases.map(\.phase)
        if phaseSet != IndustrialEdgeFaultPhase.allCases {
            diagnostics.append("未完整经历基线/注入/检测/处置/撤销/恢复六步")
        }
        if expected.expectsAlarm && phases[2].alarmActive == false {
            diagnostics.append("检测阶段未触发告警")
        }
        if expected.expectedRetryIntervalMS != phases[3].retryIntervalMS {
            diagnostics.append("处置阶段重试间隔与预期不符")
        }
        if expected.expectsDataIntegrityPreserved && !phases.allSatisfy(\.dataIntegrityValid) {
            diagnostics.append("故障期间数据完整性受损")
        }
        if phases[5].alarmActive || phases[5].faultLatched {
            diagnostics.append("恢复阶段后仍残留未清除告警或锁存")
        }

        return IndustrialEdgeFaultExecutionTrace(
            fault: fault,
            phases: phases,
            latchedHeldOnWithdraw: latchedHeldOnWithdraw,
            passed: diagnostics.isEmpty,
            diagnostics: diagnostics
        )
    }

    public mutating func dispose() {
        disposed = true
    }
}

public enum IndustrialEdgeFaultRecoveryRunner {
    /// 每次从全新的独立临时机架开始执行可保存的故障方案，结束后立即销毁机架
    public static func run(plan: IndustrialEdgeFaultRecoveryPlan) -> IndustrialEdgeFaultRecoveryReport {
        var rack = IndustrialEdgeTemporaryRack()
        var traces: [IndustrialEdgeFaultExecutionTrace] = []
        for step in plan.steps {
            traces.append(rack.executeStep(step))
        }
        rack.dispose()
        return IndustrialEdgeFaultRecoveryReport(
            rackID: rack.rackID,
            planID: plan.planID,
            rackDisposed: rack.disposed,
            traces: traces
        )
    }
}
