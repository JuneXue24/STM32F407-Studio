import Foundation

/// 供电域挂载设备类别，用于明确哪些外设受掉电影响及 MCU 是否接入供电模型。
public enum PowerDomainDeviceKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case motorDriver
    case analogSensor
    case i2cPeripheral
    case nonVolatileStorage
    case mcuCore
    case benchLoad

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .motorDriver: return "电机驱动与负载"
        case .analogSensor: return "模拟/电流传感器"
        case .i2cPeripheral: return "I²C/总线外设"
        case .nonVolatileStorage: return "非易失存储 (Flash/EEPROM)"
        case .mcuCore: return "MCU 内核"
        case .benchLoad: return "台面虚拟负载"
        }
    }
}

/// MCU 欠压复位判定结果。
/// 未接入供电模型的 MCU 严禁自动声称发生欠压复位（BOR）。
public enum PowerDomainMCUResetClaim: String, Codable, Equatable, Sendable {
    case none
    case brownOutReset
    case notClaimedUnmodeledMCU

    public var title: String {
        switch self {
        case .none: return "正常供电"
        case .brownOutReset: return "欠压复位 (BOR)"
        case .notClaimedUnmodeledMCU: return "未接入供电模型（不声称欠压复位）"
        }
    }
}

/// 绑定到供电域网络的单个设备支路。
public struct PowerDomainBranch: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    /// 绑定的供电网络名称（与 `DCPowerSupplyConfiguration.boundNetName` 对应）。
    public var netName: String
    public var kind: PowerDomainDeviceKind
    /// 该支路是否接通；断开本支路不得影响其他支路的供电或持久状态。
    public var connected: Bool
    /// 明确声明该外设是否受掉电影响。
    public var affectedByPowerLoss: Bool
    /// 仅对 `.mcuCore` 有效：是否已显式接入供电模型。默认 `false`，不自动声称欠压复位。
    public var powerModelAttached: Bool
    /// MCU 欠压复位阈值（mV），仅在 `kind == .mcuCore && powerModelAttached == true` 时生效。
    public var brownOutThresholdMV: Int
    /// 支路静态/阻性负载电流（mA，在轨电压 > 0 且支路接通时按额定比例或恒流需求计算）。
    public var staticLoadMA: Int
    /// 可选复用的直流减速电机模型配置（挂接后按 `DCMotorModel` 实时计算转速、反电动势与电枢电流）。
    public var motorConfig: DCMotorConfiguration?
    /// 电机驱动桥状态（默认正转 `.cw`）。
    public var motorDriverMode: TB6612ChannelMode
    /// 电机 PWM 占空比（千分比 `0...1000`，默认满占空比 `1000`）。
    public var motorDutyPermille: Int
    /// 设备持久状态（如 Flash/EEPROM 镜像摘要、校准系数等）；断开任何支路或掉电均不清空。
    public var persistentState: [String: String]
    /// 设备易失运行态（仅在本支路真实失电且 `affectedByPowerLoss == true` 时清空）。
    public var volatileState: [String: String]

    public init(id: String,
                name: String,
                netName: String = "VM_RAIL",
                kind: PowerDomainDeviceKind,
                connected: Bool = true,
                affectedByPowerLoss: Bool = true,
                powerModelAttached: Bool = false,
                brownOutThresholdMV: Int = 2_700,
                staticLoadMA: Int = 0,
                motorConfig: DCMotorConfiguration? = nil,
                motorDriverMode: TB6612ChannelMode = .cw,
                motorDutyPermille: Int = 1_000,
                persistentState: [String: String] = [:],
                volatileState: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.netName = netName
        self.kind = kind
        self.connected = connected
        self.affectedByPowerLoss = affectedByPowerLoss
        self.powerModelAttached = powerModelAttached
        self.brownOutThresholdMV = brownOutThresholdMV
        self.staticLoadMA = max(0, staticLoadMA)
        self.motorConfig = motorConfig
        self.motorDriverMode = motorDriverMode
        self.motorDutyPermille = min(1_000, max(0, motorDutyPermille))
        self.persistentState = persistentState
        self.volatileState = volatileState
    }
}

