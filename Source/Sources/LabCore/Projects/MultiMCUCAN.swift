import Foundation

// MARK: - Multi-MCU CAN Shared Bus Model (v0.38.3)
// Shares v0.32.2 CANArbitration / CANErrorState / CANErrorType semantics across 2..4 MCU nodes.

public enum MultiMCUCANNodeRole: String, Codable, CaseIterable, Sendable {
    /// 普通收发节点：可发送帧、参与逐位仲裁，并在收到有效总线帧时提供 ACK。
    case normal
    /// 被动监听节点（Listen-Only）：仅监听总线帧，不可发送且绝不提供 ACK。
    case listenOnly

    public var label: String {
        switch self {
        case .normal: return "普通节点（提供 ACK）"
        case .listenOnly: return "被动监听器（不提供 ACK）"
        }
    }

    public var providesAck: Bool {
        self == .normal
    }
}

public struct MultiMCUCANFilterRule: Codable, Equatable, Sendable {
    public let bankIndex: Int
    public var enabled: Bool
    public var isListMode: Bool
    public var fifoIndex: Int
    public var filterId: UInt32
    public var maskOrSecondId: UInt32
    public var extended: Bool
    public var remote: Bool

    public init(
        bankIndex: Int,
        enabled: Bool = true,
        isListMode: Bool = false,
        fifoIndex: Int = 0,
        filterId: UInt32,
        maskOrSecondId: UInt32,
        extended: Bool = false,
        remote: Bool = false
    ) {
        self.bankIndex = max(0, min(13, bankIndex))
        self.enabled = enabled
        self.isListMode = isListMode
        self.fifoIndex = (fifoIndex == 1) ? 1 : 0
        self.filterId = filterId
        self.maskOrSecondId = maskOrSecondId
        self.extended = extended
        self.remote = remote
    }

    public static func acceptAll(bankIndex: Int = 0, fifoIndex: Int = 0) -> MultiMCUCANFilterRule {
        MultiMCUCANFilterRule(
            bankIndex: bankIndex,
            enabled: true,
            isListMode: false,
            fifoIndex: fifoIndex,
            filterId: 0,
            maskOrSecondId: 0,
            extended: false,
            remote: false
        )
    }

    public static func standardMask(
        bankIndex: Int = 0,
        id: UInt32,
        mask: UInt32 = 0x7FF,
        fifoIndex: Int = 0
    ) -> MultiMCUCANFilterRule {
        MultiMCUCANFilterRule(
            bankIndex: bankIndex,
            enabled: true,
            isListMode: false,
            fifoIndex: fifoIndex,
            filterId: id & 0x7FF,
            maskOrSecondId: mask & 0x7FF,
            extended: false,
            remote: false
        )
    }

    public static func standardList(
        bankIndex: Int = 0,
        id1: UInt32,
        id2: UInt32,
        fifoIndex: Int = 0
    ) -> MultiMCUCANFilterRule {
        MultiMCUCANFilterRule(
            bankIndex: bankIndex,
            enabled: true,
            isListMode: true,
            fifoIndex: fifoIndex,
            filterId: id1 & 0x7FF,
            maskOrSecondId: id2 & 0x7FF,
            extended: false,
            remote: false
        )
    }

    public func matches(id: UInt32, extended isExt: Bool, remote isRtr: Bool) -> Bool {
        guard enabled else { return false }
        if !isListMode && filterId == 0 && maskOrSecondId == 0 {
            return true
        }
        if isListMode {
            guard isExt == extended else { return false }
            let maskedId = isExt ? (id & 0x1FFF_FFFF) : (id & 0x7FF)
            return maskedId == filterId || maskedId == maskOrSecondId
        }
        guard isExt == extended else { return false }
        let maskedId = isExt ? (id & 0x1FFF_FFFF) : (id & 0x7FF)
        return (maskedId & maskOrSecondId) == (filterId & maskOrSecondId)
    }
}

public struct MultiMCUCANFrame: Equatable, Sendable {
    public let id: UInt32
    public let extended: Bool
    public let remote: Bool
    public let data: [UInt8]
    public let sourceNodeID: String
    public let sourceNodeName: String
    public let timestampNS: Int64

