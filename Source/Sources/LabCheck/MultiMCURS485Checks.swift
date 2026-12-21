import Foundation
import LabCore

/// Phase 12 · v0.38.2 多 MCU RS485 共享半双工总线验收：
/// 覆盖一主两从轮询、总线占用/空闲/响应时间记录、广播无应答、发送重叠冲突检测与释放后重新轮询恢复、单从机断连隔离与重连恢复。
func checkMultiMCURS485(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let masterURL = dir.appendingPathComponent("multi-rs485-master-f407.elf")
    let slave1URL = dir.appendingPathComponent("multi-rs485-slave1-f103.elf")
    let slave2URL = dir.appendingPathComponent("multi-rs485-slave2-f103.elf")

    let net = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-Master", url: masterURL, rs485StationAddress: 0),
            try BoardNode(profile: .mini103, name: "F103-Slave1", url: slave1URL, rs485StationAddress: 1),
            try BoardNode(profile: .mini103, name: "F103-Slave2", url: slave2URL, rs485StationAddress: 2)
        ],
        link: .rs485
    )

    let phases = try net.runMultiRS485DetailedTrial(
        install: install,
        steps: [
            MultiMCURS485PhaseStep(label: "poll_1m2s", actionBeforeRun: .normalPoll, milliseconds: 40),
            MultiMCURS485PhaseStep(label: "broadcast", actionBeforeRun: .injectBroadcast(sourceNodeIndex: 0, functionCode: 0x06), milliseconds: 15),
            MultiMCURS485PhaseStep(label: "overlap_collision", actionBeforeRun: .injectOverlapCollision(nodeA: 1, nodeB: 2), milliseconds: 25),
            MultiMCURS485PhaseStep(label: "disconnect_s2", actionBeforeRun: .disconnect(nodeIndex: 2), milliseconds: 35),
            MultiMCURS485PhaseStep(label: "recover_s2", actionBeforeRun: .reconnect(nodeIndex: 2), milliseconds: 35)
        ]
    )

    let p0 = phases[0]
    let p1 = phases[1]
    let p2 = phases[2]
    let p3 = phases[3]
    let p4 = phases[4]

    // 1. 一主两从轮询 + 总线占用/空闲/响应时间 + 接线收发端追踪
    let pollOk = p0.nodes[0].slave1Ok && p0.nodes[0].slave2Ok
        && p0.nodes[1].txFrames > 0 && p0.nodes[2].txFrames > 0
        && p0.detailed.nodeCount == 3
        && p0.detailed.busyNS > 0
        && p0.detailed.idleNS > 0
        && p0.detailed.lastResponseLatencyNS > 0
        && p0.detailed.events.contains(where: { $0.destinationMask != 0 && !$0.collided })
    try checkCase(
        "multirs485.poll_1m2s", source: .firmware,
        pollOk,
        "一主两从轮询与总线指标 · valid=\(p0.nodes[0].validResponses) busyNS=\(p0.detailed.busyNS) idleNS=\(p0.detailed.idleNS) respNS=\(p0.detailed.lastResponseLatencyNS)"
    )

    // 2. 广播帧（地址 0x00）：记录广播且不触发非法碰撞
    let bcastOk = p1.detailed.broadcastFrames >= 1
        && p1.detailed.events.contains(where: { $0.isBroadcast && $0.addressedStation == 0 })
    try checkCase(
        "multirs485.broadcast", source: .firmware,
        bcastOk,
        "RS485 广播帧投递（地址 0x00）· broadcasts=\(p1.detailed.broadcastFrames)"
    )

    // 3. 发送重叠冲突（两路同时驱动绝不静默串行化）+ 释放后重新轮询恢复
    let collisionAndRecoverOk = p2.detailed.collisionCount >= 1
        && p2.detailed.activeDriverMask == 0
        && p2.detailed.events.contains(where: { $0.collided })
        && p2.nodes[0].validResponses > p1.nodes[0].validResponses
    try checkCase(
        "multirs485.collision_recover", source: .firmware,
        collisionAndRecoverOk,
        "RS485 重叠冲突检测与释放恢复 · collisions=\(p2.detailed.collisionCount) masterValid=\(p1.nodes[0].validResponses)->\(p2.nodes[0].validResponses)"
    )

    // 4. 断开从站 2 不影响从站 1，重连后恢复
    let isolateOk = p3.detailed.isNodeDisconnected(2)
        && p3.nodes[2].txFrames == p2.nodes[2].txFrames
        && p3.nodes[1].txFrames > p2.nodes[1].txFrames
    try checkCase(
        "multirs485.disconnect_isolate", source: .firmware,
        isolateOk,
        "RS485 断开从站 2 不影响从站 1 · s1Tx=\(p2.nodes[1].txFrames)->\(p3.nodes[1].txFrames) s2Tx=\(p2.nodes[2].txFrames)->\(p3.nodes[2].txFrames)"
    )

    let reconnectOk = !p4.detailed.isNodeDisconnected(2)
        && p4.nodes[2].txFrames > p3.nodes[2].txFrames
    try checkCase(
        "multirs485.reconnect_recover", source: .firmware,
        reconnectOk,
        "RS485 重连从站 2 恢复 · s2Tx=\(p3.nodes[2].txFrames)->\(p4.nodes[2].txFrames)"
    )
}