/// 支路实时运行态观测。
public struct PowerDomainBranchRuntime: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let netName: String
    public let kind: PowerDomainDeviceKind
    public let connected: Bool
    public let powered: Bool
    public let affectedByPowerLoss: Bool
    public let powerModelAttached: Bool
    public let railVoltageMV: Int
    public let currentMA: Int
    public let motorRPM: Double?
    public let motorBackEmfMV: Int?
    public let mcuResetClaim: PowerDomainMCUResetClaim
    public let persistentState: [String: String]
    public let volatileState: [String: String]
}

/// 虚拟可调电源事件类型。
public enum PowerSupplyEventKind: String, Codable, Equatable, Sendable {
    case voltageSetpointChanged
    case currentLimitChanged
    case rampStarted
    case rampStep
    case rampCompleted
    case underVoltageEntered
    case underVoltageCleared
    case overCurrentCCEntered
    case overCurrentCCExited
    case overCurrentOCPTripped
    case overCurrentOCPCleared
    case outputSwitched
    case recoveryDeferredManual
    case recoveryApplied
    case branchConnected
    case branchDisconnected
    case mcuBrownOutReset
    case mcuBrownOutNotClaimed

    public var badge: String {
        switch self {
        case .voltageSetpointChanged: return "调压"
        case .currentLimitChanged: return "限流"
        case .rampStarted, .rampStep, .rampCompleted: return "斜坡"
        case .underVoltageEntered, .underVoltageCleared: return "欠压"
        case .overCurrentCCEntered, .overCurrentCCExited: return "限流 CC"
        case .overCurrentOCPTripped, .overCurrentOCPCleared: return "过流 OCP"
        case .outputSwitched: return "开关"
        case .recoveryDeferredManual, .recoveryApplied: return "上电策略"
        case .branchConnected, .branchDisconnected: return "支路"
        case .mcuBrownOutReset: return "MCU BOR"
        case .mcuBrownOutNotClaimed: return "MCU 未建模"
        }
    }
}

/// 带虚拟时间戳的电源事件日志记录。
public struct PowerSupplyLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let virtualTimeNS: UInt64
    public let netName: String
    public let kind: PowerSupplyEventKind
    public let setVoltageMV: Int
    public let commandedVoltageMV: Int
    public let actualVoltageMV: Int
    public let currentLimitMA: Int
    public let actualCurrentMA: Int
    public let mode: DCPowerSupplyMode
    public let summary: String
}

/// 虚拟可调电源综合状态快照。
public struct VirtualPowerSupplyState: Equatable, Sendable {
    public let virtualTimeNS: UInt64
    public let boundNetName: String
    public let setVoltageMV: Int
    public let commandedVoltageMV: Int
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
    public let ocpTripped: Bool
    public let isRamping: Bool
    public let underVoltageActive: Bool
    public let pendingManualRecovery: Bool
    public let recoveryPolicy: PowerSupplyRecoveryPolicy
    public let rampRateMVPerMS: Int
    public let underVoltageThresholdMV: Int
    public let updates: Int
    public let branches: [PowerDomainBranchRuntime]
    public let recentLogs: [PowerSupplyLogEntry]

    /// 导出与既有 `DCPowerSupplySnapshot` 完全兼容的只读快照。
    public var legacySnapshot: DCPowerSupplySnapshot {
        DCPowerSupplySnapshot(
            setVoltageMV: setVoltageMV,
            actualVoltageMV: actualVoltageMV,
            currentLimitMA: currentLimitMA,
            actualCurrentMA: actualCurrentMA,
            motorCurrentMA: motorCurrentMA,
            benchLoadMA: benchLoadMA,
            powerMW: powerMW,
            peakCurrentMA: peakCurrentMA,
            peakPowerMW: peakPowerMW,
            energyDeciMWh: energyDeciMWh,
            mode: mode,
            outputEnabled: outputEnabled,
            ocpEnabled: ocpEnabled,
            updates: updates
        )
    }
}

/// 虚拟可调电源与供电域仿真引擎。
/// 复用 `DCPowerSupplyModel` 与 `DCMotorModel`，统一处理设定电压、限流、斜坡、欠压/过流日志、
/// 按网络绑定的供电域、外设掉电影响边界及未接入供电模型的 MCU 欠压复位防误报。
public final class VirtualPowerSupplyEngine: @unchecked Sendable {
    /// 当恢复策略为 `.softRamp` 且 `rampRateMVPerMS == 0` 时采用的默认软启动斜率（mV/ms）。
    public static let defaultSoftStartRampMVPerMS = 100