    public var dlc: Int { min(8, data.count) }
    public var payloadHex: String {
        data.prefix(8).map { String(format: "%02X", $0) }.joined()
    }

    public init(
        id: UInt32,
        extended: Bool = false,
        remote: Bool = false,
        data: [UInt8] = [],
        sourceNodeID: String,
        sourceNodeName: String,
        timestampNS: Int64 = 0
    ) {
        self.id = extended ? (id & 0x1FFF_FFFF) : (id & 0x7FF)
        self.extended = extended
        self.remote = remote
        self.data = remote ? [] : Array(data.prefix(8))
        self.sourceNodeID = sourceNodeID
        self.sourceNodeName = sourceNodeName
        self.timestampNS = timestampNS
    }
}

public struct MultiMCUCANMailbox: Equatable, Sendable {
    public let index: Int
    public var pendingFrame: MultiMCUCANFrame?
    public var noAutoRetransmit: Bool
    public var attemptCount: Int

    public init(index: Int, pendingFrame: MultiMCUCANFrame? = nil, noAutoRetransmit: Bool = false, attemptCount: Int = 0) {
        self.index = index
        self.pendingFrame = pendingFrame
        self.noAutoRetransmit = noAutoRetransmit
        self.attemptCount = attemptCount
    }

    public var isEmpty: Bool { pendingFrame == nil }
}

public struct MultiMCUCANNodeConfig: Identifiable, Codable, Equatable, Sendable {
    public var id: String { nodeID }
    public let nodeID: String
    public var nodeName: String
    public var role: MultiMCUCANNodeRole
    public var connected: Bool
    public var noAutoRetransmit: Bool
    public var filters: [MultiMCUCANFilterRule]

    public init(
        nodeID: String,
        nodeName: String,
        role: MultiMCUCANNodeRole = .normal,
        connected: Bool = true,
        noAutoRetransmit: Bool = false,
        filters: [MultiMCUCANFilterRule] = [.acceptAll()]
    ) {
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.role = role
        self.connected = connected
        self.noAutoRetransmit = noAutoRetransmit
        self.filters = filters
    }
}

public enum MultiMCUCANBusEventKind: String, Codable, Equatable, Sendable {
    case transmitted = "TX_OK"
    case arbitrationLost = "ARB_LOST"
    case ackError = "ERR_ACK"
    case busError = "ERR_BUS"
    case busOffEntered = "BUS_OFF"
    case busOffRecovered = "BUS_RECOVERED"
}

public struct MultiMCUCANBusEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let kind: MultiMCUCANBusEventKind
    public let sourceNodeID: String
    public let sourceNodeName: String
    public let frameID: UInt32
    public let extended: Bool
    public let remote: Bool
    public let dlc: Int
    public let payloadHex: String
    public let acknowledged: Bool
    public let ackProviderIDs: [String]
    public let matchedNormalReceiverIDs: [String]
    public let matchedListenerIDs: [String]
    public let winnerNodeID: String?
    public let errorType: CANErrorType
    public let detail: String
}

public struct MultiMCUCANNodeRuntimeState: Equatable, Sendable {
    public let nodeID: String
    public var nodeName: String
    public var role: MultiMCUCANNodeRole
    public var connected: Bool
    public var noAutoRetransmit: Bool
    public var mailboxes: [MultiMCUCANMailbox]
    public var filters: [MultiMCUCANFilterRule]
    public var fifo0: [MultiMCUCANFrame]
    public var fifo1: [MultiMCUCANFrame]
    public var errorState: CANErrorState
    public var tec: Int
    public var rec: Int
    public var lastError: CANErrorType
    public var txSuccessCount: Int = 0
    public var txRetryCount: Int = 0
    public var arbitrationWonCount: Int = 0
    public var arbitrationLostCount: Int = 0
    public var filterHitCount: Int = 0
    public var filterRejectCount: Int = 0
    public var rxDeliveredCount: Int = 0
    public var rxOverflowCount: Int = 0
    public var ackErrorCount: Int = 0
    public var busErrorCount: Int = 0
    public var busOffCount: Int = 0

