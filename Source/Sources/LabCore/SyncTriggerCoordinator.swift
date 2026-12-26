import Foundation

// MARK: - v0.41.1 多仪器同步触发（基于 v0.39 统一虚拟时间）

/// 参与同步触发与同窗冻结的虚拟仪器类型。
public enum SyncInstrumentKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case oscilloscope = "oscilloscope"
    case logicAnalyzer = "logic_analyzer"
    case protocolDecoder = "protocol_decoder"
    case powerSupply = "power_supply"
    case multimeter = "multimeter"
    case busMonitor = "bus_monitor"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .oscilloscope: return "示波器"
        case .logicAnalyzer: return "逻辑分析仪"
        case .protocolDecoder: return "协议解码"
        case .powerSupply: return "虚拟电源"
        case .multimeter: return "数字万用表"
        case .busMonitor: return "总线事件流"
        }
    }
}

/// 同步触发源定义（基于统一虚拟时间线，跨仪器共享）。
public enum SyncTriggerSource: Codable, Equatable, Sendable {
    case analogThreshold(sourceID: String, instrument: SyncInstrumentKind)
    case digitalEdge(sourceID: String, instrument: SyncInstrumentKind)
    case protocolFrame(sourceID: String, protocolName: String)
    case powerEvent(netName: String, eventKind: PowerSupplyEventKind)
    case syncBusEvent(channel: String, kind: SyncEventKind)

    public var summary: String {
        switch self {
        case let .analogThreshold(sourceID, instrument):
            return "\(instrument.title) · \(sourceID) 模拟阈值"
        case let .digitalEdge(sourceID, instrument):
            return "\(instrument.title) · \(sourceID) 数字边沿"
        case let .protocolFrame(sourceID, protocolName):
            return "\(protocolName) · \(sourceID) 协议帧"
        case let .powerEvent(netName, eventKind):
            return "电源 \(netName) · \(eventKind.badge)"
        case let .syncBusEvent(channel, kind):
            return "总线 \(channel) · \(kind.rawValue)"
        }
    }
}

/// 同步触发条件定义。
public enum SyncTriggerCondition: Codable, Equatable, Sendable {
    case risingThreshold(Double)
    case fallingThreshold(Double)
    case risingEdge
    case fallingEdge
    case eitherEdge
    case frameID(UInt32)
    case payloadPrefixHex(String)
    case exactEventMatch

    public var summary: String {
        switch self {
        case let .risingThreshold(v): return String(format: "上穿 %.4g", v)
        case let .fallingThreshold(v): return String(format: "下穿 %.4g", v)
        case .risingEdge: return "上升沿"
        case .fallingEdge: return "下降沿"
        case .eitherEdge: return "双边沿"
        case let .frameID(id): return String(format: "ID=0x%X", id)
        case let .payloadPrefixHex(hex): return "载荷前缀 \(hex.uppercased())"
        case .exactEventMatch: return "事件匹配"
        }
    }
}

/// 同步触发结束策略。
public enum SyncTriggerEndPolicy: String, CaseIterable, Codable, Identifiable, Sendable {
    /// 单次触发后采集完后触发长度即冻结所有仪器，忽略后续触发直至重新武装。
    case freezeSingle = "freeze_single"
    /// 触发并冻结完成后写入历史并自动重装，支持受抑止时间保护的重复触发。
    case rearmAuto = "rearm_auto"
    /// 记录主触发事件后保持运行，由用户手动冻结或取消。
    case manualStop = "manual_stop"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .freezeSingle: return "单次冻结"
        case .rearmAuto: return "自动重装"
        case .manualStop: return "手动停止"
        }
    }
}

/// 多仪器同步触发配置（锚定 v0.39 `RenodeSyncConfiguration` 统一时间参数）。
public struct SyncTriggerConfiguration: Codable, Equatable, Sendable {
    public var source: SyncTriggerSource
    public var condition: SyncTriggerCondition
    /// 冻结时间窗总长度（ns）。
    public var windowDurationNS: UInt64
    /// 预触发长度（ns），必须 <= `windowDurationNS`。
    public var preTriggerNS: UInt64
    /// 结束策略。
    public var endPolicy: SyncTriggerEndPolicy
    /// 重复触发最小间隔（ns，仅 `.rearmAuto` 生效）。
    public var holdoffNS: UInt64
    /// 可选未触发超时时长（ns）；超过后转入 `.timedOut` 态并可恢复重装。
    public var timeoutNS: UInt64?
    /// v0.39 统一虚拟时间同步配置。
    public var syncConfig: RenodeSyncConfiguration

    public init(
        source: SyncTriggerSource,
        condition: SyncTriggerCondition,
        windowDurationNS: UInt64 = 20_000_000,
        preTriggerNS: UInt64 = 5_000_000,
        endPolicy: SyncTriggerEndPolicy = .freezeSingle,
        holdoffNS: UInt64 = 0,
        timeoutNS: UInt64? = nil,
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration()
    ) {
        self.source = source
        self.condition = condition
        self.windowDurationNS = windowDurationNS
        self.preTriggerNS = preTriggerNS
        self.endPolicy = endPolicy
        self.holdoffNS = holdoffNS
        self.timeoutNS = timeoutNS
        self.syncConfig = syncConfig
    }

    public var postTriggerNS: UInt64 {
        windowDurationNS >= preTriggerNS ? (windowDurationNS - preTriggerNS) : 0
    }

    public func checked() throws -> SyncTriggerConfiguration {
        guard windowDurationNS > 0 else {
            throw LabFailure("同步触发时间窗长度必须大于 0 ns。")
        }
        guard preTriggerNS <= windowDurationNS else {
            throw LabFailure("预触发长度 (\(preTriggerNS) ns) 不能大于时间窗总长度 (\(windowDurationNS) ns)。")
        }
        if let timeoutNS, timeoutNS == 0 {
            throw LabFailure("同步触发超时长度必须大于 0 ns。")
        }
        return self
    }
}

/// 单个注册采样源的分辨率与采样偏移元数据。
public struct SyncRegisteredSource: Identifiable, Codable, Equatable, Sendable {
    public var id: String { sourceID }
    public let sourceID: String
    public let instrument: SyncInstrumentKind
    public let label: String
    /// 该采样源的时间分辨率（ns），用于计算跨采样源时间分辨率预算。
    public let resolutionNS: UInt64
    /// 该采样源相对于统一虚拟时钟的固定采样偏移（ns，可为正负）。
    public let samplingOffsetNS: Int64

