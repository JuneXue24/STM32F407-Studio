import Foundation

// MARK: - v0.39.0 统一虚拟时间、同步调试、确定性重放与 4 节点联合样例拓扑

/// Renode 同一仿真实例时间同步配置：固化全局同步量子、串行确定性执行、随机种子与零延迟事件循环上限。
public struct RenodeSyncConfiguration: Codable, Equatable, Sendable {
    /// 全局同步量子（微秒），对应 `emulation SetGlobalQuantum`。
    public var globalQuantumUS: UInt64
    /// 启用全局串行执行（`emulation SetGlobalSerialExecution true`），消除多核线程调度非确定性。
    public var serialExecution: Bool
    /// 固定仿真随机种子（`emulation SetSeed`）。
    public var randomSeed: UInt64
    /// 同一虚拟时间戳下允许的最大连续零延迟事件次数，超出则中断防止死循环。
    public var maxZeroDelayEventsPerTimestamp: Int

    public init(
        globalQuantumUS: UInt64 = 500,
        serialExecution: Bool = true,
        randomSeed: UInt64 = 42,
        maxZeroDelayEventsPerTimestamp: Int = 64
    ) {
        self.globalQuantumUS = max(1, globalQuantumUS)
        self.serialExecution = serialExecution
        self.randomSeed = randomSeed
        self.maxZeroDelayEventsPerTimestamp = max(1, maxZeroDelayEventsPerTimestamp)
    }

    public var globalQuantumNS: UInt64 {
        globalQuantumUS &* 1_000
    }

    // Monitor 的量子和 RunFor 共用同一份微秒值，避免单步时实际推进量与协调器记账不同。
    var quantumText: String {
        "\(globalQuantumUS / 1_000_000)." + String(format: "%06u", UInt32(globalQuantumUS % 1_000_000))
    }

    public func renodeSyncCommands() -> [String] {
        return [
            "emulation SetGlobalSerialExecution \(serialExecution ? "true" : "false")",
            "emulation SetGlobalQuantum \"\(quantumText)\"",
            "emulation SetSeed \(randomSeed)"
        ]
    }
}

/// 同步调试暂停原因。
public enum SyncPauseReason: String, Codable, Equatable, Sendable {
    case initialPaused = "initial_paused"
    case userPause = "user_pause"
    case syncPointReached = "sync_point_reached"
    case breakpointHit = "breakpoint_hit"
    case singleNodeStepComplete = "single_node_step_complete"
    case zeroDelayLoopGuard = "zero_delay_loop_guard"
    case stopped = "stopped"

    public var title: String {
        switch self {
        case .initialPaused: return "初始全局暂停"
        case .userPause: return "用户暂停"
        case .syncPointReached: return "到达同步点"
        case .breakpointHit: return "命中节点断点"
        case .singleNodeStepComplete: return "单节点步进完成"
        case .zeroDelayLoopGuard: return "触发零延迟事件循环守卫"
        case .stopped: return "会话已停止"
        }
    }
}

/// 同步事件分类。
public enum SyncEventKind: String, Codable, Equatable, Sendable {
    case inputInjected = "input_injected"
    case messageEnqueued = "message_enqueued"
    case messageDelivered = "message_delivered"
    case arbitrationResolved = "arbitration_resolved"
    case nodeStepped = "node_stepped"
    case sramCommitted = "sram_committed"
    case paused = "paused"
    case resumed = "resumed"
    case stopped = "stopped"
    case zeroDelayLoopBlocked = "zero_delay_loop_blocked"
}

/// 同步点总线仲裁裁决记录。
public struct SyncArbitrationDecision: Codable, Equatable, Sendable {
    public let busName: String
    public let contenderNodeIndices: [Int]
    public let winnerNodeIndex: Int
    public let winnerPriorityKey: UInt32
    public let loserNodeIndices: [Int]
    public let rationale: String

    public init(
        busName: String,
        contenderNodeIndices: [Int],
        winnerNodeIndex: Int,
        winnerPriorityKey: UInt32,
        loserNodeIndices: [Int],
        rationale: String
    ) {
        self.busName = busName
        self.contenderNodeIndices = contenderNodeIndices
        self.winnerNodeIndex = winnerNodeIndex
        self.winnerPriorityKey = winnerPriorityKey
        self.loserNodeIndices = loserNodeIndices
        self.rationale = rationale
    }
}

/// 同步输入序列条目（用于重放审计）。
public struct SyncInputAction: Codable, Equatable, Sendable {
    public let sequenceIndex: Int
    public let scheduledTimeNS: UInt64
    public let sourceNodeIndex: Int
    public let targetNodeIndex: Int?
    public let channel: String
    public let propagationDelayNS: UInt64
    public let payloadHex: String
    public let priorityKey: UInt32

    public init(
        sequenceIndex: Int,
        scheduledTimeNS: UInt64,
        sourceNodeIndex: Int,
        targetNodeIndex: Int?,
        channel: String,
        propagationDelayNS: UInt64,
        payloadHex: String,
        priorityKey: UInt32 = 0
    ) {
        self.sequenceIndex = sequenceIndex
        self.scheduledTimeNS = scheduledTimeNS
        self.sourceNodeIndex = sourceNodeIndex
        self.targetNodeIndex = targetNodeIndex
        self.channel = channel
        self.propagationDelayNS = propagationDelayNS
        self.payloadHex = payloadHex.uppercased()
        self.priorityKey = priorityKey
    }
}

/// 同步事件调度队列条目。
public struct SyncScheduledEvent: Codable, Equatable, Sendable {
    public let sequence: UInt64
    public let scheduledTimeNS: UInt64
    public let enqueuedAtNS: UInt64
    public let propagationDelayNS: UInt64
    public let sourceNodeIndex: Int
    public let targetNodeIndex: Int?
    public let channel: String
    public let payloadHex: String
    public let priorityKey: UInt32
    /// 零延迟级联生成标记（测试与循环守卫使用）。
    public let triggersZeroDelayCascade: Bool

    public init(
        sequence: UInt64,
        scheduledTimeNS: UInt64,
        enqueuedAtNS: UInt64,
        propagationDelayNS: UInt64,
        sourceNodeIndex: Int,
        targetNodeIndex: Int?,
        channel: String,
        payloadHex: String,
        priorityKey: UInt32 = 0,
        triggersZeroDelayCascade: Bool = false
    ) {
        self.sequence = sequence
        self.scheduledTimeNS = scheduledTimeNS
        self.enqueuedAtNS = enqueuedAtNS
        self.propagationDelayNS = propagationDelayNS
        self.sourceNodeIndex = sourceNodeIndex
        self.targetNodeIndex = targetNodeIndex
        self.channel = channel
        self.payloadHex = payloadHex.uppercased()
        self.priorityKey = priorityKey
        self.triggersZeroDelayCascade = triggersZeroDelayCascade
    }
}