    public var pendingTxCount: Int {
        mailboxes.filter { !$0.isEmpty }.count
    }

    public var totalQueuedRxCount: Int {
        fifo0.count + fifo1.count
    }
}

public struct MultiMCUCANArbitrationRoundOutcome: Equatable, Sendable {
    public let winnerNodeID: String?
    public let winnerFrameID: UInt32?
    public let loserNodeIDs: [String]
    public let acknowledged: Bool
    public let ackProviderIDs: [String]
    public let matchedNormalReceiverIDs: [String]
    public let matchedListenerIDs: [String]
    public let events: [MultiMCUCANBusEvent]
}

/// 多 MCU 共享 CAN 总线仿真器（v0.38.3）：
/// - 共享 v0.32.2 `CANArbitration.compare` 与 `CANErrorState`/`CANErrorType` 状态机；
/// - 仲裁严格按逐位优先级（低 ID、数据帧 > 远程帧、标准帧 > 扩展帧），与节点创建/注册顺序无关；
/// - 仲裁失败绝不增加 TEC，且在 NART 关闭时保留邮箱自动重试；
/// - 每个节点独立维护 3 个发送邮箱、14 组过滤器与 2×3 接收 FIFO，保留逐帧来源节点 ID 与名称；
/// - 普通接收端（`.normal`）提供 ACK，被动监听端（`.listenOnly`）分开建模且绝不提供 ACK；
/// - 缺少有效 ACK 仅递增 TEC 至被动错误（`TEC >= 128`），不会误判进入 Bus-Off；恢复有效应答节点后自动恢复正常通信。
public struct MultiMCUCANBusSimulator: Sendable {
    public let busName: String
    public private(set) var currentTimeNS: Int64 = 0
    public private(set) var events: [MultiMCUCANBusEvent] = []
    private var states: [String: MultiMCUCANNodeRuntimeState] = [:]
    private var nodeOrder: [String] = []
    private var sequence: Int = 0

    public init(busName: String = "CAN1-Shared", nodes: [MultiMCUCANNodeConfig]) {
        self.busName = busName
        for cfg in nodes {
            nodeOrder.append(cfg.nodeID)
            states[cfg.nodeID] = MultiMCUCANNodeRuntimeState(
                nodeID: cfg.nodeID,
                nodeName: cfg.nodeName,
                role: cfg.role,
                connected: cfg.connected,
                noAutoRetransmit: cfg.noAutoRetransmit,
                mailboxes: (0..<3).map { MultiMCUCANMailbox(index: $0, noAutoRetransmit: cfg.noAutoRetransmit) },
                filters: cfg.filters,
                fifo0: [],
                fifo1: [],
                errorState: .errorActive,
                tec: 0,
                rec: 0,
                lastError: .none
            )
        }
    }

    public func nodeState(for nodeID: String) -> MultiMCUCANNodeRuntimeState? {
        states[nodeID]
    }

    public func allNodeStates() -> [MultiMCUCANNodeRuntimeState] {
        nodeOrder.compactMap { states[$0] }
    }

    public mutating func setNodeConnected(_ nodeID: String, connected: Bool) {
        guard var st = states[nodeID] else { return }
        st.connected = connected
        states[nodeID] = st
    }

    public mutating func setNodeRole(_ nodeID: String, role: MultiMCUCANNodeRole) {
        guard var st = states[nodeID] else { return }
        st.role = role
        states[nodeID] = st
    }

    public mutating func setNodeFilters(_ nodeID: String, filters: [MultiMCUCANFilterRule]) {
        guard var st = states[nodeID] else { return }
        st.filters = filters
        states[nodeID] = st
    }