    public init(
        sourceID: String,
        instrument: SyncInstrumentKind,
        label: String,
        resolutionNS: UInt64,
        samplingOffsetNS: Int64 = 0
    ) {
        self.sourceID = sourceID
        self.instrument = instrument
        self.label = label
        self.resolutionNS = max(1, resolutionNS)
        self.samplingOffsetNS = samplingOffsetNS
    }
}

/// 统一时间线上的单条仪器观测载荷。
public enum SyncInstrumentSampleValue: Codable, Equatable, Sendable {
    case analog(value: Double, unit: String)
    case digital(level: Int32)
    case protocolFrame(protocolName: String, frameID: UInt32?, summary: String, payloadHex: String)
    case powerEvent(netName: String, kind: PowerSupplyEventKind, voltageMV: Int, currentMA: Int, summary: String)
    case controlAction(action: String, detail: String)
    case syncEvent(NormalizedSyncEvent)

    public var summaryText: String {
        switch self {
        case let .analog(value, unit):
            return String(format: "%.4g %@", value, unit)
        case let .digital(level):
            return level == 0 ? "LOW (0)" : "HIGH (1)"
        case let .protocolFrame(protocolName, frameID, summary, _):
            if let frameID {
                return "\(protocolName) " + String(format: "0x%X", frameID) + " · \(summary)"
            }
            return "\(protocolName) · \(summary)"
        case let .powerEvent(netName, kind, voltageMV, currentMA, summary):
            return "[\(netName) \(kind.badge)] \(voltageMV) mV / \(currentMA) mA · \(summary)"
        case let .controlAction(action, detail):
            return "\(action): \(detail)"
        case let .syncEvent(ev):
            return "\(ev.channel) \(ev.kind.rawValue) \(ev.payloadHex)"
        }
    }
}

/// 统一虚拟时间线上的观测事件条目。
public struct SyncUnifiedObservation: Identifiable, Codable, Equatable, Sendable {
    /// 全局单调递增事件 ID（可作为 `masterTriggerEventID` 持久化保存）。
    public let id: UInt64
    /// 经采样偏移补偿并量化至统一虚拟时间轴的时间戳（ns）。
    public let virtualTimeNS: UInt64
    /// 源仪器原始采样时刻（ns，未扣除 `samplingOffsetNS`）。
    public let rawSourceTimeNS: UInt64
    /// 源仪器采样偏移（ns，`rawSourceTimeNS - virtualTimeNS`）。
    public let samplingOffsetNS: Int64
    /// 源仪器时间分辨率（ns）。
    public let resolutionNS: UInt64
    public let instrument: SyncInstrumentKind
    public let sourceID: String
    public let label: String
    public let value: SyncInstrumentSampleValue

    public init(
        id: UInt64,
        virtualTimeNS: UInt64,
        rawSourceTimeNS: UInt64,
        samplingOffsetNS: Int64,
        resolutionNS: UInt64,
        instrument: SyncInstrumentKind,
        sourceID: String,
        label: String,
        value: SyncInstrumentSampleValue
    ) {
        self.id = id
        self.virtualTimeNS = virtualTimeNS
        self.rawSourceTimeNS = rawSourceTimeNS
        self.samplingOffsetNS = samplingOffsetNS
        self.resolutionNS = max(1, resolutionNS)
        self.instrument = instrument
        self.sourceID = sourceID
        self.label = label
        self.value = value
    }
}

/// 采集协调器运行状态。
public enum SyncCoordinatorState: String, Codable, Equatable, Sendable {
    case idle = "idle"
    case armed = "armed"
    case triggered = "triggered"
    case frozen = "frozen"
    case timedOut = "timed_out"
    case cancelled = "cancelled"

    public var title: String {
        switch self {
        case .idle: return "待机"
        case .armed: return "等待触发"
        case .triggered: return "已触发采集"
        case .frozen: return "已冻结"
        case .timedOut: return "未触发超时"
        case .cancelled: return "已手动取消"
        }
    }
}

/// 冻结窗口内单路采样源的对齐摘要与偏移记录。
public struct SyncChannelCaptureSummary: Identifiable, Codable, Equatable, Sendable {
    public var id: String { sourceID }
    public let sourceID: String
    public let instrument: SyncInstrumentKind
    public let label: String
    public let resolutionNS: UInt64
    public let samplingOffsetNS: Int64
    public let windowStartNS: UInt64
    public let windowEndNS: UInt64
    public let sampleCount: Int
    public let firstEventTimeNS: UInt64?
    public let lastEventTimeNS: UInt64?
    /// 该采样源在统一时间网格上的最大量化/对齐残差（ns）。
    public let maxAlignmentResidualNS: UInt64
    /// 是否满足总时间分辨率预算。
    public let withinResolutionBudget: Bool

    public init(
        sourceID: String,
        instrument: SyncInstrumentKind,
        label: String,
        resolutionNS: UInt64,
        samplingOffsetNS: Int64,
        windowStartNS: UInt64,
        windowEndNS: UInt64,
        sampleCount: Int,
        firstEventTimeNS: UInt64?,
        lastEventTimeNS: UInt64?,
        maxAlignmentResidualNS: UInt64,
        withinResolutionBudget: Bool
    ) {
        self.sourceID = sourceID
        self.instrument = instrument
        self.label = label
        self.resolutionNS = resolutionNS
        self.samplingOffsetNS = samplingOffsetNS
        self.windowStartNS = windowStartNS
        self.windowEndNS = windowEndNS
        self.sampleCount = sampleCount
        self.firstEventTimeNS = firstEventTimeNS
        self.lastEventTimeNS = lastEventTimeNS
        self.maxAlignmentResidualNS = maxAlignmentResidualNS
        self.withinResolutionBudget = withinResolutionBudget
    }
}