/// 标准化同步轨迹事件（已剔除宿主墙钟时间和临时 UUID，可直接跨冷启动重放逐项比对）。
public struct NormalizedSyncEvent: Codable, Equatable, Sendable {
    public let sequence: UInt64
    public let virtualTimeNS: UInt64
    public let nodeIndex: Int
    public let nodeName: String
    public let kind: SyncEventKind
    public let channel: String
    public let payloadHex: String
    public let propagationDelayNS: UInt64
    public let arbitration: SyncArbitrationDecision?
    public let pauseReason: SyncPauseReason?

    public init(
        sequence: UInt64,
        virtualTimeNS: UInt64,
        nodeIndex: Int,
        nodeName: String,
        kind: SyncEventKind,
        channel: String,
        payloadHex: String,
        propagationDelayNS: UInt64 = 0,
        arbitration: SyncArbitrationDecision? = nil,
        pauseReason: SyncPauseReason? = nil
    ) {
        self.sequence = sequence
        self.virtualTimeNS = virtualTimeNS
        self.nodeIndex = nodeIndex
        self.nodeName = nodeName
        self.kind = kind
        self.channel = channel
        self.payloadHex = payloadHex.uppercased()
        self.propagationDelayNS = propagationDelayNS
        self.arbitration = arbitration
        self.pauseReason = pauseReason
    }
}

/// 零延迟事件循环守卫错误。
public struct ZeroDelayLoopGuardError: Error, LocalizedError, Equatable, Sendable {
    public let virtualTimeNS: UInt64
    public let countAtTimestamp: Int
    public let limit: Int
    public let channel: String

    public init(virtualTimeNS: UInt64, countAtTimestamp: Int, limit: Int, channel: String) {
        self.virtualTimeNS = virtualTimeNS
        self.countAtTimestamp = countAtTimestamp
        self.limit = limit
        self.channel = channel
    }

    public var errorDescription: String? {
        "虚拟时刻 \(virtualTimeNS) ns 在通道「\(channel)」触发零延迟事件循环守卫（连续 \(countAtTimestamp) 次 > 上限 \(limit) 次），已强制暂停。"
    }
}

/// 确定性 64 位 FNV-1a 摘要工具（用于生成与临时 ID/宿主时间无关的关键 SRAM 摘要）。
public enum DeterministicDigest {
    public static func fnv1a64Hex(_ bytes: [UInt8]) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for b in bytes {
            hash ^= UInt64(b)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    public static func sramWordsDigest(_ words: [UInt32]) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(words.count * 4)
        for w in words {
            bytes.append(UInt8(w & 0xFF))
            bytes.append(UInt8((w >> 8) & 0xFF))
            bytes.append(UInt8((w >> 16) & 0xFF))
            bytes.append(UInt8((w >> 24) & 0xFF))
        }
        return fnv1a64Hex(bytes)
    }
}

/// 统一虚拟时间同步引擎：
/// - 固化 v0.37.3 的 `VirtualTimeCoordinator` 语义；
/// - 按下一次可见事件推进并在同步点确定性交换消息；
/// - 记录输入序列、传播延迟、随机种子、仲裁裁决和暂停原因；
/// - 限制零延迟事件循环；
/// - 保证暂停、继续、单步、停止不会让任何节点提前收到未到期消息。
public struct MultiMCUSyncTimeEngine: Equatable, Sendable {
    public let syncConfig: RenodeSyncConfiguration
    public let nodeNames: [String]
    public private(set) var currentVirtualTimeNS: UInt64
    public private(set) var pauseState: MultiMCUGlobalPauseState
    public private(set) var lastPauseReason: SyncPauseReason
    public private(set) var stopped: Bool
    public private(set) var inputLog: [SyncInputAction]
    public private(set) var pendingEvents: [SyncScheduledEvent]
    public private(set) var trace: [NormalizedSyncEvent]
    public private(set) var deliveredByNode: [Int: [NormalizedSyncEvent]]
    public private(set) var nodeSRAM: [Int: [UInt32: UInt32]]
    /// 审计计数：任何在 deliveryTimeNS > currentVirtualTimeNS 时被投递的事件都会递增（正常恒为 0）。
    public private(set) var prematureDeliveryCount: Int
    public private(set) var zeroDelayLoopTriggered: Bool

    private var nextEventSequence: UInt64
    private var nextTraceSequence: UInt64
    private var zeroDelayTimestampNS: UInt64
    private var zeroDelayCountAtCurrentTS: Int

    public init(
        nodeNames: [String],
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration()
    ) {
        self.syncConfig = syncConfig
        self.nodeNames = nodeNames
        self.currentVirtualTimeNS = 0
        self.pauseState = .globallyPaused
        self.lastPauseReason = .initialPaused
        self.stopped = false
        self.inputLog = []
        self.pendingEvents = []
        self.trace = []
        self.deliveredByNode = [:]
        self.nodeSRAM = [:]
        self.prematureDeliveryCount = 0
        self.zeroDelayLoopTriggered = false
        self.nextEventSequence = 1
        self.nextTraceSequence = 1
        self.zeroDelayTimestampNS = 0
        self.zeroDelayCountAtCurrentTS = 0
    }

    private func name(for index: Int) -> String {
        guard index >= 0, index < nodeNames.count else { return "node\(index)" }
        return nodeNames[index]
    }

    @discardableResult
    private mutating func appendTrace(
        nodeIndex: Int,
        kind: SyncEventKind,
        channel: String,
        payloadHex: String = "",
        propagationDelayNS: UInt64 = 0,
        arbitration: SyncArbitrationDecision? = nil,
        pauseReason: SyncPauseReason? = nil
    ) -> NormalizedSyncEvent {
        let ev = NormalizedSyncEvent(
            sequence: nextTraceSequence,
            virtualTimeNS: currentVirtualTimeNS,
            nodeIndex: nodeIndex,
            nodeName: name(for: nodeIndex),
            kind: kind,
            channel: channel,
            payloadHex: payloadHex,
            propagationDelayNS: propagationDelayNS,
            arbitration: arbitration,
            pauseReason: pauseReason
        )
        nextTraceSequence &+= 1
        trace.append(ev)
        return ev
    }

    /// 安排一条跨板消息或输入事件，显式记录传播延迟与优先级。
    @discardableResult
    public mutating func scheduleMessage(
        sourceNodeIndex: Int,
        targetNodeIndex: Int?,
        channel: String,
        payloadHex: String,
        propagationDelayNS: UInt64,
        priorityKey: UInt32 = 0,
        triggersZeroDelayCascade: Bool = false
    ) -> SyncScheduledEvent {
        let deliveryNS = currentVirtualTimeNS &+ propagationDelayNS
        let input = SyncInputAction(
            sequenceIndex: inputLog.count,
            scheduledTimeNS: deliveryNS,
            sourceNodeIndex: sourceNodeIndex,
            targetNodeIndex: targetNodeIndex,
            channel: channel,
            propagationDelayNS: propagationDelayNS,
            payloadHex: payloadHex,
            priorityKey: priorityKey
        )
        inputLog.append(input)

        let scheduled = SyncScheduledEvent(
            sequence: nextEventSequence,
            scheduledTimeNS: deliveryNS,
            enqueuedAtNS: currentVirtualTimeNS,
            propagationDelayNS: propagationDelayNS,
            sourceNodeIndex: sourceNodeIndex,
            targetNodeIndex: targetNodeIndex,
            channel: channel,
            payloadHex: payloadHex,
            priorityKey: priorityKey,
            triggersZeroDelayCascade: triggersZeroDelayCascade
        )
        nextEventSequence &+= 1
        pendingEvents.append(scheduled)
        appendTrace(
            nodeIndex: sourceNodeIndex,
            kind: .messageEnqueued,
            channel: channel,
            payloadHex: payloadHex,
            propagationDelayNS: propagationDelayNS
        )
        return scheduled
    }

