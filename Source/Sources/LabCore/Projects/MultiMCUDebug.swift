import Foundation

// MARK: - 统一观测来源、质量与多 MCU 虚拟时间协调接口（v0.37.3 建立，v0.39.0 跨板同步复用）

/// 观测记录来源分类，区分固件执行、外设模型、人工注入与计算推导。
public enum ObservationSourceKind: String, Codable, CaseIterable, Sendable {
    case firmwareExecution = "firmware_execution"
    case peripheralModel = "peripheral_model"
    case manualInjection = "manual_injection"
    case computedDerivation = "computed_derivation"

    public var title: String {
        switch self {
        case .firmwareExecution: return "固件执行"
        case .peripheralModel: return "外设模型"
        case .manualInjection: return "人工注入"
        case .computedDerivation: return "计算推导"
        }
    }
}

/// 观测记录的时间/数值精度标识；精度不足时必须显式给出范围或缺失原因。
public enum ObservationQuality: Codable, Equatable, Sendable {
    case exact
    case boundedRange(minUS: UInt64, maxUS: UInt64, reason: String)
    case degraded(reason: String)

    public var isExact: Bool {
        if case .exact = self { return true }
        return false
    }
}

/// 统一多节点采集观测记录（含 runID / boardID / source / virtualTime / sequence / payload / quality）。
public struct BoardObservationRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let runID: UUID
    public let boardID: UUID
    public let boardName: String
    public let resetGeneration: Int
    public let source: ObservationSourceKind
    public let virtualTimeNS: UInt64
    public let sequence: UInt64
    public let payload: String
    public let quality: ObservationQuality

    public init(
        id: UUID = UUID(),
        runID: UUID,
        boardID: UUID,
        boardName: String,
        resetGeneration: Int,
        source: ObservationSourceKind,
        virtualTimeNS: UInt64,
        sequence: UInt64,
        payload: String,
        quality: ObservationQuality = .exact
    ) {
        self.id = id
        self.runID = runID
        self.boardID = boardID
        self.boardName = boardName
        self.resetGeneration = resetGeneration
        self.source = source
        self.virtualTimeNS = virtualTimeNS
        self.sequence = sequence
        self.payload = payload
        self.quality = quality
    }
}

/// 单节点步进时对其余节点和在途总线消息的处理策略。
public enum MultiMCUPeerStepPolicy: String, Codable, CaseIterable, Sendable {
    /// 默认策略：仅步进目标节点 CPU 指令；其余节点保持全局冻结，跨板在途消息挂起不投递、不丢失。
    case freezePeersAndHoldInFlight = "freeze_peers_hold_inflight"
    /// 同步量子策略：按统一虚拟时间同步量子推进全部节点并交付到期在途消息。
    case advancePeersAtSyncQuantum = "advance_peers_sync_quantum"

    public var title: String {
        switch self {
        case .freezePeersAndHoldInFlight:
            return "冻结其余节点并挂起在途消息（默认）"
        case .advancePeersAtSyncQuantum:
            return "按同步时间片协同推进其余节点"
        }
    }

    public var ruleSummary: String {
        switch self {
        case .freezePeersAndHoldInFlight:
            return "单节点步进仅推进目标 CPU；其他节点保持暂停，跨板在途消息保持挂起直至全局继续或同步点。"
        case .advancePeersAtSyncQuantum:
            return "单节点步进按同步量子推进全部节点并交付到期的跨板在途消息。"
        }
    }
}

/// 多节点会话全局暂停与步进状态（默认全局暂停）。
public enum MultiMCUGlobalPauseState: Codable, Equatable, Sendable {
    case globallyPaused
    case runningAll
    case singleNodeStepping(boardID: UUID, policy: MultiMCUPeerStepPolicy)

    public var isGloballyPaused: Bool {
        if case .globallyPaused = self { return true }
        return false
    }
}

/// 跨板在途总线/串口消息记录，用于明确单节点步进与全局推进时的消息交付边界。
public struct InFlightBusMessage: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sourceBoardID: UUID
    public let targetBoardID: UUID?
    public let channel: String
    public let enqueuedAtNS: UInt64
    public let deliveryTimeNS: UInt64
    public let payloadHex: String
    public var delivered: Bool

    public init(
        id: UUID = UUID(),
        sourceBoardID: UUID,
        targetBoardID: UUID?,
        channel: String,
        enqueuedAtNS: UInt64,
        deliveryTimeNS: UInt64,
        payloadHex: String,
        delivered: Bool = false
    ) {
        self.id = id
        self.sourceBoardID = sourceBoardID
        self.targetBoardID = targetBoardID
        self.channel = channel
        self.enqueuedAtNS = enqueuedAtNS
        self.deliveryTimeNS = deliveryTimeNS
        self.payloadHex = payloadHex
        self.delivered = delivered
    }
}

/// 单节点步进指令决策结果，显式说明其他节点与在途消息的处理规则。
public struct SingleNodeStepDirective: Equatable, Sendable {
    public let targetBoardID: UUID
    public let policy: MultiMCUPeerStepPolicy
    public let peersFrozen: Bool
    public let holdInFlightMessages: Bool
    public let heldMessageCount: Int
    public let ruleSummary: String