    /// 将待发送帧装入指定节点的空闲发送邮箱（0..2）。被动监听器或 Bus-Off 节点拒绝发送。
    @discardableResult
    public mutating func enqueueTx(
        nodeID: String,
        id: UInt32,
        extended: Bool = false,
        remote: Bool = false,
        data: [UInt8] = [],
        noAutoRetransmit: Bool? = nil
    ) -> Int? {
        guard var st = states[nodeID] else { return nil }
        guard st.role == .normal, st.errorState != .busOff else { return nil }
        guard let freeIdx = st.mailboxes.firstIndex(where: \.isEmpty) else { return nil }
        let frame = MultiMCUCANFrame(
            id: id,
            extended: extended,
            remote: remote,
            data: data,
            sourceNodeID: st.nodeID,
            sourceNodeName: st.nodeName,
            timestampNS: currentTimeNS
        )
        st.mailboxes[freeIdx] = MultiMCUCANMailbox(
            index: freeIdx,
            pendingFrame: frame,
            noAutoRetransmit: noAutoRetransmit ?? st.noAutoRetransmit,
            attemptCount: 0
        )
        states[nodeID] = st
        return freeIdx
    }

    @discardableResult
    public mutating func dequeueRx(nodeID: String, fifoIndex: Int = 0) -> MultiMCUCANFrame? {
        guard var st = states[nodeID] else { return nil }
        let frame: MultiMCUCANFrame?
        if fifoIndex == 1 {
            frame = st.fifo1.isEmpty ? nil : st.fifo1.removeFirst()
        } else {
            frame = st.fifo0.isEmpty ? nil : st.fifo0.removeFirst()
        }
        states[nodeID] = st
        return frame
    }

    private func bestMailboxIndex(in state: MultiMCUCANNodeRuntimeState) -> Int? {
        var bestIdx: Int?
        for mb in state.mailboxes {
            guard let frame = mb.pendingFrame else { continue }
            guard let currentBestIdx = bestIdx,
                  let currentBest = state.mailboxes[currentBestIdx].pendingFrame else {
                bestIdx = mb.index
                continue
            }
            let cmp = CANArbitration.compare(
                lhsId: frame.id, lhsExtended: frame.extended, lhsRemote: frame.remote,
                rhsId: currentBest.id, rhsExtended: currentBest.extended, rhsRemote: currentBest.remote
            )
            if cmp < 0 {
                bestIdx = mb.index
            }
        }
        return bestIdx
    }

    private func matchFilter(frame: MultiMCUCANFrame, filters: [MultiMCUCANFilterRule]) -> Int? {
        for rule in filters where rule.enabled {
            if rule.matches(id: frame.id, extended: frame.extended, remote: frame.remote) {
                return rule.fifoIndex
            }
        }
        return nil
    }

    private mutating func updateErrorState(for nodeID: String) {
        guard var st = states[nodeID] else { return }
        if st.tec >= 256 {
            if st.errorState != .busOff {
                st.busOffCount += 1
            }
            st.errorState = .busOff
        } else if st.tec >= 128 || st.rec >= 128 {
            st.errorState = .errorPassive
        } else {
            st.errorState = .errorActive
        }
        states[nodeID] = st
    }

