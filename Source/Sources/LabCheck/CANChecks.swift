import Foundation
import LabCore

func checkCAN(install: RenodeInstallation, firmware: Firmware) throws {
    let can1ID = UUID(), can2ID = UUID()
    var options = BoardOptions()
    options.canTransceivers = [
        CANAttachment(id: can1ID, config: CANConfiguration(controller: 1, chip: .tja1050, busName: "CAN-Bus-1", txPin: "PA12", rxPin: "PA11", bitrateKbps: 500)),
        CANAttachment(id: can2ID, config: CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12", bitrateKbps: 500))
    ]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 20)

    let snap1 = try session.canSnapshot(can1ID)
    let snap2 = try session.canSnapshot(can2ID)
    try check(snap1.txCount == 1 && snap1.controllerState == "NORMAL", "CAN1 进入正常模式并在虚拟总线上发送 1 帧")
    try check(snap2.rxCount == 1 && snap2.fifo0Count == 0, "CAN2 接收 CAN1 报文并由固件读取释放 FIFO0")

    let rir = try session.readRAMWord(0x20000000)
    let rdtr = try session.readRAMWord(0x20000004)
    let rdlr = try session.readRAMWord(0x20000008)
    let fmp = try session.readRAMWord(0x2000000C)
    try check((rir >> 21) == 0x123 && (rdtr & 0xF) == 4 && rdlr == 0xEFBEADDE && fmp == 1,
              "CAN2 固件收到的标准 ID 0x123、DLC=4 与数据 DE AD BE EF 完全一致")

    // 从总线注入一帧到 CAN1 & CAN2
    try session.canInjectFrame(can1ID, identifier: 0x321, extended: false, data: Data([0xAA, 0xBB]))
    try session.advance(milliseconds: 5)
    let afterInject = try session.canSnapshot(can1ID)
    try check(afterInject.rxCount == 1 && afterInject.fifo0Count == 1, "虚拟 CAN 总线注入标准帧 0x321 进入 CAN1 FIFO0")

    // 切换 CAN2 收发器为待机模式后不应再收到总线帧
    try session.canSetMode(can2ID, mode: .standby)
    try session.canInjectFrame(can1ID, identifier: 0x456, extended: false, data: Data([0x01]))
    try session.advance(milliseconds: 5)
    let standbySnap = try session.canSnapshot(can2ID)
    try check(standbySnap.transceiverMode == .standby && standbySnap.droppedRx >= 1, "CAN2 收发器待机模式屏蔽总线接收")
}

func checkUSBCAN(install: RenodeInstallation, firmware: Firmware) throws {
    let can1ID = UUID(), can2ID = UUID(), usbID = UUID()
    var options = BoardOptions()
    options.canTransceivers = [
        CANAttachment(id: can1ID, config: CANConfiguration(controller: 1, chip: .tja1050, busName: "CAN-Bus-1", txPin: "PA12", rxPin: "PA11", bitrateKbps: 500)),
        CANAttachment(id: can2ID, config: CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12", bitrateKbps: 500))
    ]
    options.usbCANAdapters = [
        USBCANAttachment(id: usbID, config: USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 500, listenOnly: false, filterEnabled: false, filters: []))
    ]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 20)

    let monitorSnap = try session.usbCANSnapshot(usbID)
    try check(monitorSnap.rxCount == 1 && monitorSnap.busTotalFrames == 1
              && monitorSnap.idStats.first == USBCANIdStat(id: 0x123, count: 1),
              "USB-CAN 全通监控捕获 CAN1 发往 CAN2 的标准帧 0x123 并统计 ID")

    // 上位机通过 USB-CAN 发送标准帧到总线，验证 CAN1 接收
    try session.usbCANSend(usbID, identifier: 0x201, extended: false, data: Data([0xCA, 0xFE, 0x01, 0x02]))
    try session.advance(milliseconds: 5)
    let can1AfterTx = try session.canSnapshot(can1ID)
    try check(can1AfterTx.rxCount == 1 && can1AfterTx.fifo0Count == 1, "USB-CAN 上位机发送标准帧 0x201 并进入 CAN1 FIFO0")

    // 启用验收过滤器：仅接收 0x120..0x12F 标准帧
    let rule = USBCANFilterRule(enabled: true, filterId: 0x120, mask: 0x7F0, idType: .standard)
    try session.usbCANApplyFilters(usbID, enabled: true, rules: [rule])
    try session.canInjectFrame(can1ID, identifier: 0x125, extended: false, data: Data([0x55]))
    try session.canInjectFrame(can1ID, identifier: 0x355, extended: false, data: Data([0x66]))
    try session.advance(milliseconds: 5)
    let filteredSnap = try session.usbCANSnapshot(usbID)
    try check(filteredSnap.filterEnabled && filteredSnap.activeRuleCount == 1
              && filteredSnap.rxCount == 2 && filteredSnap.filteredOut == 1,
              "USB-CAN 验收过滤器放行 0x125 并拦截不匹配的 0x355")

    // 切换只听模式，禁止上位机发帧
    try session.usbCANSetListenOnly(usbID, listenOnly: true)
    try session.usbCANSend(usbID, identifier: 0x202, extended: false, data: Data([0x99]))
    try session.advance(milliseconds: 5)
    let listenSnap = try session.usbCANSnapshot(usbID)
    try check(listenSnap.listenOnly && listenSnap.blockedTx == 1, "USB-CAN 只听模式屏蔽上位机发帧并记录统计")
}