    public init(
        targetBoardID: UUID,
        policy: MultiMCUPeerStepPolicy,
        peersFrozen: Bool,
        holdInFlightMessages: Bool,
        heldMessageCount: Int,
        ruleSummary: String
    ) {
        self.targetBoardID = targetBoardID
        self.policy = policy
        self.peersFrozen = peersFrozen
        self.holdInFlightMessages = holdInFlightMessages
        self.heldMessageCount = heldMessageCount
        self.ruleSummary = ruleSummary
    }
}

/// 统一虚拟时间协调接口（v0.37.3 确立抽象，v0.39.0 跨板同步与确定性重放直接固化）。
public protocol VirtualTimeCoordinator: Sendable {
    var runID: UUID { get }
    var currentVirtualTimeNS: UInt64 { get }
    var pauseState: MultiMCUGlobalPauseState { get }
    var defaultSingleStepPolicy: MultiMCUPeerStepPolicy { get set }
    var inFlightMessages: [InFlightBusMessage] { get }
    var observations: [BoardObservationRecord] { get }

    @discardableResult
    mutating func advanceGlobal(byNS deltaNS: UInt64, reason: String) -> [InFlightBusMessage]

    mutating func pauseGlobally()

    mutating func beginSingleNodeStep(boardID: UUID, policy: MultiMCUPeerStepPolicy?) -> SingleNodeStepDirective

    mutating func finishSingleNodeStep(boardID: UUID, instructionCount: Int, estimatedDeltaNS: UInt64)

    mutating func enqueueInFlightMessage(_ message: InFlightBusMessage)

    @discardableResult
    mutating func recordObservation(
        boardID: UUID,
        boardName: String,
        resetGeneration: Int,
        source: ObservationSourceKind,
        payload: String,
        quality: ObservationQuality
    ) -> BoardObservationRecord
}

/// 默认多 MCU 虚拟时间协调器实现：默认全局暂停、单调观测序号、严格区分单步挂起与全局推进交付。
public struct MultiMCUTimeCoordinator: VirtualTimeCoordinator, Equatable, Sendable {
    public let runID: UUID
    public private(set) var currentVirtualTimeNS: UInt64
    public private(set) var pauseState: MultiMCUGlobalPauseState
    public var defaultSingleStepPolicy: MultiMCUPeerStepPolicy
    public private(set) var inFlightMessages: [InFlightBusMessage]
    public private(set) var observations: [BoardObservationRecord]
    private var nextSequence: UInt64

    public init(
        runID: UUID = UUID(),
        defaultSingleStepPolicy: MultiMCUPeerStepPolicy = .freezePeersAndHoldInFlight
    ) {
        self.runID = runID
        self.currentVirtualTimeNS = 0
        self.pauseState = .globallyPaused
        self.defaultSingleStepPolicy = defaultSingleStepPolicy
        self.inFlightMessages = []
        self.observations = []
        self.nextSequence = 1
    }

    public var pendingInFlightMessages: [InFlightBusMessage] {
        inFlightMessages.filter { !$0.delivered }
    }

    @discardableResult
    public mutating func advanceGlobal(byNS deltaNS: UInt64, reason: String = "global_run") -> [InFlightBusMessage] {
        _ = reason
        pauseState = .runningAll
        currentVirtualTimeNS &+= deltaNS
        var deliveredNow: [InFlightBusMessage] = []
        for idx in inFlightMessages.indices {
            if !inFlightMessages[idx].delivered && inFlightMessages[idx].deliveryTimeNS <= currentVirtualTimeNS {
                inFlightMessages[idx].delivered = true
                deliveredNow.append(inFlightMessages[idx])
            }
        }
        pauseState = .globallyPaused
        return deliveredNow
    }

    public mutating func pauseGlobally() {
        pauseState = .globallyPaused
    }

    public mutating func beginSingleNodeStep(
        boardID: UUID,
        policy: MultiMCUPeerStepPolicy? = nil
    ) -> SingleNodeStepDirective {
        let effectivePolicy = policy ?? defaultSingleStepPolicy
        pauseState = .singleNodeStepping(boardID: boardID, policy: effectivePolicy)
        let freezePeers = (effectivePolicy == .freezePeersAndHoldInFlight)
        let heldCount = pendingInFlightMessages.count
        return SingleNodeStepDirective(
            targetBoardID: boardID,
            policy: effectivePolicy,
            peersFrozen: freezePeers,
            holdInFlightMessages: freezePeers,
            heldMessageCount: heldCount,
            ruleSummary: effectivePolicy.ruleSummary
        )
    }

    public mutating func finishSingleNodeStep(
        boardID: UUID,
        instructionCount: Int,
        estimatedDeltaNS: UInt64
    ) {
        _ = boardID
        _ = instructionCount
        if case .singleNodeStepping(_, let policy) = pauseState {
            if policy == .advancePeersAtSyncQuantum {
                currentVirtualTimeNS &+= estimatedDeltaNS
                for idx in inFlightMessages.indices {
                    if !inFlightMessages[idx].delivered && inFlightMessages[idx].deliveryTimeNS <= currentVirtualTimeNS {
                        inFlightMessages[idx].delivered = true
                    }
                }
            }
            // freezePeersAndHoldInFlight 模式下不推进全局同步时钟，也不交付在途消息
        }
        pauseState = .globallyPaused
    }

    public mutating func enqueueInFlightMessage(_ message: InFlightBusMessage) {
        inFlightMessages.append(message)
    }