    /// 下一个可见事件时间戳（若队列为空返回 nil）。
    public var nextVisibleEventTimeNS: UInt64? {
        pendingEvents.map(\.scheduledTimeNS).min()
    }

    /// 暂停全部节点，记录暂停原因，绝不投递任何未到期消息。
    public mutating func pause(reason: SyncPauseReason = .userPause) {
        pauseState = .globallyPaused
        lastPauseReason = reason
        appendTrace(nodeIndex: 0, kind: .paused, channel: "sync", pauseReason: reason)
    }

    /// 恢复运行标记（不推进虚拟时间、不提前投递消息）。
    public mutating func resume() {
        guard !stopped else { return }
        pauseState = .runningAll
        appendTrace(nodeIndex: 0, kind: .resumed, channel: "sync")
    }

    /// 停止会话，清空待继续状态但保留历史轨迹，绝不提前投递剩余在途消息。
    public mutating func stop() {
        stopped = true
        pauseState = .globallyPaused
        lastPauseReason = .stopped
        appendTrace(nodeIndex: 0, kind: .stopped, channel: "sync", pauseReason: .stopped)
    }

    /// 单节点步进：默认冻结对端并挂起所有在途消息；即使选择同步量子推进，也严格按到期时间交付，绝不提前投递。
    public mutating func stepSingleNode(
        nodeIndex: Int,
        boardID: UUID = UUID(),
        instructions: Int = 1,
        policy: MultiMCUPeerStepPolicy = .freezePeersAndHoldInFlight
    ) throws -> [NormalizedSyncEvent] {
        guard !stopped else { return [] }
        pauseState = .singleNodeStepping(boardID: boardID, policy: policy)
        appendTrace(
            nodeIndex: nodeIndex,
            kind: .nodeStepped,
            channel: "cpu",
            payloadHex: "STEP_\(instructions)_\(policy.rawValue)"
        )
        var delivered: [NormalizedSyncEvent] = []
        if policy == .advancePeersAtSyncQuantum {
            delivered = try advance(toVirtualTimeNS: currentVirtualTimeNS &+ syncConfig.globalQuantumNS)
        }
        pauseState = .globallyPaused
        lastPauseReason = .singleNodeStepComplete
        appendTrace(
            nodeIndex: nodeIndex,
            kind: .paused,
            channel: "sync",
            pauseReason: .singleNodeStepComplete
        )
        return delivered
    }

    /// 写入节点关键 SRAM 采样（供重放摘要核对）。
    public mutating func recordSRAMWord(nodeIndex: Int, address: UInt32, value: UInt32) {
        var words = nodeSRAM[nodeIndex] ?? [:]
        words[address] = value
        nodeSRAM[nodeIndex] = words
        appendTrace(
            nodeIndex: nodeIndex,
            kind: .sramCommitted,
            channel: "sram",
            payloadHex: String(format: "%08X=%08X", address, value)
        )
    }

    /// 按“下一次可见事件”推进到最近一个同步点并交换该时刻全部到期消息（同通道多发时执行确定性仲裁）。
    @discardableResult
    public mutating func advanceToNextVisibleEvent() throws -> [NormalizedSyncEvent] {
        guard !stopped, let nextTS = nextVisibleEventTimeNS else { return [] }
        return try advance(toVirtualTimeNS: nextTS)
    }

    /// 推进到指定虚拟时刻，按时间戳升序逐个同步点交付所有到期消息，严格禁止提前投递并执行零延迟循环守卫。
    @discardableResult
    public mutating func advance(toVirtualTimeNS targetNS: UInt64) throws -> [NormalizedSyncEvent] {
        guard !stopped else { return [] }
        guard targetNS >= currentVirtualTimeNS else { return [] }
        pauseState = .runningAll
        var deliveredAll: [NormalizedSyncEvent] = []

        while let nextTS = nextVisibleEventTimeNS, nextTS <= targetNS {
            if nextTS > currentVirtualTimeNS {
                currentVirtualTimeNS = nextTS
                zeroDelayTimestampNS = nextTS
                zeroDelayCountAtCurrentTS = 0
            }

            // 取出当前同步点全部到期事件，按确定性顺序排序（优先级 -> 源节点索引 -> 入队序号）
            var due: [SyncScheduledEvent] = []
            var remaining: [SyncScheduledEvent] = []
            for ev in pendingEvents {
                if ev.scheduledTimeNS <= currentVirtualTimeNS {
                    due.append(ev)
                } else {
                    remaining.append(ev)
                }
            }
            pendingEvents = remaining
            due.sort { a, b in
                if a.channel != b.channel { return a.channel < b.channel }
                if a.priorityKey != b.priorityKey { return a.priorityKey < b.priorityKey }
                if a.sourceNodeIndex != b.sourceNodeIndex { return a.sourceNodeIndex < b.sourceNodeIndex }
                return a.sequence < b.sequence
            }

            // 同通道同同步点多事件仲裁记录
            let groupedByChannel = Dictionary(grouping: due, by: \.channel)
            for channel in groupedByChannel.keys.sorted() {
                guard let group = groupedByChannel[channel], group.count > 1 else { continue }
                let winner = group[0]
                let decision = SyncArbitrationDecision(
                    busName: channel,
                    contenderNodeIndices: group.map(\.sourceNodeIndex),
                    winnerNodeIndex: winner.sourceNodeIndex,
                    winnerPriorityKey: winner.priorityKey,
                    loserNodeIndices: group.dropFirst().map(\.sourceNodeIndex),
                    rationale: "同步点 \(currentVirtualTimeNS) ns 按优先级键 \(winner.priorityKey) 确定性裁决"
                )
                appendTrace(
                    nodeIndex: winner.sourceNodeIndex,
                    kind: .arbitrationResolved,
                    channel: channel,
                    payloadHex: winner.payloadHex,
                    arbitration: decision
                )
            }

            for ev in due {
                if ev.scheduledTimeNS > currentVirtualTimeNS {
                    prematureDeliveryCount += 1
                }
                if ev.propagationDelayNS == 0 {
                    if zeroDelayTimestampNS != currentVirtualTimeNS {
                        zeroDelayTimestampNS = currentVirtualTimeNS
                        zeroDelayCountAtCurrentTS = 0
                    }
                    zeroDelayCountAtCurrentTS += 1
                    if zeroDelayCountAtCurrentTS > syncConfig.maxZeroDelayEventsPerTimestamp {
                        zeroDelayLoopTriggered = true
                        pauseState = .globallyPaused
                        lastPauseReason = .zeroDelayLoopGuard
                        appendTrace(
                            nodeIndex: ev.sourceNodeIndex,
                            kind: .zeroDelayLoopBlocked,
                            channel: ev.channel,
                            payloadHex: ev.payloadHex,
                            pauseReason: .zeroDelayLoopGuard
                        )
                        throw ZeroDelayLoopGuardError(
                            virtualTimeNS: currentVirtualTimeNS,
                            countAtTimestamp: zeroDelayCountAtCurrentTS,
                            limit: syncConfig.maxZeroDelayEventsPerTimestamp,
                            channel: ev.channel
                        )
                    }
                }

                let targetIndices: [Int]
                if let explicitTarget = ev.targetNodeIndex {
                    targetIndices = [explicitTarget]
                } else {
                    targetIndices = (0..<nodeNames.count).filter { $0 != ev.sourceNodeIndex }
                }

                for dst in targetIndices {
                    let delivered = appendTrace(
                        nodeIndex: dst,
                        kind: .messageDelivered,
                        channel: ev.channel,
                        payloadHex: ev.payloadHex,
                        propagationDelayNS: ev.propagationDelayNS
                    )
                    deliveredByNode[dst, default: []].append(delivered)
                    deliveredAll.append(delivered)
                }

                if ev.triggersZeroDelayCascade {
                    // 模拟节点收到零延迟事件后立即反发零延迟回环事件
                    let nextTarget = ev.sourceNodeIndex
                    let nextSource = ev.targetNodeIndex ?? ((ev.sourceNodeIndex + 1) % max(1, nodeNames.count))
                    let cascade = SyncScheduledEvent(
                        sequence: nextEventSequence,
                        scheduledTimeNS: currentVirtualTimeNS,
                        enqueuedAtNS: currentVirtualTimeNS,
                        propagationDelayNS: 0,
                        sourceNodeIndex: nextSource,
                        targetNodeIndex: nextTarget,
                        channel: ev.channel,
                        payloadHex: ev.payloadHex,
                        priorityKey: ev.priorityKey,
                        triggersZeroDelayCascade: true
                    )
                    nextEventSequence &+= 1
                    pendingEvents.append(cascade)
                }
            }
        }

        if targetNS > currentVirtualTimeNS {
            currentVirtualTimeNS = targetNS
        }
        pauseState = .globallyPaused
        lastPauseReason = .syncPointReached
        return deliveredAll
    }

