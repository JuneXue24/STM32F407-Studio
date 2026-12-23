import Foundation

// MARK: - Configuration & Fixed Load Curve

public struct IndustrialEdgeMotorLoadSegment: Codable, Equatable, Sendable {
    public let startMS: Int
    public let endMS: Int
    public let loadTorqueMNm: Double
    public let stalled: Bool

    public init(startMS: Int, endMS: Int, loadTorqueMNm: Double, stalled: Bool = false) {
        self.startMS = startMS
        self.endMS = endMS
        self.loadTorqueMNm = loadTorqueMNm
        self.stalled = stalled
    }

    public func contains(_ timeMS: Int) -> Bool {
        timeMS >= startMS && timeMS < endMS
    }
}

public struct IndustrialEdgeMotorResetPolicy: Codable, Equatable, Sendable {
    /// 消警前物理故障条件必须已解除
    public let requiresFaultConditionCleared: Bool
    /// 锁存故障必须人工复位，不能在释放堵转后自动清除
    public let requiresManualReset: Bool
    /// 重启前控制输出与积分项必须归零，再按序恢复闭环
    public let requiresZeroOutputBeforeRestart: Bool

    public init(
        requiresFaultConditionCleared: Bool = true,
        requiresManualReset: Bool = true,
        requiresZeroOutputBeforeRestart: Bool = true
    ) {
        self.requiresFaultConditionCleared = requiresFaultConditionCleared
        self.requiresManualReset = requiresManualReset
        self.requiresZeroOutputBeforeRestart = requiresZeroOutputBeforeRestart
    }
}

public struct IndustrialEdgeMotorControlConfig: Codable, Equatable, Sendable {
    public let controlPeriodMS: Int
    public let acquirePeriodMS: Int
    public let alarmPeriodMS: Int
    public let kp: Double
    public let ki: Double
    public let kd: Double
    public let integralLimit: Double
    public let dutyMinPermille: Int
    public let dutyMaxPermille: Int
    public let stallCurrentThresholdMA: Double
    public let stallSpeedThresholdRPM: Double
    public let stallConfirmDurationMS: Int
    public let encoderPinA: String
    public let encoderPinB: String
    public let resetPolicy: IndustrialEdgeMotorResetPolicy
    public let fixedLoadCurve: [IndustrialEdgeMotorLoadSegment]

    public init(
        controlPeriodMS: Int = 10,
        acquirePeriodMS: Int = 10,
        alarmPeriodMS: Int = 10,
        kp: Double = 5.5,
        ki: Double = 75.0,
        kd: Double = 0.01,
        integralLimit: Double = 600.0,
        dutyMinPermille: Int = -1000,
        dutyMaxPermille: Int = 1000,
        stallCurrentThresholdMA: Double = 1200.0,
        stallSpeedThresholdRPM: Double = 15.0,
        stallConfirmDurationMS: Int = 40,
        encoderPinA: String = "PB4",
        encoderPinB: String = "PB5",
        resetPolicy: IndustrialEdgeMotorResetPolicy = IndustrialEdgeMotorResetPolicy(),
        fixedLoadCurve: [IndustrialEdgeMotorLoadSegment] = IndustrialEdgeMotorControlConfig.defaultLoadCurve
    ) {
        self.controlPeriodMS = controlPeriodMS
        self.acquirePeriodMS = acquirePeriodMS
        self.alarmPeriodMS = alarmPeriodMS
        self.kp = kp
        self.ki = ki
        self.kd = kd
        self.integralLimit = integralLimit
        self.dutyMinPermille = dutyMinPermille
        self.dutyMaxPermille = dutyMaxPermille
        self.stallCurrentThresholdMA = stallCurrentThresholdMA
        self.stallSpeedThresholdRPM = stallSpeedThresholdRPM
        self.stallConfirmDurationMS = stallConfirmDurationMS
        self.encoderPinA = encoderPinA
        self.encoderPinB = encoderPinB
        self.resetPolicy = resetPolicy
        self.fixedLoadCurve = fixedLoadCurve
    }

    /// 复用 v0.33.1 编码器硬件定时器路由
    public var encoderTimerRoute: MotorEncoderTimerRoute? {
        MotorEncoderTimerRoute.resolve(pinA: encoderPinA, pinB: encoderPinB)
    }

