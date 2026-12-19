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