    @discardableResult
    public mutating func recordObservation(
        boardID: UUID,
        boardName: String,
        resetGeneration: Int,
        source: ObservationSourceKind,
        payload: String,
        quality: ObservationQuality = .exact
    ) -> BoardObservationRecord {
        let rec = BoardObservationRecord(
            runID: runID,
            boardID: boardID,
            boardName: boardName,
            resetGeneration: resetGeneration,
            source: source,
            virtualTimeNS: currentVirtualTimeNS,
            sequence: nextSequence,
            payload: payload,
            quality: quality
        )
        nextSequence &+= 1
        observations.append(rec)
        return rec
    }

    public func observations(for boardID: UUID) -> [BoardObservationRecord] {
        observations.filter { $0.boardID == boardID }
    }
}

// MARK: - 独立节点调试上下文（固件摘要、符号表、断点、内存、外设与复位代次）

public struct MultiMCUPeripheralSummary: Codable, Equatable, Sendable {
    public let ledPin: String
    public let ledLit: Bool?
    public let busLink: String

    public init(ledPin: String, ledLit: Bool?, busLink: String) {
        self.ledPin = ledPin
        self.ledLit = ledLit
        self.busLink = busLink
    }
}

public enum MultiMCUNodeRunState: Equatable, Sendable {
    case paused
    case stepping
    case resetting
    case faulted(String)
}

/// 单个 MCU 节点的完整独立调试上下文；各节点间固件摘要、符号、断点、内存快照、外设与复位代次严格隔离。
public struct MultiMCUDebugNodeContext: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let nodeIndex: Int
    public let machineName: String
    public let name: String
    public let profile: BoardProfile
    public let firmwareFilename: String
    public let firmwareSHA256: String
    public let vectorAddress: UInt32
    public let initialSP: UInt32
    public let resetVector: UInt32
    public let symbols: [DebugWatch]
    public var breakpoints: DebugBreakpointTable
    public var resetGeneration: Int
    public var lastPC: UInt32
    public var lastSP: UInt32
    public var sramSamples: [UInt32: UInt32]
    public var peripherals: MultiMCUPeripheralSummary
    public var runState: MultiMCUNodeRunState

    public init(
        id: UUID,
        nodeIndex: Int,
        machineName: String,
        name: String,
        profile: BoardProfile,
        firmwareFilename: String,
        firmwareSHA256: String,
        vectorAddress: UInt32,
        initialSP: UInt32,
        resetVector: UInt32,
        symbols: [DebugWatch],
        breakpoints: DebugBreakpointTable = DebugBreakpointTable(),
        resetGeneration: Int = 0,
        lastPC: UInt32,
        lastSP: UInt32,
        sramSamples: [UInt32: UInt32] = [:],
        peripherals: MultiMCUPeripheralSummary,
        runState: MultiMCUNodeRunState = .paused
    ) {
        self.id = id
        self.nodeIndex = nodeIndex
        self.machineName = machineName
        self.name = name
        self.profile = profile
        self.firmwareFilename = firmwareFilename
        self.firmwareSHA256 = firmwareSHA256
        self.vectorAddress = vectorAddress
        self.initialSP = initialSP
        self.resetVector = resetVector
        self.symbols = symbols
        self.breakpoints = breakpoints
        self.resetGeneration = resetGeneration
        self.lastPC = lastPC
        self.lastSP = lastSP
        self.sramSamples = sramSamples
        self.peripherals = peripherals
        self.runState = runState
    }

    public var shortDigest: String {
        String(firmwareSHA256.prefix(12))
    }

    public var markerWord: UInt32? {
        sramSamples[profile.sram.lowerBound]
    }

    public var replyWord: UInt32? {
        sramSamples[profile.sram.lowerBound &+ 4]
    }
}

public struct MultiMCUStepOutcome: Equatable, Sendable {
    public let targetBoardID: UUID
    public let targetBoardName: String
    public let directive: SingleNodeStepDirective
    public let beforePC: UInt32
    public let afterPC: UInt32
    public let peerPCsBefore: [UUID: UInt32]
    public let peerPCsAfter: [UUID: UInt32]
    public let heldInFlightCount: Int
    public let virtualTimeNS: UInt64

    public var peersUnchanged: Bool {
        peerPCsBefore == peerPCsAfter
    }
}

// MARK: - 预检装载与故障定位（缺文件、固件交换、第二节点启动失败与临时会话销毁）

public struct MultiMCUNodeSpec: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let profile: BoardProfile
    public let name: String
    public let firmwareURL: URL

    public init(id: UUID = UUID(), profile: BoardProfile, name: String, firmwareURL: URL) {
        self.id = id
        self.profile = profile
        self.name = name
        self.firmwareURL = firmwareURL
    }
}

public enum MultiMCULoadFailureKind: String, Codable, Equatable, Sendable {
    case missingFirmwareFile = "missing_firmware_file"
    case profileFirmwareMismatch = "profile_firmware_mismatch"
    case invalidVectorOrELF = "invalid_vector_or_elf"
    case nodeStartupFailed = "node_startup_failed"
}

public struct MultiMCULoadError: Error, LocalizedError, Equatable, Sendable {
    public let nodeIndex: Int
    public let nodeID: UUID
    public let nodeName: String
    public let kind: MultiMCULoadFailureKind
    public let detail: String
    public let cleanedTempDirectory: Bool
    public let stoppedRenodeProcess: Bool