    public private(set) var config: DCPowerSupplyConfiguration
    public private(set) var virtualTimeNS: UInt64 = 0
    public private(set) var commandedVoltageMV: Int
    public private(set) var actualVoltageMV: Int = 0
    public private(set) var actualCurrentMA: Int = 0
    public private(set) var motorCurrentMA: Int = 0
    public private(set) var powerMW: Int = 0
    public private(set) var peakCurrentMA: Int = 0
    public private(set) var peakPowerMW: Int = 0
    public private(set) var energyMicroWh: Double = 0
    public private(set) var mode: DCPowerSupplyMode = .off
    public private(set) var ocpTripped: Bool = false
    public private(set) var underVoltageActive: Bool = false
    public private(set) var pendingManualRecovery: Bool = false
    public private(set) var updates: Int = 0
    public private(set) var logs: [PowerSupplyLogEntry] = []

    private var branches: [PowerDomainBranch] = []
    private var motorRPMByBranch: [String: Double] = [:]
    private var branchCurrentByID: [String: Int] = [:]
    private var branchBackEmfByID: [String: Int] = [:]
    private var branchResetClaimByID: [String: PowerDomainMCUResetClaim] = [:]
    private var activeRampRateMVPerMS: Int = 0
    private var isRamping: Bool = false
    private var inCCMode: Bool = false
    private var nextLogID: Int = 1
    private let maxLogEntries: Int

    public init(config: DCPowerSupplyConfiguration = DCPowerSupplyConfiguration(),
                maxLogEntries: Int = 256) {
        self.config = config
        self.maxLogEntries = max(16, maxLogEntries)
        if config.outputEnabled {
            if config.rampRateMVPerMS > 0 {
                self.commandedVoltageMV = 0
                self.activeRampRateMVPerMS = config.rampRateMVPerMS
                self.isRamping = config.setVoltageMV > 0
            } else {
                self.commandedVoltageMV = config.setVoltageMV
            }
        } else {
            self.commandedVoltageMV = 0
        }
        if self.isRamping {
            recordLog(.rampStarted, summary: "上电启动电压斜坡 0 mV → \(config.setVoltageMV) mV（\(activeRampRateMVPerMS) mV/ms）")
        }
        recompute(dtMS: 0)
    }

    /// 绑定一个设备支路到指定供电网络。
    public func attachBranch(_ branch: PowerDomainBranch) {
        if let idx = branches.firstIndex(where: { $0.id == branch.id }) {
            branches[idx] = branch
        } else {
            branches.append(branch)
        }
        if branch.motorConfig != nil, motorRPMByBranch[branch.id] == nil {
            motorRPMByBranch[branch.id] = 0
        }
        if branchResetClaimByID[branch.id] == nil {
            branchResetClaimByID[branch.id] = PowerDomainMCUResetClaim.none
        }
        recompute(dtMS: 0)
    }

    /// 获取当前所有支路配置（只读副本）。
    public func branch(id: String) -> PowerDomainBranch? {
        branches.first(where: { $0.id == id })
    }

    /// 接通或断开单个支路；断开本支路绝不清空其他设备（或本设备）的持久状态。
    public func setBranchConnected(id: String, connected: Bool) {
        guard let idx = branches.firstIndex(where: { $0.id == id }) else { return }
        guard branches[idx].connected != connected else { return }
        branches[idx].connected = connected
        if !connected && branches[idx].affectedByPowerLoss {
            branches[idx].volatileState.removeAll()
        }
        let name = branches[idx].name
        let net = branches[idx].netName
        recompute(dtMS: 0)
        recordLog(connected ? .branchConnected : .branchDisconnected,
                  netName: net,
                  summary: connected ? "接通支路 \(name)（网络 \(net)）" : "断开支路 \(name)（网络 \(net)，其他设备持久状态保持不变）")
    }