    /// 复用 v0.33.1 固定负载曲线（50 mN·m -> 150 mN·m）
    public static let defaultLoadCurve: [IndustrialEdgeMotorLoadSegment] = [
        IndustrialEdgeMotorLoadSegment(startMS: 0, endMS: 400, loadTorqueMNm: 50.0, stalled: false),
        IndustrialEdgeMotorLoadSegment(startMS: 400, endMS: 1000, loadTorqueMNm: 150.0, stalled: false)
    ]

    public func load(at timeMS: Int) -> (torqueMNm: Double, stalled: Bool) {
        if let seg = fixedLoadCurve.first(where: { $0.contains(timeMS) }) {
            return (seg.loadTorqueMNm, seg.stalled)
        }
        if let last = fixedLoadCurve.last {
            return (last.loadTorqueMNm, last.stalled)
        }
        return (50.0, false)
    }
}

// MARK: - Unified Timebase Task & Alarm Events

public enum IndustrialEdgeMotorTaskRole: String, Codable, Sendable {
    case acquire = "task_acquire"
    case control = "task_control"
    case alarm = "task_alarm"
}

public enum IndustrialEdgeMotorControlState: String, Codable, Sendable {
    case running = "running"
    case faultLatched = "fault_latched"
    case resetPendingRestart = "reset_pending_restart"
    case firmwarePaused = "firmware_paused"
}

public struct IndustrialEdgeMotorTaskTick: Codable, Equatable, Sendable {
    public let virtualTimeMS: Int
    public let role: IndustrialEdgeMotorTaskRole
    public let state: IndustrialEdgeMotorControlState
    public let pidUpdateCount: Int

    public init(
        virtualTimeMS: Int,
        role: IndustrialEdgeMotorTaskRole,
        state: IndustrialEdgeMotorControlState,
        pidUpdateCount: Int
    ) {
        self.virtualTimeMS = virtualTimeMS
        self.role = role
        self.state = state
        self.pidUpdateCount = pidUpdateCount
    }
}

public enum IndustrialEdgeMotorAlarmEventKind: String, Codable, Sendable {
    case faultLatched = "fault_latched"
    case stallReleasedWhileLatched = "stall_released_while_latched"
    case clearRejectedConditionActive = "clear_rejected_condition_active"
    case faultClearedByManualReset = "fault_cleared_by_manual_reset"
    case restartOrdered = "restart_ordered"
    case firmwarePaused = "firmware_paused"
    case firmwareResumed = "firmware_resumed"
}

public struct IndustrialEdgeMotorAlarmEvent: Codable, Equatable, Sendable {
    public let virtualTimeMS: Int
    public let kind: IndustrialEdgeMotorAlarmEventKind
    public let detail: String

    public init(virtualTimeMS: Int, kind: IndustrialEdgeMotorAlarmEventKind, detail: String) {
        self.virtualTimeMS = virtualTimeMS
        self.kind = kind
        self.detail = detail
    }
}

public struct IndustrialEdgeMotorTelemetryFrame: Codable, Equatable, Sendable {
    public let virtualTimeMS: Int
    public let tick: Int
    public let targetRPM: Double
    public let measuredRPM: Double
    public let currentMA: Double
    public let loadTorqueMNm: Double
    public let stalledInput: Bool
    public let dutyPermille: Int
    public let state: IndustrialEdgeMotorControlState
    public let faultLatched: Bool
    public let firmwarePaused: Bool
    public let pidUpdateCount: Int

    public var pidSample: MotorPIDSample {
        MotorPIDSample(
            tick: tick,
            targetDeciRPM: Int((targetRPM * 10.0).rounded()),
            measuredDeciRPM: Int((measuredRPM * 10.0).rounded()),
            dutyPermille: dutyPermille
        )
    }
}

// MARK: - Scheduled Actions & Scenarios

public enum IndustrialEdgeMotorActionKind: Codable, Equatable, Sendable {
    case setTargetRPM(Double)
    case setStall(Bool)
    case manualReset
    case pauseFirmware
    case resumeFirmware
}

public struct IndustrialEdgeMotorScheduledAction: Codable, Equatable, Sendable {
    public let atMS: Int
    public let kind: IndustrialEdgeMotorActionKind

    public init(atMS: Int, kind: IndustrialEdgeMotorActionKind) {
        self.atMS = atMS
        self.kind = kind
    }
}

public enum IndustrialEdgeMotorControlScenario: Equatable, Sendable {
    case normalStartupAndStep
    case stallReleaseAndManualReset
    case firmwarePauseStopsPID