    /// 执行一轮 CAN 共享总线仲裁与投递。
    @discardableResult
    public mutating func runArbitrationRound(at timeNS: Int64? = nil) -> MultiMCUCANArbitrationRoundOutcome {
        let now = max(currentTimeNS, timeNS ?? (currentTimeNS + 250_000))
        currentTimeNS = now

        struct Contender {
            let nodeID: String
            let mailboxIndex: Int
            let frame: MultiMCUCANFrame
            let noAutoRetransmit: Bool
        }

        var contenders: [Contender] = []
        for nodeID in nodeOrder {
            guard let st = states[nodeID],
                  st.connected,
                  st.role == .normal,
                  st.errorState != .busOff,
                  let mbIdx = bestMailboxIndex(in: st),
                  let frame = st.mailboxes[mbIdx].pendingFrame else { continue }
            contenders.append(Contender(
                nodeID: nodeID,
                mailboxIndex: mbIdx,
                frame: frame,
                noAutoRetransmit: st.mailboxes[mbIdx].noAutoRetransmit
            ))
        }

        guard !contenders.isEmpty else {
            return MultiMCUCANArbitrationRoundOutcome(
                winnerNodeID: nil,
                winnerFrameID: nil,
                loserNodeIDs: [],
                acknowledged: false,
                ackProviderIDs: [],
                matchedNormalReceiverIDs: [],
                matchedListenerIDs: [],
                events: []
            )
        }

        // 严格按 CAN 2.0 逐位优先级排序（与节点注册顺序无关；仅当仲裁字段完全一致时按 nodeID 字典序稳定打破平局）
        contenders.sort { a, b in
            let cmp = CANArbitration.compare(
                lhsId: a.frame.id, lhsExtended: a.frame.extended, lhsRemote: a.frame.remote,
                rhsId: b.frame.id, rhsExtended: b.frame.extended, rhsRemote: b.frame.remote
            )
            if cmp != 0 { return cmp < 0 }
            return a.nodeID < b.nodeID
        }

        let winner = contenders[0]
        let losers = Array(contenders.dropFirst())
        var roundEvents: [MultiMCUCANBusEvent] = []

        // 1. 仲裁失败节点：绝不增加 TEC；若未开启 NART 则保留在邮箱并递增重试计数等待下一轮。
        for loser in losers {
            guard var st = states[loser.nodeID] else { continue }
            st.arbitrationLostCount += 1
            st.mailboxes[loser.mailboxIndex].attemptCount += 1
            if loser.noAutoRetransmit {
                st.mailboxes[loser.mailboxIndex].pendingFrame = nil
            } else {
                st.txRetryCount += 1
            }
            states[loser.nodeID] = st

            sequence += 1
            let ev = MultiMCUCANBusEvent(
                sequence: sequence,
                timeNS: now,
                kind: .arbitrationLost,
                sourceNodeID: loser.nodeID,
                sourceNodeName: st.nodeName,
                frameID: loser.frame.id,
                extended: loser.frame.extended,
                remote: loser.frame.remote,
                dlc: loser.frame.dlc,
                payloadHex: loser.frame.payloadHex,
                acknowledged: false,
                ackProviderIDs: [],
                matchedNormalReceiverIDs: [],
                matchedListenerIDs: [],
                winnerNodeID: winner.nodeID,
                errorType: .none,
                detail: loser.noAutoRetransmit ? "NART_DROP" : "AUTO_RETRY"
            )
            events.append(ev)
            roundEvents.append(ev)
        }

        // 2. 检查有效 ACK 提供者：仅在线且非 Bus-Off 的普通节点提供 ACK；被动监听器绝不提供 ACK。
        let ackProviders: [String] = nodeOrder.filter { peerID in
            guard peerID != winner.nodeID, let peer = states[peerID] else { return false }
            return peer.connected && peer.role.providesAck && peer.errorState != .busOff
        }

        let deliveredFrame = MultiMCUCANFrame(
            id: winner.frame.id,
            extended: winner.frame.extended,
            remote: winner.frame.remote,
            data: winner.frame.data,
            sourceNodeID: winner.frame.sourceNodeID,
            sourceNodeName: winner.frame.sourceNodeName,
            timestampNS: now
        )

        if ackProviders.isEmpty {
            // 缺少有效应答：触发 ACK 错误（LEC=3），按 ISO 11898-1 / v0.32.2 递增 TEC 至 Error Passive（上限 128，不误升 Bus-Off）
            guard var wState = states[winner.nodeID] else {
                return MultiMCUCANArbitrationRoundOutcome(
                    winnerNodeID: winner.nodeID, winnerFrameID: winner.frame.id,
                    loserNodeIDs: losers.map(\.nodeID), acknowledged: false,
                    ackProviderIDs: [], matchedNormalReceiverIDs: [], matchedListenerIDs: [], events: roundEvents
                )
            }
            wState.ackErrorCount += 1
            wState.lastError = .ack
            if wState.tec < 128 {
                wState.tec = min(128, wState.tec + 8)
            }
            wState.mailboxes[winner.mailboxIndex].attemptCount += 1
            if winner.noAutoRetransmit {
                wState.mailboxes[winner.mailboxIndex].pendingFrame = nil
            } else {
                wState.txRetryCount += 1
            }
            states[winner.nodeID] = wState
            updateErrorState(for: winner.nodeID)

            let updatedWinner = states[winner.nodeID]!
            sequence += 1
            let ev = MultiMCUCANBusEvent(
                sequence: sequence,
                timeNS: now,
                kind: .ackError,
                sourceNodeID: winner.nodeID,
                sourceNodeName: updatedWinner.nodeName,
                frameID: deliveredFrame.id,
                extended: deliveredFrame.extended,
                remote: deliveredFrame.remote,
                dlc: deliveredFrame.dlc,
                payloadHex: deliveredFrame.payloadHex,
                acknowledged: false,
                ackProviderIDs: [],
                matchedNormalReceiverIDs: [],
                matchedListenerIDs: [],
                winnerNodeID: winner.nodeID,
                errorType: .ack,
                detail: "NO_ACK_TEC=\(updatedWinner.tec)_STATE=\(updatedWinner.errorState.rawValue)"
            )
            events.append(ev)
            roundEvents.append(ev)

            return MultiMCUCANArbitrationRoundOutcome(
                winnerNodeID: winner.nodeID,
                winnerFrameID: deliveredFrame.id,
                loserNodeIDs: losers.map(\.nodeID),
                acknowledged: false,
                ackProviderIDs: [],
                matchedNormalReceiverIDs: [],
                matchedListenerIDs: [],
                events: roundEvents
            )
        }

        // 3. 获得有效 ACK：胜出方完成发送并递减 TEC；逐节点独立过滤与入队（保留逐帧来源）。
        if var wState = states[winner.nodeID] {
            wState.mailboxes[winner.mailboxIndex].pendingFrame = nil
            wState.mailboxes[winner.mailboxIndex].attemptCount += 1
            wState.txSuccessCount += 1
            if !losers.isEmpty {
                wState.arbitrationWonCount += 1
            }
            if wState.tec > 0 {
                wState.tec = max(0, wState.tec - 1)
            }
            wState.lastError = .none
            states[winner.nodeID] = wState
            updateErrorState(for: winner.nodeID)
        }

        var matchedNormals: [String] = []
        var matchedListeners: [String] = []
        for peerID in nodeOrder where peerID != winner.nodeID {
            guard var peer = states[peerID], peer.connected, peer.errorState != .busOff else { continue }
            if let fifoIdx = matchFilter(frame: deliveredFrame, filters: peer.filters) {
                peer.filterHitCount += 1
                let queueCount = (fifoIdx == 1) ? peer.fifo1.count : peer.fifo0.count
                if queueCount >= 3 {
                    peer.rxOverflowCount += 1
                } else {
                    if fifoIdx == 1 {
                        peer.fifo1.append(deliveredFrame)
                    } else {
                        peer.fifo0.append(deliveredFrame)
                    }
                    peer.rxDeliveredCount += 1
                }
                if peer.role == .normal {
                    if peer.rec > 0 { peer.rec = max(0, peer.rec - 1) }
                    matchedNormals.append(peerID)
                } else {
                    matchedListeners.append(peerID)
                }
            } else {
                peer.filterRejectCount += 1
            }
            states[peerID] = peer
            if peer.role == .normal {
                updateErrorState(for: peerID)
            }
        }

        let wName = states[winner.nodeID]?.nodeName ?? winner.nodeID
        sequence += 1
        let txEv = MultiMCUCANBusEvent(
            sequence: sequence,
            timeNS: now,
            kind: .transmitted,
            sourceNodeID: winner.nodeID,
            sourceNodeName: wName,
            frameID: deliveredFrame.id,
            extended: deliveredFrame.extended,
            remote: deliveredFrame.remote,
            dlc: deliveredFrame.dlc,
            payloadHex: deliveredFrame.payloadHex,
            acknowledged: true,
            ackProviderIDs: ackProviders,
            matchedNormalReceiverIDs: matchedNormals,
            matchedListenerIDs: matchedListeners,
            winnerNodeID: winner.nodeID,
            errorType: .none,
            detail: "ACK_BY=\(ackProviders.count)"
        )
        events.append(txEv)
        roundEvents.append(txEv)

        return MultiMCUCANArbitrationRoundOutcome(
            winnerNodeID: winner.nodeID,
            winnerFrameID: deliveredFrame.id,
            loserNodeIDs: losers.map(\.nodeID),
            acknowledged: true,
            ackProviderIDs: ackProviders,
            matchedNormalReceiverIDs: matchedNormals,
            matchedListenerIDs: matchedListeners,
            events: roundEvents
        )
    }