    public init(
        nodeIndex: Int,
        nodeID: UUID,
        nodeName: String,
        kind: MultiMCULoadFailureKind,
        detail: String,
        cleanedTempDirectory: Bool,
        stoppedRenodeProcess: Bool
    ) {
        self.nodeIndex = nodeIndex
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.kind = kind
        self.detail = detail
        self.cleanedTempDirectory = cleanedTempDirectory
        self.stoppedRenodeProcess = stoppedRenodeProcess
    }

    public var errorDescription: String? {
        "节点 #\(nodeIndex + 1)「\(nodeName)」装载失败（\(kind.rawValue)）：\(detail)"
    }
}

/// 原子化临时目录生命周期守卫：任一节点启动失败时销毁已建临时会话与目录，防止残留。
public struct MultiMCUSessionLifecycleGuard: Sendable {
    public let directory: URL

    public init(prefix: String = "multi-debug-") throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        self.directory = dir
    }

    public func cleanup() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try? fm.removeItem(at: directory)
        }
        return !fm.fileExists(atPath: directory.path)
    }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: directory.path)
    }
}

#if canImport(CryptoKit) || canImport(Crypto)
public enum MultiMCULoadValidator {
    /// 逐节点校验固件文件存在性、ELF/向量合法性以及板型匹配（显式检出 F103/F407 固件交换）。
    public static func validate(
        specs: [MultiMCUNodeSpec],
        link: BoardLink = .isolated
    ) throws -> BoardNetwork {
        guard !specs.isEmpty, specs.count <= 4 else {
            throw LabFailure("多 MCU 调试需要 1–4 个节点。")
        }
        let fm = FileManager.default
        var builtNodes: [BoardNode] = []
        builtNodes.reserveCapacity(specs.count)

        for (index, spec) in specs.enumerated() {
            guard fm.fileExists(atPath: spec.firmwareURL.path) else {
                throw MultiMCULoadError(
                    nodeIndex: index,
                    nodeID: spec.id,
                    nodeName: spec.name,
                    kind: .missingFirmwareFile,
                    detail: "缺少固件文件 \(spec.firmwareURL.lastPathComponent)。",
                    cleanedTempDirectory: true,
                    stoppedRenodeProcess: true
                )
            }
            do {
                let node = try BoardNode(profile: spec.profile, name: spec.name, url: spec.firmwareURL, id: spec.id)
                builtNodes.append(node)
            } catch {
                // 检查该固件是否匹配其他板型（用于精确定位“交换固件 / 选错板型”）
                if let matchedOther = BoardProfile.allCases.first(where: {
                    $0 != spec.profile && (try? Firmware(url: spec.firmwareURL, profile: $0)) != nil
                }) {
                    throw MultiMCULoadError(
                        nodeIndex: index,
                        nodeID: spec.id,
                        nodeName: spec.name,
                        kind: .profileFirmwareMismatch,
                        detail: "固件 \(spec.firmwareURL.lastPathComponent) 与板型「\(spec.profile.name)」不匹配，其启动向量/内存布局匹配「\(matchedOther.name)」（疑似交换固件或选错板型）。",
                        cleanedTempDirectory: true,
                        stoppedRenodeProcess: true
                    )
                }
                throw MultiMCULoadError(
                    nodeIndex: index,
                    nodeID: spec.id,
                    nodeName: spec.name,
                    kind: .invalidVectorOrELF,
                    detail: error.localizedDescription,
                    cleanedTempDirectory: true,
                    stoppedRenodeProcess: true
                )
            }
        }

        let network = BoardNetwork(nodes: builtNodes, link: link)
        try network.validate()
        return network
    }
}

/// 纯值类型多节点调试状态注册表：供离线自检、单元测试与实时会话共享一致的隔离语义。
public struct MultiMCUDebugRegistry: Equatable, Sendable {
    public private(set) var contexts: [MultiMCUDebugNodeContext]
    public var coordinator: MultiMCUTimeCoordinator
    public let link: BoardLink

    public init(
        network: BoardNetwork,
        coordinator: MultiMCUTimeCoordinator = MultiMCUTimeCoordinator()
    ) throws {
        try network.validate()
        self.link = network.link
        self.coordinator = coordinator
        var built: [MultiMCUDebugNodeContext] = []
        built.reserveCapacity(network.nodes.count)
        for (idx, node) in network.nodes.enumerated() {
            let fw = try node.firmware()
            let ramSymbols = DebugWatch.symbols(fw).filter { sym in
                node.profile.ramBanks.contains { $0.contains(sym.address) }
            }
            let ledPin = node.profile == .mini103 ? "PC13" : "PC4"
            built.append(MultiMCUDebugNodeContext(
                id: node.id,
                nodeIndex: idx,
                machineName: "node\(idx)",
                name: node.name,
                profile: node.profile,
                firmwareFilename: node.filename,
                firmwareSHA256: fw.sha256,
                vectorAddress: fw.vectorAddress,
                initialSP: fw.stackPointer,
                resetVector: fw.resetVector,
                symbols: ramSymbols,
                breakpoints: DebugBreakpointTable(),
                resetGeneration: 0,
                lastPC: fw.resetVector & ~1,
                lastSP: fw.stackPointer,
                sramSamples: [:],
                peripherals: MultiMCUPeripheralSummary(ledPin: ledPin, ledLit: nil, busLink: network.link.rawValue),
                runState: .paused
            ))
        }
        self.contexts = built
    }

