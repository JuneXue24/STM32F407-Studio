import Foundation
import LabCore

func checkMultiBus(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let rs485MasterURL = dir.appendingPathComponent("multi-rs485-master-f407.elf")
    let rs485Slave1URL = dir.appendingPathComponent("multi-rs485-slave1-f103.elf")
    let rs485Slave2URL = dir.appendingPathComponent("multi-rs485-slave2-f103.elf")
    let canF407URL = dir.appendingPathComponent("multi-can-f407.elf")
    let canF103URL = dir.appendingPathComponent("multi-can-f103.elf")

    // Part A: 3-node heterogeneous RS485 shared bus (F407 Master + F103 Slave 1 + F103 Slave 2)
    let rs485Net = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-Master", url: rs485MasterURL),
            try BoardNode(profile: .mini103, name: "F103-Slave1", url: rs485Slave1URL),
            try BoardNode(profile: .mini103, name: "F103-Slave2", url: rs485Slave2URL)
        ],
        link: .rs485
    )
    let rs485Phases = try rs485Net.runMultiBusTrial(
        install: install,
        phases: [
            MultiMCUBusPhaseStep(label: "rs485_normal", faultBeforeRun: nil, milliseconds: 40),
            MultiMCUBusPhaseStep(label: "rs485_crc_fault", faultBeforeRun: .corruptNextCrc(count: 2), milliseconds: 30),
            MultiMCUBusPhaseStep(label: "rs485_disconnect_s2", faultBeforeRun: .disconnect(nodeIndex: 2), milliseconds: 35),
            MultiMCUBusPhaseStep(label: "rs485_reconnect_s2", faultBeforeRun: .reconnect(nodeIndex: 2), milliseconds: 35)
        ]
    )

    let r0 = rs485Phases[0]
    let r1 = rs485Phases[1]
    let r2 = rs485Phases[2]
    let r3 = rs485Phases[3]
    let rs485Audit = MultiMCUBusAudit.evaluateRS485ThreeNode(
        master: r0.nodes[0], slave1: r0.nodes[1], slave2: r0.nodes[2], bus: r0.bus
    )
    try checkCase(
        "multibus.rs485.three_node", source: .firmware,
        rs485Audit.passed,
        rs485Audit.summary
    )
    let crcDetected = r1.bus.corruptedFrames >= 2
        && (r1.nodes[0].crcErrors + r1.nodes[1].crcErrors + r1.nodes[2].crcErrors) > 0
    try checkCase(
        "multibus.rs485.crc_fault", source: .firmware,
        crcDetected,
        "RS485 CRC 故障注入检出 · corrupted=\(r1.bus.corruptedFrames) mCrc=\(r1.nodes[0].crcErrors) s1Crc=\(r1.nodes[1].crcErrors) s2Crc=\(r1.nodes[2].crcErrors)"
    )
    let s2Isolated = r2.bus.isNodeDisconnected(2)
        && r2.nodes[2].txFrames == r1.nodes[2].txFrames
        && r2.nodes[1].txFrames > r1.nodes[1].txFrames
        && r2.nodes[0].timeoutErrors > r1.nodes[0].timeoutErrors
    try checkCase(
        "multibus.rs485.disconnect_isolate", source: .firmware,
        s2Isolated,
        "RS485 节点 2 断链隔离 · mask=\(r2.bus.disconnectedMask) s1Tx=\(r1.nodes[1].txFrames)->\(r2.nodes[1].txFrames) s2Tx=\(r1.nodes[2].txFrames)->\(r2.nodes[2].txFrames) mTimeout=\(r2.nodes[0].timeoutErrors)"
    )
    let s2Recovered = !r3.bus.isNodeDisconnected(2) && r3.nodes[2].txFrames > r2.nodes[2].txFrames
    try checkCase(
        "multibus.rs485.reconnect_recover", source: .firmware,
        s2Recovered,
        "RS485 节点 2 重连恢复 · s2Tx=\(r2.nodes[2].txFrames)->\(r3.nodes[2].txFrames)"
    )

    // Part B: Heterogeneous CAN1 shared bus (F407 ID 0x101 <-> F103 ID 0x201)
    let canNet = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-CAN", url: canF407URL),
            try BoardNode(profile: .mini103, name: "F103-CAN", url: canF103URL)
        ],
        link: .can1
    )
    let canPhases = try canNet.runMultiBusTrial(
        install: install,
        phases: [
            MultiMCUBusPhaseStep(label: "can_normal", faultBeforeRun: nil, milliseconds: 30),
            MultiMCUBusPhaseStep(label: "can_drop", faultBeforeRun: .dropNextFrames(count: 2), milliseconds: 20),
            MultiMCUBusPhaseStep(label: "can_crc", faultBeforeRun: .corruptNextCrc(count: 1), milliseconds: 20),
            MultiMCUBusPhaseStep(label: "can_recover", faultBeforeRun: .clearAll, milliseconds: 25)
        ]
    )

    let c0 = canPhases[0]
    let c1 = canPhases[1]
    let c2 = canPhases[2]
    let c3 = canPhases[3]
    let canAudit = MultiMCUBusAudit.evaluateCANHeterogeneous(
        nodeF407: c0.nodes[0], nodeF103: c0.nodes[1], bus: c0.bus
    )
    try checkCase(
        "multibus.can1.hetero_exchange", source: .firmware,
        canAudit.passed && c0.nodes[0].irqCount > 0 && c0.nodes[1].irqCount > 0,
        "\(canAudit.summary) · irq407=\(c0.nodes[0].irqCount) irq103=\(c0.nodes[1].irqCount)"
    )
    let canDropped = c1.bus.droppedFrames >= 2 && c1.nodes[0].timeoutErrors > c0.nodes[0].timeoutErrors
    try checkCase(
        "multibus.can1.drop_timeout", source: .firmware,
        canDropped,
        "CAN1 丢帧注入与超时计数 · dropped=\(c1.bus.droppedFrames) f407Timeout=\(c0.nodes[0].timeoutErrors)->\(c1.nodes[0].timeoutErrors)"
    )
    let canCrcErr = c2.bus.corruptedFrames >= 1 && (c2.nodes[0].crcErrors + c2.nodes[1].crcErrors) > 0
    try checkCase(
        "multibus.can1.crc_sce_irq", source: .firmware,
        canCrcErr,
        "CAN1 CRC 错误注入触发 SCE IRQ · corrupted=\(c2.bus.corruptedFrames) f407Crc=\(c2.nodes[0].crcErrors) f103Crc=\(c2.nodes[1].crcErrors)"
    )
    let canRecovered = c3.nodes[0].validResponses > c2.nodes[0].validResponses
        && c3.nodes[1].txFrames > c2.nodes[1].txFrames
    try checkCase(
        "multibus.can1.recovery", source: .firmware,
        canRecovered,
        "CAN1 清除故障后恢复通信 · f407Valid=\(c2.nodes[0].validResponses)->\(c3.nodes[0].validResponses)"
    )
}