    /// 更新指定支路的静态负载电流（mA）。
    public func setBranchStaticLoad(id: String, milliamps: Int) {
        guard let idx = branches.firstIndex(where: { $0.id == id }) else { return }
        branches[idx].staticLoadMA = max(0, milliamps)
        recompute(dtMS: 0)
    }

    /// 更新指定支路的电机机械负载扭矩或堵转状态。
    public func setBranchMotorLoad(id: String, loadTorqueMilliNm: Int? = nil, stalled: Bool? = nil, driverMode: TB6612ChannelMode? = nil) {
        guard let idx = branches.firstIndex(where: { $0.id == id }) else { return }
        if var m = branches[idx].motorConfig {
            if let load = loadTorqueMilliNm { m.loadTorqueMilliNm = max(0, load) }
            if let s = stalled { m.stalled = s }
            branches[idx].motorConfig = m
        }
        if let dm = driverMode {
            branches[idx].motorDriverMode = dm
        }
        recompute(dtMS: 0)
    }

    /// 修改设定输出电压（支持斜坡爬升或立即跳变）。
    public func setVoltage(millivolts: Int, rampRateMVPerMS: Int? = nil) throws {
        var next = config
        next.setVoltageMV = millivolts
        if let rate = rampRateMVPerMS {
            next.rampRateMVPerMS = rate
        }
        _ = try next.checked()
        let oldSet = config.setVoltageMV
        config = next

        if config.outputEnabled && !ocpTripped {
            if config.rampRateMVPerMS > 0 && commandedVoltageMV != config.setVoltageMV {
                activeRampRateMVPerMS = config.rampRateMVPerMS
                isRamping = true
                recordLog(.voltageSetpointChanged,
                          summary: "设定电压 \(oldSet) mV → \(config.setVoltageMV) mV（斜坡 \(activeRampRateMVPerMS) mV/ms）")
                recordLog(.rampStarted,
                          summary: "开始电压斜坡 \(commandedVoltageMV) mV → \(config.setVoltageMV) mV")
            } else {
                commandedVoltageMV = config.setVoltageMV
                isRamping = false
                recordLog(.voltageSetpointChanged,
                          summary: "设定电压 \(oldSet) mV → \(config.setVoltageMV) mV（立即生效）")
            }
        } else {
            recordLog(.voltageSetpointChanged,
                      summary: "输出关闭期间更新设定电压 \(oldSet) mV → \(config.setVoltageMV) mV")
        }
        recompute(dtMS: 0)
    }

    /// 修改限流阈值（mA）。
    public func setCurrentLimit(milliamps: Int) throws {
        var next = config
        next.currentLimitMA = milliamps
        _ = try next.checked()
        let oldLimit = config.currentLimitMA
        config = next
        recompute(dtMS: 0)
        recordLog(.currentLimitChanged,
                  summary: "限流阈值 \(oldLimit) mA → \(config.currentLimitMA) mA")
    }

    /// 修改额外台面虚拟负载（mA）。
    public func setBenchLoad(milliamps: Int) throws {
        var next = config
        next.benchLoadMA = milliamps
        _ = try next.checked()
        config = next
        recompute(dtMS: 0)
    }

    /// 修改 OCP 保护模式（true = 过流关断锁存；false = CC 恒流限流降压）。
    public func setOCPEnabled(_ enabled: Bool) {
        config.ocpEnabled = enabled
        recompute(dtMS: 0)
    }

    /// 修改上电恢复策略。
    public func setRecoveryPolicy(_ policy: PowerSupplyRecoveryPolicy) {
        config.recoveryPolicy = policy
    }

    /// 切换电源输出开关；重新上电时严格遵守 `config.recoveryPolicy`。
    public func setOutputEnabled(_ enabled: Bool) {
        if !enabled {
            config.outputEnabled = false
            commandedVoltageMV = 0
            isRamping = false
            pendingManualRecovery = false
            recompute(dtMS: 0)
            recordLog(.outputSwitched, summary: "关闭电源输出（网络 \(config.boundNetName)）")
            return
        }

        if ocpTripped {
            recordLog(.recoveryDeferredManual, summary: "OCP 锁存未解除，拒绝直接开启输出")
            return
        }

        applyRecoveryPolicy(reason: "电源重新开启")
    }