    public func index(of boardID: UUID) -> Int? {
        contexts.firstIndex { $0.id == boardID }
    }

    public func context(for boardID: UUID) -> MultiMCUDebugNodeContext? {
        contexts.first { $0.id == boardID }
    }

    @discardableResult
    public mutating func setUserBreakpoint(boardID: UUID, address: UInt32) -> Bool {
        guard let idx = index(of: boardID) else { return false }
        let profile = contexts[idx].profile
        guard profile.flash.contains(address) || profile.sram.contains(address) else { return false }
        return contexts[idx].breakpoints.setUserBreakpoint(at: address)
    }

    public mutating func removeUserBreakpoint(boardID: UUID, address: UInt32) {
        guard let idx = index(of: boardID) else { return }
        contexts[idx].breakpoints.removeUserBreakpoint(at: address)
    }

    public mutating func updateMemorySample(boardID: UUID, address: UInt32, value: UInt32) {
        guard let idx = index(of: boardID) else { return }
        contexts[idx].sramSamples[address] = value
    }

    public mutating func updateRegisters(boardID: UUID, pc: UInt32, sp: UInt32, ledLit: Bool?) {
        guard let idx = index(of: boardID) else { return }
        contexts[idx].lastPC = pc
        contexts[idx].lastSP = sp
        contexts[idx].peripherals = MultiMCUPeripheralSummary(
            ledPin: contexts[idx].peripherals.ledPin,
            ledLit: ledLit,
            busLink: link.rawValue
        )
    }

    /// 单独复位指定节点：递增该节点 resetGeneration、清空其 SRAM 采样与恢复复位向量，完全保持其他节点的内存与断点。
    @discardableResult
    public mutating func applySingleNodeReset(boardID: UUID) -> MultiMCUDebugNodeContext? {
        guard let idx = index(of: boardID) else { return nil }
        contexts[idx].resetGeneration += 1
        contexts[idx].lastPC = contexts[idx].resetVector & ~1
        contexts[idx].lastSP = contexts[idx].initialSP
        contexts[idx].sramSamples.removeAll()
        contexts[idx].breakpoints.clearTemporaryBreakpoints()
        contexts[idx].peripherals = MultiMCUPeripheralSummary(
            ledPin: contexts[idx].peripherals.ledPin,
            ledLit: nil,
            busLink: link.rawValue
        )
        contexts[idx].runState = .paused
        coordinator.recordObservation(
            boardID: contexts[idx].id,
            boardName: contexts[idx].name,
            resetGeneration: contexts[idx].resetGeneration,
            source: .manualInjection,
            payload: "single_node_reset gen=\(contexts[idx].resetGeneration)",
            quality: .exact
        )
        return contexts[idx]
    }
}

// MARK: - 实时多 MCU 调试会话（单 Renode 进程、默认全局暂停、单节点复位/步进与失败自动清理）

public final class MultiMCUDebugSession {
    public private(set) var registry: MultiMCUDebugRegistry
    public let tempDirectoryURL: URL
    public let syncConfig: RenodeSyncConfiguration
    private let network: BoardNetwork
    private let monitor: RenodeMonitor
    private var stopped = false