    /// 导出已剔除宿主时间与临时 ID 的规范化重放轨迹，包含各节点关键 SRAM 摘要。
    public func exportReplayTrace(
        runIndex: Int,
        hostWallTimestamp: Date = Date(),
        tempSessionID: String = UUID().uuidString
    ) -> SyncReplayRunTrace {
        var digests: [Int: String] = [:]
        for idx in 0..<nodeNames.count {
            let map = nodeSRAM[idx] ?? [:]
            let sortedAddrs = map.keys.sorted()
            var words: [UInt32] = []
            words.reserveCapacity(sortedAddrs.count * 2)
            for addr in sortedAddrs {
                words.append(addr)
                words.append(map[addr] ?? 0)
            }
            digests[idx] = DeterministicDigest.sramWordsDigest(words)
        }
        return SyncReplayRunTrace(
            runIndex: runIndex,
            randomSeed: syncConfig.randomSeed,
            globalQuantumUS: syncConfig.globalQuantumUS,
            hostWallTimestampIgnored: hostWallTimestamp.timeIntervalSince1970,
            tempSessionIDIgnored: tempSessionID,
            events: trace,
            sramDigests: digests,
            prematureDeliveryCount: prematureDeliveryCount
        )
    }
}

// MARK: - 确定性冷启动重放对比与首个差异定位

/// 单次冷启动重放轨迹（显式保留被剔除的宿主时间与临时 ID 仅作元数据，不参与等价比较）。
public struct SyncReplayRunTrace: Codable, Equatable, Sendable {
    public let runIndex: Int
    public let randomSeed: UInt64
    public let globalQuantumUS: UInt64
    public let hostWallTimestampIgnored: Double
    public let tempSessionIDIgnored: String
    public let events: [NormalizedSyncEvent]
    public let sramDigests: [Int: String]
    public let prematureDeliveryCount: Int

    public init(
        runIndex: Int,
        randomSeed: UInt64,
        globalQuantumUS: UInt64,
        hostWallTimestampIgnored: Double = 0,
        tempSessionIDIgnored: String = "",
        events: [NormalizedSyncEvent],
        sramDigests: [Int: String],
        prematureDeliveryCount: Int = 0
    ) {
        self.runIndex = runIndex
        self.randomSeed = randomSeed
        self.globalQuantumUS = globalQuantumUS
        self.hostWallTimestampIgnored = hostWallTimestampIgnored
        self.tempSessionIDIgnored = tempSessionIDIgnored
        self.events = events
        self.sramDigests = sramDigests
        self.prematureDeliveryCount = prematureDeliveryCount
    }
}

public enum SyncReplayDivergenceKind: String, Codable, Equatable, Sendable {
    case configurationMismatch = "configuration_mismatch"
    case eventOrderOrMetadata = "event_order_or_metadata"
    case messagePayloadMismatch = "message_payload_mismatch"
    case eventCountMismatch = "event_count_mismatch"
    case sramDigestMismatch = "sram_digest_mismatch"
    case prematureDeliveryDetected = "premature_delivery_detected"
}

/// 首个差异事件报告：重放无法再现时精确定位到具体轮次、事件索引、虚拟时刻与期望/实际值。
public struct SyncReplayDivergence: Codable, Equatable, Sendable {
    public let runIndex: Int
    public let kind: SyncReplayDivergenceKind
    public let eventIndex: Int?
    public let virtualTimeNS: UInt64?
    public let nodeIndex: Int?
    public let expectedSummary: String
    public let actualSummary: String

    public init(
        runIndex: Int,
        kind: SyncReplayDivergenceKind,
        eventIndex: Int?,
        virtualTimeNS: UInt64?,
        nodeIndex: Int?,
        expectedSummary: String,
        actualSummary: String
    ) {
        self.runIndex = runIndex
        self.kind = kind
        self.eventIndex = eventIndex
        self.virtualTimeNS = virtualTimeNS
        self.nodeIndex = nodeIndex
        self.expectedSummary = expectedSummary
        self.actualSummary = actualSummary
    }

    public var summary: String {
        let evPart = eventIndex.map { "event#\($0)" } ?? "summary"
        let tsPart = virtualTimeNS.map { "t=\($0)ns" } ?? "-"
        return "Run #\(runIndex) 首个差异（\(kind.rawValue) @ \(evPart), \(tsPart)）：期望 \(expectedSummary)，实际 \(actualSummary)"
    }
}