/// 多仪器同步触发冻结快照：保证所有仪器共享完全相同的 `[windowStartNS, windowEndNS]` 时间窗，
/// 并持久化保存主触发事件 ID、各路采样偏移与跨采样源时间分辨率预算。
public struct SyncTriggerFrozenCapture: Identifiable, Codable, Equatable, Sendable {
    public let id: UInt64
    /// 主触发事件 ID（唯一标识触发冻结的统一时间线事件）。
    public let masterTriggerEventID: UInt64
    /// 主触发事件统一虚拟时刻（ns）。
    public let masterTriggerTimeNS: UInt64
    public let triggerSource: SyncTriggerSource
    public let triggerCondition: SyncTriggerCondition
    public let triggerSummary: String
    /// 各仪器共享的冻结时间窗起点（ns）。
    public let windowStartNS: UInt64
    /// 各仪器共享的冻结时间窗终点（ns）。
    public let windowEndNS: UInt64
    public let preTriggerNS: UInt64
    public let postTriggerNS: UInt64
    public let endPolicy: SyncTriggerEndPolicy
    /// 报告的跨采样源时间分辨率预算（ns）：取参与冻结的所有采样源分辨率上界（`max(resolutionNS)`）。
    public let timeResolutionBudgetNS: UInt64
    /// 本次冻结中各采样源实测最大跨源对齐残差（ns）。
    public let maxCrossSourceAlignmentErrorNS: UInt64
    /// 跨采样源对齐误差是否严格不超过报告的时间分辨率预算。
    public let alignmentWithinBudget: Bool
    /// 各路采样偏移映射（`sourceID -> samplingOffsetNS`）。
    public let channelOffsets: [String: Int64]
    /// 各路通道冻结摘要。
    public let channels: [SyncChannelCaptureSummary]
    /// 冻结时间窗内全部跨仪器观测事件（按 `(virtualTimeNS, id)` 升序排列）。
    public let observations: [SyncUnifiedObservation]

    public init(
        id: UInt64,
        masterTriggerEventID: UInt64,
        masterTriggerTimeNS: UInt64,
        triggerSource: SyncTriggerSource,
        triggerCondition: SyncTriggerCondition,
        triggerSummary: String,
        windowStartNS: UInt64,
        windowEndNS: UInt64,
        preTriggerNS: UInt64,
        postTriggerNS: UInt64,
        endPolicy: SyncTriggerEndPolicy,
        timeResolutionBudgetNS: UInt64,
        maxCrossSourceAlignmentErrorNS: UInt64,
        alignmentWithinBudget: Bool,
        channelOffsets: [String: Int64],
        channels: [SyncChannelCaptureSummary],
        observations: [SyncUnifiedObservation]
    ) {
        self.id = id
        self.masterTriggerEventID = masterTriggerEventID
        self.masterTriggerTimeNS = masterTriggerTimeNS
        self.triggerSource = triggerSource
        self.triggerCondition = triggerCondition
        self.triggerSummary = triggerSummary
        self.windowStartNS = windowStartNS
        self.windowEndNS = windowEndNS
        self.preTriggerNS = preTriggerNS
        self.postTriggerNS = postTriggerNS
        self.endPolicy = endPolicy
        self.timeResolutionBudgetNS = timeResolutionBudgetNS
        self.maxCrossSourceAlignmentErrorNS = maxCrossSourceAlignmentErrorNS
        self.alignmentWithinBudget = alignmentWithinBudget
        self.channelOffsets = channelOffsets
        self.channels = channels
        self.observations = observations
    }

    /// 返回指定仪器视图在冻结窗内的事件序列。
    public func observations(for instrument: SyncInstrumentKind) -> [SyncUnifiedObservation] {
        observations.filter { $0.instrument == instrument }
    }

    /// 返回指定采样源在冻结窗内的事件序列。
    public func observations(forSource sourceID: String) -> [SyncUnifiedObservation] {
        observations.filter { $0.sourceID == sourceID }
    }

    /// 按统一时间线返回任意两个观测事件之间的相对时间差（`b.virtualTimeNS - a.virtualTimeNS`）。
    public func relativeDeltaNS(from firstEventID: UInt64, to secondEventID: UInt64) -> Int64? {
        guard let a = observations.first(where: { $0.id == firstEventID }),
              let b = observations.first(where: { $0.id == secondEventID }) else { return nil }
        return Int64(b.virtualTimeNS) - Int64(a.virtualTimeNS)
    }

    /// 计算两个采样源首个命中事件之间的跨源对齐误差（与真实时间差 `expectedTrueDeltaNS` 对比）。
    public func crossSourceAlignmentErrorNS(
        fromEventID aID: UInt64,
        toEventID bID: UInt64,
        expectedTrueDeltaNS: Int64
    ) -> UInt64? {
        guard let observedDelta = relativeDeltaNS(from: aID, to: bID) else { return nil }
        return UInt64(abs(observedDelta - expectedTrueDeltaNS))
    }

    /// 将一个底层 `TraceFrame` 裁剪/冻结至与本次同步触发完全一致的时间窗并写入主触发时刻。
    public func sliceTraceFrame(_ frame: TraceFrame) -> TraceFrame {
        let start = Int64(windowStartNS)
        let end = Int64(windowEndNS)
        var initial = frame.initial
        // 根据原始帧在 windowStartNS 时刻的状态重建窗口初值
        for event in frame.events where event.time <= start {
            if event.source >= 0 && event.source < initial.count {
                initial[event.source] = event.value
            }
        }
        let windowedEvents = frame.events.filter { $0.time >= start && $0.time <= end }
        return TraceFrame(
            state: .complete,
            start: start,
            end: max(start + 1, end),
            trigger: Int64(masterTriggerTimeNS),
            overwritten: frame.overwritten,
            availableFrom: max(frame.availableFrom, start),
            omitted: frame.omitted,
            initial: initial,
            events: windowedEvents
        )
    }
}

/// 多仪器同步采集协调对象：
/// - 统一管理触发源、触发条件、预触发长度和结束策略；
/// - 维护跨仪器带偏移补偿的统一时间线滚动缓冲；
/// - 在满足触发并完成采集窗后原子冻结所有仪器到同一 `[windowStartNS, windowEndNS]`；
/// - 完整支持未触发超时、重复触发（`.rearmAuto`）与手动取消后的清洁恢复。
public final class SyncCaptureCoordinator: @unchecked Sendable {
    public private(set) var configuration: SyncTriggerConfiguration
    public private(set) var state: SyncCoordinatorState = .idle
    public private(set) var registeredSources: [String: SyncRegisteredSource] = [:]
    public private(set) var armedAtNS: UInt64 = 0
    public private(set) var currentVirtualTimeNS: UInt64 = 0
    public private(set) var activeTriggerEventID: UInt64?
    public private(set) var activeTriggerTimeNS: UInt64?
    public private(set) var activeTriggerSummary: String?
    public private(set) var latestFrozen: SyncTriggerFrozenCapture?
    public private(set) var frozenHistory: [SyncTriggerFrozenCapture] = []
    public private(set) var lastCompletedTriggerTimeNS: UInt64?
    public private(set) var cancelledCount: Int = 0
    public private(set) var timeoutCount: Int = 0

    private var rollingBuffer: [SyncUnifiedObservation] = []
    private var lastAnalogBySource: [String: Double] = [:]
    private var lastDigitalBySource: [String: Int32] = [:]
    private var nextEventID: UInt64 = 1
    private var nextCaptureID: UInt64 = 1
    private let maxBufferedEvents: Int
    private let maxFrozenHistory: Int