    /// 创建多节点调试会话：所有节点装载并校验向量后保持默认全局暂停，并按 `syncConfig` 应用 Renode 同实例确定性时间同步。
    /// 若任一节点装载或启动失败（包括模拟的第二节点启动失败），立即停止 Renode 并删除临时目录。
    public init(
        install: RenodeInstallation,
        network: BoardNetwork,
        singleStepPolicy: MultiMCUPeerStepPolicy = .freezePeersAndHoldInFlight,
        syncConfig: RenodeSyncConfiguration = RenodeSyncConfiguration(),
        failNodeIndexForTest: Int? = nil
    ) throws {
        try network.validate()
        guard !network.nodes.isEmpty else {
            throw LabFailure("多 MCU 调试至少需要一块开发板。")
        }
        let guardDir = try MultiMCUSessionLifecycleGuard(prefix: "multi-debug-")
        let fm = FileManager.default
        let dir = guardDir.directory
        self.tempDirectoryURL = dir
        self.syncConfig = syncConfig
        self.network = network

        let monitor: RenodeMonitor
        do {
            monitor = try RenodeMonitor(install: install, directory: dir)
        } catch {
            let cleaned = guardDir.cleanup()
            let first = network.nodes[0]
            throw MultiMCULoadError(
                nodeIndex: 0,
                nodeID: first.id,
                nodeName: first.name,
                kind: .nodeStartupFailed,
                detail: "Renode 启动失败：\(error.localizedDescription)",
                cleanedTempDirectory: cleaned,
                stoppedRenodeProcess: true
            )
        }

        self.monitor = monitor
        self.registry = try MultiMCUDebugRegistry(
            network: network,
            coordinator: MultiMCUTimeCoordinator(defaultSingleStepPolicy: singleStepPolicy)
        )

        func send(_ command: String) throws -> String {
            try monitor.command(command, timeout: 35)
        }
        func readWord(_ address: UInt32) throws -> UInt32 {
            let response = try send("sysbus ReadDoubleWord " + hex(address))
            let words = response.components(separatedBy: .newlines).compactMap { line -> UInt32? in
                let text = line.trimmingCharacters(in: .whitespaces)
                return text.hasPrefix("0x") ? UInt32(text.dropFirst(2), radix: 16) : nil
            }
            guard words.count == 1 else { throw LabFailure("读取节点内存 \(hex(address)) 失败。") }
            return words[0]
        }

        var currentNodeIndex = 0
        do {
            // 应用 Renode 同一仿真实例时间同步命令（串行执行、全局量子、固定随机种子）
            for syncCmd in syncConfig.renodeSyncCommands() {
                _ = try send(syncCmd)
            }
            if network.nodes.contains(where: { $0.profile == .mini103 }) {
                for name in ["XYDTrace", "XYDTimer", "XYDF103"] {
                    guard let res = Board.asset(name, "cs") else {
                        throw LabFailure("缺少 F103 外设扩展脚本 \(name).cs。")
                    }
                    let dst = dir.appendingPathComponent("\(name).cs")
                    if !fm.fileExists(atPath: dst.path) { try fm.copyItem(at: res, to: dst) }
                    _ = try send("include @\(name).cs")
                }
            }
            if network.link.isSharedMultiNodeBus {
                guard let res = Board.asset("XYDMultiBus", "cs") else {
                    throw LabFailure("缺少多节点共享总线脚本 XYDMultiBus.cs。")
                }
                let dst = dir.appendingPathComponent("XYDMultiBus.cs")
                if !fm.fileExists(atPath: dst.path) { try fm.copyItem(at: res, to: dst) }
                _ = try send("include @XYDMultiBus.cs")
            }
            if network.link == .uart1 || network.link == .uart2 {
                _ = try send("emulation CreateUARTHub \"wire\"")
            }

            let busName = "mdbg_" + UUID().uuidString.prefix(8)
            for (i, node) in network.nodes.enumerated() {
                currentNodeIndex = i
                if let failIdx = failNodeIndexForTest, failIdx == i {
                    throw LabFailure("模拟节点 #\(i + 1)（\(node.name)）启动失败注入。")
                }
                let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
                guard let resource = Board.asset(platform, "repl") else {
                    throw LabFailure("缺少板卡平台描述 \(platform).repl。")
                }
                let firmware = try node.firmware()
                try BoardNetwork.preparePlatformRepl(resource: resource, profile: node.profile, link: network.link, destination: dir.appendingPathComponent("board\(i).repl"))
                try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
                _ = try send("mach create \"node\(i)\"")
                _ = try send("machine LoadPlatformDescription @board\(i).repl")
                if network.link.isSharedMultiNodeBus {
                    let overlay = Self.busOverlayRepl(link: network.link, busName: busName, nodeIndex: i, nodeName: node.name)
                    let overlayFile = "bus\(i).repl"
                    try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                    _ = try send("machine LoadPlatformDescription @\(overlayFile)")
                }
                if network.link == .uart1 || network.link == .uart2 {
                    let port = network.link == .uart1 ? "usart1" : "usart2"
                    _ = try send("connector Connect sysbus.\(port) wire")
                }
                _ = try send("sysbus LoadELF @node\(i).elf")
                let vector = firmware.vectorAddress
                guard try readWord(vector) == firmware.stackPointer,
                      try readWord(vector + 4) == firmware.resetVector else {
                    throw LabFailure("\(node.name) 启动向量与固件不一致。")
                }
                _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
                _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
                _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
                registry.coordinator.recordObservation(
                    boardID: node.id,
                    boardName: node.name,
                    resetGeneration: 0,
                    source: .manualInjection,
                    payload: "loaded digest=\(firmware.sha256.prefix(12)) reset=\(hex(firmware.resetVector))",
                    quality: .exact
                )
            }
            // 默认保持全局暂停，不推进虚拟时间
            registry.coordinator.pauseGlobally()
        } catch {
            monitor.stop()
            self.stopped = true
            let cleaned = guardDir.cleanup()
            let failedNode = network.nodes[min(currentNodeIndex, network.nodes.count - 1)]
            if let loadErr = error as? MultiMCULoadError {
                throw loadErr
            }
            throw MultiMCULoadError(
                nodeIndex: currentNodeIndex,
                nodeID: failedNode.id,
                nodeName: failedNode.name,
                kind: .nodeStartupFailed,
                detail: error.localizedDescription,
                cleanedTempDirectory: cleaned,
                stoppedRenodeProcess: true
            )
        }
    }

    deinit {
        stop()
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        monitor.stop()
        try? FileManager.default.removeItem(at: tempDirectoryURL)
    }