    /// 解除 OCP 锁存并按 `config.recoveryPolicy` 执行上电恢复。
    public func clearOCPAndRecover() {
        guard ocpTripped else { return }
        ocpTripped = false
        recordLog(.overCurrentOCPCleared, summary: "解除过流保护锁存 (OCP)")
        applyRecoveryPolicy(reason: "OCP 解除后恢复")
    }

    /// 当上电策略为 `.manualResetRequired` 时，由用户显式确认后恢复上电。
    public func confirmManualPowerOn() {
        guard !ocpTripped else { return }
        pendingManualRecovery = false
        config.outputEnabled = true
        if config.rampRateMVPerMS > 0 {
            commandedVoltageMV = 0
            activeRampRateMVPerMS = config.rampRateMVPerMS
            isRamping = config.setVoltageMV > 0
            recordLog(.recoveryApplied, summary: "手动确认上电，按 \(activeRampRateMVPerMS) mV/ms 斜坡升压至 \(config.setVoltageMV) mV")
            if isRamping {
                recordLog(.rampStarted, summary: "开始手动确认斜坡 0 mV → \(config.setVoltageMV) mV")
            }
        } else {
            commandedVoltageMV = config.setVoltageMV
            isRamping = false
            recordLog(.recoveryApplied, summary: "手动确认上电，输出恢复至 \(config.setVoltageMV) mV")
        }
        recompute(dtMS: 0)
    }

    /// 按虚拟时间推进电源斜坡、电机机电动态、CV/CC/OCP 与欠压/支路状态。
    public func advance(byMS dtMS: Double) {
        guard dtMS > 0 else { return }
        virtualTimeNS += UInt64((dtMS * 1_000_000.0).rounded())

        if config.outputEnabled && !ocpTripped && isRamping {
            let rate = max(1, activeRampRateMVPerMS)
            let delta = Int((Double(rate) * dtMS).rounded())
            if commandedVoltageMV < config.setVoltageMV {
                commandedVoltageMV = min(config.setVoltageMV, commandedVoltageMV + max(1, delta))
            } else if commandedVoltageMV > config.setVoltageMV {
                commandedVoltageMV = max(config.setVoltageMV, commandedVoltageMV - max(1, delta))
            }
            if commandedVoltageMV == config.setVoltageMV {
                isRamping = false
                recompute(dtMS: dtMS)
                recordLog(.rampCompleted,
                          summary: "电压斜坡完成，到达设定值 \(config.setVoltageMV) mV（实测 \(actualVoltageMV) mV）")
                return
            } else {
                recompute(dtMS: dtMS)
                recordLog(.rampStep,
                          summary: "斜坡步进：指令 \(commandedVoltageMV) mV / 目标 \(config.setVoltageMV) mV，实测 \(actualVoltageMV) mV")
                return
            }
        }

        recompute(dtMS: dtMS)
    }

    /// 导出当前完整状态快照。
    public func state() -> VirtualPowerSupplyState {
        let runtimes = branches.map { b -> PowerDomainBranchRuntime in
            let sameNet = b.netName == config.boundNetName
            let railV = (sameNet && b.connected) ? actualVoltageMV : 0
            let powered = sameNet && b.connected && config.outputEnabled && !ocpTripped && actualVoltageMV > 0
            return PowerDomainBranchRuntime(
                id: b.id,
                name: b.name,
                netName: b.netName,
                kind: b.kind,
                connected: b.connected,
                powered: powered,
                affectedByPowerLoss: b.affectedByPowerLoss,
                powerModelAttached: b.powerModelAttached,
                railVoltageMV: railV,
                currentMA: branchCurrentByID[b.id] ?? 0,
                motorRPM: b.motorConfig != nil ? (motorRPMByBranch[b.id] ?? 0) : nil,
                motorBackEmfMV: b.motorConfig != nil ? (branchBackEmfByID[b.id] ?? 0) : nil,
                mcuResetClaim: branchResetClaimByID[b.id] ?? .none,
                persistentState: b.persistentState,
                volatileState: b.volatileState
            )
        }
        return VirtualPowerSupplyState(
            virtualTimeNS: virtualTimeNS,
            boundNetName: config.boundNetName,
            setVoltageMV: config.setVoltageMV,
            commandedVoltageMV: commandedVoltageMV,
            actualVoltageMV: actualVoltageMV,
            currentLimitMA: config.currentLimitMA,
            actualCurrentMA: actualCurrentMA,
            motorCurrentMA: motorCurrentMA,
            benchLoadMA: config.benchLoadMA,
            powerMW: powerMW,
            peakCurrentMA: peakCurrentMA,
            peakPowerMW: peakPowerMW,
            energyDeciMWh: Int((energyMicroWh / 100.0).rounded()),
            mode: mode,
            outputEnabled: config.outputEnabled,
            ocpEnabled: config.ocpEnabled,
            ocpTripped: ocpTripped,
            isRamping: isRamping,
            underVoltageActive: underVoltageActive,
            pendingManualRecovery: pendingManualRecovery,
            recoveryPolicy: config.recoveryPolicy,
            rampRateMVPerMS: config.rampRateMVPerMS,
            underVoltageThresholdMV: config.underVoltageThresholdMV,
            updates: updates,
            branches: runtimes,
            recentLogs: logs
        )
    }