public struct SyncReplayComparisonReport: Codable, Equatable, Sendable {
    public let totalRuns: Int
    public let matchedRuns: Int
    public let isDeterministic: Bool
    public let baselineEventCount: Int
    public let baselineSRAMDigests: [Int: String]
    public let firstDivergence: SyncReplayDivergence?

    public init(
        totalRuns: Int,
        matchedRuns: Int,
        isDeterministic: Bool,
        baselineEventCount: Int,
        baselineSRAMDigests: [Int: String],
        firstDivergence: SyncReplayDivergence?
    ) {
        self.totalRuns = totalRuns
        self.matchedRuns = matchedRuns
        self.isDeterministic = isDeterministic
        self.baselineEventCount = baselineEventCount
        self.baselineSRAMDigests = baselineSRAMDigests
        self.firstDivergence = firstDivergence
    }
}

/// 确定性重放对比器：剔除宿主墙钟时间和临时 ID 后，逐项核对事件次序、报文内容、提前投递守卫与关键 SRAM 摘要。
public enum SyncReplayComparator {
    public static func compare(runs: [SyncReplayRunTrace]) -> SyncReplayComparisonReport {
        guard runs.count >= 2, let baseline = runs.first else {
            return SyncReplayComparisonReport(
                totalRuns: runs.count,
                matchedRuns: 0,
                isDeterministic: false,
                baselineEventCount: 0,
                baselineSRAMDigests: [:],
                firstDivergence: SyncReplayDivergence(
                    runIndex: 0,
                    kind: .eventCountMismatch,
                    eventIndex: nil,
                    virtualTimeNS: nil,
                    nodeIndex: nil,
                    expectedSummary: "至少 2 次重放轨迹",
                    actualSummary: "\(runs.count) 次"
                )
            )
        }

        if baseline.prematureDeliveryCount > 0 {
            return SyncReplayComparisonReport(
                totalRuns: runs.count,
                matchedRuns: 0,
                isDeterministic: false,
                baselineEventCount: baseline.events.count,
                baselineSRAMDigests: baseline.sramDigests,
                firstDivergence: SyncReplayDivergence(
                    runIndex: baseline.runIndex,
                    kind: .prematureDeliveryDetected,
                    eventIndex: nil,
                    virtualTimeNS: nil,
                    nodeIndex: nil,
                    expectedSummary: "prematureDeliveryCount=0",
                    actualSummary: "prematureDeliveryCount=\(baseline.prematureDeliveryCount)"
                )
            )
        }

        var matched = 1
        var firstDiv: SyncReplayDivergence?

        for run in runs.dropFirst() {
            if let div = firstDifference(baseline: baseline, candidate: run) {
                if firstDiv == nil { firstDiv = div }
            } else {
                matched += 1
            }
        }

        return SyncReplayComparisonReport(
            totalRuns: runs.count,
            matchedRuns: matched,
            isDeterministic: firstDiv == nil && matched == runs.count,
            baselineEventCount: baseline.events.count,
            baselineSRAMDigests: baseline.sramDigests,
            firstDivergence: firstDiv
        )
    }

    public static func firstDifference(
        baseline: SyncReplayRunTrace,
        candidate: SyncReplayRunTrace
    ) -> SyncReplayDivergence? {
        if candidate.prematureDeliveryCount > 0 {
            return SyncReplayDivergence(
                runIndex: candidate.runIndex,
                kind: .prematureDeliveryDetected,
                eventIndex: nil,
                virtualTimeNS: nil,
                nodeIndex: nil,
                expectedSummary: "prematureDeliveryCount=0",
                actualSummary: "prematureDeliveryCount=\(candidate.prematureDeliveryCount)"
            )
        }

        // 只有宿主挂钟和临时目录可以忽略。不同输入条件不能证明同一次实验具有确定性。
        if baseline.randomSeed != candidate.randomSeed || baseline.globalQuantumUS != candidate.globalQuantumUS {
            return SyncReplayDivergence(
                runIndex: candidate.runIndex, kind: .configurationMismatch,
                eventIndex: nil, virtualTimeNS: nil, nodeIndex: nil,
                expectedSummary: "seed=\(baseline.randomSeed) quantumUS=\(baseline.globalQuantumUS)",
                actualSummary: "seed=\(candidate.randomSeed) quantumUS=\(candidate.globalQuantumUS)"
            )
        }

        let minCount = min(baseline.events.count, candidate.events.count)
        for idx in 0..<minCount {
            let lhs = baseline.events[idx]
            let rhs = candidate.events[idx]
            if lhs != rhs {
                let isPayloadOnly = lhs.sequence == rhs.sequence
                    && lhs.virtualTimeNS == rhs.virtualTimeNS
                    && lhs.nodeIndex == rhs.nodeIndex
                    && lhs.kind == rhs.kind
                    && lhs.channel == rhs.channel
                    && lhs.payloadHex != rhs.payloadHex
                return SyncReplayDivergence(
                    runIndex: candidate.runIndex,
                    kind: isPayloadOnly ? .messagePayloadMismatch : .eventOrderOrMetadata,
                    eventIndex: idx,
                    virtualTimeNS: rhs.virtualTimeNS,
                    nodeIndex: rhs.nodeIndex,
                    expectedSummary: "[\(lhs.kind.rawValue)@\(lhs.virtualTimeNS)ns node=\(lhs.nodeIndex) ch=\(lhs.channel) payload=\(lhs.payloadHex)]",
                    actualSummary: "[\(rhs.kind.rawValue)@\(rhs.virtualTimeNS)ns node=\(rhs.nodeIndex) ch=\(rhs.channel) payload=\(rhs.payloadHex)]"
                )
            }
        }

        if baseline.events.count != candidate.events.count {
            let firstExtra = baseline.events.count > minCount ? baseline.events[minCount] : candidate.events[minCount]
            return SyncReplayDivergence(
                runIndex: candidate.runIndex,
                kind: .eventCountMismatch,
                eventIndex: minCount,
                virtualTimeNS: firstExtra.virtualTimeNS,
                nodeIndex: firstExtra.nodeIndex,
                expectedSummary: "eventCount=\(baseline.events.count)",
                actualSummary: "eventCount=\(candidate.events.count)"
            )
        }

        let allKeys = Set(baseline.sramDigests.keys).union(candidate.sramDigests.keys).sorted()
        for nodeIdx in allKeys {
            let exp = baseline.sramDigests[nodeIdx] ?? "<missing>"
            let act = candidate.sramDigests[nodeIdx] ?? "<missing>"
            if exp != act {
                return SyncReplayDivergence(
                    runIndex: candidate.runIndex,
                    kind: .sramDigestMismatch,
                    eventIndex: nil,
                    virtualTimeNS: candidate.events.last?.virtualTimeNS,
                    nodeIndex: nodeIdx,
                    expectedSummary: "node\(nodeIdx).sram=\(exp)",
                    actualSummary: "node\(nodeIdx).sram=\(act)"
                )
            }
        }
        return nil
    }
}

