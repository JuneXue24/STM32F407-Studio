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

func checkUSBRS485(install: RenodeInstallation, firmware: Firmware) throws {
    let rsID = UUID(), masterID = UUID(), slave1ID = UUID(), slave2ID = UUID()
    var options = BoardOptions()
    options.rs485 = [RS485Attachment(id: rsID, config: RS485Configuration(chip: .max3485, uart: 2, dePin: "PA4", rePin: ""))]
    options.modbusSlaves = [
        ModbusSlaveAttachment(id: slave1ID, config: ModbusSlaveConfiguration(uart: 2, slaveAddress: 1, temperatureDeciC: 235, humidityDeciRH: 480, responseDelayUS: 500)),
        ModbusSlaveAttachment(id: slave2ID, config: ModbusSlaveConfiguration(uart: 2, slaveAddress: 2, temperatureDeciC: 268, humidityDeciRH: 545, responseDelayUS: 500))
    ]
    options.usbRS485Masters = [
        USBRS485Attachment(id: masterID, config: USBRS485Configuration(uart: 2, baudRate: 115200, responseTimeoutUS: 10000))
    ]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 20)

    // 1. 虚拟主站轮询多台从站（0x01 与 0x02）
    let req1 = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: 1, start: 0, count: 2)
    let req2 = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: 2, start: 0, count: 2)
    try session.usbRS485Send(masterID, data: req1)
    try session.advance(milliseconds: 8)
    try session.usbRS485Send(masterID, data: req2)
    try session.advance(milliseconds: 8)
    let netSnap = try session.usbRS485Snapshot(masterID)
    try check(netSnap.activeNodes.contains(1) && netSnap.activeNodes.contains(2), "USB-RS485 多设备组网轮询识别在线从站 0x01 与 0x02")
    try check(netSnap.txFrames >= 2 && netSnap.rxFrames >= 2, "USB-RS485 主站成功收发多从站 Modbus RTU 帧")

    // 2. 注入单次 CRC 篡改异常
    try session.usbRS485SetFault(masterID, mode: .crc, oneShot: true)
    try session.usbRS485Send(masterID, data: req1)
    try session.advance(milliseconds: 12)
    let crcSnap = try session.usbRS485Snapshot(masterID)
    try check(crcSnap.injectedFaults >= 1 && crcSnap.faultMode == .none, "单次 CRC 篡改异常触发后自动恢复正常模式")

    // 3. 注入静默超时异常
    try session.usbRS485SetFault(masterID, mode: .timeout, oneShot: true)
    try session.usbRS485Send(masterID, data: req2)
    try session.advance(milliseconds: 15)
    let timeoutSnap = try session.usbRS485Snapshot(masterID)
    try check(timeoutSnap.timeouts >= 1, "静默丢帧异常触发 USB-RS485 响应超时计数")
}

func checkRTUSequence(install: RenodeInstallation, firmware: Firmware) throws {
    let rsID = UUID(), slaveID = UUID()
    var options = BoardOptions()
    options.rs485 = [RS485Attachment(id: rsID, config: RS485Configuration(chip: .max3485, uart: 2, dePin: "PA4", rePin: ""))]
    options.modbusSlaves = [ModbusSlaveAttachment(id: slaveID, config: ModbusSlaveConfiguration(uart: 2, slaveAddress: 1, temperatureDeciC: 250, humidityDeciRH: 550, responseDelayUS: 500))]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 180)
    let bus = try session.rs485Snapshot(rsID)
    let slave = try session.modbusSlaveSnapshot(slaveID)
    let completed = try session.readRAMWord(0x20000100)
    print("RTU frames=\(completed) tx=\(bus.txBytes) cut=\(bus.truncatedDE) requests=\(slave.requests) replies=\(slave.responses) crc=\(slave.crcErrors)")
    try check(completed == 8, "固件完成八次请求和接收窗口")
    var replies: [[UInt8]] = []
    for i in 0..<8 {
        let base = UInt32(0x20000000 + i * 32)
        let count = Int(try session.readRAMWord(base + 16))
        try check(count <= 16, "固件接收长度未越过本轮缓冲区")
        var data: [UInt8] = []
        for offset in stride(from: 0, to: count, by: 4) {
            let word = try session.readRAMWord(base + UInt32(offset))
            for k in 0..<4 where offset + k < count {
                data.append(UInt8(truncatingIfNeeded: word >> (8*k)))
            }
        }
        print("RTU round=\(i+1) bytes=\(data)")
        try check(data.isEmpty || ModbusCRC16.verify(Data(data)), "接收帧校验")
        replies.append(data)
    }
    try checkCase("rtu.write",source: .mixed,
                  replies[0].dropLast(2).elementsEqual([1,6,0,6,0x12,0x34]) &&
                  replies[1].dropLast(2).elementsEqual([1,3,2,0x12,0x34]) &&
                  replies[2].dropLast(2).elementsEqual([1,0x83,2]),
                  "FC06 写入、FC03 读回和地址越界异常均由 MCU 收到")
    try checkCase("rtu.silence",source: .mixed,
                  replies[3...6].allSatisfy { $0.isEmpty } && slave.crcErrors == 1 &&
                  slave.requests == 5 && slave.responses == 4,
                  "广播、坏 CRC、离线地址与提前撤销 DE 均无响应")
    try checkCase("rtu.recover",source: .mixed,
                  bus.truncatedDE == 1 && bus.txBytes == 56 && !bus.deHigh &&
                  replies[7].dropLast(2).elementsEqual([1,3,2,0x56,0x78]),
                  "广播更新有效，截断写入没有生效，下一帧恢复通信")
}