    // MARK: - Internal Evaluation

    private func applyRecoveryPolicy(reason: String) {
        switch config.recoveryPolicy {
        case .immediate:
            pendingManualRecovery = false
            config.outputEnabled = true
            commandedVoltageMV = config.setVoltageMV
            isRamping = false
            recompute(dtMS: 0)
            recordLog(.recoveryApplied, summary: "\(reason)：按「立即上电」策略恢复至 \(config.setVoltageMV) mV")
        case .softRamp:
            pendingManualRecovery = false
            config.outputEnabled = true
            commandedVoltageMV = 0
            activeRampRateMVPerMS = config.rampRateMVPerMS > 0 ? config.rampRateMVPerMS : Self.defaultSoftStartRampMVPerMS
            isRamping = config.setVoltageMV > 0
            recompute(dtMS: 0)
            recordLog(.recoveryApplied,
                      summary: "\(reason)：按「斜坡软启动」策略从 0 mV 以 \(activeRampRateMVPerMS) mV/ms 爬升至 \(config.setVoltageMV) mV")
            if isRamping {
                recordLog(.rampStarted, summary: "开始恢复软启动斜坡 0 mV → \(config.setVoltageMV) mV")
            }
        case .manualResetRequired:
            pendingManualRecovery = true
            config.outputEnabled = false
            commandedVoltageMV = 0
            isRamping = false
            recompute(dtMS: 0)
            recordLog(.recoveryDeferredManual,
                      summary: "\(reason)：按「需手动确认后上电」策略保持关闭，等待手动确认")
        }
    }