    public var name: String {
        switch self {
        case .normalStartupAndStep: return "normal_startup_and_step"
        case .stallReleaseAndManualReset: return "stall_release_and_manual_reset"
        case .firmwarePauseStopsPID: return "firmware_pause_stops_pid"
        }
    }

    public var initialTargetRPM: Double { 150.0 }

    public var durationMS: Int {
        switch self {
        case .normalStartupAndStep: return 800
        case .stallReleaseAndManualReset: return 900
        case .firmwarePauseStopsPID: return 450
        }
    }

    public var actions: [IndustrialEdgeMotorScheduledAction] {
        switch self {
        case .normalStartupAndStep:
            return [
                IndustrialEdgeMotorScheduledAction(atMS: 300, kind: .setTargetRPM(200.0))
            ]
        case .stallReleaseAndManualReset:
            return [
                IndustrialEdgeMotorScheduledAction(atMS: 200, kind: .setStall(true)),
                // 堵转仍存在时尝试人工复位，必须被拒
                IndustrialEdgeMotorScheduledAction(atMS: 300, kind: .manualReset),
                // 释放堵转，但锁存故障不得自动清除
                IndustrialEdgeMotorScheduledAction(atMS: 360, kind: .setStall(false)),
                // 物理条件解除后人工复位，按序消警并重启
                IndustrialEdgeMotorScheduledAction(atMS: 460, kind: .manualReset)
            ]
        case .firmwarePauseStopsPID:
            return [
                IndustrialEdgeMotorScheduledAction(atMS: 200, kind: .pauseFirmware)
            ]
        }
    }
}

// MARK: - Diagnostics & Report

public enum IndustrialEdgeMotorDiagnosticKind: String, Codable, Sendable {
    case pidUpdatedWhilePaused = "pid_updated_while_paused"
    case outputNotCutOnFault = "output_not_cut_on_fault"
    case autoClearedWithoutManualReset = "auto_cleared_without_manual_reset"
    case clearedWhileFaultActive = "cleared_while_fault_active"
    case invalidRestartOrder = "invalid_restart_order"
    case missingEncoderRoute = "missing_encoder_route"
    case timebaseNotMonotonic = "timebase_not_monotonic"
}

public struct IndustrialEdgeMotorDiagnostic: Codable, Equatable, Sendable {
    public let kind: IndustrialEdgeMotorDiagnosticKind
    public let virtualTimeMS: Int
    public let detail: String

    public init(kind: IndustrialEdgeMotorDiagnosticKind, virtualTimeMS: Int, detail: String) {
        self.kind = kind
        self.virtualTimeMS = virtualTimeMS
        self.detail = detail
    }
}

public struct IndustrialEdgeMotorControlReport: Equatable, Sendable {
    public let scenarioName: String
    public let config: IndustrialEdgeMotorControlConfig
    public let frames: [IndustrialEdgeMotorTelemetryFrame]
    public let taskTicks: [IndustrialEdgeMotorTaskTick]
    public let alarmEvents: [IndustrialEdgeMotorAlarmEvent]
    public let diagnostics: [IndustrialEdgeMotorDiagnostic]

    public var isHealthy: Bool { diagnostics.isEmpty }

    public func pidSamples(fromMS: Int, toMS: Int) -> [MotorPIDSample] {
        frames
            .filter { $0.virtualTimeMS >= fromMS && $0.virtualTimeMS <= toMS }
            .map(\.pidSample)
    }

    public func analyzeSegment(fromMS: Int, toMS: Int, targetRPM: Double) -> MotorPIDStepMetrics {
        MotorPIDAnalyzer.analyzeStep(
            samples: pidSamples(fromMS: fromMS, toMS: toMS),
            targetRPM: targetRPM,
            periodMS: config.controlPeriodMS
        )
    }
}