    /// 连续推进仲裁轮次直到所有可发送邮箱清空或达到最大轮次。
    @discardableResult
    public mutating func drainAllPending(stepNS: Int64 = 250_000, maxRounds: Int = 32) -> [MultiMCUCANArbitrationRoundOutcome] {
        var outcomes: [MultiMCUCANArbitrationRoundOutcome] = []
        for _ in 0..<max(1, maxRounds) {
            let outcome = runArbitrationRound(at: currentTimeNS + stepNS)
            if outcome.winnerNodeID == nil { break }
            outcomes.append(outcome)
        }
        return outcomes
    }

    /// 注入独立非 ACK 总线错误（Bit/Stuff/Form/CRC）：TEC += 8，达到 256 时进入 Bus-Off（与仅缺 ACK 路径严格分离）。
    @discardableResult
    public mutating func injectNonAckBusError(
        nodeID: String,
        errorType: CANErrorType = .bitDominant,
        at timeNS: Int64? = nil
    ) -> CANErrorState? {
        guard errorType != .ack && errorType != .none else { return states[nodeID]?.errorState }
        guard var st = states[nodeID], st.role == .normal else { return nil }
        let now = max(currentTimeNS, timeNS ?? (currentTimeNS + 100_000))
        currentTimeNS = now

        let prevState = st.errorState
        st.busErrorCount += 1
        st.lastError = errorType
        st.tec = min(256, st.tec + 8)
        states[nodeID] = st
        updateErrorState(for: nodeID)

        let updated = states[nodeID]!
        if updated.errorState == .busOff && prevState != .busOff {
            var cleared = updated
            for i in cleared.mailboxes.indices {
                cleared.mailboxes[i].pendingFrame = nil
            }
            states[nodeID] = cleared
            sequence += 1
            events.append(MultiMCUCANBusEvent(
                sequence: sequence, timeNS: now, kind: .busOffEntered,
                sourceNodeID: nodeID, sourceNodeName: updated.nodeName,
                frameID: 0, extended: false, remote: false, dlc: 0, payloadHex: "",
                acknowledged: false, ackProviderIDs: [], matchedNormalReceiverIDs: [], matchedListenerIDs: [],
                winnerNodeID: nil, errorType: errorType, detail: "TEC=\(updated.tec)"
            ))
        } else {
            sequence += 1
            events.append(MultiMCUCANBusEvent(
                sequence: sequence, timeNS: now, kind: .busError,
                sourceNodeID: nodeID, sourceNodeName: updated.nodeName,
                frameID: 0, extended: false, remote: false, dlc: 0, payloadHex: "",
                acknowledged: false, ackProviderIDs: [], matchedNormalReceiverIDs: [], matchedListenerIDs: [],
                winnerNodeID: nil, errorType: errorType, detail: "TEC=\(updated.tec)"
            ))
        }
        return states[nodeID]?.errorState
    }