    private func recompute(dtMS: Double) {
        // 1. 计算当前轨电压下的支路需求电流（含电机负载模型）
        let probeVoltageMV = (config.outputEnabled && !ocpTripped) ? commandedVoltageMV : 0
        var motorDemandMA = 0
        var otherBranchDemandMA = 0

        for b in branches where b.netName == config.boundNetName && b.connected {
            if let motor = b.motorConfig {
                let currentRPM = motorRPMByBranch[b.id] ?? 0
                let applied = effectiveMotorAppliedMV(railVoltageMV: probeVoltageMV,
                                                      driverMode: b.motorDriverMode,
                                                      dutyPermille: b.motorDutyPermille)
                let emf = DCMotorModel.backEmfMV(outputRPM: currentRPM,
                                                 ratedVoltageMV: motor.ratedVoltageMV,
                                                 noLoadRPM: motor.noLoadRPM)
                let iArm = abs(DCMotorModel.armatureCurrentMA(appliedMV: applied,
                                                              backEmfMV: emf,
                                                              armatureResistanceMilliOhm: motor.armatureResistanceMilliOhm,
                                                              driverMode: b.motorDriverMode))
                let totalMotorI = applied != 0 ? max(iArm, motor.noLoadCurrentMA) : 0
                motorDemandMA += totalMotorI
            } else {
                otherBranchDemandMA += b.staticLoadMA
            }
        }

        let totalDemandMA = motorDemandMA + otherBranchDemandMA + config.benchLoadMA
        let prevMode = mode
        let wasOCPTripped = ocpTripped
        let eval = DCPowerSupplyModel.evaluate(
            setVoltageMV: probeVoltageMV,
            currentLimitMA: config.currentLimitMA,
            demandCurrentMA: totalDemandMA,
            outputEnabled: config.outputEnabled,
            ocpEnabled: config.ocpEnabled,
            ocpTripped: ocpTripped
        )

        mode = eval.mode
        actualVoltageMV = eval.actualVoltageMV
        actualCurrentMA = eval.actualCurrentMA
        powerMW = eval.powerMW
        if eval.mode == .ocp {
            ocpTripped = true
            isRamping = false
        }
        if actualCurrentMA > peakCurrentMA { peakCurrentMA = actualCurrentMA }
        if powerMW > peakPowerMW { peakPowerMW = powerMW }
        if dtMS > 0 {
            energyMicroWh += DCPowerSupplyModel.energyIncrementMicroWh(powerMW: powerMW, dtMS: dtMS)
        }
        updates += 1

        // 2. 用实际轨电压更新各支路与电机机电状态（CC 降压或 OCP 断电时电机真实降速/滑行）
        var actualMotorTotal = 0
        for idx in branches.indices {
            let b = branches[idx]
            let sameNet = b.netName == config.boundNetName
            let branchPowered = sameNet && b.connected && config.outputEnabled && !ocpTripped && actualVoltageMV > 0
            let railV = branchPowered ? actualVoltageMV : 0

            if let motor = b.motorConfig {
                let effectiveDriverMode: TB6612ChannelMode = branchPowered ? b.motorDriverMode : .stop
                let applied = effectiveMotorAppliedMV(railVoltageMV: railV,
                                                      driverMode: effectiveDriverMode,
                                                      dutyPermille: b.motorDutyPermille)
                let targetRPM = DCMotorModel.steadyStateRPM(
                    appliedMV: applied,
                    ratedVoltageMV: motor.ratedVoltageMV,
                    noLoadRPM: motor.noLoadRPM,
                    stallTorqueMilliNm: motor.stallTorqueMilliNm,
                    loadTorqueMilliNm: motor.loadTorqueMilliNm,
                    stalled: motor.stalled
                )
                let prevRPM = motorRPMByBranch[b.id] ?? 0
                let nextRPM = dtMS > 0
                    ? DCMotorModel.stepRPM(currentRPM: prevRPM, targetRPM: targetRPM, dtMS: dtMS, timeConstantMS: Double(motor.timeConstantMS))
                    : prevRPM
                motorRPMByBranch[b.id] = nextRPM
                let emf = DCMotorModel.backEmfMV(outputRPM: nextRPM,
                                                 ratedVoltageMV: motor.ratedVoltageMV,
                                                 noLoadRPM: motor.noLoadRPM)
                branchBackEmfByID[b.id] = emf
                let iArm = abs(DCMotorModel.armatureCurrentMA(appliedMV: applied,
                                                              backEmfMV: emf,
                                                              armatureResistanceMilliOhm: motor.armatureResistanceMilliOhm,
                                                              driverMode: effectiveDriverMode))
                let rawMotorI = branchPowered && applied != 0 ? max(iArm, motor.noLoadCurrentMA) : 0
                let scaledI = (eval.mode == .cc && totalDemandMA > 0)
                    ? Int((Double(rawMotorI) * Double(actualCurrentMA) / Double(totalDemandMA)).rounded())
                    : rawMotorI
                branchCurrentByID[b.id] = scaledI
                actualMotorTotal += scaledI
            } else {
                let rawI = branchPowered ? b.staticLoadMA : 0
                let scaledI = (eval.mode == .cc && totalDemandMA > 0)
                    ? Int((Double(rawI) * Double(actualCurrentMA) / Double(totalDemandMA)).rounded())
                    : rawI
                branchCurrentByID[b.id] = scaledI
            }

            // 仅在本支路真实失电且标记为受掉电影响时清空易失状态；持久状态绝不清空
            if sameNet && !branchPowered && b.affectedByPowerLoss && !branches[idx].volatileState.isEmpty {
                branches[idx].volatileState.removeAll()
            }

            // MCU 欠压复位判定：未接入供电模型的 MCU 绝不自动声称欠压复位
            if b.kind == .mcuCore && sameNet {
                let prevClaim = branchResetClaimByID[b.id] ?? .none
                let belowBOR = !branchPowered || railV < b.brownOutThresholdMV
                let nextClaim: PowerDomainMCUResetClaim
                if !belowBOR {
                    nextClaim = .none
                } else if b.powerModelAttached {
                    nextClaim = .brownOutReset
                } else {
                    nextClaim = .notClaimedUnmodeledMCU
                }
                branchResetClaimByID[b.id] = nextClaim
                if nextClaim != prevClaim {
                    if nextClaim == .brownOutReset {
                        recordLog(.mcuBrownOutReset,
                                  netName: b.netName,
                                  summary: "已接入供电模型的 MCU「\(b.name)」轨压 \(railV) mV < BOR \(b.brownOutThresholdMV) mV，触发欠压复位")
                    } else if nextClaim == .notClaimedUnmodeledMCU {
                        recordLog(.mcuBrownOutNotClaimed,
                                  netName: b.netName,
                                  summary: "MCU「\(b.name)」未接入供电模型（轨压 \(railV) mV），不自动声称发生欠压复位")
                    }
                }
            }
        }
        motorCurrentMA = actualMotorTotal

        // 3. 记录过流 CC / OCP 与欠压状态变化日志
        if !wasOCPTripped && ocpTripped {
            recordLog(.overCurrentOCPTripped,
                      summary: "负载需求 \(totalDemandMA) mA 超过限流 \(config.currentLimitMA) mA，触发 OCP 过流保护锁存")
        }

        let nowInCC = (eval.mode == .cc)
        if nowInCC && !inCCMode {
            recordLog(.overCurrentCCEntered,
                      summary: "进入恒流限流 (CC)：需求 \(totalDemandMA) mA > 限流 \(config.currentLimitMA) mA，输出压降至 \(actualVoltageMV) mV")
        } else if !nowInCC && inCCMode && prevMode == .cc {
            recordLog(.overCurrentCCExited,
                      summary: "退出恒流限流 (CC)，当前模式 \(eval.mode.shortBadge)，输出 \(actualVoltageMV) mV / \(actualCurrentMA) mA")
        }
        inCCMode = nowInCC

        let uvThreshold = config.underVoltageThresholdMV
        let nowUV = config.outputEnabled && !ocpTripped && uvThreshold > 0 && actualVoltageMV < uvThreshold
        if nowUV && !underVoltageActive {
            underVoltageActive = true
            recordLog(.underVoltageEntered,
                      summary: "触发欠压记录：实际输出 \(actualVoltageMV) mV 低于阈值 \(uvThreshold) mV")
        } else if !nowUV && underVoltageActive {
            underVoltageActive = false
            recordLog(.underVoltageCleared,
                      summary: "欠压状态解除：当前输出 \(actualVoltageMV) mV（模式 \(eval.mode.shortBadge)）")
        }
    }

    private func effectiveMotorAppliedMV(railVoltageMV: Int,
                                         driverMode: TB6612ChannelMode,
                                         dutyPermille: Int) -> Int {
        guard railVoltageMV > 0 else { return 0 }
        let scaled = Int((Double(railVoltageMV) * Double(dutyPermille) / 1000.0).rounded())
        switch driverMode {
        case .cw: return scaled
        case .ccw: return -scaled
        case .brake, .stop, .standby: return 0
        }
    }

    private func recordLog(_ kind: PowerSupplyEventKind,
                           netName: String? = nil,
                           summary: String) {
        let entry = PowerSupplyLogEntry(
            id: nextLogID,
            virtualTimeNS: virtualTimeNS,
            netName: netName ?? config.boundNetName,
            kind: kind,
            setVoltageMV: config.setVoltageMV,
            commandedVoltageMV: commandedVoltageMV,
            actualVoltageMV: actualVoltageMV,
            currentLimitMA: config.currentLimitMA,
            actualCurrentMA: actualCurrentMA,
            mode: mode,
            summary: summary
        )
        nextLogID += 1
        logs.append(entry)
        if logs.count > maxLogEntries {
            logs.removeFirst(logs.count - maxLogEntries)
        }
    }
}