func checkVirtualCANNode(install: RenodeInstallation, firmware: Firmware) throws {
    let can1ID = UUID(), nodeAID = UUID(), nodeBID = UUID()
    var options = BoardOptions()
    options.canTransceivers = [
        CANAttachment(id: can1ID, config: CANConfiguration(controller: 1, chip: .tja1050, busName: "CAN-Bus-1", txPin: "PA12", rxPin: "PA11", bitrateKbps: 500))
    ]
    options.virtualCANNodes = [
        VirtualCANNodeAttachment(id: nodeAID, config: VirtualCANNodeConfiguration(
            busName: "CAN-Bus-1", nodeName: "Node-A", txId: 0x181, extended: false,
            payloadHex: "01 02 03 04", periodMS: 0, autoRespond: true,
            respondToId: 0x123, responseId: 0x581, responseHex: "AA 55 00 01")),
        VirtualCANNodeAttachment(id: nodeBID, config: VirtualCANNodeConfiguration(
            busName: "CAN-Bus-1", nodeName: "Node-B", txId: 0x281, extended: false,
            payloadHex: "10 20", periodMS: 0, autoRespond: false))
    ]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 20)

    let snapA = try session.virtualCANNodeSnapshot(nodeAID)
    let snapB = try session.virtualCANNodeSnapshot(nodeBID)
    try check(snapA.rxCount >= 1 && snapA.autoReplyCount == 1 && snapB.rxCount >= 2,
              "多节点总线通信：Node-A 收到 CAN1 的 0x123 并自动应答 0x581，Node-B 同步监听两帧")

    // 仲裁竞争：0x181 vs 0x100（失利）与 0x181 vs 0x300（胜出）
    try session.virtualCANNodeContend(nodeAID, peerId: 0x100, peerData: Data([0x11]))
    try session.virtualCANNodeContend(nodeAID, peerId: 0x300, peerData: Data([0x22]))
    try session.advance(milliseconds: 5)
    let arbSnap = try session.virtualCANNodeSnapshot(nodeAID)
    try check(arbSnap.arbitrationLost == 1 && arbSnap.arbitrationWon == 1,
              "CAN 2.0 仲裁竞争：0x181 败于 0x100、胜于 0x300")

    // 错误注入与 Bus-Off 诊断：连续 32 次 ACK 错误将 Node-A 推入 Bus-Off (TEC=256)
    try session.virtualCANNodeInjectError(nodeAID, errorType: .ack, repeatCount: 32)
    try session.advance(milliseconds: 5)
    let errSnap = try session.virtualCANNodeSnapshot(nodeAID)
    try check(errSnap.errorState == .busOff && errSnap.tec == 256 && errSnap.lastError == .ack,
              "错误诊断：连续 32 次 ACK 错误触发 TEC=256 并进入 Bus-Off 状态")

    // 验证 Bus-Off 恢复
    try session.virtualCANNodeRecoverBusOff(nodeAID)
    let recovered = try session.virtualCANNodeSnapshot(nodeAID)
    try check(recovered.errorState == .errorActive && recovered.tec == 0 && recovered.rec == 0,
              "Bus-Off 恢复后节点重新进入 Error Active 状态")
}