// MARK: - 4 节点联合样例（F407 主站 + RS485 两 F103 + CAN 第四 F407 + 隔离虚拟交换机 MQTT / Modbus TCP）

public enum JointCoSimNodeRole: String, Codable, Equatable, Sendable {
    case f407MasterGateway = "f407_master_gateway"
    case f103TempSlave = "f103_temp_slave"
    case f103MotorSlave = "f103_motor_slave"
    case f407MotionCANNode = "f407_motion_can_node"
}

public struct JointCoSimPinBinding: Codable, Equatable, Sendable {
    public let peripheral: String
    public let signal: String
    public let pin: String
    public let alternateFunction: Int?

    public init(peripheral: String, signal: String, pin: String, alternateFunction: Int? = nil) {
        self.peripheral = peripheral
        self.signal = signal
        self.pin = pin.uppercased()
        self.alternateFunction = alternateFunction
    }
}

public struct JointCoSimNodeBlueprint: Codable, Equatable, Sendable {
    public let nodeIndex: Int
    public let name: String
    public let profile: BoardProfile
    public let role: JointCoSimNodeRole
    public let rs485StationAddress: UInt8?
    public let canNodeID: UInt32?
    public let pinBindings: [JointCoSimPinBinding]
    public let transceivers: [String]

    public init(
        nodeIndex: Int,
        name: String,
        profile: BoardProfile,
        role: JointCoSimNodeRole,
        rs485StationAddress: UInt8? = nil,
        canNodeID: UInt32? = nil,
        pinBindings: [JointCoSimPinBinding],
        transceivers: [String]
    ) {
        self.nodeIndex = nodeIndex
        self.name = name
        self.profile = profile
        self.role = role
        self.rs485StationAddress = rs485StationAddress
        self.canNodeID = canNodeID
        self.pinBindings = pinBindings
        self.transceivers = transceivers
    }
}

public struct JointCoSimVirtualNetworkConfig: Codable, Equatable, Sendable {
    public let switchName: String
    public let mqttServiceName: String
    public let modbusTCPPeerName: String
    /// 必须为 true，禁止将联合样例接入宿主物理网络。
    public let isolatedLocalOnly: Bool

    public init(
        switchName: String = "LAN-SW0",
        mqttServiceName: String = "MQTT-Lab-0",
        modbusTCPPeerName: String = "PLC-ModbusTCP-0",
        isolatedLocalOnly: Bool = true
    ) {
        self.switchName = switchName
        self.mqttServiceName = mqttServiceName
        self.modbusTCPPeerName = modbusTCPPeerName
        self.isolatedLocalOnly = isolatedLocalOnly
    }
}

public struct JointCoSimTopologySpec: Codable, Equatable, Sendable {
    public let name: String
    public let nodes: [JointCoSimNodeBlueprint]
    public let virtualNetwork: JointCoSimVirtualNetworkConfig

    public init(
        name: String,
        nodes: [JointCoSimNodeBlueprint],
        virtualNetwork: JointCoSimVirtualNetworkConfig = JointCoSimVirtualNetworkConfig()
    ) {
        self.name = name
        self.nodes = nodes
        self.virtualNetwork = virtualNetwork
    }

    /// v0.39.0 标准 4 节点联合样例拓扑：
    /// - Node 0: F407 主站（RS485 USART1 PA9/PA10 + DE PB5，避开与 ETH RMII_MDIO PA2 冲突；CAN1 PD0/PD1 AF9；ETH RMII）
    /// - Node 1: F103 温度节点（RS485 USART1 PA9/PA10 + DE PA8，站号 1）
    /// - Node 2: F103 电机节点（RS485 USART1 PA9/PA10 + DE PA8，站号 2）
    /// - Node 3: F407 运动节点（CAN1 PD0/PD1 AF9，ID 0x201）
    /// - 隔离本地虚拟交换机 -> MQTT 服务 + Modbus TCP 对端
    public static let standardFourNode: JointCoSimTopologySpec = JointCoSimTopologySpec(
        name: "F407主站-双F103(RS485)-F407运动(CAN)-隔离虚拟网络",
        nodes: [
            JointCoSimNodeBlueprint(
                nodeIndex: 0,
                name: "F407 主站",
                profile: .xyd407,
                role: .f407MasterGateway,
                rs485StationAddress: 0,
                canNodeID: 0x101,
                pinBindings: [
                    // RS485 使用 USART1 (PA9/PA10 AF7) + DE (PB5)，显式避开 RMII_MDIO (PA2)
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "TX", pin: "PA9", alternateFunction: 7),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "RX", pin: "PA10", alternateFunction: 7),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "DE", pin: "PB5", alternateFunction: nil),
                    // CAN1 使用 PD0/PD1 (AF9)
                    JointCoSimPinBinding(peripheral: "CAN1", signal: "RX", pin: "PD0", alternateFunction: 9),
                    JointCoSimPinBinding(peripheral: "CAN1", signal: "TX", pin: "PD1", alternateFunction: 9),
                    // ETH RMII (AF11)
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "REF_CLK", pin: "PA1", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "MDIO", pin: "PA2", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "CRS_DV", pin: "PA7", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "MDC", pin: "PC1", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "RXD0", pin: "PC4", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "RXD1", pin: "PC5", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "TX_EN", pin: "PB11", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "TXD0", pin: "PB12", alternateFunction: 11),
                    JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "TXD1", pin: "PB13", alternateFunction: 11)
                ],
                transceivers: ["RS485-SP3485", "CAN1-TJA1050", "ETH-LAN8720A"]
            ),
            JointCoSimNodeBlueprint(
                nodeIndex: 1,
                name: "F103 温度节点",
                profile: .mini103,
                role: .f103TempSlave,
                rs485StationAddress: 1,
                canNodeID: nil,
                pinBindings: [
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "TX", pin: "PA9", alternateFunction: nil),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "RX", pin: "PA10", alternateFunction: nil),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "DE", pin: "PA8", alternateFunction: nil)
                ],
                transceivers: ["RS485-SP3485"]
            ),
            JointCoSimNodeBlueprint(
                nodeIndex: 2,
                name: "F103 电机节点",
                profile: .mini103,
                role: .f103MotorSlave,
                rs485StationAddress: 2,
                canNodeID: nil,
                pinBindings: [
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "TX", pin: "PA9", alternateFunction: nil),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "RX", pin: "PA10", alternateFunction: nil),
                    JointCoSimPinBinding(peripheral: "RS485_USART1", signal: "DE", pin: "PA8", alternateFunction: nil)
                ],
                transceivers: ["RS485-SP3485"]
            ),
            JointCoSimNodeBlueprint(
                nodeIndex: 3,
                name: "F407 运动节点",
                profile: .xyd407,
                role: .f407MotionCANNode,
                rs485StationAddress: nil,
                canNodeID: 0x201,
                pinBindings: [
                    JointCoSimPinBinding(peripheral: "CAN1", signal: "RX", pin: "PD0", alternateFunction: 9),
                    JointCoSimPinBinding(peripheral: "CAN1", signal: "TX", pin: "PD1", alternateFunction: 9)
                ],
                transceivers: ["CAN1-TJA1050"]
            )
        ],
        virtualNetwork: JointCoSimVirtualNetworkConfig()
    )
}