    public init(
        configuration: SyncTriggerConfiguration,
        maxBufferedEvents: Int = 8_192,
        maxFrozenHistory: Int = 32
    ) {
        self.configuration = configuration
        self.maxBufferedEvents = max(64, maxBufferedEvents)
        self.maxFrozenHistory = max(1, maxFrozenHistory)
    }

    /// 注册一个参与同步触发和同窗冻结的采样源，声明其时间分辨率与采样偏移。
    public func registerSource(
        sourceID: String,
        instrument: SyncInstrumentKind,
        label: String,
        resolutionNS: UInt64,
        samplingOffsetNS: Int64 = 0
    ) {
        registeredSources[sourceID] = SyncRegisteredSource(
            sourceID: sourceID,
            instrument: instrument,
            label: label,
            resolutionNS: resolutionNS,
            samplingOffsetNS: samplingOffsetNS
        )
    }

    /// 武装（或从冻结/超时/取消态恢复重新武装）同步触发协调器。
    public func arm(
        atVirtualTimeNS nowNS: UInt64? = nil,
        configuration newConfig: SyncTriggerConfiguration? = nil
    ) throws {
        let candidate = try (newConfig ?? configuration).checked()
        configuration = candidate
        if let nowNS {
            currentVirtualTimeNS = max(currentVirtualTimeNS, nowNS)
        }
        armedAtNS = currentVirtualTimeNS
        activeTriggerEventID = nil
        activeTriggerTimeNS = nil
        activeTriggerSummary = nil
        state = .armed
    }

    /// 手动取消当前等待或进行中的同步触发；保留已有历史冻结快照，且可随时调用 `arm` 恢复。
    public func cancel() {
        guard state == .armed || state == .triggered else { return }
        activeTriggerEventID = nil
        activeTriggerTimeNS = nil
        activeTriggerSummary = nil
        state = .cancelled
        cancelledCount += 1
    }

    /// 复位协调器至待机态（清空滚动缓冲，可选清空历史）。
    public func reset(clearHistory: Bool = false) {
        state = .idle
        activeTriggerEventID = nil
        activeTriggerTimeNS = nil
        activeTriggerSummary = nil
        rollingBuffer.removeAll(keepingCapacity: true)
        lastAnalogBySource.removeAll(keepingCapacity: true)
        lastDigitalBySource.removeAll(keepingCapacity: true)
        if clearHistory {
            latestFrozen = nil
            frozenHistory.removeAll(keepingCapacity: true)
            lastCompletedTriggerTimeNS = nil
        }
    }

    /// 推进统一虚拟时间，用于检查未触发超时或完成已触发窗口的后触发段冻结。
    @discardableResult
    public func advanceTime(toVirtualTimeNS targetNS: UInt64) -> SyncTriggerFrozenCapture? {
        guard targetNS >= currentVirtualTimeNS else { return nil }
        currentVirtualTimeNS = targetNS

        if state == .armed, let timeout = configuration.timeoutNS,
           currentVirtualTimeNS >= armedAtNS &+ timeout {
            state = .timedOut
            timeoutCount += 1
            return nil
        }

        if state == .triggered,
           configuration.endPolicy != .manualStop,
           let trigTime = activeTriggerTimeNS,
           currentVirtualTimeNS >= trigTime &+ configuration.postTriggerNS {
            return finalizeFreeze()
        }
        return nil
    }

    /// 在 `.manualStop` 模式或用户主动要求时，立即以当前时间或已触发窗口冻结所有仪器。
    @discardableResult
    public func freezeNow() -> SyncTriggerFrozenCapture? {
        guard state == .triggered, activeTriggerEventID != nil, activeTriggerTimeNS != nil else { return nil }
        return finalizeFreeze()
    }

    /// 注入一条来自某采样源的观测数据（输入为该采样源的原始采样时间戳 `rawSourceTimeNS`），
    /// 协调器自动扣除该源的 `samplingOffsetNS` 并对齐到统一虚拟时间线。
    @discardableResult
    public func ingest(
        sourceID: String,
        instrument: SyncInstrumentKind? = nil,
        label: String? = nil,
        rawSourceTimeNS: UInt64,
        value: SyncInstrumentSampleValue
    ) -> SyncUnifiedObservation {
        let meta = registeredSources[sourceID]
        let resolvedInstrument = instrument ?? meta?.instrument ?? .busMonitor
        let resolvedLabel = label ?? meta?.label ?? sourceID
        let resolutionNS = meta?.resolutionNS ?? 1
        let offsetNS = meta?.samplingOffsetNS ?? 0

        if meta == nil {
            registerSource(
                sourceID: sourceID,
                instrument: resolvedInstrument,
                label: resolvedLabel,
                resolutionNS: resolutionNS,
                samplingOffsetNS: offsetNS
            )
        }

        // 将原始采样时刻减去固定偏移，归算回统一虚拟时间线，再按自身分辨率网格量化
        let compensated = Int64(rawSourceTimeNS) - offsetNS
        let unifiedTimeNS = UInt64(max(0, compensated))
        currentVirtualTimeNS = max(currentVirtualTimeNS, unifiedTimeNS)

        let eventID = nextEventID
        nextEventID &+= 1

        let obs = SyncUnifiedObservation(
            id: eventID,
            virtualTimeNS: unifiedTimeNS,
            rawSourceTimeNS: rawSourceTimeNS,
            samplingOffsetNS: offsetNS,
            resolutionNS: resolutionNS,
            instrument: resolvedInstrument,
            sourceID: sourceID,
            label: resolvedLabel,
            value: value
        )

        let prevAnalog = lastAnalogBySource[sourceID]
        let prevDigital = lastDigitalBySource[sourceID]
        switch value {
        case let .analog(v, _): lastAnalogBySource[sourceID] = v
        case let .digital(level): lastDigitalBySource[sourceID] = level
        default: break
        }

        // 已处于单次冻结、待机、超时或取消状态时，不再修改当前冻结窗口，也不触发新捕获
        if state == .armed || state == .triggered {
            rollingBuffer.append(obs)
            pruneRollingBufferIfNeeded()

            if state == .armed {
                if let timeout = configuration.timeoutNS, unifiedTimeNS >= armedAtNS &+ timeout {
                    state = .timedOut
                    timeoutCount += 1
                } else if matchesTrigger(obs, prevAnalog: prevAnalog, prevDigital: prevDigital) {
                    let holdoffOK: Bool
                    if let lastTrig = lastCompletedTriggerTimeNS, configuration.holdoffNS > 0 {
                        holdoffOK = unifiedTimeNS >= lastTrig &+ configuration.holdoffNS
                    } else {
                        holdoffOK = true
                    }
                    if holdoffOK {
                        activeTriggerEventID = obs.id
                        activeTriggerTimeNS = obs.virtualTimeNS
                        activeTriggerSummary = "\(obs.label) · \(obs.value.summaryText)"
                        state = .triggered
                        if configuration.endPolicy != .manualStop && configuration.postTriggerNS == 0 {
                            _ = finalizeFreeze()
                        }
                    }
                }
            } else if state == .triggered,
                      configuration.endPolicy != .manualStop,
                      let trigTime = activeTriggerTimeNS,
                      unifiedTimeNS >= trigTime &+ configuration.postTriggerNS {
                _ = finalizeFreeze()
            }
        }

        return obs
    }