public enum IndustrialEdgeMotorControlMonitor {
    public static func evaluate(
        config: IndustrialEdgeMotorControlConfig,
        frames: [IndustrialEdgeMotorTelemetryFrame],
        taskTicks: [IndustrialEdgeMotorTaskTick],
        alarmEvents: [IndustrialEdgeMotorAlarmEvent]
    ) -> [IndustrialEdgeMotorDiagnostic] {
        var diagnostics: [IndustrialEdgeMotorDiagnostic] = []

        if config.encoderTimerRoute == nil {
            diagnostics.append(
                IndustrialEdgeMotorDiagnostic(
                    kind: .missingEncoderRoute,
                    virtualTimeMS: 0,
                    detail: "编码器引脚 \(config.encoderPinA)/\(config.encoderPinB) 未匹配硬件定时器路由"
                )
            )
        }

        // 1. 检查共享时间基准单调性
        for idx in 1..<taskTicks.count where taskTicks[idx].virtualTimeMS < taskTicks[idx - 1].virtualTimeMS {
            diagnostics.append(
                IndustrialEdgeMotorDiagnostic(
                    kind: .timebaseNotMonotonic,
                    virtualTimeMS: taskTicks[idx].virtualTimeMS,
                    detail: "任务时间基准回退"
                )
            )
        }

        // 2. 检查固件暂停后零新增 PID 更新 + 故障锁存期间输出为 0
        for idx in 1..<frames.count {
            let prev = frames[idx - 1]
            let curr = frames[idx]
            if prev.firmwarePaused && curr.firmwarePaused && curr.pidUpdateCount != prev.pidUpdateCount {
                diagnostics.append(
                    IndustrialEdgeMotorDiagnostic(
                        kind: .pidUpdatedWhilePaused,
                        virtualTimeMS: curr.virtualTimeMS,
                        detail: "固件暂停期间软件 PID 更新次数从 \(prev.pidUpdateCount) 变为 \(curr.pidUpdateCount)"
                    )
                )
            }
            if curr.faultLatched && curr.dutyPermille != 0 {
                diagnostics.append(
                    IndustrialEdgeMotorDiagnostic(
                        kind: .outputNotCutOnFault,
                        virtualTimeMS: curr.virtualTimeMS,
                        detail: "故障锁存期间控制输出未归零（duty=\(curr.dutyPermille)‰）"
                    )
                )
            }
            if config.resetPolicy.requiresManualReset && prev.faultLatched && !curr.faultLatched {
                let hadManualClear = alarmEvents.contains {
                    $0.kind == .faultClearedByManualReset
                        && $0.virtualTimeMS >= prev.virtualTimeMS
                        && $0.virtualTimeMS <= curr.virtualTimeMS
                }
                if !hadManualClear {
                    diagnostics.append(
                        IndustrialEdgeMotorDiagnostic(
                            kind: .autoClearedWithoutManualReset,
                            virtualTimeMS: curr.virtualTimeMS,
                            detail: "锁存故障在无人工复位事件的情况下被自动清除"
                        )
                    )
                }
            }
        }

        // 3. 核查重启次序：faultLatched -> faultClearedByManualReset -> restartOrdered
        let latchedIndex = alarmEvents.firstIndex { $0.kind == .faultLatched }
        let clearedIndex = alarmEvents.firstIndex { $0.kind == .faultClearedByManualReset }
        let restartIndex = alarmEvents.firstIndex { $0.kind == .restartOrdered }
        if let cleared = clearedIndex {
            if let latched = latchedIndex, cleared < latched {
                diagnostics.append(
                    IndustrialEdgeMotorDiagnostic(
                        kind: .invalidRestartOrder,
                        virtualTimeMS: alarmEvents[cleared].virtualTimeMS,
                        detail: "消警事件早于故障锁存事件"
                    )
                )
            }
            if let restart = restartIndex, restart < cleared {
                diagnostics.append(
                    IndustrialEdgeMotorDiagnostic(
                        kind: .invalidRestartOrder,
                        virtualTimeMS: alarmEvents[restart].virtualTimeMS,
                        detail: "重启事件早于人工复位消警事件"
                    )
                )
            }
        }

        return diagnostics
    }
}

// MARK: - Deterministic Closed-Loop Runner

public enum IndustrialEdgeMotorControlRunner {
    public static func run(
        scenario: IndustrialEdgeMotorControlScenario,
        config: IndustrialEdgeMotorControlConfig = IndustrialEdgeMotorControlConfig()
    ) -> IndustrialEdgeMotorControlReport {
        run(
            scenarioName: scenario.name,
            initialTargetRPM: scenario.initialTargetRPM,
            durationMS: scenario.durationMS,
            actions: scenario.actions,
            config: config
        )
    }