    /// 显式执行 Bus-Off 恢复序列（128 × 11 隐性位），将节点恢复至 Error Active。
    @discardableResult
    public mutating func recoverBusOff(nodeID: String, at timeNS: Int64? = nil) -> Bool {
        guard var st = states[nodeID], st.errorState == .busOff else { return false }
        let now = max(currentTimeNS, timeNS ?? (currentTimeNS + 1_000_000))
        currentTimeNS = now
        st.tec = 0
        st.rec = 0
        st.errorState = .errorActive
        st.lastError = .none
        states[nodeID] = st

        sequence += 1
        events.append(MultiMCUCANBusEvent(
            sequence: sequence, timeNS: now, kind: .busOffRecovered,
            sourceNodeID: nodeID, sourceNodeName: st.nodeName,
            frameID: 0, extended: false, remote: false, dlc: 0, payloadHex: "",
            acknowledged: false, ackProviderIDs: [], matchedNormalReceiverIDs: [], matchedListenerIDs: [],
            winnerNodeID: nil, errorType: .none, detail: "128x11_RECESSIVE_OK"
        ))
        return true
    }
}

// MARK: - Renode Detailed CAN Bus Snapshot (`MULTICAN_`)

public struct MultiMCUCANDetailedEvent: Equatable, Sendable {
    public let sequence: Int
    public let timeNS: Int64
    public let sourceNode: String
    public let frameID: UInt32
    public let extended: Bool
    public let remote: Bool
    public let dlc: Int
    public let acknowledged: Bool
    public let receiverMask: UInt32
    public let errorCode: Int
    public let payloadHex: String
}