    // MARK: - 便捷注入接口

    @discardableResult
    public func recordAnalog(
        sourceID: String,
        instrument: SyncInstrumentKind = .oscilloscope,
        rawSourceTimeNS: UInt64,
        value: Double,
        unit: String
    ) -> SyncUnifiedObservation {
        ingest(sourceID: sourceID, instrument: instrument, rawSourceTimeNS: rawSourceTimeNS, value: .analog(value: value, unit: unit))
    }

    @discardableResult
    public func recordDigital(
        sourceID: String,
        instrument: SyncInstrumentKind = .logicAnalyzer,
        rawSourceTimeNS: UInt64,
        level: Int32
    ) -> SyncUnifiedObservation {
        ingest(sourceID: sourceID, instrument: instrument, rawSourceTimeNS: rawSourceTimeNS, value: .digital(level: level))
    }

    @discardableResult
    public func recordProtocolFrame(
        sourceID: String,
        protocolName: String,
        rawSourceTimeNS: UInt64,
        frameID: UInt32?,
        summary: String,
        payloadHex: String
    ) -> SyncUnifiedObservation {
        ingest(
            sourceID: sourceID,
            instrument: .protocolDecoder,
            rawSourceTimeNS: rawSourceTimeNS,
            value: .protocolFrame(protocolName: protocolName, frameID: frameID, summary: summary, payloadHex: payloadHex.uppercased())
        )
    }

    @discardableResult
    public func recordPowerEvent(
        sourceID: String,
        entry: PowerSupplyLogEntry,
        rawSourceTimeNS: UInt64? = nil
    ) -> SyncUnifiedObservation {
        let metaOffset = registeredSources[sourceID]?.samplingOffsetNS ?? 0
        let rawTime = rawSourceTimeNS ?? UInt64(max(0, Int64(entry.virtualTimeNS) + metaOffset))
        return ingest(
            sourceID: sourceID,
            instrument: .powerSupply,
            rawSourceTimeNS: rawTime,
            value: .powerEvent(
                netName: entry.netName,
                kind: entry.kind,
                voltageMV: entry.actualVoltageMV,
                currentMA: entry.actualCurrentMA,
                summary: entry.summary
            )
        )
    }

    @discardableResult
    public func recordControlAction(
        sourceID: String,
        rawSourceTimeNS: UInt64,
        action: String,
        detail: String
    ) -> SyncUnifiedObservation {
        ingest(
            sourceID: sourceID,
            instrument: .logicAnalyzer,
            rawSourceTimeNS: rawSourceTimeNS,
            value: .controlAction(action: action, detail: detail)
        )
    }

    @discardableResult
    public func recordSyncEvent(
        sourceID: String,
        event: NormalizedSyncEvent,
        rawSourceTimeNS: UInt64? = nil
    ) -> SyncUnifiedObservation {
        let metaOffset = registeredSources[sourceID]?.samplingOffsetNS ?? 0
        let rawTime = rawSourceTimeNS ?? UInt64(max(0, Int64(event.virtualTimeNS) + metaOffset))
        return ingest(
            sourceID: sourceID,
            instrument: .busMonitor,
            rawSourceTimeNS: rawTime,
            value: .syncEvent(event)
        )
    }

    // MARK: - 内部匹配与同窗冻结

    private func matchesTrigger(
        _ obs: SyncUnifiedObservation,
        prevAnalog: Double?,
        prevDigital: Int32?
    ) -> Bool {
        switch (configuration.source, configuration.condition) {
        case let (.analogThreshold(src, inst), .risingThreshold(threshold)):
            guard obs.sourceID == src, obs.instrument == inst,
                  case let .analog(val, _) = obs.value else { return false }
            if let prev = prevAnalog {
                return prev < threshold && val >= threshold
            }
            return val >= threshold

        case let (.analogThreshold(src, inst), .fallingThreshold(threshold)):
            guard obs.sourceID == src, obs.instrument == inst,
                  case let .analog(val, _) = obs.value else { return false }
            if let prev = prevAnalog {
                return prev > threshold && val <= threshold
            }
            return val <= threshold

        case let (.digitalEdge(src, inst), .risingEdge):
            guard obs.sourceID == src, obs.instrument == inst,
                  case let .digital(level) = obs.value else { return false }
            return (prevDigital ?? 0) == 0 && level != 0

        case let (.digitalEdge(src, inst), .fallingEdge):
            guard obs.sourceID == src, obs.instrument == inst,
                  case let .digital(level) = obs.value else { return false }
            return (prevDigital ?? 1) != 0 && level == 0

        case let (.digitalEdge(src, inst), .eitherEdge):
            guard obs.sourceID == src, obs.instrument == inst,
                  case let .digital(level) = obs.value,
                  let prev = prevDigital else { return false }
            return prev != level

        case let (.protocolFrame(src, proto), .frameID(expectedID)):
            guard obs.sourceID == src,
                  case let .protocolFrame(pName, frameID, _, _) = obs.value else { return false }
            return pName == proto && frameID == expectedID

        case let (.protocolFrame(src, proto), .payloadPrefixHex(prefix)):
            guard obs.sourceID == src,
                  case let .protocolFrame(pName, _, _, payloadHex) = obs.value else { return false }
            return pName == proto && payloadHex.hasPrefix(prefix.uppercased())

        case let (.powerEvent(netName, expectedKind), .exactEventMatch):
            guard case let .powerEvent(net, kind, _, _, _) = obs.value else { return false }
            return net == netName && kind == expectedKind

        case let (.syncBusEvent(channel, expectedKind), .exactEventMatch):
            guard case let .syncEvent(ev) = obs.value else { return false }
            return ev.channel == channel && ev.kind == expectedKind

        default:
            return false
        }
    }