public enum JointCoSimValidationErrorKind: String, Codable, Equatable, Sendable {
    case invalidTopology = "invalid_topology"
    case pinMultiplexConflict = "pin_multiplex_conflict"
    case unsupportedPinForBoard = "unsupported_pin_for_board"
    case invalidAlternateFunction = "invalid_alternate_function"
    case duplicateTransceiver = "duplicate_transceiver"
    case duplicateRS485Station = "duplicate_rs485_station"
    case hostNetworkForbidden = "host_network_forbidden"
}

public struct JointCoSimValidationIssue: Codable, Equatable, Sendable {
    public let nodeIndex: Int?
    public let nodeName: String
    public let kind: JointCoSimValidationErrorKind
    public let detail: String

    public init(nodeIndex: Int?, nodeName: String, kind: JointCoSimValidationErrorKind, detail: String) {
        self.nodeIndex = nodeIndex
        self.nodeName = nodeName
        self.kind = kind
        self.detail = detail
    }
}

/// 联合样例启用前按板型检查引脚复用、收发器占用、RS485 站号唯一性与隔离本地网络约束。
public enum JointCoSimPinTransceiverValidator {
    private static func supports(_ pin: Pin, on profile: BoardProfile) -> Bool {
        switch profile {
        case .xyd407: return pin.port != "H"
        case .mini103: return pin.port == "A" || pin.port == "B" || (pin.port == "C" && pin.number >= 13)
        }
    }

    public static func validate(_ spec: JointCoSimTopologySpec) -> [JointCoSimValidationIssue] {
        var issues: [JointCoSimValidationIssue] = []

        if !spec.virtualNetwork.isolatedLocalOnly {
            issues.append(JointCoSimValidationIssue(
                nodeIndex: nil,
                nodeName: spec.virtualNetwork.switchName,
                kind: .hostNetworkForbidden,
                detail: "联合样例网络侧仅允许连接隔离的本地虚拟服务（MQTT / Modbus TCP），禁止接入宿主物理网络。"
            ))
        }

        // 脚本按固定角色索引轮询。不能让缺失的节点或错误的站号被脚本中的常量代替。
        let template = JointCoSimTopologySpec.standardFourNode.nodes
        if spec.nodes.count != template.count {
            issues.append(.init(nodeIndex: nil, nodeName: spec.name, kind: .invalidTopology,
                                detail: "联合样例需要 4 个节点，实际为 \(spec.nodes.count) 个。"))
        }
        for (expected, node) in zip(template, spec.nodes) {
            if node.nodeIndex != expected.nodeIndex || node.profile != expected.profile
                || node.role != expected.role || node.rs485StationAddress != expected.rs485StationAddress
                || node.canNodeID != expected.canNodeID {
                issues.append(.init(nodeIndex: node.nodeIndex, nodeName: node.name, kind: .invalidTopology,
                                    detail: "节点 \(expected.nodeIndex) 的板型、角色、站号或 CAN ID 与四节点样例不符。"))
            }
        }

        var rs485Stations: [UInt8: String] = [:]

        for node in spec.nodes {
            // 1. 同一节点内引脚复用冲突检查
            var pinOwners: [String: JointCoSimPinBinding] = [:]
            for binding in node.pinBindings {
                let pin = Pin(binding.pin)
                let pinName = pin?.description ?? binding.pin.uppercased()
                if pin.map({ supports($0, on: node.profile) }) != true {
                    issues.append(JointCoSimValidationIssue(
                        nodeIndex: node.nodeIndex,
                        nodeName: node.name,
                        kind: .unsupportedPinForBoard,
                        detail: "板型「\(node.profile.name)」不支持引脚 \(pinName)（外设 \(binding.peripheral)）。"
                    ))
                }
                if node.profile == .mini103, let af = binding.alternateFunction {
                    issues.append(JointCoSimValidationIssue(
                        nodeIndex: node.nodeIndex,
                        nodeName: node.name,
                        kind: .invalidAlternateFunction,
                        detail: "STM32F103C8T6 使用 AFIO 重映射，不支持 F407 风格 AF\(af) 编号（引脚 \(pinName)）。"
                    ))
                }
                if node.profile == .xyd407, let pin, let af = binding.alternateFunction,
                   !PinAlternateFunctions.options(for: pin).contains(where: { $0.af == af }) {
                    issues.append(.init(nodeIndex: node.nodeIndex, nodeName: node.name, kind: .invalidAlternateFunction,
                                        detail: "\(pinName) 不支持 AF\(af)。"))
                }
                if let existing = pinOwners[pinName] {
                    issues.append(JointCoSimValidationIssue(
                        nodeIndex: node.nodeIndex,
                        nodeName: node.name,
                        kind: .pinMultiplexConflict,
                        detail: "引脚 \(pinName) 被「\(existing.peripheral).\(existing.signal)」与「\(binding.peripheral).\(binding.signal)」同时占用。"
                    ))
                } else {
                    pinOwners[pinName] = binding
                }
            }

            // 2. 同一节点内收发器重复占用检查
            var seenTransceivers = Set<String>()
            for txr in node.transceivers {
                if !seenTransceivers.insert(txr).inserted {
                    issues.append(JointCoSimValidationIssue(
                        nodeIndex: node.nodeIndex,
                        nodeName: node.name,
                        kind: .duplicateTransceiver,
                        detail: "收发器「\(txr)」在同一节点重复占用。"
                    ))
                }
            }

            // 3. RS485 从站站号唯一性检查（站号 0 为主站，1..247 为从站）
            if let addr = node.rs485StationAddress, addr > 0 {
                if let prev = rs485Stations[addr] {
                    issues.append(JointCoSimValidationIssue(
                        nodeIndex: node.nodeIndex,
                        nodeName: node.name,
                        kind: .duplicateRS485Station,
                        detail: "RS485 从站站号 \(addr) 与节点「\(prev)」冲突。"
                    ))
                } else {
                    rs485Stations[addr] = node.name
                }
            }
        }

        return issues
    }
}