public struct MultiMCUCANDetailedSnapshot: Equatable, Sendable {
    public let nodeCount: Int
    public let totalFrames: Int
    public let arbitrationContests: Int
    public let arbitrationLosses: Int
    public let ackErrors: Int
    public let busErrors: Int
    public let filterHits: Int
    public let filterRejects: Int
    public let listenOnlyMask: UInt32
    public let disconnectedMask: UInt32
    public let strictAckCheck: Bool
    public let events: [MultiMCUCANDetailedEvent]

    public func isNodeListenOnly(_ nodeIndex: Int) -> Bool {
        guard (0..<16).contains(nodeIndex) else { return false }
        return (listenOnlyMask & (1 << nodeIndex)) != 0
    }

    public func isNodeDisconnected(_ nodeIndex: Int) -> Bool {
        guard (0..<16).contains(nodeIndex) else { return true }
        return (disconnectedMask & (1 << nodeIndex)) != 0
    }

    /// 解析 `MULTICAN_ <nodes> <total> <arbContests> <arbLosses> <ackErrors> <busErrors> <filterHits> <filterRejects> <listenOnlyMask> <discMask> <strictAck>[|events...]`
    public static func parse(_ line: String) throws -> MultiMCUCANDetailedSnapshot {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        guard let header = parts.first else {
            throw LabFailure("多 MCU CAN 详细总线快照为空。")
        }
        let cols = header.split(separator: " ", omittingEmptySubsequences: true)
        guard cols.count >= 12, cols[0] == "MULTICAN_",
              let nodeCount = Int(cols[1]),
              let totalFrames = Int(cols[2]),
              let arbContests = Int(cols[3]),
              let arbLosses = Int(cols[4]),
              let ackErrors = Int(cols[5]),
              let busErrors = Int(cols[6]),
              let filterHits = Int(cols[7]),
              let filterRejects = Int(cols[8]),
              let listenOnlyMask = UInt32(cols[9]),
              let discMask = UInt32(cols[10]),
              let strictAck = Int(cols[11]) else {
            throw LabFailure("多 MCU CAN 详细总线快照头解析失败：\(header)")
        }

        var parsedEvents: [MultiMCUCANDetailedEvent] = []
        if parts.count > 1 {
            for raw in parts.dropFirst() where !raw.isEmpty {
                let ec = raw.split(separator: " ", omittingEmptySubsequences: true)
                guard ec.count >= 11,
                      let seq = Int(ec[0]),
                      let tns = Int64(ec[1]),
                      let fid = UInt32(ec[3], radix: 16),
                      let ext = Int(ec[4]),
                      let rtr = Int(ec[5]),
                      let dlc = Int(ec[6]),
                      let ack = Int(ec[7]),
                      let rxMask = UInt32(ec[8]),
                      let errCode = Int(ec[9]) else { continue }
                parsedEvents.append(MultiMCUCANDetailedEvent(
                    sequence: seq,
                    timeNS: tns,
                    sourceNode: String(ec[2]),
                    frameID: fid,
                    extended: ext != 0,
                    remote: rtr != 0,
                    dlc: dlc,
                    acknowledged: ack != 0,
                    receiverMask: rxMask,
                    errorCode: errCode,
                    payloadHex: String(ec[10])
                ))
            }
        }

        return MultiMCUCANDetailedSnapshot(
            nodeCount: nodeCount,
            totalFrames: totalFrames,
            arbitrationContests: arbContests,
            arbitrationLosses: arbLosses,
            ackErrors: ackErrors,
            busErrors: busErrors,
            filterHits: filterHits,
            filterRejects: filterRejects,
            listenOnlyMask: listenOnlyMask,
            disconnectedMask: discMask,
            strictAckCheck: strictAck != 0,
            events: parsedEvents
        )
    }
}