    public static func run(
        scenarioName: String,
        initialTargetRPM: Double,
        durationMS: Int,
        actions: [IndustrialEdgeMotorScheduledAction],
        config: IndustrialEdgeMotorControlConfig = IndustrialEdgeMotorControlConfig()
    ) -> IndustrialEdgeMotorControlReport {
        let sortedActions = actions.sorted { $0.atMS < $1.atMS }
        var actionIndex = 0

        var targetRPM = initialTargetRPM
        var manualStallOverride: Bool? = nil
        var firmwarePaused = false
        var state: IndustrialEdgeMotorControlState = .running
        var faultLatched = false

        var measuredRPM = 0.0
        var currentMA = 120.0
        var dutyPermille = 0
        var integral = 0.0
        var prevError = 0.0
        var pidUpdateCount = 0
        var stallAccumulatedMS = 0
        var wasStalledWhileLatched = false

        var frames: [IndustrialEdgeMotorTelemetryFrame] = []
        var taskTicks: [IndustrialEdgeMotorTaskTick] = []
        var alarmEvents: [IndustrialEdgeMotorAlarmEvent] = []

        let dtSec = Double(config.controlPeriodMS) / 1000.0
        let tauSec = 0.055
        let stepMS = max(1, min(config.acquirePeriodMS, min(config.controlPeriodMS, config.alarmPeriodMS)))

        var tick = 0
        var t = 0
        while t <= durationMS {
            // 应用固定虚拟时刻事件
            while actionIndex < sortedActions.count && sortedActions[actionIndex].atMS <= t {
                let act = sortedActions[actionIndex]
                switch act.kind {
                case .setTargetRPM(let rpm):
                    targetRPM = rpm
                case .setStall(let stalled):
                    manualStallOverride = stalled
                case .pauseFirmware:
                    if !firmwarePaused {
                        firmwarePaused = true
                        state = .firmwarePaused
                        alarmEvents.append(
                            IndustrialEdgeMotorAlarmEvent(
                                virtualTimeMS: t,
                                kind: .firmwarePaused,
                                detail: "固件暂停，停止软件 PID 更新"
                            )
                        )
                    }
                case .resumeFirmware:
                    if firmwarePaused {
                        firmwarePaused = false
                        state = faultLatched ? .faultLatched : .running
                        alarmEvents.append(
                            IndustrialEdgeMotorAlarmEvent(
                                virtualTimeMS: t,
                                kind: .firmwareResumed,
                                detail: "固件恢复运行"
                            )
                        )
                    }
                case .manualReset:
                    let (torqueNow, curveStall) = config.load(at: t)
                    let stalledNow = manualStallOverride ?? curveStall
                    let _ = torqueNow
                    if faultLatched {
                        if config.resetPolicy.requiresFaultConditionCleared && stalledNow {
                            alarmEvents.append(
                                IndustrialEdgeMotorAlarmEvent(
                                    virtualTimeMS: t,
                                    kind: .clearRejectedConditionActive,
                                    detail: "堵转故障尚未解除，拒绝人工消警"
                                )
                            )
                        } else {
                            faultLatched = false
                            stallAccumulatedMS = 0
                            integral = 0.0
                            prevError = 0.0
                            dutyPermille = 0
                            state = .resetPendingRestart
                            alarmEvents.append(
                                IndustrialEdgeMotorAlarmEvent(
                                    virtualTimeMS: t,
                                    kind: .faultClearedByManualReset,
                                    detail: "故障条件已解除，人工复位消警完成"
                                )
                            )
                            if !firmwarePaused {
                                state = .running
                                alarmEvents.append(
                                    IndustrialEdgeMotorAlarmEvent(
                                        virtualTimeMS: t,
                                        kind: .restartOrdered,
                                        detail: "输出归零核验通过，按序重新启动闭环控制"
                                    )
                                )
                            }
                        }
                    }
                }
                actionIndex += 1
            }

            let (loadTorqueMNm, curveStalled) = config.load(at: t)
            let stalled = manualStallOverride ?? curveStalled

            // 1. 采集任务（共享时间基准）
            if t % config.acquirePeriodMS == 0 {
                if stalled {
                    measuredRPM = 0.0
                    currentMA = 1450.0 + Double(abs(dutyPermille)) * 0.75
                } else {
                    // 一阶直流减速电机转速模型（复用 v0.33.1 负载特性）
                    let steadyNoLoadRPM = Double(dutyPermille) * 0.28
                    let droopRPM = loadTorqueMNm * 0.22
                    let targetPlantRPM = max(0.0, steadyNoLoadRPM - droopRPM)
                    let alpha = dtSec / (tauSec + dtSec)
                    measuredRPM += alpha * (targetPlantRPM - measuredRPM)
                    currentMA = 110.0 + Double(abs(dutyPermille)) * 0.42 + loadTorqueMNm * 2.4
                }
                taskTicks.append(
                    IndustrialEdgeMotorTaskTick(
                        virtualTimeMS: t,
                        role: .acquire,
                        state: state,
                        pidUpdateCount: pidUpdateCount
                    )
                )
            }

            // 2. 报警与故障锁存任务（共享时间基准）
            if t % config.alarmPeriodMS == 0 {
                if !firmwarePaused {
                    let isStallCondition = currentMA >= config.stallCurrentThresholdMA
                        && measuredRPM <= config.stallSpeedThresholdRPM
                    if isStallCondition {
                        stallAccumulatedMS += config.alarmPeriodMS
                        if !faultLatched && stallAccumulatedMS >= config.stallConfirmDurationMS {
                            faultLatched = true
                            wasStalledWhileLatched = true
                            state = .faultLatched
                            dutyPermille = 0
                            integral = 0.0
                            prevError = 0.0
                            alarmEvents.append(
                                IndustrialEdgeMotorAlarmEvent(
                                    virtualTimeMS: t,
                                    kind: .faultLatched,
                                    detail: "堵转过流锁存（I=\(Int(currentMA))mA, RPM=\(Int(measuredRPM))），立即切断 PWM 输出"
                                )
                            )
                        }
                    } else {
                        stallAccumulatedMS = 0
                        if faultLatched && wasStalledWhileLatched && !stalled {
                            wasStalledWhileLatched = false
                            alarmEvents.append(
                                IndustrialEdgeMotorAlarmEvent(
                                    virtualTimeMS: t,
                                    kind: .stallReleasedWhileLatched,
                                    detail: "物理堵转已释放，锁存故障保持等待人工复位"
                                )
                            )
                        }
                    }
                }
                taskTicks.append(
                    IndustrialEdgeMotorTaskTick(
                        virtualTimeMS: t,
                        role: .alarm,
                        state: state,
                        pidUpdateCount: pidUpdateCount
                    )
                )
            }

            // 3. 控制任务（共享时间基准；固件暂停后绝不执行新软件 PID 更新）
            if t % config.controlPeriodMS == 0 {
                if !firmwarePaused {
                    if faultLatched || state != .running {
                        dutyPermille = 0
                    } else {
                        let error = targetRPM - measuredRPM
                        let nextIntegral = max(
                            -config.integralLimit,
                            min(config.integralLimit, integral + error * dtSec)
                        )
                        let derivative = (error - prevError) / dtSec
                        let rawOutput = config.kp * error + config.ki * nextIntegral + config.kd * derivative
                        let clamped = max(
                            Double(config.dutyMinPermille),
                            min(Double(config.dutyMaxPermille), rawOutput)
                        )
                        // 抗饱和：仅在未饱和或积分方向利于退出饱和时更新积分
                        if rawOutput == clamped || (rawOutput > clamped && error < 0) || (rawOutput < clamped && error > 0) {
                            integral = nextIntegral
                        }
                        prevError = error
                        dutyPermille = Int(clamped.rounded())
                        pidUpdateCount += 1
                    }
                }
                taskTicks.append(
                    IndustrialEdgeMotorTaskTick(
                        virtualTimeMS: t,
                        role: .control,
                        state: state,
                        pidUpdateCount: pidUpdateCount
                    )
                )

                frames.append(
                    IndustrialEdgeMotorTelemetryFrame(
                        virtualTimeMS: t,
                        tick: tick,
                        targetRPM: targetRPM,
                        measuredRPM: measuredRPM,
                        currentMA: currentMA,
                        loadTorqueMNm: loadTorqueMNm,
                        stalledInput: stalled,
                        dutyPermille: dutyPermille,
                        state: state,
                        faultLatched: faultLatched,
                        firmwarePaused: firmwarePaused,
                        pidUpdateCount: pidUpdateCount
                    )
                )
                tick += 1
            }

            t += stepMS
        }

        let diagnostics = IndustrialEdgeMotorControlMonitor.evaluate(
            config: config,
            frames: frames,
            taskTicks: taskTicks,
            alarmEvents: alarmEvents
        )

        return IndustrialEdgeMotorControlReport(
            scenarioName: scenarioName,
            config: config,
            frames: frames,
            taskTicks: taskTicks,
            alarmEvents: alarmEvents,
            diagnostics: diagnostics
        )
    }
}
