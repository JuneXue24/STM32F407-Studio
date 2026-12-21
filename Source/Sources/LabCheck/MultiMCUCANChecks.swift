import Foundation
import LabCore

/// Phase 12 · v0.38.3 多 MCU CAN 共享总线验收：
/// 覆盖两发送/普通节点 + 被动监听器的仲裁胜出与重试、逐节点过滤命中与接收次数、
/// 去掉有效应答节点（仅剩被动监听器在线）触发 ACK 错误路径、恢复应答节点后恢复通信，
/// 以及 `MULTIBUS_CAN1` 旧快照 100% 兼容。
func checkMultiMCUCAN(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let f407URL = dir.appendingPathComponent("multi-can-f407.elf")
    let f103URL = dir.appendingPathComponent("multi-can-f103.elf")

    let net = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-TX1", url: f407URL, canListenOnly: false),
            try BoardNode(profile: .mini103, name: "F103-TX2", url: f103URL, canListenOnly: false),
            try BoardNode(profile: .mini103, name: "F103-Monitor", url: f103URL, canListenOnly: true)
        ],
        link: .can1
    )

    let phases = try net.runMultiCANDetailedTrial(
        install: install,
        steps: [
            MultiMCUCANPhaseStep(label: "normal_3node", actionBeforeRun: .normalRun, milliseconds: 40),
            MultiMCUCANPhaseStep(
                label: "arbitration_contest",
                actionBeforeRun: .injectArbitrationContest(
                    nodeA: 0, idA: 0x201, extendedA: false, remoteA: false,
                    nodeB: 1, idB: 0x101, extendedB: false, remoteB: false
                ),
                milliseconds: 20
            ),
            MultiMCUCANPhaseStep(label: "no_ack_disconnect_peer", actionBeforeRun: .disconnect(nodeIndex: 1), milliseconds: 35),
            MultiMCUCANPhaseStep(label: "recover_reconnect_peer", actionBeforeRun: .reconnect(nodeIndex: 1), milliseconds: 35)
        ]
    )

    let p0 = phases[0]
    let p1 = phases[1]
    let p2 = phases[2]
    let p3 = phases[3]

    // 1. 两普通节点正常互发 + 被动监听器仅监听不发帧 + 过滤命中与接收计数
    let normalOk = p0.nodes[0].txFrames > 0 && p0.nodes[0].rxFrames > 0
        && p0.nodes[1].txFrames > 0 && p0.nodes[1].rxFrames > 0
        && p0.detailed.nodeCount == 3
        && p0.detailed.strictAckCheck
        && p0.detailed.isNodeListenOnly(2) && !p0.detailed.isNodeListenOnly(0) && !p0.detailed.isNodeListenOnly(1)
        && p0.detailed.filterHits > 0
        && p0.detailed.events.contains(where: { $0.acknowledged && $0.receiverMask != 0 })
    try checkCase(
        "multican.two_tx_rx_and_monitor", source: .firmware,
        normalOk,
        "多 MCU CAN 双普通节点通信与被动监听器分离 · f407Rx=\(p0.nodes[0].rxFrames) f103Rx=\(p0.nodes[1].rxFrames) filterHits=\(p0.detailed.filterHits)"
    )

    // 2. 仲裁竞争与失败方自动重试（低 ID 0x101 优先于高 ID 0x201，与节点顺序无关）
    let arbEvents = p1.detailed.events
    let idxWin = arbEvents.firstIndex(where: { $0.frameID == 0x101 && $0.sourceNode == "F103-TX2" })
    let idxRetry = arbEvents.lastIndex(where: { $0.frameID == 0x201 && $0.sourceNode == "F407-TX1" })
    let arbOrderOk = (idxWin != nil && idxRetry != nil && idxWin! < idxRetry!)
    let arbOk = p1.detailed.arbitrationContests >= 1
        && p1.detailed.arbitrationLosses >= 1
        && arbOrderOk
    try checkCase(
        "multican.arbitration_and_retry", source: .firmware,
        arbOk,
        "多 MCU CAN 逐位仲裁胜出与失败方重试 · contests=\(p1.detailed.arbitrationContests) losses=\(p1.detailed.arbitrationLosses)"
    )

    // 3. 断开有效应答节点（Node 1），即使被动监听器（Node 2）仍在线也不提供 ACK -> 触发 ACK 错误路径
    let noAckOk = p2.detailed.isNodeDisconnected(1)
        && !p2.detailed.isNodeDisconnected(2)
        && p2.detailed.ackErrors > p1.detailed.ackErrors
        && p2.detailed.events.contains(where: { !$0.acknowledged && $0.errorCode == 3 })
    try checkCase(
        "multican.no_ack_error_path", source: .firmware,
        noAckOk,
        "多 MCU CAN 去掉有效应答节点（被动监听器不提供 ACK）触发 ACK 错误 · ackErrors=\(p1.detailed.ackErrors)->\(p2.detailed.ackErrors)"
    )

    // 4. 恢复有效应答节点（Node 1）后通信恢复
    let recoverOk = !p3.detailed.isNodeDisconnected(1)
        && p3.nodes[0].rxFrames > p2.nodes[0].rxFrames
        && p3.nodes[1].rxFrames > p2.nodes[1].rxFrames
    try checkCase(
        "multican.reconnect_recover", source: .firmware,
        recoverOk,
        "多 MCU CAN 恢复有效应答节点后通信恢复 · f407Rx=\(p2.nodes[0].rxFrames)->\(p3.nodes[0].rxFrames) f103Rx=\(p2.nodes[1].rxFrames)->\(p3.nodes[1].rxFrames)"
    )

    // 5. 保留既有 MULTIBUS_CAN1 快照兼容
    let legacyOk = p3.legacyBus.kind == .can1 && p3.legacyBus.nodeCount == 3 && p3.legacyBus.totalFrames > 0
    try checkCase(
        "multican.legacy_multibus_compat", source: .firmware,
        legacyOk,
        "多 MCU CAN 保留既有 MULTIBUS_CAN1 快照兼容 · totalFrames=\(p3.legacyBus.totalFrames)"
    )
}
