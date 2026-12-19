import Foundation
import LabCore

func checkRS485(install: RenodeInstallation, firmware: Firmware) throws {
    let sharedConfig = RS485Configuration(
        chip: .max3485,
        uart: 2,
        dePin: "PA4",
        rePin: "",
        terminationEnabled: true,
        turnaroundUS: 50
    )
    let id = UUID()
    var options = BoardOptions()
    options.rs485 = [RS485Attachment(id: id, config: sharedConfig)]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 25)
    let boot = try session.rs485Snapshot(id)
    try check(boot.droppedNoDE == 1, "DE=0 时固件写入 USART2_DR 被收发器丢弃")
    try check(boot.busData == Data("RS485".utf8) && boot.txBytes == 5, "DE=1 期间完整向总线发送 RS485")
    try check(!boot.deHigh && boot.reEnabled && boot.direction == .receive, "发送完成后自动拉低 DE 切回接收态")
    try check(boot.truncatedDE == 0, "等待帧尾移出后再切方向，无截断告警")

    try session.rs485Inject(id, data: Data([0x5A]))
    try session.advance(milliseconds: 15)
    let echoed = try session.rs485Snapshot(id)
    try check(echoed.rxBytes == 1, "外部总线向接收态 MCU 注入 1 字节成功")
    try check(echoed.txBytes == 6 && echoed.busData.last == 0x5A, "MCU 半双工切换 DE=1 完成 0x5A 回传")
    try check(!echoed.deHigh && echoed.reEnabled, "回传结束后恢复 DE=0 接收态")

    let splitConfig = RS485Configuration(
        chip: .sp3485,
        uart: 2,
        dePin: "PA4",
        rePin: "PB5",
        terminationEnabled: true,
        turnaroundUS: 50
    )
    let splitID = UUID()
    var splitOptions = BoardOptions()
    splitOptions.rs485 = [RS485Attachment(id: splitID, config: splitConfig)]
    let splitSession = try LabSession(install: install, firmware: firmware, options: splitOptions)
    try splitSession.advance(milliseconds: 25)
    let splitBoot = try splitSession.rs485Snapshot(splitID)
    try check(splitBoot.echoBytes >= 5, "SP3485 独立 /RE=0 且 DE=1 时产生本地回显")
}

func checkModbusSlave(install: RenodeInstallation, firmware: Firmware) throws {
    let rsID = UUID(), slaveID = UUID()
    var options = BoardOptions()
    options.rs485 = [RS485Attachment(id: rsID, config: RS485Configuration(chip: .max3485, uart: 2, dePin: "PA4", rePin: ""))]
    options.modbusSlaves = [ModbusSlaveAttachment(id: slaveID, config: ModbusSlaveConfiguration(uart: 2, slaveAddress: 1, temperatureDeciC: 250, humidityDeciRH: 550, responseDelayUS: 500))]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 30)
    let slave = try session.modbusSlaveSnapshot(slaveID)
    try check(slave.requests == 1 && slave.responses == 1 && slave.crcErrors == 0, "Modbus RTU 从站收到 FC03 并返回有效响应")
    let count = try session.readRAMWord(0x20000010)
    try check(count == 9, "MCU 收到 9 字节 Modbus RTU 温湿度响应帧")
    let w0 = try session.readRAMWord(0x20000000)
    let w1 = try session.readRAMWord(0x20000004)
    let w2 = try session.readRAMWord(0x20000008)
    var frame = Data()
    for w in [w0, w1, w2] {
        frame.append(UInt8(w & 0xFF))
        frame.append(UInt8((w >> 8) & 0xFF))
        frame.append(UInt8((w >> 16) & 0xFF))
        frame.append(UInt8((w >> 24) & 0xFF))
    }
    let reply = frame.prefix(9)
    try check(ModbusCRC16.verify(Data(reply)), "响应帧 CRC-16 校验通过")
    let hum = (Int(reply[3]) << 8) | Int(reply[4])
    let temp = Int(Int16(bitPattern: (UInt16(reply[5]) << 8) | UInt16(reply[6])))
    try check(hum == 550 && temp == 250, "解码湿度 55.0%RH、温度 25.0°C 与从站一致")

    try session.setModbusEnvironment(slaveID, temperatureDeciC: -55, humidityDeciRH: 720)
    let updated = try session.modbusSlaveSnapshot(slaveID)
    try check(updated.temperatureDeciC == -55 && updated.humidityDeciRH == 720, "运行中修改负温与湿度即时更新从站寄存器")
}