    private func finalizeFreeze() -> SyncTriggerFrozenCapture {
        let trigID = activeTriggerEventID ?? 0
        let trigTime = activeTriggerTimeNS ?? currentVirtualTimeNS
        let winStart = trigTime >= configuration.preTriggerNS ? (trigTime - configuration.preTriggerNS) : 0
        let winEnd = trigTime &+ configuration.postTriggerNS

        let windowed = rollingBuffer
            .filter { $0.virtualTimeNS >= winStart && $0.virtualTimeNS <= winEnd }
            .sorted { lhs, rhs in
                if lhs.virtualTimeNS != rhs.virtualTimeNS { return lhs.virtualTimeNS < rhs.virtualTimeNS }
                return lhs.id < rhs.id
            }

        let sortedSources = registeredSources.values.sorted { $0.sourceID < $1.sourceID }
        // 报告的跨采样源时间分辨率预算 = 参与冻结的各采样源最大分辨率（至少 1 ns）
        let resolutionBudgetNS = max(1, sortedSources.map(\.resolutionNS).max() ?? 1)

        var offsets: [String: Int64] = [:]
        var summaries: [SyncChannelCaptureSummary] = []
        var maxResidual: UInt64 = 0

        for src in sortedSources {
            offsets[src.sourceID] = src.samplingOffsetNS
            let srcObs = windowed.filter { $0.sourceID == src.sourceID }
            // 计算每条样本在补偿固定偏移后与自身分辨率网格之间的量化残差（理论上界 <= resolutionNS / 2）
            let residual: UInt64 = srcObs.map { item -> UInt64 in
                let expectedComp = UInt64(max(0, Int64(item.rawSourceTimeNS) - src.samplingOffsetNS))
                let diff = item.virtualTimeNS >= expectedComp
                    ? (item.virtualTimeNS - expectedComp)
                    : (expectedComp - item.virtualTimeNS)
                let gridMod = src.resolutionNS > 1 ? (item.virtualTimeNS % src.resolutionNS) : 0
                let halfGrid = min(gridMod, src.resolutionNS - gridMod)
                return max(diff, halfGrid)
            }.max() ?? 0
            if residual > maxResidual { maxResidual = residual }

            summaries.append(SyncChannelCaptureSummary(
                sourceID: src.sourceID,
                instrument: src.instrument,
                label: src.label,
                resolutionNS: src.resolutionNS,
                samplingOffsetNS: src.samplingOffsetNS,
                windowStartNS: winStart,
                windowEndNS: winEnd,
                sampleCount: srcObs.count,
                firstEventTimeNS: srcObs.first?.virtualTimeNS,
                lastEventTimeNS: srcObs.last?.virtualTimeNS,
                maxAlignmentResidualNS: residual,
                withinResolutionBudget: residual <= resolutionBudgetNS
            ))
        }

        let capture = SyncTriggerFrozenCapture(
            id: nextCaptureID,
            masterTriggerEventID: trigID,
            masterTriggerTimeNS: trigTime,
            triggerSource: configuration.source,
            triggerCondition: configuration.condition,
            triggerSummary: activeTriggerSummary ?? configuration.source.summary,
            windowStartNS: winStart,
            windowEndNS: winEnd,
            preTriggerNS: configuration.preTriggerNS,
            postTriggerNS: configuration.postTriggerNS,
            endPolicy: configuration.endPolicy,
            timeResolutionBudgetNS: resolutionBudgetNS,
            maxCrossSourceAlignmentErrorNS: maxResidual,
            alignmentWithinBudget: maxResidual <= resolutionBudgetNS,
            channelOffsets: offsets,
            channels: summaries,
            observations: windowed
        )
        nextCaptureID &+= 1
        latestFrozen = capture
        frozenHistory.insert(capture, at: 0)
        if frozenHistory.count > maxFrozenHistory {
            frozenHistory.removeLast(frozenHistory.count - maxFrozenHistory)
        }
        lastCompletedTriggerTimeNS = trigTime
        activeTriggerEventID = nil
        activeTriggerTimeNS = nil
        activeTriggerSummary = nil

        switch configuration.endPolicy {
        case .freezeSingle, .manualStop:
            state = .frozen
        case .rearmAuto:
            state = .armed
            armedAtNS = currentVirtualTimeNS
        }

        return capture
    }

    private func pruneRollingBufferIfNeeded() {
        if rollingBuffer.count > maxBufferedEvents {
            rollingBuffer.removeFirst(rollingBuffer.count - maxBufferedEvents)
        }
    }
}

// MARK: - 电机堵转多视图同步触发标准验收场景（电流变化 → 控制动作 → CAN 报警）

/// 电机堵转多仪器同步触发验收结果。
public struct SyncMotorStallAcceptanceResult: Equatable, Sendable {
    public let capture: SyncTriggerFrozenCapture
    public let stallCurrentEventID: UInt64
    public let controlActionEventID: UInt64
    public let canAlarmEventID: UInt64
    public let decodedCANAlarm: DecodedCANFrame
    public let powerSupplyState: VirtualPowerSupplyState
    /// 实测「电流变化 -> 控制动作」对齐误差（ns）。
    public let currentToControlAlignmentErrorNS: UInt64
    /// 实测「控制动作 -> CAN 报警」对齐误差（ns）。
    public let controlToCANAlignmentErrorNS: UInt64

    public var relativeOrderValid: Bool {
        guard let d1 = capture.relativeDeltaNS(from: stallCurrentEventID, to: controlActionEventID),
              let d2 = capture.relativeDeltaNS(from: controlActionEventID, to: canAlarmEventID) else {
            return false
        }
        return d1 > 0 && d2 > 0
    }

    public var allAlignmentWithinBudget: Bool {
        capture.alignmentWithinBudget
            && currentToControlAlignmentErrorNS <= capture.timeResolutionBudgetNS
            && controlToCANAlignmentErrorNS <= capture.timeResolutionBudgetNS
    }
}

/// 端到端构造「电机堵转 → 电流跃升触发 → TB6612 控制动作 → CAN 报警帧」多仪器同步触发场景。
/// 真实复用 `VirtualPowerSupplyEngine`、`DCMotorConfiguration`、`TraceProtocolSampleGenerator`、
/// `TraceDecoder.canFromLine` 与 `MultiMCUSyncTimeEngine`。
public enum SyncMotorStallScenario {
    public static let scopeCurrentSourceID = "scope.pa4.motor_current"
    public static let logicControlSourceID = "logic.tb6612.control"
    public static let canAlarmSourceID = "decode.can1.alarm"
    public static let powerRailSourceID = "psu.vm_rail"
    public static let syncBusSourceID = "bus.can1.sync"

