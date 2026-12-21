import Foundation
import LabCore

/// Phase 12 · v0.39.0 统一虚拟时间与同步调试端到端验收（Renode 10 次冷启动重放 + 同步暂停/单步 + 4 节点联合样例）
func checkMultiMCUSyncTime(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let f103URL = dir.appendingPathComponent("mini103.elf")
    let f407URL = dir.appendingPathComponent("link407.elf")
    let syncConfig = RenodeSyncConfiguration(globalQuantumUS: 500, serialExecution: true, randomSeed: 42, maxZeroDelayEventsPerTimestamp: 64)

    // 1. 同一 F103 <-> F407 工程在 Renode 中冷启动重放 10 次，剔除宿主时间与临时 ID 后验证事件次序、报文与关键 SRAM 摘要 100% 一致
    let network = try MultiMCULoadValidator.validate(
        specs: [
            MultiMCUNodeSpec(profile: .mini103, name: "F103-Node", firmwareURL: f103URL),
            MultiMCUNodeSpec(profile: .xyd407, name: "F407-Node", firmwareURL: f407URL)
        ],
        link: .uart1
    )
    let (renodeTraces, renodeReport) = try network.runDeterministicReplayTrial(
        install: install,
        runs: 10,
        milliseconds: 25,
        syncConfig: syncConfig
    )
    let distinctTempDirs = Set(renodeTraces.map(\.tempSessionIDIgnored)).count
    try checkCase(
        "multisync.renode_10x_replay", source: .firmware,
        renodeReport.totalRuns == 10
            && renodeReport.matchedRuns == 10
            && renodeReport.isDeterministic
            && renodeReport.firstDivergence == nil
            && distinctTempDirs == 10
            && renodeTraces.allSatisfy { $0.events.count == 2 && $0.sramDigests.count == 2 },
        "Renode 同一工程冷启动重放 10 次（10 个独立临时目录），剔除宿主时间与临时 ID 后事件次序与 SRAM 摘要 100% 一致"
    )

    // 2. 暂停、继续、单步与停止均不会让对端节点提前收到未到期消息
    let session = try MultiMCUDebugSession(
        install: install,
        network: network,
        singleStepPolicy: .freezePeersAndHoldInFlight,
        syncConfig: syncConfig
    )
    defer { session.stop() }
    let f103ID = network.nodes[0].id
    let f407ID = network.nodes[1].id
    let inFlight = InFlightBusMessage(
        sourceBoardID: f103ID,
        targetBoardID: f407ID,
        channel: "USART1",
        enqueuedAtNS: 0,
        deliveryTimeNS: 500_000,
        payloadHex: "A5"
    )
    session.enqueueInFlightMessage(inFlight)
    let stepRes = try session.stepNode(f103ID, instructions: 2, policy: .freezePeersAndHoldInFlight)
    let stillHeldAfterStep = session.registry.coordinator.pendingInFlightMessages.count == 1
    var syncEngine = MultiMCUSyncTimeEngine(nodeNames: ["F103-Node", "F407-Node"], syncConfig: syncConfig)
    syncEngine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "USART1", payloadHex: "A5", propagationDelayNS: 500_000)
    syncEngine.pause(reason: .userPause)
    syncEngine.resume()
    _ = try syncEngine.stepSingleNode(nodeIndex: 0, boardID: f103ID, instructions: 3, policy: .freezePeersAndHoldInFlight)
    let beforeDueDelivered = syncEngine.deliveredByNode[1]?.count ?? 0
    syncEngine.stop()
    let afterStopDelivered = syncEngine.deliveredByNode[1]?.count ?? 0
    try checkCase(
        "multisync.pause_step_no_premature", source: .firmware,
        stepRes.peersUnchanged && stillHeldAfterStep
            && beforeDueDelivered == 0 && afterStopDelivered == 0
            && syncEngine.prematureDeliveryCount == 0,
        "暂停、继续、单步与停止均未让对端节点提前收到未到期跨板消息（prematureDeliveryCount=0）"
    )

    // 3. 零延迟事件循环守卫与无法再现时精准输出首个差异事件
    var loopEngine = MultiMCUSyncTimeEngine(
        nodeNames: ["F103", "F407"],
        syncConfig: RenodeSyncConfiguration(globalQuantumUS: 500, serialExecution: true, randomSeed: 42, maxZeroDelayEventsPerTimestamp: 8)
    )
    loopEngine.scheduleMessage(
        sourceNodeIndex: 0, targetNodeIndex: 1, channel: "LOOP", payloadHex: "FF",
        propagationDelayNS: 0, triggersZeroDelayCascade: true
    )
    var loopBlocked = false
    do {
        _ = try loopEngine.advanceToNextVisibleEvent()
    } catch let err as ZeroDelayLoopGuardError {
        loopBlocked = (err.limit == 8 && err.countAtTimestamp == 9 && loopEngine.zeroDelayLoopTriggered)
    }

    var mutatedTraces = renodeTraces
    var badEvents = mutatedTraces[7].events
    badEvents[1] = NormalizedSyncEvent(
        sequence: badEvents[1].sequence,
        virtualTimeNS: badEvents[1].virtualTimeNS,
        nodeIndex: badEvents[1].nodeIndex,
        nodeName: badEvents[1].nodeName,
        kind: badEvents[1].kind,
        channel: badEvents[1].channel,
        payloadHex: "PC=DEADBEEF,M0=00000000,M1=00000000"
    )
    mutatedTraces[7] = SyncReplayRunTrace(
        runIndex: 7,
        randomSeed: mutatedTraces[7].randomSeed,
        globalQuantumUS: mutatedTraces[7].globalQuantumUS,
        events: badEvents,
        sramDigests: mutatedTraces[7].sramDigests
    )
    let diffReport = SyncReplayComparator.compare(runs: mutatedTraces)
    try checkCase(
        "multisync.zero_delay_guard_and_diff", source: .model,
        loopBlocked
            && !diffReport.isDeterministic
            && diffReport.firstDivergence?.runIndex == 7
            && diffReport.firstDivergence?.kind == .messagePayloadMismatch
            && diffReport.firstDivergence?.eventIndex == 1,
        "零延迟循环守卫按上限拦截死循环，重放漂移精准定位 Run #7 event#1 首个差异事件"
    )

    // 4. 4 节点联合样例拓扑按板型检查引脚复用、收发器占用与隔离虚拟网络约束
    let validIssues = JointCoSimPinTransceiverValidator.validate(.standardFourNode)
    var conflictNodes = JointCoSimTopologySpec.standardFourNode.nodes
    conflictNodes[0] = JointCoSimNodeBlueprint(
        nodeIndex: 0,
        name: "F407 主站(冲突)",
        profile: .xyd407,
        role: .f407MasterGateway,
        rs485StationAddress: 0,
        canNodeID: 0x101,
        pinBindings: [
            // 故意将 RS485 USART2 TX 放到 PA2，与 ETH RMII_MDIO (PA2) 冲突
            JointCoSimPinBinding(peripheral: "RS485_USART2", signal: "TX", pin: "PA2", alternateFunction: 7),
            JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "MDIO", pin: "PA2", alternateFunction: 11)
        ],
        transceivers: ["RS485-SP3485", "RS485-SP3485"]
    )
    let badSpec = JointCoSimTopologySpec(
        name: "ConflictSpec",
        nodes: conflictNodes,
        virtualNetwork: JointCoSimVirtualNetworkConfig(isolatedLocalOnly: false)
    )
    let badIssues = JointCoSimPinTransceiverValidator.validate(badSpec)
    let badKinds = Set(badIssues.map(\.kind))
    try checkCase(
        "multisync.joint_topology_pin_validation", source: .model,
        validIssues.isEmpty
            && badKinds.contains(.pinMultiplexConflict)
            && badKinds.contains(.duplicateTransceiver)
            && badKinds.contains(.hostNetworkForbidden),
        "4 节点联合样例（F407 主站 + RS485 双 F103 + CAN F407 + 隔离虚拟交换机）引脚复用、收发器与隔离网络前检通过并拦截冲突"
    )

    // 5. 4 节点联合样例冷启动重放 10 次确定性一致性验收
    let (jointRuns, jointReport) = try JointCoSimScenarioRunner.runColdReplaySuite(count: 10, syncConfig: syncConfig)
    let hasArbDecision = jointRuns.first?.events.contains(where: { $0.kind == .arbitrationResolved && $0.arbitration?.winnerNodeIndex == 0 }) ?? false
    try checkCase(
        "multisync.joint_4node_10x_replay", source: .model,
        jointReport.totalRuns == 10
            && jointReport.matchedRuns == 10
            && jointReport.isDeterministic
            && jointReport.firstDivergence == nil
            && hasArbDecision
            && jointReport.baselineSRAMDigests.count == 4,
        "4 节点联合样例（RS485 轮询 + CAN 仲裁 + 隔离 MQTT/Modbus TCP）冷启动重放 10 次 100% 确定一致"
    )
}