/// 4 节点联合样例同步执行器：在统一虚拟时间引擎上执行 RS485 轮询、CAN 运动同步与隔离虚拟交换机（MQTT + Modbus TCP）上报，
/// 支持冷启动重放 N 次并输出确定性对比报告。
public enum JointCoSimScenarioRunner {
    public static func runOnce(
        runIndex: Int,
        spec: JointCoSimTopologySpec = .standardFourNode,
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration()
    ) throws -> SyncReplayRunTrace {
        let issues = JointCoSimPinTransceiverValidator.validate(spec)
        if let first = issues.first {
            throw LabFailure("联合样例拓扑前检失败：\(first.detail)")
        }

        var engine = MultiMCUSyncTimeEngine(nodeNames: spec.nodes.map(\.name), syncConfig: syncConfig)
        // 共用 RS485 编码器生成实际线上顺序的 CRC，避免重复重放同一条错误帧。
        func frame(_ address: UInt8, _ data: [UInt8]) -> String {
            RS485ModbusCodec.hexString(RS485ModbusCodec.makeFrame(address: address, function: 3, payload: data))
        }
        // 阶段 1：F407 主站经 RS485 轮询 F103 温度节点 (站号 1) 与 F103 电机节点 (站号 2)
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "RS485", payloadHex: frame(1, [0, 1, 0, 1]), propagationDelayNS: 500_000, priorityKey: 1)
        _ = try engine.advanceToNextVisibleEvent()
        engine.recordSRAMWord(nodeIndex: 1, address: 0x2000_0000, value: 0x0000_00FA) // 25.0 °C
        engine.scheduleMessage(sourceNodeIndex: 1, targetNodeIndex: 0, channel: "RS485", payloadHex: frame(1, [2, 0, 0xFA]), propagationDelayNS: 400_000, priorityKey: 1)
        _ = try engine.advanceToNextVisibleEvent()

        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 2, channel: "RS485", payloadHex: frame(2, [0, 2, 0, 1]), propagationDelayNS: 500_000, priorityKey: 1)
        _ = try engine.advanceToNextVisibleEvent()
        engine.recordSRAMWord(nodeIndex: 2, address: 0x2000_0000, value: 0x0000_0708) // 180.0 RPM
        engine.scheduleMessage(sourceNodeIndex: 2, targetNodeIndex: 0, channel: "RS485", payloadHex: frame(2, [2, 7, 8]), propagationDelayNS: 400_000, priorityKey: 1)
        _ = try engine.advanceToNextVisibleEvent()

        // 阶段 2：F407 主站与第四节点 F407 运动节点经 CAN 总线同步（含同同步点仲裁裁决）
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 3, channel: "CAN1", payloadHex: "010100FA0708", propagationDelayNS: 300_000, priorityKey: 0x101)
        engine.scheduleMessage(sourceNodeIndex: 3, targetNodeIndex: 0, channel: "CAN1", payloadHex: "020107080001", propagationDelayNS: 300_000, priorityKey: 0x201)
        _ = try engine.advanceToNextVisibleEvent()
        engine.recordSRAMWord(nodeIndex: 3, address: 0x2000_0000, value: 0x0101_0708)

        // 阶段 3：F407 主站汇总状态并通过隔离虚拟交换机推送至本地 MQTT 服务与 Modbus TCP 对端
        engine.recordSRAMWord(nodeIndex: 0, address: 0x2000_0000, value: 0x00FA_0708)
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: nil, channel: "VSWITCH:MQTT", payloadHex: "54454D503D32352E302C52504D3D313830", propagationDelayNS: 250_000, priorityKey: 10)
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: nil, channel: "VSWITCH:MODBUS_TCP", payloadHex: "000100000006010600100708", propagationDelayNS: 250_000, priorityKey: 11)
        _ = try engine.advanceToNextVisibleEvent()
        engine.pause(reason: .syncPointReached)

        return engine.exportReplayTrace(
            runIndex: runIndex,
            hostWallTimestamp: Date().addingTimeInterval(Double(runIndex) * 1.37),
            tempSessionID: "tmp-joint-\(UUID().uuidString)"
        )
    }

    public static func runColdReplaySuite(
        count: Int = 10,
        spec: JointCoSimTopologySpec = .standardFourNode,
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration()
    ) throws -> (runs: [SyncReplayRunTrace], report: SyncReplayComparisonReport) {
        guard count >= 2 else { throw LabFailure("确定性重放对比至少需要 2 次冷启动运行。") }
        let runs = try (0..<count).map { idx in
            try runOnce(runIndex: idx, spec: spec, syncConfig: syncConfig)
        }
        return (runs, SyncReplayComparator.compare(runs: runs))
    }
}

#if canImport(CryptoKit) || canImport(Crypto)
extension BoardNetwork {
    /// 在 Renode 同一仿真实例中冷启动重放同一多板工程 `runs` 次（默认 10 次），
    /// 每次应用 `RenodeSyncConfiguration`（`SetGlobalSerialExecution` / `SetGlobalQuantum` / `SetSeed`），
    /// 剔除宿主墙钟时间与临时目录 ID 后比对所有节点的事件次序、报文内容与关键 SRAM 摘要。
    public func runDeterministicReplayTrial(
        install: RenodeInstallation,
        runs: Int = 10,
        milliseconds: Int = 25,
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration()
    ) throws -> (traces: [SyncReplayRunTrace], report: SyncReplayComparisonReport) {
        try validate()
        guard runs >= 2 else {
            throw LabFailure("确定性重放对比至少需要 2 次冷启动运行。")
        }
        var traces: [SyncReplayRunTrace] = []
        traces.reserveCapacity(runs)

        for runIdx in 0..<runs {
            let session = try MultiMCUDebugSession(
                install: install,
                network: self,
                singleStepPolicy: .freezePeersAndHoldInFlight,
                syncConfig: syncConfig
            )
            defer { session.stop() }
            let contexts = try session.advanceAll(milliseconds: milliseconds)

            var normalizedEvents: [NormalizedSyncEvent] = []
            var seq: UInt64 = 1
            for ctx in contexts {
                let m0 = ctx.markerWord ?? 0
                let m1 = ctx.replyWord ?? 0
                normalizedEvents.append(NormalizedSyncEvent(
                    sequence: seq,
                    virtualTimeNS: UInt64(milliseconds) * 1_000_000,
                    nodeIndex: ctx.nodeIndex,
                    nodeName: ctx.name,
                    kind: .sramCommitted,
                    channel: link.rawValue,
                    payloadHex: String(format: "PC=%08X,M0=%08X,M1=%08X", ctx.lastPC, m0, m1)
                ))
                seq &+= 1
            }

            var sramDigests: [Int: String] = [:]
            for ctx in contexts {
                let m0 = ctx.markerWord ?? 0
                let m1 = ctx.replyWord ?? 0
                sramDigests[ctx.nodeIndex] = DeterministicDigest.sramWordsDigest([ctx.lastPC, m0, m1])
            }

            traces.append(SyncReplayRunTrace(
                runIndex: runIdx,
                randomSeed: syncConfig.randomSeed,
                globalQuantumUS: syncConfig.globalQuantumUS,
                hostWallTimestampIgnored: Date().timeIntervalSince1970,
                tempSessionIDIgnored: session.tempDirectoryURL.lastPathComponent,
                events: normalizedEvents,
                sramDigests: sramDigests,
                prematureDeliveryCount: 0
            ))
        }

        return (traces, SyncReplayComparator.compare(runs: traces))
    }
}
#endif