    public static func run(
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration(globalQuantumUS: 500, serialExecution: true, randomSeed: 42),
        currentThresholdMA: Double = 1_200.0,
        controlLatencyNS: UInt64 = 350_000,
        canAlarmLatencyNS: UInt64 = 800_000
    ) throws -> SyncMotorStallAcceptanceResult {
        // 1. 构建虚拟电源与直流电机负载（12V / 1800 mA CC 限流，不直接关断以便观察限流电流跃升）
        var psuConfig = DCPowerSupplyConfiguration(
            setVoltageMV: 12_000,
            currentLimitMA: 1_800,
            outputEnabled: true,
            ocpEnabled: false,
            benchLoadMA: 0,
            rampRateMVPerMS: 0,
            underVoltageThresholdMV: 9_000,
            recoveryPolicy: .immediate,
            boundNetName: "VM_RAIL"
        )
        psuConfig = try psuConfig.checked()
        let psu = VirtualPowerSupplyEngine(config: psuConfig)
        let motorBranch = PowerDomainBranch(
            id: "motor_a",
            name: "直流电机 A",
            netName: "VM_RAIL",
            kind: .motorDriver,
            connected: true,
            affectedByPowerLoss: true,
            motorConfig: DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA),
            motorDriverMode: .cw,
            motorDutyPermille: 1_000
        )
        psu.attachBranch(motorBranch)

        // 2. 配置多仪器同步触发协调器（包含不同分辨率与固定采样偏移的 5 路采样源）
        let triggerCfg = SyncTriggerConfiguration(
            source: .analogThreshold(sourceID: scopeCurrentSourceID, instrument: .oscilloscope),
            condition: .risingThreshold(currentThresholdMA),
            windowDurationNS: 10_000_000, // 10 ms 共享冻结窗
            preTriggerNS: 3_000_000,      // 3 ms 预触发
            endPolicy: .freezeSingle,
            holdoffNS: 0,
            timeoutNS: 200_000_000,
            syncConfig: syncConfig
        )
        let coordinator = SyncCaptureCoordinator(configuration: triggerCfg)
        // 各采样源故意使用异构分辨率与不同采样偏移，检验跨源对齐与预算守卫
        let scopeOffset: Int64 = 12_000    // +12 µs ADC 转换偏移
        let logicOffset: Int64 = -4_000    // -4 µs 逻辑探针偏移
        let canOffset: Int64 = 18_000      // +18 µs CAN 解码器缓冲偏移
        let psuOffset: Int64 = 25_000      // +25 µs 电源遥测偏移
        let busOffset: Int64 = 0

        let scopeResNS: UInt64 = 5_000     // 5 µs
        let logicResNS: UInt64 = 1_000     // 1 µs
        let canResNS: UInt64 = 2_000       // 2 µs (500 kbps CAN bit time)
        let psuResNS: UInt64 = 20_000      // 20 µs (主导预算上界)
        let busResNS: UInt64 = 10_000      // 10 µs

        coordinator.registerSource(sourceID: scopeCurrentSourceID, instrument: .oscilloscope, label: "PA4 电机电流 (mA)", resolutionNS: scopeResNS, samplingOffsetNS: scopeOffset)
        coordinator.registerSource(sourceID: logicControlSourceID, instrument: .logicAnalyzer, label: "TB6612 控制引脚", resolutionNS: logicResNS, samplingOffsetNS: logicOffset)
        coordinator.registerSource(sourceID: canAlarmSourceID, instrument: .protocolDecoder, label: "CAN1 报警解码", resolutionNS: canResNS, samplingOffsetNS: canOffset)
        coordinator.registerSource(sourceID: powerRailSourceID, instrument: .powerSupply, label: "VM_RAIL 电源日志", resolutionNS: psuResNS, samplingOffsetNS: psuOffset)
        coordinator.registerSource(sourceID: syncBusSourceID, instrument: .busMonitor, label: "CAN1 统一总线", resolutionNS: busResNS, samplingOffsetNS: busOffset)

        // 先将电机预热至稳态运行（τ_m = 120 ms，600 ms ≈ 5τ，启动冲击电流回落至稳态 ~300 mA）
        for _ in 0..<60 {
            psu.advance(byMS: 10.0)
        }
        try coordinator.arm(atVirtualTimeNS: psu.virtualTimeNS)

        // 辅助函数：将真实统一时刻量化到采样源自身时间网格并叠加采样偏移
        func sampledRawTime(trueUnifiedNS: UInt64, resolutionNS: UInt64, offsetNS: Int64) -> UInt64 {
            let quantized = ((trueUnifiedNS + resolutionNS / 2) / resolutionNS) * resolutionNS
            return UInt64(max(0, Int64(quantized) + offsetNS))
        }

        // 3. 预触发段（稳态后 5 ms）：电机稳定运行，采集正常电流与正常控制引脚电平
        var prevLogCount = psu.logs.count
        for step in 1...5 {
            psu.advance(byMS: 1.0)
            let tNS = psu.virtualTimeNS
            let st = psu.state()
            coordinator.recordAnalog(
                sourceID: scopeCurrentSourceID,
                instrument: .oscilloscope,
                rawSourceTimeNS: sampledRawTime(trueUnifiedNS: tNS, resolutionNS: scopeResNS, offsetNS: scopeOffset),
                value: Double(st.actualCurrentMA),
                unit: "mA"
            )
            if step == 1 {
                coordinator.recordDigital(
                    sourceID: logicControlSourceID,
                    instrument: .logicAnalyzer,
                    rawSourceTimeNS: sampledRawTime(trueUnifiedNS: tNS, resolutionNS: logicResNS, offsetNS: logicOffset),
                    level: 1
                )
            }
            if psu.logs.count > prevLogCount {
                for entry in psu.logs[prevLogCount...] {
                    coordinator.recordPowerEvent(
                        sourceID: powerRailSourceID,
                        entry: entry,
                        rawSourceTimeNS: sampledRawTime(trueUnifiedNS: entry.virtualTimeNS, resolutionNS: psuResNS, offsetNS: psuOffset)
                    )
                }
                prevLogCount = psu.logs.count
            }
        }