    private static func busOverlayRepl(link: BoardLink, busName: String, nodeIndex: Int, nodeName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = String(nodeName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let label = cleaned.isEmpty ? "NODE\(nodeIndex)" : cleaned
        switch link {
        case .rs485:
            return """
            multibus: Lab.XYDMultiRS485Endpoint @ sysbus
                uart: usart1
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
            """
        case .can1:
            return """
            multibus: Lab.XYDMultiCANEndpoint @ sysbus 0x40006400
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                TxIRQ -> nvic@19
                Rx0IRQ -> nvic@20
                Rx1IRQ -> nvic@21
                SceIRQ -> nvic@22
            """
        case .i2c1:
            return """
            multibus: Lab.XYDMultiI2CEndpoint @ sysbus 0x40005400
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                EventIRQ -> nvic@31
                ErrorIRQ -> nvic@32
            """
        case .spi1:
            return """
            multibus: Lab.XYDMultiSPIEndpoint @ sysbus 0x40013000
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                IRQ -> nvic@35
            """
        default:
            return ""
        }
    }

    private func send(_ command: String) throws -> String {
        guard !stopped else { throw LabFailure("多 MCU 调试会话已关闭。") }
        return try monitor.command(command, timeout: 35)
    }

    private func readHexWord(_ command: String) throws -> UInt32 {
        let response = try send(command)
        let words = response.components(separatedBy: .newlines).compactMap { line -> UInt32? in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("0x") ? UInt32(text.dropFirst(2), radix: 16) : nil
        }
        guard words.count == 1 else { throw LabFailure("未收到节点寄存器/内存读数：\(command)") }
        return words[0]
    }

    private func selectMachine(for boardID: UUID) throws -> MultiMCUDebugNodeContext {
        guard let ctx = registry.context(for: boardID) else {
            throw LabFailure("未找到目标节点 \(boardID.uuidString)。")
        }
        _ = try send("mach set \"\(ctx.machineName)\"")
        return ctx
    }

    @discardableResult
    public func setBreakpoint(boardID: UUID, address: UInt32) -> Bool {
        registry.setUserBreakpoint(boardID: boardID, address: address)
    }

    public func removeBreakpoint(boardID: UUID, address: UInt32) {
        registry.removeUserBreakpoint(boardID: boardID, address: address)
    }

    public func enqueueInFlightMessage(_ message: InFlightBusMessage) {
        registry.coordinator.enqueueInFlightMessage(message)
    }

    public func readNodeWord(boardID: UUID, address: UInt32) throws -> UInt32 {
        _ = try selectMachine(for: boardID)
        let val = try readHexWord("sysbus ReadDoubleWord " + hex(address))
        registry.updateMemorySample(boardID: boardID, address: address, value: val)
        return val
    }

    public func writeNodeWord(boardID: UUID, address: UInt32, value: UInt32) throws {
        let ctx = try selectMachine(for: boardID)
        _ = try send("sysbus WriteDoubleWord \(hex(address)) \(hex(value))")
        registry.updateMemorySample(boardID: boardID, address: address, value: value)
        registry.coordinator.recordObservation(
            boardID: ctx.id,
            boardName: ctx.name,
            resetGeneration: ctx.resetGeneration,
            source: .manualInjection,
            payload: "write_ram \(hex(address))=\(hex(value))",
            quality: .exact
        )
    }

    /// 全局推进全部节点指定毫秒数，并在结束后自动回到全局暂停，逐节点采集 PC/SP/SRAM/LED。
    @discardableResult
    public func advanceAll(milliseconds: Int) throws -> [MultiMCUDebugNodeContext] {
        guard (1...10_000).contains(milliseconds) else {
            throw LabFailure("全局推进时长须在 1–10000 ms 之间。")
        }
        let period = String(format: "%d.%03d", milliseconds / 1000, milliseconds % 1000)
        _ = try send("emulation RunFor \"\(period)\"")
        _ = registry.coordinator.advanceGlobal(byNS: UInt64(milliseconds) * 1_000_000, reason: "advance_\(milliseconds)ms")
        return try snapshotAll()
    }

    /// 单节点步进：默认冻结其他节点并挂起在途消息，仅步进目标节点 CPU 指令并验证其他节点 PC 不变。
    public func stepNode(
        _ boardID: UUID,
        instructions: Int = 1,
        policy: MultiMCUPeerStepPolicy? = nil
    ) throws -> MultiMCUStepOutcome {
        guard (1...256).contains(instructions) else {
            throw LabFailure("单节点步进指令数须在 1–256 之间。")
        }
        let targetCtx = try selectMachine(for: boardID)
        let directive = registry.coordinator.beginSingleNodeStep(boardID: boardID, policy: policy)

        var peerPCsBefore: [UUID: UInt32] = [:]
        var haltedPeers: [String] = []
        let beforePC: UInt32
        do {
            // Renode 的 Step 会启动整个仿真实例。只临时挂起原本可运行的对端，
            // 直到全局重新暂停。否则冷启动时对端可能先跑到 WFI。
            for peer in registry.contexts where peer.id != boardID {
                _ = try send("mach set \"\(peer.machineName)\"")
                peerPCsBefore[peer.id] = try readHexWord("sysbus.cpu PC")
                let state = try send("sysbus.cpu IsHalted").split(whereSeparator: \.isWhitespace)
                guard state.contains("True") || state.contains("False") else {
                    throw LabFailure("无法读取对端 CPU 暂停状态。")
                }
                if state.contains("False") {
                    _ = try send("sysbus.cpu IsHalted true")
                    haltedPeers.append(peer.machineName)
                }
            }
            _ = try send("mach set \"\(targetCtx.machineName)\"")
            beforePC = try readHexWord("sysbus.cpu PC")
            _ = try send("sysbus.cpu Step \(instructions)")
            _ = try send("pause")
            _ = try send("sysbus.cpu ExecutionMode Continuous")
            for name in haltedPeers {
                _ = try send("mach set \"\(name)\"")
                _ = try send("sysbus.cpu IsHalted false")
            }
            _ = try send("mach set \"\(targetCtx.machineName)\"")
        } catch {
            // 未知的 CPU 暂停状态不能被继续使用。
            registry.coordinator.pauseGlobally()
            stop()
            throw error
        }
        if !directive.peersFrozen {
            _ = try send("emulation RunFor \"\(syncConfig.quantumText)\"")
        }
        // 推进结束后再取寄存器，保证目标和对端快照对应同一同步点。
        let afterPC = try readHexWord("sysbus.cpu PC")
        let afterSP = try readHexWord("sysbus.cpu SP")

        var peerPCsAfter: [UUID: UInt32] = [:]
        for peer in registry.contexts where peer.id != boardID {
            _ = try send("mach set \"\(peer.machineName)\"")
            peerPCsAfter[peer.id] = try readHexWord("sysbus.cpu PC")
        }

        let estimatedDeltaNS = UInt64(instructions) * (targetCtx.profile == .mini103 ? 125 : 60)
        registry.coordinator.finishSingleNodeStep(
            boardID: boardID,
            instructionCount: instructions,
            estimatedDeltaNS: directive.peersFrozen ? 0 : syncConfig.globalQuantumNS
        )
        registry.updateRegisters(boardID: boardID, pc: afterPC, sp: afterSP, ledLit: targetCtx.peripherals.ledLit)
        registry.coordinator.recordObservation(
            boardID: targetCtx.id,
            boardName: targetCtx.name,
            resetGeneration: targetCtx.resetGeneration,
            source: .firmwareExecution,
            payload: "step(\(instructions)) pc=\(hex(beforePC))->\(hex(afterPC)) policy=\(directive.policy.rawValue)",
            quality: directive.peersFrozen
                ? .boundedRange(minUS: 0, maxUS: max(1, estimatedDeltaNS / 1000), reason: "单节点冻结步进不推进全局同步时钟")
                : .exact
        )

        return MultiMCUStepOutcome(
            targetBoardID: boardID,
            targetBoardName: targetCtx.name,
            directive: directive,
            beforePC: beforePC,
            afterPC: afterPC,
            peerPCsBefore: peerPCsBefore,
            peerPCsAfter: peerPCsAfter,
            heldInFlightCount: registry.coordinator.pendingInFlightMessages.count,
            virtualTimeNS: registry.coordinator.currentVirtualTimeNS
        )
    }

    /// 单独复位指定节点：仅重置目标节点的 SRAM 首部、寄存器与 ELF 启动向量，递增其 resetGeneration；其余节点的内存、PC 与断点完全保持。
    @discardableResult
    public func resetNode(_ boardID: UUID) throws -> MultiMCUDebugNodeContext {
        let ctx = try selectMachine(for: boardID)
        let sramBase = ctx.profile.sram.lowerBound
        // 仅重装向量无法唤醒停在 WFI 的 CPU。只复位当前选中的机器，保留其他板卡状态。
        _ = try send("machine Reset")
        // 清零目标节点 SRAM 标记区（0x2000_0000..+16）并重新装载 ELF 恢复复位状态
        for offset in stride(from: UInt32(0), to: 16, by: 4) {
            _ = try send("sysbus WriteDoubleWord \(hex(sramBase &+ offset)) 0x00000000")
        }
        _ = try send("sysbus LoadELF @\(ctx.machineName).elf")
        _ = try send("sysbus.cpu VectorTableOffset " + hex(ctx.vectorAddress))
        _ = try send("sysbus.cpu SP " + hex(ctx.initialSP))
        _ = try send("sysbus.cpu PC " + hex(ctx.resetVector))

        guard let updated = registry.applySingleNodeReset(boardID: boardID) else {
            throw LabFailure("更新节点复位上下文失败。")
        }
        return updated
    }

    /// 采集所有节点的最新 PC、SP、SRAM 标记与 LED 外设状态，并写入带 boardID 的统一观测记录。
    @discardableResult
    public func snapshotAll() throws -> [MultiMCUDebugNodeContext] {
        for ctx in registry.contexts {
            _ = try send("mach set \"\(ctx.machineName)\"")
            let pc = try readHexWord("sysbus.cpu PC")
            let sp = try readHexWord("sysbus.cpu SP")
            let base = ctx.profile.sram.lowerBound
            let m0 = try readHexWord("sysbus ReadDoubleWord " + hex(base))
            let m1 = try readHexWord("sysbus ReadDoubleWord " + hex(base &+ 4))
            let output: Bool
            let lit: Bool
            switch ctx.profile {
            case .mini103:
                output = (try readHexWord("sysbus ReadDoubleWord 0x40011004") >> 20) & 3 != 0
                lit = (try readHexWord("sysbus ReadDoubleWord 0x4001100C") & (1 << 13)) == 0
            case .xyd407:
                output = (try readHexWord("sysbus ReadDoubleWord 0x40020800") >> 8) & 3 == 1
                lit = (try readHexWord("sysbus ReadDoubleWord 0x40020814") & (1 << 4)) == 0
            }
            registry.updateMemorySample(boardID: ctx.id, address: base, value: m0)
            registry.updateMemorySample(boardID: ctx.id, address: base &+ 4, value: m1)
            registry.updateRegisters(boardID: ctx.id, pc: pc, sp: sp, ledLit: output ? lit : nil)
            registry.coordinator.recordObservation(
                boardID: ctx.id,
                boardName: ctx.name,
                resetGeneration: ctx.resetGeneration,
                source: .firmwareExecution,
                payload: "pc=\(hex(pc)) sram0=\(hex(m0)) sram4=\(hex(m1))",
                quality: .exact
            )
        }
        return registry.contexts
    }
}
#endif