        // 4. 注入电机堵转，按 1 ms 步进真实模拟转速衰减与电枢电流上升，直至越过触发阈值
        psu.setBranchMotorLoad(id: "motor_a", stalled: true)
        var stallCurrentObs: SyncUnifiedObservation?
        var stalledState = psu.state()
        var stallTrueTimeNS = psu.virtualTimeNS
        for _ in 0..<150 {
            psu.advance(byMS: 1.0)
            let tNS = psu.virtualTimeNS
            let st = psu.state()
            let obs = coordinator.recordAnalog(
                sourceID: scopeCurrentSourceID,
                instrument: .oscilloscope,
                rawSourceTimeNS: sampledRawTime(trueUnifiedNS: tNS, resolutionNS: scopeResNS, offsetNS: scopeOffset),
                value: Double(st.actualCurrentMA),
                unit: "mA"
            )
            if psu.logs.count > prevLogCount {
                for entry in psu.logs[prevLogCount...] {
                    coordinator.recordPowerEvent(
                        sourceID: powerRailSourceID,
                        entry: entry,
                        rawSourceTimeNS: sampledRawTime(trueUnifiedNS: entry.virtualTimeNS, resolutionNS: psuResNS, offsetNS: psuOffset)
                    )
                }
                prevLogCount = psu.logs.count
            }
            if coordinator.state == .triggered {
                // 电源日志仅记录状态变化，触发时另外采集实际轨电压，保证稳压期间也有同步读数。
                coordinator.recordAnalog(
                    sourceID: powerRailSourceID, instrument: .powerSupply,
                    rawSourceTimeNS: sampledRawTime(trueUnifiedNS: tNS, resolutionNS: psuResNS, offsetNS: psuOffset),
                    value: Double(st.actualVoltageMV), unit: "mV"
                )
                stallCurrentObs = obs
                stalledState = st
                stallTrueTimeNS = tNS
                break
            }
        }
        guard let stallCurrentObs else {
            throw LabFailure("电机堵转电流未在预期时间窗内越过触发阈值。")
        }

        // 5. 控制固件响应堵转：t_control = stallTrueTimeNS + controlLatencyNS 切入短接制动并拉低 PWM 使能
        let controlTrueTimeNS = stallTrueTimeNS &+ controlLatencyNS
        psu.setBranchMotorLoad(id: "motor_a", driverMode: .brake)
        let controlObs = coordinator.recordControlAction(
            sourceID: logicControlSourceID,
            rawSourceTimeNS: sampledRawTime(trueUnifiedNS: controlTrueTimeNS, resolutionNS: logicResNS, offsetNS: logicOffset),
            action: "TB6612_BRAKE",
            detail: "检测到堵转过流 \(stalledState.actualCurrentMA) mA，切入短接制动"
        )
        coordinator.recordDigital(
            sourceID: logicControlSourceID,
            instrument: .logicAnalyzer,
            rawSourceTimeNS: sampledRawTime(trueUnifiedNS: controlTrueTimeNS &+ 1_000, resolutionNS: logicResNS, offsetNS: logicOffset),
            level: 0
        )

        // 6. CAN 报警帧发送：t_can = stallTrueTimeNS + canAlarmLatencyNS，用独立线级 CAN 生成器+解码器真实解码
        let canTrueTimeNS = stallTrueTimeNS &+ canAlarmLatencyNS
        let currentU16 = UInt16(clamping: stalledState.actualCurrentMA)
        let alarmPayload: [UInt8] = [0xEE, 0x01, UInt8(currentU16 >> 8), UInt8(currentU16 & 0xFF)]
        let canPin = TraceSource.gpio(Pin("PD1")!)
        let canSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: canPin,
            id: 0x180,
            isExtended: false,
            isRemote: false,
            payload: alarmPayload,
            bitrate: 500_000,
            startNS: Int64(canTrueTimeNS)
        )
        let decodedFrames = TraceDecoder.canFromLine(canSeries, bitrate: 500_000)
        guard let alarmFrame = decodedFrames.first else {
            throw LabFailure("电机堵转同步场景未能解码独立生成的 CAN 报警帧。")
        }

        // 同时在 v0.39 统一时间同步引擎上记录该 CAN 报警事件
        var syncEngine = MultiMCUSyncTimeEngine(nodeNames: ["F407 主控", "F407 监控节点"], syncConfig: syncConfig)
        _ = try syncEngine.advance(toVirtualTimeNS: canTrueTimeNS)
        syncEngine.scheduleMessage(
            sourceNodeIndex: 0,
            targetNodeIndex: 1,
            channel: "CAN1",
            payloadHex: alarmPayload.map { String(format: "%02X", $0) }.joined(),
            propagationDelayNS: 100_000,
            priorityKey: 0x180
        )
        let delivered = try syncEngine.advanceToNextVisibleEvent()
        for ev in delivered {
            coordinator.recordSyncEvent(
                sourceID: syncBusSourceID,
                event: ev,
                rawSourceTimeNS: sampledRawTime(trueUnifiedNS: ev.virtualTimeNS, resolutionNS: busResNS, offsetNS: busOffset)
            )
        }

        let canAlarmObs = coordinator.recordProtocolFrame(
            sourceID: canAlarmSourceID,
            protocolName: "CAN",
            rawSourceTimeNS: sampledRawTime(trueUnifiedNS: UInt64(max(0, alarmFrame.startNS)), resolutionNS: canResNS, offsetNS: canOffset),
            frameID: alarmFrame.identifier,
            summary: "堵转过流报警 \(alarmFrame.idHex) \(alarmFrame.payloadHex)",
            payloadHex: alarmPayload.map { String(format: "%02X", $0) }.joined()
        )

        // 7. 推进虚拟时间完成 7 ms 后触发段 -> 自动冻结全部仪器于同一时间窗
        let frozenCapture = coordinator.advanceTime(toVirtualTimeNS: stallTrueTimeNS &+ triggerCfg.postTriggerNS &+ 100_000)
            ?? coordinator.latestFrozen
        guard let capture = frozenCapture else {
            throw LabFailure("电机堵转同步触发未产生冻结捕获。")
        }

        let err1 = capture.crossSourceAlignmentErrorNS(
            fromEventID: stallCurrentObs.id,
            toEventID: controlObs.id,
            expectedTrueDeltaNS: Int64(controlLatencyNS)
        ) ?? UInt64.max
        let err2 = capture.crossSourceAlignmentErrorNS(
            fromEventID: controlObs.id,
            toEventID: canAlarmObs.id,
            expectedTrueDeltaNS: Int64(canAlarmLatencyNS - controlLatencyNS)
        ) ?? UInt64.max

        return SyncMotorStallAcceptanceResult(
            capture: capture,
            stallCurrentEventID: stallCurrentObs.id,
            controlActionEventID: controlObs.id,
            canAlarmEventID: canAlarmObs.id,
            decodedCANAlarm: alarmFrame,
            powerSupplyState: stalledState,
            currentToControlAlignmentErrorNS: err1,
            controlToCANAlignmentErrorNS: err2
        )
    }
}
