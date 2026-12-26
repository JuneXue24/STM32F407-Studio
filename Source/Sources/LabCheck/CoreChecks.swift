import Foundation
import LabCore

// 兼容仓库根目录和 Source 下的 SwiftPM 命令，保持调用者的工作目录不变。
let checkRepositoryRoot: URL = {
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    if cwd.lastPathComponent == "Source",
       FileManager.default.fileExists(atPath: cwd.appendingPathComponent("Package.swift").path) {
        return cwd.deletingLastPathComponent()
    }
    return cwd
}()

func checkCore(fixture: URL) throws {
    try check(Board.keys.map(\.activeHigh) == [true, false, false, false], "板载按键极性")
    try check(Board.leds.map(\.activeHigh) == [false, false, false, false], "板载 LED 极性")
    try check(Pin("pe12")?.gpioBase == 0x40021000 && Pin("PH12") == nil && Pin("PF1") == nil
              && Pin("PA-1") == nil, "GPIO 地址及 LQFP100 引脚约束")
    try check(Set(Register.all.map(\.address)).count == Register.all.count, "寄存器索引无重复地址")
    try check(Board.asset("STM32F407_XYD_V32", "repl") != nil
              && Board.asset("XYDSyscfg", "cs") != nil
              && Board.asset("XYDRCC", "cs") != nil
              && Board.asset("XYDTimer", "cs") != nil
              && Board.asset("XYDRS485", "cs") != nil
              && Board.asset("XYDCAN", "cs") != nil
              && Board.asset("XYDSensors", "cs") != nil
              && Board.asset("XYDMotor", "cs") != nil
              && Board.asset("XYDExternalSRAM", "cs") != nil
              && Board.asset("XYDUSBMSC", "cs") != nil
              && Board.asset("XYDPowerCut", "cs") != nil
              && Board.asset("XYDW5500", "cs") != nil
              && Board.asset("XYDEthernet", "cs") != nil
              && Board.asset("XYDVirtualSwitch", "cs") != nil
              && Board.asset("XYDNetDebug", "cs") != nil
              && Board.asset("XYDMQTT", "cs") != nil
              && Board.asset("XYDModbusTCP", "cs") != nil
              && Board.asset("XYDI2S", "cs") != nil
              && Board.asset("XYDINMP441", "cs") != nil
              && Board.asset("XYDWM8978", "cs") != nil
              && Board.asset("XYDSpectrum", "cs") != nil
              && Board.asset("XYDF103", "cs") != nil
              && Board.asset("XYDMultiBus", "cs") != nil
              && Board.asset("MinimumF103", "repl") != nil
              && Board.asset("BoardViewer", "html") != nil
              && Board.asset("BoardViewerF103", "html") != nil
              && Board.asset("BoardViewerSmartLock", "html") != nil, "虚拟平台配置、外设扩展与三款开发板查看器资源")

    let rs485Checked = try RS485Configuration(chip: .sp3485, uart: 2, dePin: "pa4", rePin: "pb5", turnaroundUS: 50).checked()
    try check(rs485Checked.dePin == "PA4" && rs485Checked.rePin == "PB5" && !rs485Checked.sharedRe, "RS485 DE/RE 配置校验")
    var rsA = ModuleSpec.template(.rs485), rsB = ModuleSpec.template(.rs485)
    rsB.name = "SP3485"; rsB.rs485 = RS485Configuration(chip: .sp3485, uart: 2, dePin: "PB5", rePin: "")
    try check((try? WiringValidator.validate([rsA, rsB])) == nil, "拒绝同 USART 通道重复接入 RS485")
    rsB.rs485?.uart = 1
    try check((try? WiringValidator.validate([rsA, rsB]))?.count == 2, "允许 USART1/USART2 分别接入 RS485")
    let rsSnap = try RS485Snapshot.parse("0 1 5 1 1 0 0 0 0 5253343835|1 100000 DROP_NO_DE 238")
    try check(rsSnap.direction == .receive && rsSnap.busData == Data("RS485".utf8) && rsSnap.droppedNoDE == 1, "RS485 状态快照解析")

    let mbReq = ModbusCRC16.append(to: Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02]))
    try check(mbReq == Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0xC4, 0x0B]) && ModbusCRC16.verify(mbReq), "Modbus RTU CRC-16 计算与校验")
    let mbSlave1 = ModuleSpec.template(.modbusTempHumidity)
    try check((try? WiringValidator.validate([mbSlave1])) == nil, "拒绝未接入 RS485 收发器时挂载 Modbus 从站")
    var mbSlave2 = ModuleSpec.template(.modbusTempHumidity); mbSlave2.name = "变送器 #2"
    try check((try? WiringValidator.validate([rsA, mbSlave1, mbSlave2])) == nil, "拒绝同 RS485 总线重复从站地址")
    mbSlave2.modbusSlave?.slaveAddress = 2
    try check((try? WiringValidator.validate([rsA, mbSlave1, mbSlave2]))?.count == 3, "允许同 RS485 总线挂载多个不同地址从站")
    let mbSnap = try ModbusSlaveSnapshot.parse("1 -55 420 2 2 0 0 01A4,FFC9,0001,0006,0000,0000,1234,0000,0000,0000,0000,0000,0000,0000,0000,0000|1 500000 REQ_FC 3")
    try check(mbSnap.temperatureText == "-5.5 °C" && mbSnap.humidityText == "42.0 %RH" && mbSnap.registers[6] == 0x1234, "Modbus RTU 从站快照解析")

    let usbCfg = try USBRS485Configuration(uart: 2, baudRate: 115200, responseTimeoutUS: 20000, faultMode: .crc, faultOneShot: true, faultDelayUS: 5000, faultNoiseByte: 0xAA).checked()
    try check(usbCfg.faultMode == .crc && usbCfg.faultNoiseByte == 0xAA, "USB-RS485 配置与异常注入参数校验")
    let fc03 = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: 1, start: 0, count: 2)
    let fc10 = try ModbusMasterFrameBuilder.writeMultipleRegisters(slave: 2, start: 6, values: [0x1122, 0x3344])
    try check(fc03 == Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0xC4, 0x0B]) && ModbusCRC16.verify(fc10), "USB-RS485 虚拟主站 Modbus 帧构造与 CRC-16 校验")
    let usbMaster1 = ModuleSpec.template(.usbRS485)
    var usbMaster2 = ModuleSpec.template(.usbRS485); usbMaster2.name = "USB-RS485 #2"
    try check((try? WiringValidator.validate([usbMaster1])) == nil, "拒绝未接入 RS485 收发器时挂载 USB-RS485 主站")
    try check((try? WiringValidator.validate([rsA, usbMaster1, usbMaster2])) == nil, "拒绝同 RS485 总线重复挂载多个 USB-RS485 主站")
    try check((try? WiringValidator.validate([rsA, usbMaster1, mbSlave1, mbSlave2]))?.count == 4, "允许同 RS485 总线挂载 1 收发器 + 1 虚拟主站 + 多从站组网")
    let usbSnap = try USBRS485Snapshot.parse("2 2 1 1 2 noise 1 5000 255 1,2|1 100000 MASTER 1 010300000002C40B|2 650000 SLAVE 1 010304022600FA3B91")
    try check(usbSnap.activeNodes == [1, 2] && usbSnap.faultMode == .noise && usbSnap.frames.count == 2, "USB-RS485 多设备在线节点与帧日志快照解析")

    let can1Cfg = try CANConfiguration(controller: 1, chip: .tja1050, busName: "CAN-Bus-1", txPin: "pa12", rxPin: "pa11", bitrateKbps: 500).checked()
    try check(can1Cfg.txPin == "PA12" && can1Cfg.rxPin == "PA11", "CAN1 AF9 引脚与波特率配置校验")
    try check((try? CANConfiguration(controller: 1, txPin: "PA4", rxPin: "PA5").checked()) == nil, "拒绝非法的 CAN1 引脚组合")
    let can1Mod = ModuleSpec.template(.canTransceiver)
    var can1Dup = ModuleSpec.template(.canTransceiver); can1Dup.name = "CAN1 副本"; can1Dup.can = CANConfiguration(controller: 1, txPin: "PB9", rxPin: "PB8")
    try check((try? WiringValidator.validate([can1Mod, can1Dup])) == nil, "拒绝同一 CAN 控制器重复挂载收发器")
    var can2Mod = ModuleSpec.template(.canTransceiver); can2Mod.name = "CAN2"; can2Mod.can = CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12")
    try check((try? WiringValidator.validate([can1Mod, can2Mod]))?.count == 2, "允许 CAN1 与 CAN2 接入同一虚拟 CAN 总线")
    let canSnap = try CANControllerSnapshot.parse("1 TJA1050 normal NORMAL 0 0 500 2 1 0 0 0 0 1 0|1 250000 TX 123 0 0 4 DEADBEEF|2 400000 RX 18FF50E5 1 0 2 AABB")
    let canSnap22 = try CANControllerSnapshot.parse("1 TJA1050 normal BUS_OFF 0 0 500 5 3 0 1 0 0 0 0 255 0 00FF0057 4 3 17 1")
    let canErrPassive = try CANControllerSnapshot.parse("1 TJA1050 normal NORMAL 0 0 500 2 1 0 0 0 0 0 0 128 0 00800033 0 16 17 0")
    let canBusSnap = try CANBusSnapshot.parse("CAN-Bus-1 2 9 0 11 49 17 1|1 120000 CAN1 123 0 0 4 A1000000|2 380000 CAN2 321 0 0 4 A2000000")
    let canDefaults = BoardOptions()
    try check(canSnap.nominalKbps == 500 && canSnap.frames.count == 2 && canSnap.frames[1].isExtended
              && canSnap22.isBusOff && canSnap22.lastErrorCode == 5 && canSnap22.arbLost == 4 && canSnap22.busOffCount == 1
              && canErrPassive.isErrorPassive && !canErrPassive.isBusOff && canErrPassive.tec == 128 && canErrPassive.lastErrorCode == 3
              && canBusSnap.timedArbitration && canBusSnap.totalFrames == 9 && canBusSnap.ackErrors == 17 && canBusSnap.frames.count == 2
              && !canDefaults.canTimedArbitration && !canDefaults.canReverseControllerOrder,
              "CAN1/CAN2 控制器状态、22 字段错误/仲裁诊断与 8 字段总线时序快照解析")

    let stdRule = try USBCANFilterRule(enabled: true, filterId: 0x120, mask: 0x7F0, idType: .standard).checked()
    let extRule = try USBCANFilterRule(enabled: true, filterId: 0x18FF5000, mask: 0x1FFFFF00, idType: .extended).checked()
    let usbCanCfg = try USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 500, listenOnly: false, filterEnabled: true, filters: [stdRule, extRule]).checked()
    try check(usbCanCfg.accepts(identifier: 0x123, isExtended: false)
              && !usbCanCfg.accepts(identifier: 0x321, isExtended: false)
              && usbCanCfg.accepts(identifier: 0x18FF50E5, isExtended: true)
              && !usbCanCfg.accepts(identifier: 0x123, isExtended: true), "USB-CAN 标准/扩展帧掩码验收过滤逻辑")
    try check((try? USBCANFilterRule(enabled: true, filterId: 0x800, mask: 0x7FF, idType: .standard).checked()) == nil, "拒绝超出 11 位范围的标准帧过滤规则")
    let usbCanMod = ModuleSpec.template(.usbCAN)
    var usbCanDup = ModuleSpec.template(.usbCAN); usbCanDup.name = "USB-CAN 副本"
    try check((try? WiringValidator.validate([usbCanMod])) == nil, "拒绝未接入 CAN 收发器时挂载 USB-CAN 分析仪")
    try check((try? WiringValidator.validate([can1Mod, usbCanMod, usbCanDup])) == nil, "拒绝同虚拟 CAN 总线重复挂载多个 USB-CAN 分析仪")
    try check((try? WiringValidator.validate([can1Mod, can2Mod, usbCanMod]))?.count == 3, "允许同虚拟 CAN 总线挂载 CAN1 + CAN2 + USB-CAN 监控组网")
    let usbCanSnap = try USBCANSnapshot.parse("0 500 1 1 3 5 2 0 8 125 123:4,18FF50E5:2|1 120000 RX CAN1 123 0 0 4 DEADBEEF|2 240000 TX USBCAN 201 0 0 2 AABB")
    try check(!usbCanSnap.listenOnly && usbCanSnap.filterEnabled && usbCanSnap.busLoadText == "12.5%"
              && usbCanSnap.idStats.count == 2 && usbCanSnap.frames.count == 2 && usbCanSnap.frames[0].source == "CAN1",
              "USB-CAN 总线负载、ID 统计与监控报文快照解析")

    try check(CANArbitration.compare(lhsId: 0x100, lhsExtended: false, lhsRemote: false, rhsId: 0x181, rhsExtended: false, rhsRemote: false) < 0
              && CANArbitration.compare(lhsId: 0x123, lhsExtended: false, lhsRemote: false, rhsId: 0x123, rhsExtended: false, rhsRemote: true) < 0
              && CANArbitration.compare(lhsId: 0x123, lhsExtended: false, lhsRemote: true, rhsId: (0x123 << 18), rhsExtended: true, rhsRemote: false) < 0,
              "CAN 2.0 逐位非破坏性仲裁优先级（低 ID、数据帧优先远程帧、标准帧优先扩展帧）")
    let nodeCfg = try VirtualCANNodeConfiguration(busName: "CAN-Bus-1", nodeName: "Node-A", txId: 0x181, periodMS: 100, autoRespond: true, respondToId: 0x123, responseId: 0x581).checked()
    try check(nodeCfg.nodeName == "Node-A" && nodeCfg.periodMS == 100, "虚拟 CAN 节点配置与载荷校验")
    let nodeA = ModuleSpec.template(.virtualCANNode)
    var nodeB = ModuleSpec.template(.virtualCANNode); nodeB.name = "虚拟节点 B"; nodeB.canNode?.nodeName = "Node-A"
    try check((try? WiringValidator.validate([nodeA])) == nil, "拒绝未接入 CAN 收发器时挂载虚拟 CAN 节点")
    try check((try? WiringValidator.validate([can1Mod, nodeA, nodeB])) == nil, "拒绝同虚拟 CAN 总线节点重名")
    nodeB.canNode?.nodeName = "Node-B"; nodeB.canNode?.txId = 0x281
    try check((try? WiringValidator.validate([can1Mod, usbCanMod, nodeA, nodeB]))?.count == 4, "允许同总线挂载 CAN1 + USB-CAN + 多台虚拟 CAN 节点组网")
    let nodeSnap = try VirtualCANNodeSnapshot.parse("Node-A 1 errorPassive 136 12 3 5 4 1 2 1 17|1 500000 ARB_LOST 181 vs_0x100|2 600000 ERR_ACK 181 TEC=136")
    try check(nodeSnap.errorState == .errorPassive && nodeSnap.tec == 136 && nodeSnap.lastError == .ack
              && nodeSnap.arbitrationWon == 2 && nodeSnap.arbitrationLost == 1 && nodeSnap.events.count == 2,
              "虚拟 CAN 节点仲裁计数、错误界定状态机与事件日志快照解析")

    let raw25 = TMP102Codec.encodeTemperature(deciC: 250, extended: false)
    let rawNeg25 = TMP102Codec.encodeTemperature(deciC: -250, extended: false)
    let raw150 = TMP102Codec.encodeTemperature(deciC: 1500, extended: true)
    try check(raw25 == 0x1900 && rawNeg25 == 0xE700 && raw150 == 0x4B01
              && abs(TMP102Codec.decodeTemperature(raw: rawNeg25, extended: false) + 25.0) < 0.01
              && abs(TMP102Codec.decodeTemperature(raw: raw150, extended: true) - 150.0) < 0.01,
              "TMP102 12 位与 13 位扩展模式正负温度编解码")
    let tmp1 = ModuleSpec.template(.tmp102)
    var tmp2 = ModuleSpec.template(.tmp102); tmp2.name = "TMP102 #2"; tmp2.tmp102?.alertPin = "PB5"
    try check((try? WiringValidator.validate([tmp1, tmp2])) == nil, "拒绝 I²C2 上挂载相同地址的 TMP102")
    tmp2.tmp102?.address = 0x49
    try check((try? WiringValidator.validate([tmp1, tmp2]))?.count == 2, "允许 I²C2 (PB10/PB11) 共享挂载多颗不同地址的 TMP102")
    tmp2.tmp102?.alertPin = "PE1"
    try check((try? WiringValidator.validate([tmp1, tmp2])) == nil, "拒绝多颗 TMP102 冲突复用同一 ALERT 引脚")
    let tmpSnap = try TMP102Snapshot.parse("425 300 400 6080 1 0 0 0 12 3 2")
    try check(tmpSnap.temperatureText == "42.5 °C" && tmpSnap.alertActive && !tmpSnap.alertPinHigh && tmpSnap.alertTransitions == 2,
              "TMP102 温度、阈值与 ALERT 告警状态快照解析")

    let inaOut = INA180Model.outputMV(currentMA: 500, shuntMilliOhm: 100, gain: .a1, vrefMV: 3300)
    let inaRaw = INA180Model.adcRaw12Bit(outputMV: inaOut, vrefMV: 3300)
    let inaSat = INA180Model.isSaturated(currentMA: 2000, shuntMilliOhm: 100, gain: .a1, vrefMV: 3300)
    let inaMax = INA180Model.maxLinearCurrentMA(shuntMilliOhm: 100, gain: .a1, vrefMV: 3300)
    try check(inaOut == 1000 && inaRaw == 1241 && inaSat && inaMax == 1650,
              "INA180 电流采样压降、四档增益放大、饱和判据与 12 位 ADC 换算")
    try check((try? INA180Configuration(outputPin: "PE1").checked()) == nil,
              "拒绝将 INA180 输出连接至非 ADC1 支持引脚")
    var inaMod = ModuleSpec.template(.ina180)
    inaMod.ina180?.outputPin = "PA5"
    try check((try? WiringValidator.validate([inaMod])) == nil,
              "拒绝将 INA180 输出连接至板载存储/显示占用的模拟引脚 (PA5)")
    inaMod.ina180?.outputPin = "PA4"
    try check((try? WiringValidator.validate([inaMod]))?.count == 1,
              "允许 INA180 挂载至空闲 ADC1 通道引脚 (PA4 / ADC1_IN4)")
    let inaSnap = try INA180Snapshot.parse("1200 50 100 3300 120000 3300 4095 1 4")
    try check(inaSnap.currentText == "1.200 A" && inaSnap.gain == .a2 && inaSnap.saturated && inaSnap.adcRaw == 4095,
              "INA180 电流、增益、饱和与 ADC 原始值快照解析")

    let shuntReg = INA219Model.shuntVoltageReg(currentMA: 500, shuntMilliOhm: 100)
    let busCnt = INA219Model.busVoltageCounts(busVoltageMV: 12_000)
    let curCalc = INA219Model.currentReg(shuntReg: shuntReg, calibration: 4096)
    let pwrCalc = INA219Model.powerReg(currentReg: curCalc.value, busCounts: busCnt)
    try check(shuntReg == 5000 && busCnt == 3000 && curCalc.value == 5000 && !curCalc.overflow && pwrCalc.value == 3000,
              "INA219 采样电压、总线电压、电流与功率寄存器精确换算")
    let revShunt = INA219Model.shuntVoltageReg(currentMA: -800, shuntMilliOhm: 100)
    let revCur = INA219Model.currentReg(shuntReg: revShunt, calibration: 4096)
    try check(revShunt == -8000 && revCur.value == -8000, "INA219 双向负向电流补码寄存器计算")
    try check((try? INA219Configuration(address: 0x50).checked()) == nil, "拒绝超出 0x40–0x4F 范围的 INA219 地址")
    let ina219Mod = ModuleSpec.template(.ina219)
    try check((try? WiringValidator.validate([tmp1, ina219Mod]))?.count == 2,
              "允许 INA219 (0x40) 与 TMP102 (0x48) 共享 I²C2 (PB10/PB11) 总线")
    var ina219Conflict = ModuleSpec.template(.ina219); ina219Conflict.name = "INA219 冲突"; ina219Conflict.ina219?.address = 0x48
    try check((try? WiringValidator.validate([tmp1, ina219Conflict])) == nil,
              "拒绝 INA219 与 TMP102 在 I²C2 总线上占用相同 7 位地址 (0x48)")
    let pwrSnap = try INA219Snapshot.parse("12000 500 100 399F 1000 5000 5DC2 5000 3000 0 8 2")
    try check(pwrSnap.busVoltageText == "12.00 V" && pwrSnap.powerText == "6.00 W" && pwrSnap.calibrationRegister == 0x1000,
              "INA219 电压、电流、功率与内部寄存器快照解析")

    let raw1gFull = ADXL345Codec.encodeAxis(mg: 1000, range: .g4, fullResolution: true)
    let raw1g10Bit = ADXL345Codec.encodeAxis(mg: 1000, range: .g4, fullResolution: false)
    let rawNeg2g = ADXL345Codec.encodeAxis(mg: -2000, range: .g8, fullResolution: true)
    try check(raw1gFull == 256 && raw1g10Bit == 128 && rawNeg2g == -512
              && abs(ADXL345Codec.decodeAxisMG(raw: raw1gFull, range: .g4, fullResolution: true) - 1000.0) < 0.1
              && abs(ADXL345Codec.magnitudeG(axMG: 600, ayMG: 800, azMG: 0) - 1.0) < 0.001,
              "ADXL345 全分辨率/10位模式三轴加速度编解码与合加速度模长")
    try check((try? ADXL345Configuration(address: 0x50).checked()) == nil
              && (try? ADXL345Configuration(watermark: 32).checked()) == nil,
              "拒绝非法 ADXL345 I²C 地址 (非 0x53/0x1D) 或越界 FIFO 水位")
    let adxlMod = ModuleSpec.template(.adxl345)
    try check((try? WiringValidator.validate([tmp1, ina219Mod, adxlMod]))?.count == 3,
              "允许 ADXL345 (0x53)、INA219 (0x40) 与 TMP102 (0x48) 共享 I²C2 总线")
    var adxlDup = ModuleSpec.template(.adxl345); adxlDup.name = "ADXL345 #2"; adxlDup.adxl345?.int1Pin = "PB4"
    try check((try? WiringValidator.validate([adxlMod, adxlDup])) == nil,
              "拒绝同 I²C2 总线挂载相同地址的 ADXL345")
    let adxlSnap = try ADXL345Snapshot.parse("0 0 1000 4 1 1 2 18 16 82 1 500 25 0 12 4 0")
    try check(adxlSnap.fifoMode == .stream && adxlSnap.fifoEntries == 18 && adxlSnap.watermarkReached
              && adxlSnap.int1High && !adxlSnap.overrunFlag && adxlSnap.vibrationAmplitudeMG == 500,
              "ADXL345 三轴加速度、FIFO 水位、中断与振动状态快照解析")

    let gLevel = MPU6050Codec.gravityFromAttitude(pitchDeg: 0, rollDeg: 0)
    let gTilt = MPU6050Codec.gravityFromAttitude(pitchDeg: 30, rollDeg: 0)
    let mpuRawAcc = MPU6050Codec.encodeAccel(mg: 1000, range: .g2)
    let mpuRawGyro = MPU6050Codec.encodeGyro(deciDPS: 1000, range: .dps250)
    let mpuRawTemp = MPU6050Codec.encodeTemperature(deciC: 250)
    try check(gLevel.axMG == 0 && gLevel.ayMG == 0 && gLevel.azMG == 1000
              && gTilt.axMG == -500 && abs(gTilt.azMG - 866) <= 1
              && mpuRawAcc == 16_384 && mpuRawGyro == 13_100
              && abs(MPU6050Codec.decodeTemperatureC(raw: mpuRawTemp) - 25.0) < 0.05,
              "MPU6050 姿态角重力投影、六轴量程与芯片温度编解码")
    try check((try? MPU6050Configuration(address: 0x6A).checked()) == nil
              && (try? MPU6050Configuration(pitchDeg: 95).checked()) == nil,
              "拒绝非法 MPU6050 I²C 地址 (非 0x68/0x69) 或越界俯仰角")
    let mpuMod = ModuleSpec.template(.mpu6050)
    try check((try? WiringValidator.validate([tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 4,
              "允许 MPU6050 (0x68)、ADXL345 (0x53)、INA219 (0x40) 与 TMP102 (0x48) 四传感器共享 I²C2 总线")
    var mpuDup = ModuleSpec.template(.mpu6050); mpuDup.name = "MPU6050 #2"; mpuDup.mpu6050?.intPin = "PC1"
    try check((try? WiringValidator.validate([mpuMod, mpuDup])) == nil,
              "拒绝同 I²C2 总线挂载相同地址的 MPU6050")
    let mpuSnap = try MPU6050Snapshot.parse("-500 0 866 0 0 900 255 30 0 45 2 250 1 41 1 14 3 2")
    try check(mpuSnap.pitchDeg == 30 && mpuSnap.gzDeciDPS == 900 && mpuSnap.motionDetected
              && mpuSnap.dataReady && mpuSnap.intHigh && mpuSnap.temperatureText == "25.5 °C",
              "MPU6050 六轴数据、姿态角、温度与运动中断快照解析")

    try check(VoltageDividerModel.outputMV(inputVoltageMV: 12_000, r1Ohm: 30_000, r2Ohm: 7_500) == 2400
              && VoltageDividerModel.adcRaw12Bit(outputMV: 2400) == 2978
              && VoltageDividerModel.dividerCurrentUA(inputVoltageMV: 12_000, r1Ohm: 30_000, r2Ohm: 7_500) == 320
              && VoltageDividerModel.theveninImpedanceOhm(r1Ohm: 30_000, r2Ohm: 7_500) == 6000
              && VoltageDividerModel.isOverVoltage(inputVoltageMV: 24_000, r1Ohm: 30_000, r2Ohm: 7_500),
              "电压分压模块分压比、12 位 ADC 换算、支路电流、等效阻抗与过压判据")
    try check((try? VoltageDividerConfiguration(outputPin: "PD4").checked()) == nil
              && (try? VoltageDividerConfiguration(r1Ohm: 50).checked()) == nil,
              "拒绝将电压分压模块接至非 ADC1 引脚或非法阻值 (<100 Ω)")
    var vdivBadPin = ModuleSpec.template(.voltageDivider); vdivBadPin.voltageDivider?.outputPin = "PA5"
    try check((try? WiringValidator.validate([vdivBadPin])) == nil,
              "拒绝将电压分压模块连接至板载存储/显示占用的模拟引脚 (PA5)")
    let vdivMod = ModuleSpec.template(.voltageDivider)
    let ina180Coexist = ModuleSpec.template(.ina180)
    try check((try? WiringValidator.validate([vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 6,
              "允许电压分压模块 (PA1)、INA180 (PA4) 与四颗 I²C2 传感器全套零冲突共存")
    let vdivSnap = try VoltageDividerSnapshot.parse("24000 90000 10000 3300 2400 2978 240 9000 0 3")
    try check(vdivSnap.inputVoltageMV == 24_000 && vdivSnap.outputMV == 2400 && vdivSnap.adcRaw == 2978
              && vdivSnap.dividerCurrentUA == 240 && vdivSnap.theveninOhm == 9000 && !vdivSnap.overVoltage && vdivSnap.updates == 3,
              "电压分压模块输入电压、输出电压、ADC 原始值与等效阻抗快照解析")

    try check(TB6612Model.evaluateMode(stbyHigh: false, in1: true, in2: false, dutyPermille: 500) == .standby
              && TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: false, dutyPermille: 500) == .cw
              && TB6612Model.evaluateMode(stbyHigh: true, in1: false, in2: true, dutyPermille: 500) == .ccw
              && TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: true, dutyPermille: 500) == .brake
              && TB6612Model.evaluateMode(stbyHigh: true, in1: false, in2: false, dutyPermille: 500) == .stop
              && TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: false, dutyPermille: 0) == .brake
              && TB6612Model.effectiveVoltageMV(mode: .cw, dutyPermille: 750, supplyMV: 12_000) == 9000
              && TB6612Model.effectiveVoltageMV(mode: .ccw, dutyPermille: 500, supplyMV: 12_000) == -6000,
              "TB6612FNG H 桥真值表（正转/反转/短路制动/滑行/待机）与等效输出电压")
    try check((try? TB6612Configuration(supplyMV: 2000).checked()) == nil
              && (try? TB6612Configuration(pwmaPin: "PD12", ain1Pin: "PD12").checked()) == nil,
              "拒绝越界电机供电电压 (<2.5 V) 或 TB6612FNG 内部重复引脚")
    var tbNoStbyMod = ModuleSpec.template(.tb6612fng); tbNoStbyMod.tb6612?.stbyPin = ""
    try check((try? WiringValidator.validate([tbNoStbyMod]))?.count == 1 && tbNoStbyMod.assignments.count == 6,
              "允许 TB6612FNG 留空 STBY 引脚（硬件上拉常使能，占用 6 路 GPIO）")
    let tbMod = ModuleSpec.template(.tb6612fng)
    try check((try? WiringValidator.validate([tbMod, vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 7,
              "允许 TB6612FNG 与第二阶段全部六颗传感器零冲突共存")
    let tbSnap = try TB6612Snapshot.parse("12000 1 cw 750 20000 9000 1 ccw 400 20000 -4800 0 5")
    try check(tbSnap.supplyMV == 12_000 && tbSnap.standbyActive
              && tbSnap.channelA.mode == .cw && tbSnap.channelA.effectiveMV == 9000 && tbSnap.channelA.overridden
              && tbSnap.channelB.mode == .ccw && tbSnap.channelB.effectiveMV == -4800 && tbSnap.updates == 5,
              "TB6612FNG 双路状态、占空比、频率与等效电压快照解析")

    let dcNoLoad = DCMotorModel.steadyStateRPM(appliedMV: 12_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                               stallTorqueMilliNm: 500, loadTorqueMilliNm: 0, stalled: false)
    let dcHalfLoad = DCMotorModel.steadyStateRPM(appliedMV: 12_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                                 stallTorqueMilliNm: 500, loadTorqueMilliNm: 250, stalled: false)
    let dcOneTau = DCMotorModel.stepRPM(currentRPM: 0, targetRPM: 330, dtMS: 120, timeConstantMS: 120)
    let dcInrush = DCMotorModel.armatureCurrentMA(appliedMV: 12_000, backEmfMV: 0, armatureResistanceMilliOhm: 4_000, driverMode: .cw)
    let dcRunCur = DCMotorModel.armatureCurrentMA(appliedMV: 12_000, backEmfMV: DCMotorModel.backEmfMV(outputRPM: 300, ratedVoltageMV: 12_000, noLoadRPM: 330), armatureResistanceMilliOhm: 4_000, driverMode: .cw)
    try check(abs(dcNoLoad - 330.0) < 0.01 && abs(dcHalfLoad - 165.0) < 0.01
              && abs(dcOneTau - 330.0 * (1.0 - exp(-1.0))) < 0.2
              && dcInrush == 3_000 && dcRunCur < 400,
              "直流减速电机空载/负载稳态转速、一阶惯性响应与启动冲击电流回落模型")
    try check((try? DCMotorConfiguration(ratedVoltageMV: 1_500).checked()) == nil
              && (try? DCMotorConfiguration(timeConstantMS: 5).checked()) == nil,
              "拒绝越界的直流减速电机额定电压 (<3.0 V) 或惯性时间常数 (<10 ms)")
    let dcMotorA = ModuleSpec.template(.dcGearedMotor)
    try check((try? WiringValidator.validate([dcMotorA])) == nil,
              "拒绝未接入 TB6612FNG 驱动器时挂载直流减速电机")
    var dcMotorADup = ModuleSpec.template(.dcGearedMotor); dcMotorADup.name = "电机 A 副本"
    try check((try? WiringValidator.validate([tbMod, dcMotorA, dcMotorADup])) == nil,
              "拒绝在 TB6612FNG 同一通道重复挂载两台直流减速电机")
    var dcMotorB = ModuleSpec.template(.dcGearedMotor); dcMotorB.name = "右轮直流减速电机"; dcMotorB.dcMotor?.channel = .channelB
    let dcSnap = try DCMotorSnapshot.parse("0 cw 12000 10909 2970 8910 273 3000 50 1555 3276 0 running 1250 4")
    try check((try? WiringValidator.validate([tbMod, dcMotorA, dcMotorB, vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 9
              && dcSnap.outputRPM == 297.0 && dcSnap.peakInrushMA == 3000 && dcSnap.phase == .running && dcSnap.revolutionsMilli == 1250,
              "允许双路直流减速电机与 TB6612FNG 及全部工业传感器共存并解析 15 字段机电快照")

    let encEffPPR = MotorEncoderModel.effectivePPR(pulsesPerRev: 11, gearRatio: 30, mountedOnRotor: true)
    let encCountsAB = MotorEncoderModel.countsPerOutputRev(kind: .abQuadrature, effectivePPR: encEffPPR)
    let encCountsHall = MotorEncoderModel.countsPerOutputRev(kind: .hallSingle, effectivePPR: encEffPPR)
    let encFreq = MotorEncoderModel.pulseFrequencyHz(outputRPM: 300.0, effectivePPR: encEffPPR)
    let encRPM = MotorEncoderModel.rpmFromCounts(deltaCounts: 660, dtMS: 500.0, countsPerRev: encCountsAB)
    let encLvl1 = MotorEncoderModel.quadratureLevels(phase: 1)
    let encLvl3 = MotorEncoderModel.quadratureLevels(phase: 3)
    try check(encEffPPR == 330 && encCountsAB == 1320 && encCountsHall == 330
              && abs(encFreq - 1650.0) < 0.01 && abs(encRPM - 60.0) < 0.01
              && encLvl1.a && !encLvl1.b && !encLvl3.a && encLvl3.b
              && MotorEncoderModel.decodeQuadratureStep(from: 0, to: 1) == 1
              && MotorEncoderModel.decodeQuadratureStep(from: 0, to: 3) == -1,
              "AB 相编码器与霍尔传感器等效 PPR、4 倍频格雷码相序、脉冲频率与 M 法测速模型")
    try check((try? MotorEncoderConfiguration(pulsesPerRev: 0).checked()) == nil
              && (try? MotorEncoderConfiguration(sensorKind: .abQuadrature, pinA: "PB8", pinB: "PB8").checked()) == nil
              && (try? MotorEncoderConfiguration(sensorKind: .hallSingle, pinA: "pc0", pinB: "").checked())?.pinA == "PC0",
              "校验编码器 PPR 范围与引脚去重，并允许单路霍尔传感器省略 B 相引脚")
    let encA = ModuleSpec.template(.motorEncoder)
    try check((try? WiringValidator.validate([tbMod, encA])) == nil,
              "拒绝未在对应通道挂载直流减速电机时接入编码器/霍尔传感器")
    var encADup = ModuleSpec.template(.motorEncoder); encADup.name = "编码器 A 副本"
    encADup.motorEncoder?.pinA = "PC0"; encADup.motorEncoder?.pinB = "PC1"
    try check((try? WiringValidator.validate([tbMod, dcMotorA, encA, encADup])) == nil,
              "拒绝在同一电机通道重复挂载两颗编码器/霍尔传感器")
    var encB = ModuleSpec.template(.motorEncoder); encB.name = "右轮单路霍尔测速"
    encB.motorEncoder = MotorEncoderConfiguration(channel: .channelB, sensorKind: .hallSingle, pinA: "PC0", pinB: "", pinZ: "PC1", pulsesPerRev: 12, mountedOnRotor: false)
    let encSnap = try MotorEncoderSnapshot.parse("0 abQuadrature 1 0 0 cw 1320 1 1650 3000 330 3000 4")
    try check((try? WiringValidator.validate([tbMod, dcMotorA, dcMotorB, encA, encB, vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 11
              && encSnap.direction == .cw && encSnap.aHigh && !encSnap.bHigh && !encSnap.zHigh
              && encSnap.signedCount == 1320 && encSnap.indexCount == 1 && encSnap.measuredRPM == 300.0 && encSnap.effectivePPR == 330,
              "允许双路编码器/霍尔传感器与双电机、TB6612FNG 及全部传感器零冲突共存并解析 13 字段快照")

    let psuCV = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 2_000, demandCurrentMA: 500, outputEnabled: true, ocpEnabled: false, ocpTripped: false)
    let psuCC = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 1_000, demandCurrentMA: 2_000, outputEnabled: true, ocpEnabled: false, ocpTripped: false)
    let psuOCP = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 1_000, demandCurrentMA: 2_000, outputEnabled: true, ocpEnabled: true, ocpTripped: false)
    let psuEnergy = DCPowerSupplyModel.energyIncrementMicroWh(powerMW: 12_000, dtMS: 1_000)
    try check(psuCV.mode == .cv && psuCV.powerMW == 6_000
              && psuCC.mode == .cc && psuCC.actualVoltageMV == 6_000 && psuCC.actualCurrentMA == 1_000
              && psuOCP.mode == .ocp && psuOCP.actualVoltageMV == 0
              && abs(psuEnergy - 3_333.333) < 0.5,
              "可调直流电源 CV 恒压、CC 限流降压、OCP 过流关断与电能积分模型")
    try check((try? DCPowerSupplyConfiguration(setVoltageMV: 35_000).checked()) == nil
              && (try? DCPowerSupplyConfiguration(currentLimitMA: 10).checked()) == nil,
              "拒绝越界的可调直流电源电压 (>30 V) 或限流阈值 (<50 mA)")
    let psuMod = ModuleSpec.template(.dcPowerSupply)
    var psuDup = ModuleSpec.template(.dcPowerSupply); psuDup.name = "电源副本"
    try check((try? WiringValidator.validate([psuMod, psuDup])) == nil,
              "拒绝在同一实验台重复接入多台启用的可调直流电源")
    let psuSnap = try DCPowerSupplySnapshot.parse("12000 6000 1000 1000 1500 500 6000 2000 12000 33 cc 1 0 5")
    try check(psuSnap.mode == .cc && psuSnap.actualVoltageText == "6.00 V" && psuSnap.powerText == "6.00 W" && psuSnap.energyText == "3.3 mWh",
              "可调直流电源 14 字段电压/电流/限流/功率/电能快照解析")
    try check((try? WiringValidator.validate([psuMod, tbMod, dcMotorA, dcMotorB, encA, encB, vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 12,
              "允许可调直流电源与双路电机、编码器、TB6612FNG 及全部传感器共 12 模块零冲突共存")

    var pidState = MotorBenchModel.PIDState()
    let pidOut = MotorBenchModel.stepPID(targetRPM: 200, measuredRPM: 0, dtSec: 0.01, kpMilli: 4000, kiMilli: 8000, kdMilli: 50, state: &pidState)
    let nextTemp = MotorBenchModel.stepTemperatureC(currentTempC: 25.0, ambientTempC: 25.0, currentMA: 2000, outputRPM: 200, thermalResistanceCPerW: 12.0, thermalTauSec: 15.0, dtSec: 1.0)
    let vibNormal = MotorBenchModel.estimateVibration(outputRPM: 300, baseGainMG: 400, imbalanceFault: false)
    let vibImbal = MotorBenchModel.estimateVibration(outputRPM: 300, baseGainMG: 400, imbalanceFault: true)
    try check(pidOut == 1000 && nextTemp > 30.0 && vibNormal.amplitudeMG == 400 && vibImbal.amplitudeMG == 1000 && vibNormal.freqHz == 50,
              "电机综合实验台 PID 抗饱和控制器、一阶焦耳热温升与转速平方振动模型")
    try check((try? MotorBenchConfiguration(targetRPM: 600).checked()) == nil
              && (try? MotorBenchConfiguration(overtempThresholdDeciC: 750, ambientDeciC: 800).checked()) == nil,
              "拒绝越界的综合实验台目标转速 (>500 RPM) 或环境温度 ≥ 过温阈值配置")
    let benchA = ModuleSpec.template(.motorBench)
    try check((try? WiringValidator.validate([tbMod, benchA])) == nil,
              "拒绝未在对应通道挂载直流减速电机时接入电机综合实验台")
    var benchADup = ModuleSpec.template(.motorBench); benchADup.name = "综合实验台 A 副本"
    try check((try? WiringValidator.validate([tbMod, dcMotorA, benchA, benchADup])) == nil,
              "拒绝在同一电机通道重复挂载两台电机综合实验台")
    let benchSnap = try MotorBenchSnapshot.parse("0 1 2000 1985 640 420 385 450 33 0 0 0 0 none 12")
    try check((try? WiringValidator.validate([psuMod, tbMod, dcMotorA, dcMotorB, encA, encB, benchA, vdivMod, ina180Coexist, tmp1, ina219Mod, adxlMod, mpuMod]))?.count == 13
              && benchSnap.pidEnabled && benchSnap.measuredRPM == 198.5 && benchSnap.temperatureText == "38.5 °C" && benchSnap.faultReason == .none,
              "允许电机综合实验台与电源、双电机、编码器、TB6612FNG 及全套工业传感器共 13 模块零冲突共存并解析 15 字段快照")

    try check(NORFlashModel.w25q16.capacityBytes == 2 * 1024 * 1024
              && NORFlashModel.w25q32.capacityBytes == 4 * 1024 * 1024
              && NORFlashModel.w25q64.capacityBytes == 8 * 1024 * 1024
              && NORFlashModel.w25q128.capacityBytes == 16 * 1024 * 1024
              && NORFlashModel.w25q128.jedecID == 0xEF4018 && NORFlashModel.w25q128.deviceID == 0x17
              && NORFlashModel.w25q128.blockCount == 256 && NORFlashModel.w25q128.sectorCount == 4096
              && NORFlashModel.detect(imageSize: 16 * 1024 * 1024) == .w25q128
              && NORFlashModel.from(jedecCapacityID: 0x18) == .w25q128,
              "W25Q16/W25Q32/W25Q64/W25Q128 多型号容量、块/扇区几何与 JEDEC/Device ID 映射")
    let chip128 = try NORChipInfo.parse("16777216 18 17")
    let chip64 = try NORChipInfo.parse("8388608 17 16")
    try check(chip128.model == .w25q128 && chip128.jedecCapacityID == 0x18 && chip128.deviceID == 0x17
              && chip64.model == .w25q64 && (try? NORChipInfo.parse("INVALID")) == nil,
              "NORChipInfo 解析 Renode 芯片容量与 JEDEC/Device ID 响应")
    let cap128 = NORFlashModel.w25q128.capacityBytes
    let cap64 = NORFlashModel.w25q64.capacityBytes
    try check(NORWritePlan(address: 0xFFFF00, count: 256, capacity: cap128)?.pages == 1
              && NORWritePlan(address: 0xFFFF00, count: 256, capacity: cap64) == nil
              && NORErase.region(opcode: 0x20, address: 0xF00123, capacity: cap128) == 0xF00000..<0xF01000
              && NORErase.region(opcode: 0xC7, address: 0, capacity: cap128) == 0..<cap128
              && NORStatus("24 40 READY 040000-FFFFFF", capacity: cap128)?.protectedRange == 0x040000...0xFFFFFF
              && NORStatus("24 40 READY 040000-FFFFFF", capacity: cap64) == nil
              && NORChange("100000 PROGRAM 16776960 4 4", capacity: cap128)?.address == 0xFFFF00
              && NORTransaction("500:02FFFF00AABBCCDD FFFFFFFFFFFFFFFF 8 ACCEPT", norModel: .w25q128)?.destination(3) == 0xFFFF03,
              "W25Q128 高位地址空间 (0x800000–0xFFFFFF) 跨页规划、擦除、状态保护、历史与 SPI 事务解析")
    var img128 = Data(repeating: 0xFF, count: cap128)
    img128[0xFFFE00] = 0x12; img128[0xFFFE01] = 0x34
    let patch128 = try ImagePatch(address: 0xFFFE00, input: "12 34", ascii: false, chip: .nor, norModel: .w25q128)
    let cmp128 = try FlashComparison(image: img128, address: 0xFFFE00, file: Data([0x12, 0x34]))
    try check(patch128.address == 0xFFFE00 && cmp128.mismatches == 0
              && (try? ImagePatch(address: 0xFFFE00, input: "12 34", ascii: false, chip: .nor, norModel: .w25q64)) == nil
              && NORFlashModel.w25q64.imageFilename == "nor.bin" && NORFlashModel.w25q128.imageFilename == "nor-w25q128.bin",
              "W25Q128 16 MiB 镜像高位 HEX 编辑、逐字节对比与多型号独立镜像文件隔离")
    let legacyManifestJSON = """
    {"version":1,"clock":"168 MHz · 课程固件","boot":"Flash","battery":true,"cardInserted":true,"cardSPI":false,"bridgeTX":true,"bridgeRX":true,"powered":true,"shortcuts":["LED1 ON"]}
    """
    let legacyManifest = try JSONDecoder().decode(ProjectManifest.self, from: Data(legacyManifestJSON.utf8))
    var modernManifest = ProjectManifest(); modernManifest.norModel = .w25q128
    let roundTripManifest = try JSONDecoder().decode(ProjectManifest.self, from: try JSONEncoder().encode(modernManifest))
    try check(legacyManifest.norModel == .w25q64 && roundTripManifest.norModel == .w25q128,
              "ProjectManifest 持久化 NOR 型号并向后兼容旧工程（默认 W25Q64）")

    let sram512 = ExternalSRAMConfiguration(model: .is62wv51216, subbank: .ne3)
    try check(ExternalSRAMModel.is62wv25616.sizeBytes == 512 * 1024
              && ExternalSRAMModel.is62wv51216.sizeBytes == 1024 * 1024
              && ExternalSRAMModel.is62wv102416.sizeBytes == 2 * 1024 * 1024
              && sram512.subbank.baseAddress == 0x6800_0000 && sram512.endAddress == 0x680F_FFFF
              && sram512.subbank.bcrAddress == 0xA000_0010 && sram512.subbank.btrAddress == 0xA000_0014,
              "IS62WV51216/25616/102416 容量几何、FSMC Bank1 NE2/NE3/NE4 映射与 BCR/BTR 寄存器地址")
    let sramAccessNS = ExternalSRAMTiming.accessTimeNS(addset: 2, datast: 8, hclkMHz: 168)
    try check(sramAccessNS > 70.0 && sramAccessNS < 72.0 && ExternalSRAMTiming.dataWidthLabel(mwid: 1) == "16-bit",
              "FSMC 异步 SRAM 访问周期 (ADDSET/DATAST) 与数据位宽换算")
    let sramSnap = try ExternalSRAMSnapshot.parse("3 1048576 1 1 1 2 8 16 12 4 10 14 1 256 0 1 write 000040 12345678")
    try check(sramSnap.bank == 3 && sramSnap.mbken && sramSnap.wren && sramSnap.wordOps == 14
              && sramSnap.nonZeroBytes == 256 && sramSnap.lastOpLabel == "写" && sramSnap.lastValue == 0x12345678
              && (try? ExternalSRAMSnapshot.parse("BAD")) == nil,
              "FSMC 外部 SRAM 19 字段状态快照解析（含 BCR/BTR、位宽计数与最近访问）")
    let sramNE3Mod = ModuleSpec.template(.externalSRAM)
    var sramNE3Dup = ModuleSpec.template(.externalSRAM); sramNE3Dup.name = "SRAM NE3 副本"
    try check((try? WiringValidator.validate([sramNE3Mod, sramNE3Dup])) == nil,
              "拒绝在同一 FSMC Bank1 片选区间 (NE3) 重复挂载两颗外部 SRAM")
    var sramNE2Mod = ModuleSpec.template(.externalSRAM); sramNE2Mod.name = "SRAM NE2"; sramNE2Mod.externalSRAM?.subbank = .ne2
    var sramNE4Mod = ModuleSpec.template(.externalSRAM); sramNE4Mod.name = "SRAM NE4"; sramNE4Mod.externalSRAM = ExternalSRAMConfiguration(model: .is62wv102416, subbank: .ne4, strictFSMC: true, writeProtect: false, initPattern: .aa55)
    let sramRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(sramNE4Mod))
    try check((try? WiringValidator.validate([sramNE2Mod, sramNE3Mod, sramNE4Mod]))?.count == 3
              && sramRT.externalSRAM == sramNE4Mod.externalSRAM,
              "允许 NE2/NE3/NE4 三颗外部 SRAM 零冲突共存并支持 ModuleSpec JSON 往返持久化")

    try check(MicroSDCapacity.mb32.capacityBytes == 32 * 1024 * 1024 && !MicroSDCapacity.mb32.isHighCapacity
              && MicroSDCapacity.mb32.imageFilename == "tf.img"
              && MicroSDCapacity.gb4.capacityBytes == 4 * 1024 * 1024 * 1024 && MicroSDCapacity.gb4.isHighCapacity
              && MicroSDCapacity.gb4.imageFilename == "tf-4g.img"
              && MicroSDCapacity.gb16.totalSectors == 33_554_432 && MicroSDCapacity.gb16.isHighCapacity,
              "microSD 32 MiB–16 GiB 多容量几何、SDHC 阈值与独立镜像文件名映射")
    let sdioSnap = try SDIOSnapshot.parse("1 4294967296 1 4 4 18 24 16 4 12 4 6144 2048 2048 0000009B 00000500 00000900 0")
    try check(sdioSnap.inserted && sdioSnap.highCapacity && sdioSnap.busWidth == .fourBit
              && sdioSnap.cardState == .transfer && sdioSnap.dmaRxBlocks == 12 && sdioSnap.dmaTxBlocks == 4
              && sdioSnap.dmaEnabled && sdioSnap.transferActive && (try? SDIOSnapshot.parse("BAD")) == nil,
              "SDIO DMA 18 字段状态快照解析（含 4-bit 总线、SDHC 与 DMA2 收发统计）")
    let sdTmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stm32-sd-check-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: sdTmpDir) }
    let img16 = sdTmpDir.appendingPathComponent("tf.img")
    try FatFsImageBuilder.createImage(at: img16, capacity: .mb32)
    let rep16 = try FatFsValidator.inspect(url: img16)
    let fat16Payload = Data("STM32F407 FAT16 SDIO Test".utf8)
    try FatFsValidator.writeTestFile(url: img16, name: "HELLO.TXT", content: fat16Payload)
    let fat16Read = try FatFsValidator.readFile(url: img16, name: "HELLO.TXT")
    try check(rep16.isValid && rep16.fsType == .fat16 && rep16.fatCopiesConsistent && fat16Read == fat16Payload,
              "32 MiB FAT16 镜像格式化、FatFs 校验及测试文件写入/读回闭环")
    let img32 = sdTmpDir.appendingPathComponent("tf-4g.img")
    try FatFsImageBuilder.createImage(at: img32, capacity: .gb4, volumeLabel: "SDHC4G")
    let rep32 = try FatFsValidator.inspect(url: img32)
    let fat32Payload = Data(repeating: 0x5A, count: 12_000)
    try FatFsValidator.writeTestFile(url: img32, name: "DATA.BIN", content: fat32Payload)
    let fat32Read = try FatFsValidator.readFile(url: img32, name: "DATA.BIN")
    // Corrupt one byte in FAT2 to confirm inconsistency detection
    let corruptHandle = try FileHandle(forUpdating: img32)
    let fat2Offset = UInt64(rep32.reservedSectors + Int(rep32.sectorsPerFat)) * 512
    try corruptHandle.seek(toOffset: fat2Offset + 12)
    try corruptHandle.write(contentsOf: Data([0xEE]))
    try corruptHandle.close()
    let repCorrupt = try FatFsValidator.inspect(url: img32)
    try check(rep32.isValid && rep32.fsType == .fat32 && rep32.fsInfoValid && rep32.totalClusters > 65525
              && fat32Read == fat32Payload && !repCorrupt.fatCopiesConsistent && !repCorrupt.isValid,
              "4 GiB SDHC 稀疏 FAT32 镜像格式化、跨簇文件读写闭环与 FAT 副本损坏检出")
    var sdManifest = ProjectManifest(); sdManifest.sdCapacity = .gb16
    let sdManifestRT = try JSONDecoder().decode(ProjectManifest.self, from: try JSONEncoder().encode(sdManifest))
    try check(legacyManifest.sdCapacity == .mb32 && sdManifestRT.sdCapacity == .gb16,
              "ProjectManifest 持久化 microSD 容量并向后兼容旧工程（默认 32 MiB）")

    try check(USBFlashDriveCapacity.mb32.fileSystemLabel == "FAT16" && USBFlashDriveCapacity.mb32.imageFilename == "usb-32m.img"
              && USBFlashDriveCapacity.mb128.capacityBytes == 128 * 1024 * 1024 && USBFlashDriveCapacity.mb128.fileSystemLabel == "FAT32"
              && USBFlashDriveCapacity.gb4.sectorCount == 8_388_608,
              "USB U 盘 32 MiB–4 GiB 容量几何、FAT16/FAT32 映射与独立镜像命名")
    let cbwInq = try USBMSCBOT.inquiryCBW(tag: 0x1122_3344)
    let cbwRd = try USBMSCBOT.read10CBW(tag: 0x5566_7788, lba: 0x0001_0002, blocks: 4)
    let cswRaw = Data([0x55, 0x53, 0x42, 0x53, 0x44, 0x33, 0x22, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00])
    let cswParsed = try USBMSCBOT.parseCSW(cswRaw)
    let capBytes = Data([0x00, 0x03, 0xFF, 0xFF, 0x00, 0x00, 0x02, 0x00])
    let capParsed = try USBMSCBOT.parseReadCapacity10(capBytes)
    try check(cbwInq.count == 31 && cbwInq[0] == 0x55 && cbwInq[1] == 0x53 && cbwInq[15] == 0x12
              && cbwRd[15] == 0x28 && cbwRd[18] == 0x01 && cbwRd[20] == 0x02 && cbwRd[23] == 0x04
              && cswParsed.tag == 0x1122_3344 && cswParsed.status == .passed
              && capParsed.totalBlocks == 262_144 && capParsed.blockSize == 512,
              "USB MSC Bulk-Only Transport 31B CBW 构造、13B CSW 解析与 SCSI READ CAPACITY(10) 编解码")
    try check((try? USBFlashDriveConfiguration(vid: 0).checked()) == nil
              && (try? USBFlashDriveConfiguration(vendor: "TOO_LONG_VENDOR").checked()) == nil
              && (try? USBFlashDriveConfiguration(volumeLabel: "MYUSB").checked())?.volumeLabel == "MYUSB",
              "USB U 盘 VID/PID、厂商/产品标识与卷标参数合法性校验")
    let usbSnapMsc = try USBFlashDriveSnapshot.parse("1 mscReady 1 1 0483 5720 134217728 262144 0 16 4 22 0 28 32 00 00 1")
    let mscRes = try USBMSCTransferResult.parse("55534253010000000000000000|0003FFFF00000200")
    try check(usbSnapMsc.attached && usbSnapMsc.hostState == .mscReady && usbSnapMsc.vidPidText == "0483:5720"
              && usbSnapMsc.readSectors == 16 && usbSnapMsc.writeSectors == 4 && usbSnapMsc.lastLBA == 32
              && mscRes.csw.tag == 1 && mscRes.csw.status == .passed && mscRes.dataIn.count == 8
              && (try? USBFlashDriveSnapshot.parse("BAD")) == nil,
              "USB U 盘 18 字段状态快照与 CBW/CSW 事务响应解析")
    let usbDrive1 = ModuleSpec.template(.usbFlashDrive)
    var usbDrive2 = ModuleSpec.template(.usbFlashDrive); usbDrive2.name = "USB U 盘副本"
    let usbDriveRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(usbDrive1))
    try check((try? WiringValidator.validate([usbDrive1]))?.count == 1
              && (try? WiringValidator.validate([usbDrive1, usbDrive2])) == nil
              && usbDriveRT.usbFlashDrive == usbDrive1.usbFlashDrive,
              "USB U 盘单口唯一挂载校验、零引脚冲突与 ModuleSpec JSON 往返持久化")

    let pwrCfg = try PowerCutConfiguration(target: .microSD, triggerMode: .midWrite, corruptionMode: .tornWrite, cutAtPercent: 40, nominalVoltageMV: 3300, brownoutThresholdMV: 2700, pvdPin: "pe1").checked()
    try check(pwrCfg.pvdPin == "PE1" && pwrCfg.cutAtPercent == 40
              && (try? PowerCutConfiguration(cutAtPercent: 0).checked()) == nil
              && (try? PowerCutConfiguration(nominalVoltageMV: 3300, brownoutThresholdMV: 3250).checked()) == nil
              && (try? PowerCutConfiguration(pvdPin: "PZ9").checked()) == nil,
              "可控断电装置参数范围、掉电检测阈值余量与可选 PVD 引脚校验")
    let pwrCutSnap = try PowerCutSnapshot.parse("0 1 0 2700 nor_flash mid_write torn_write 50 2 1 1 0 0 128 256 A1B2C3D4 11223344 torn_write")
    let pwrRes = try PowerCutTestResult.parse("0 128 256 50 A1B2C3D4 55667788 11223344 erased_tail")
    try check(!pwrCutSnap.powerOn && pwrCutSnap.armed && pwrCutSnap.cutEvents == 2 && pwrCutSnap.integrityState == .tornWrite
              && pwrRes.bytesWritten == 128 && pwrRes.integrityState == .erasedTail
              && (try? PowerCutSnapshot.parse("BAD")) == nil,
              "可控断电装置 18 字段状态快照与 8 字段写入中断电结果解析")
    let pwrBase = Data(repeating: 0xAA, count: 256)
    let pwrNew = Data(repeating: 0x55, count: 256)
    let simTorn = PowerCutRecoveryAnalyzer.simulateBufferCut(baseline: pwrBase, newPayload: pwrNew, cutAtPercent: 50, mode: .tornWrite)
    let simErased = PowerCutRecoveryAnalyzer.simulateBufferCut(baseline: pwrBase, newPayload: pwrNew, cutAtPercent: 25, mode: .erasedTail)
    let simFlip = PowerCutRecoveryAnalyzer.simulateBufferCut(baseline: pwrBase, newPayload: pwrNew, cutAtPercent: 50, mode: .bitFlip)
    try check(simTorn.writtenBytes == 128 && simTorn.damaged[127] == 0x55 && simTorn.damaged[128] == 0xAA
              && simTorn.actualCRC != simTorn.baselineCRC && simTorn.actualCRC != simTorn.expectedCRC
              && simErased.damaged[64] == 0xFF && simFlip.damaged[127] == (0x55 ^ 0x5A),
              "写入中断电缓冲仿真（撕裂写入/擦除态 0xFF 残留/亚稳态位翻转）与 CRC-32 检出")
    let pwrImg = sdTmpDir.appendingPathComponent("pwrcut-fat16.img")
    try FatFsImageBuilder.createImage(at: pwrImg, capacity: .mb32, volumeLabel: "PWRCUT")
    let pwrFatRep = try PowerCutRecoveryAnalyzer.runFatFsSyncCutAndRepair(imageURL: pwrImg)
    try check(pwrFatRep.beforeValid && !pwrFatRep.afterCutValid && pwrFatRep.afterRecoveryValid && pwrFatRep.repairedBytes == 512,
              "FatFs 双表同步断电注入损坏检出与基于 FAT1 副本自动恢复闭环")
    let pwrMod1 = ModuleSpec.template(.powerCutController)
    var pwrMod2 = ModuleSpec.template(.powerCutController); pwrMod2.name = "断电装置副本"
    var pwrConflict = ModuleSpec.template(.powerCutController); pwrConflict.powerCut?.pvdPin = "PC5"
    let pwrRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(pwrMod1))
    try check((try? WiringValidator.validate([pwrMod1]))?.count == 1
              && (try? WiringValidator.validate([pwrMod1, pwrMod2])) == nil
              && (try? WiringValidator.validate([pwrConflict])) == nil
              && pwrRT.powerCut == pwrMod1.powerCut,
              "可控断电装置唯一挂载约束、PVD 引脚冲突拦截与 ModuleSpec JSON 往返持久化")

    let w5500Cfg = try W5500Configuration(spiBus: 2, csPin: "pb12", intPin: "pd6", rstPin: "pd3", ipAddress: "192.168.10.50", macAddress: "00-08-dc-ab-cd-ef").checked()
    try check(w5500Cfg.csPin == "PB12" && w5500Cfg.intPin == "PD6" && w5500Cfg.macAddress == "00:08:DC:AB:CD:EF"
              && (try? W5500Configuration(spiBus: 1).checked()) == nil
              && (try? W5500Configuration(csPin: "PB13").checked()) == nil
              && (try? W5500Configuration(ipAddress: "999.1.1.1").checked()) == nil,
              "W5500 SPI2 引脚去重、IPv4 与 MAC 地址格式合法性校验")
    let w5500Rd = W5500SPICodec.buildReadFrame(address: 0x0039, bsb: W5500SPICodec.commonBSB, length: 1)
    let w5500Wr = W5500SPICodec.buildWriteFrame(address: 0x0001, bsb: W5500SPICodec.socketRegisterBSB(0), data: Data([0x01]))
    let w5500Ctrl = W5500SPICodec.decodeControlByte(w5500Wr[2])
    let w5500Udp = W5500SPICodec.udpHeader(ip: "192.168.1.10", port: 5000, payloadLength: 12)
    try check(w5500Rd == Data([0x00, 0x39, 0x00, 0x00]) && w5500Wr == Data([0x00, 0x01, 0x0C, 0x01])
              && w5500Ctrl.bsb == 1 && w5500Ctrl.write && W5500SPICodec.socketRxBSB(7) == 31
              && w5500Udp == Data([192, 168, 1, 10, 0x13, 0x88, 0x00, 0x0C]),
              "W5500 3 字节 SPI 帧头、32 块 BSB 映射与 8 字节 UDP 接收头编解码")
    let w5500Raw = "1 BF 04 192.168.1.100 255.255.255.0 192.168.1.1 00:08:DC:12:34:56 00 01 1 24 3 2 128 64 1|0,1,17,8080,192.168.1.10,5000,2048,16,04;1,2,22,9000,0.0.0.0,0,2048,0,00;2,0,00,0,0.0.0.0,0,2048,0,00;3,0,00,0,0.0.0.0,0,2048,0,00;4,0,00,0,0.0.0.0,0,2048,0,00;5,0,00,0,0.0.0.0,0,2048,0,00;6,0,00,0,0.0.0.0,0,2048,0,00;7,0,00,0,0.0.0.0,0,2048,0,00|1:S0:OPEN:SR=13;2:S0:RX:16B"
    let w5500Snap = try W5500Snapshot.parse(w5500Raw)
    try check(w5500Snap.linkUp && w5500Snap.version == 0x04 && w5500Snap.intAsserted && w5500Snap.activeSocketCount == 2
              && w5500Snap.sockets[0].state == .established && w5500Snap.sockets[1].state == .udp
              && w5500Snap.events.count == 2 && (try? W5500Snapshot.parse("BAD")) == nil,
              "W5500 通用寄存器、8 路 Socket 状态与事件日志快照解析")
    let w5500Mod1 = ModuleSpec.template(.w5500)
    var w5500Mod2 = ModuleSpec.template(.w5500); w5500Mod2.name = "W5500 副本"
    let spiGeneric = ModuleSpec.template(.spi)
    try check((try? WiringValidator.validate([w5500Mod1]))?.count == 1
              && (try? WiringValidator.validate([w5500Mod1, w5500Mod2])) == nil
              && (try? WiringValidator.validate([w5500Mod1, spiGeneric])) == nil,
              "W5500 SPI2 单实例约束及与通用 SPI 从机总线引脚冲突拦截")
    let w5500RT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(w5500Mod1))
    try check(w5500RT.w5500 == w5500Mod1.w5500 && w5500Mod1.assignments.count == 4,
              "W5500 ModuleSpec JSON 往返持久化与 SPI2 四线引脚分配")

    let phyCfg = try EthernetPHYConfiguration(chip: .lan8720a, phyAddress: 0, macAddress: "02:00:40:7E:01:01", ipAddress: "192.168.1.101", resetPin: "pd3").checked()
    try check(phyCfg.resetPin == "PD3" && phyCfg.chip == .lan8720a
              && (try? EthernetPHYConfiguration(phyAddress: 32).checked()) == nil
              && (try? EthernetPHYConfiguration(macAddress: "02:00:40:7E").checked()) == nil
              && (try? EthernetPHYConfiguration(resetPin: "PZ9").checked()) == nil,
              "LAN8720/DP83848/KSZ8081 PHY 地址 (0–31)、MAC/IPv4 与可选 nRST 引脚校验")
    let lanStatus = EthernetFrameCodec.expectedStatusRegisters(chip: .lan8720a, linkUp: true, speed: .mbps100, fullDuplex: true, autoNegComplete: true)
    let dpStatus = EthernetFrameCodec.expectedStatusRegisters(chip: .dp83848, linkUp: true, speed: .mbps10, fullDuplex: false, autoNegComplete: true)
    let kszStatus = EthernetFrameCodec.expectedStatusRegisters(chip: .ksz8081, linkUp: true, speed: .mbps100, fullDuplex: true, autoNegComplete: true)
    try check(EthernetPHYChip.lan8720a.phyID1 == 0x0007 && EthernetPHYChip.lan8720a.phyID2 == 0xC0F1
              && EthernetPHYChip.dp83848.phyID1 == 0x2000 && EthernetPHYChip.dp83848.phyID2 == 0x5C90
              && EthernetPHYChip.ksz8081.phyID1 == 0x0022 && EthernetPHYChip.ksz8081.phyID2 == 0x1560
              && (lanStatus.bmsr & 0x0024) == 0x0024 && lanStatus.vendor == 0x1058
              && dpStatus.vendor == 0x0013 && kszStatus.vendor == 0x0006,
              "IEEE 802.3 Clause 22 三款 PHY 芯片 OUI ID 与厂商状态寄存器 (SCSR/PHYSTS/PHYCR1) 映射")
    let arpFrame = EthernetFrameCodec.buildARPRequest(srcMAC: "02:00:5E:00:00:10", srcIP: "192.168.1.10", targetIP: "192.168.1.101")
    let pingFrame = EthernetFrameCodec.buildICMPPing(srcMAC: "02:00:5E:00:00:10", dstMAC: "02:00:40:7E:01:01", srcIP: "192.168.1.10", dstIP: "192.168.1.101", sequence: 7)
    let arpHdr = arpFrame.flatMap { EthernetFrameCodec.parseHeader($0) }
    let pingHdr = pingFrame.flatMap { EthernetFrameCodec.parseHeader($0) }
    try check(arpFrame?.count == 42 && arpHdr?.etherType == 0x0806 && arpHdr?.dstMAC == "FF:FF:FF:FF:FF:FF"
              && pingHdr?.etherType == 0x0800
              && pingFrame.map({ EthernetFrameCodec.internetChecksum($0.subdata(in: 14..<34)) == 0 }) == true
              && pingFrame.map({ EthernetFrameCodec.internetChecksum($0.subdata(in: 34..<$0.count)) == 0 }) == true,
              "RMII 以太网 II 帧编解码、42 字节 ARP 请求与 IPv4/ICMP Ping 校验和验证")
    let phyRaw = "LAN8720A,0,02-00-40-7E-01-01,192.168.1.101,1,100,1,1,1,1,1,1,1,1,3100,782C,1058,00010040,3,5,180,320,12,4,1,0,2|RX:ARP:42:02-00-5E-00-00-10:FF-FF-FF-FF-FF-FF;RX:IPv4:56:02-00-5E-00-00-10:02-00-40-7E-01-01"
    let phySnap = try EthernetPHYSnapshot.parse(phyRaw)
    try check(phySnap.chip == .lan8720a && phySnap.linkUp && phySnap.speedMbps == 100
              && phySnap.bmsr == 0x782C && phySnap.vendorStatus == 0x1058 && phySnap.dmasr == 0x00010040
              && phySnap.mdioReads == 12 && phySnap.frames.count == 2 && phySnap.frames[0].protocolName == "ARP"
              && (try? EthernetPHYSnapshot.parse("BAD")) == nil,
              "原生 ETH MAC/DMA 与 PHY 27 字段状态快照及最近帧日志解析")
    let phyMod1 = ModuleSpec.template(.ethernetPHY)
    var phyMod2 = ModuleSpec.template(.ethernetPHY); phyMod2.name = "DP83848 备用"; phyMod2.ethernetPHY?.chip = .dp83848; phyMod2.ethernetPHY?.phyAddress = 1
    let phyRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(phyMod1))
    try check((try? WiringValidator.validate([phyMod1]))?.count == 1
              && (try? WiringValidator.validate([phyMod1, phyMod2])) == nil
              && (try? WiringValidator.validate([phyMod1, w5500Mod1]))?.count == 2
              && phyRT.ethernetPHY == phyMod1.ethernetPHY,
              "原生 ETH MAC 单 PHY 约束、与 W5500 共存及 ModuleSpec JSON 往返持久化")

    let swCfg = try VirtualSwitchConfiguration().checked()
    var swBadPort = VirtualSwitchConfiguration(); swBadPort.nodes[0].portIndex = 0
    var swDupMac = VirtualSwitchConfiguration(); swDupMac.nodes[1].macAddress = swDupMac.nodes[0].macAddress
    var swBadLoss = VirtualSwitchConfiguration(); swBadLoss.lossPercent = 101
    try check(swCfg.switchName == "LAN-SW0" && swCfg.nodes.count == 3
              && (try? swBadPort.checked()) == nil
              && (try? swDupMac.checked()) == nil
              && (try? swBadLoss.checked()) == nil,
              "虚拟交换机默认多节点配置、Port 0 保留、MAC 去重与丢包率范围校验")
    var swEngine = VirtualSwitchEngine(linkUpPorts: [0, 1, 2, 3])
    let swR1 = swEngine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:20")
    let swR2 = swEngine.forward(ingressPort: 2, srcMAC: "02:00:5E:00:00:20", dstMAC: "02:00:5E:00:00:01")
    let swR3 = swEngine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:01")
    swEngine.setPortLink(2, up: false)
    let swR4 = swEngine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:20")
    try check(swR1.action == .flood && swR1.egressPorts == [0, 2, 3]
              && swR2.action == .forward && swR2.egressPorts == [1]
              && swR3.action == .filter && swR3.egressPorts.isEmpty
              && swEngine.macTable["02:00:5E:00:00:20"] == nil && swR4.egressPorts == [0, 3],
              "L2 虚拟交换机 MAC 自学习、未知单播泛洪、单播直转、同口过滤与断链清表引擎")
    let swRaw = "LAN-SW0,4,300,5,1000,1,12,1536,8,3,4,1,0,2,2|0,STM32-ETH,eth_mac,02-00-40-7E-01-01,192.168.1.101,1,0,5,4,0;1,Gateway,virtual_node,02-00-5E-00-00-01,192.168.1.1,1,1,4,5,0|02-00-40-7E-01-01,0,5;02-00-5E-00-00-01,1,4|1,1,13,FLOOD,ARP,42,02-00-5E-00-00-01,FF-FF-FF-FF-FF-FF,REQ:192.168.1.1->192.168.1.20;2,2,2,FWD,ICMP,74,02-00-5E-00-00-20,02-00-5E-00-00-01,192.168.1.20->192.168.1.1"
    let swSnap = try VirtualSwitchSnapshot.parse(swRaw)
    try check(swSnap.switchName == "LAN-SW0" && swSnap.portCount == 4 && swSnap.ports.count == 2
              && swSnap.macTable.count == 2 && swSnap.packets.count == 2
              && swSnap.packets[0].action == .flood && swSnap.packets[1].action == .forward
              && (try? VirtualSwitchSnapshot.parse("BAD")) == nil,
              "虚拟交换机 15 字段头部、端口表、MAC 表与数据包监控快照解析")
    let swArp = VirtualSwitchEngine.filterPackets(swSnap.packets, protocolFilter: "ARP")
    let swPort2All = VirtualSwitchEngine.filterPackets(swSnap.packets, protocolFilter: "ALL", portFilter: 2)
    let swPort2Icmp = VirtualSwitchEngine.filterPackets(swSnap.packets, protocolFilter: "ICMP", portFilter: 2, query: "192.168.1.20")
    try check(swArp.count == 1 && swArp[0].sequence == 1
              && swPort2All.count == 2
              && swPort2Icmp.count == 1 && swPort2Icmp[0].protocolName == "ICMP",
              "虚拟交换机抓包记录按协议、端口与 IP/MAC 关键字过滤")
    let swMod1 = ModuleSpec.template(.virtualSwitch)
    var swMod2 = ModuleSpec.template(.virtualSwitch); swMod2.name = "交换机副本"
    let swRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(swMod1))
    try check((try? WiringValidator.validate([phyMod1, swMod1]))?.count == 2
              && (try? WiringValidator.validate([swMod1, swMod2])) == nil
              && swRT.virtualSwitch == swMod1.virtualSwitch,
              "虚拟交换机单实例约束、与 LAN8720 PHY 共存及 ModuleSpec JSON 往返持久化")

    let naCfg = try NetworkAssistantConfiguration().checked()
    var naDupPort = NetworkAssistantConfiguration()
    naDupPort.sessions[1].localPort = naDupPort.sessions[0].localPort
    var naBadIP = NetworkAssistantConfiguration(); naBadIP.localIP = "999.0.0.1"
    var naEmpty = NetworkAssistantConfiguration(); naEmpty.sessions = []
    try check(naCfg.assistantName == "NetDebug-0" && naCfg.sessions.count == 3
              && (try? naDupPort.checked()) == nil
              && (try? naBadIP.checked()) == nil
              && (try? naEmpty.checked()) == nil,
              "网络调试助手默认三路会话配置、IPv4 校验与同协议本地端口冲突拦截")
    let naUtf8 = try NetworkAssistantCodec.encodePayload("AT+PING", hexMode: false, appendCRLF: true)
    let naHex = try NetworkAssistantCodec.encodePayload("AA 55 01 02", hexMode: true)
    try check(naUtf8 == Data("AT+PING\r\n".utf8) && naHex == Data([0xAA, 0x55, 0x01, 0x02])
              && NetworkAssistantCodec.formatHex(naHex) == "AA 55 01 02"
              && NetworkAssistantCodec.previewText(naUtf8) == "AT+PING\\r\\n"
              && (try? NetworkAssistantCodec.encodePayload("ABC", hexMode: true)) == nil,
              "网络调试助手 UTF-8/HEX 载荷编解码、CRLF 换行追加与非法 HEX 拒绝")
    let naRaw = "NetDebug-0,192.168.1.10,1,1,3,3,2,3,12,18|0,TCP-Srv-8080,tcp_server,established,8080,192.168.1.100,5000,192.168.1.100,41234,1,1,8,8,1;1,TCP-Cli-5000,tcp_client,established,50100,192.168.1.100,5000,192.168.1.100,5000,0,0,0,0,1;2,UDP-Peer-9000,udp,bound,9000,192.168.1.100,9000,192.168.1.100,9000,1,2,4,10,0|1,0,SYS,tcp_server,192.168.1.100:41234,0,CONNECT;2,0,TX,tcp_server,192.168.1.100:41234,8,50494E472D544350;3,2,RX,udp,192.168.1.100:9000,6,5544502D4F4B"
    let naSnap = try NetworkAssistantSnapshot.parse(naRaw)
    try check(naSnap.assistantName == "NetDebug-0" && naSnap.activeSessionCount == 3
              && naSnap.sessions.count == 3 && naSnap.sessions[0].state == .established
              && naSnap.sessions[2].state == .bound && naSnap.logs.count == 3
              && naSnap.logs[1].displayPayload == "PING-TCP" && naSnap.logs[2].displayPayload == "UDP-OK"
              && (try? NetworkAssistantSnapshot.parse("BAD")) == nil,
              "网络调试助手 10 字段头部、会话状态表与 UTF-8/HEX 通信日志快照解析")
    let naOnlyRx = NetworkAssistantCodec.filterLogs(naSnap.logs, direction: .rx)
    let naOnlyS0 = NetworkAssistantCodec.filterLogs(naSnap.logs, sessionId: 0)
    let naByQuery = NetworkAssistantCodec.filterLogs(naSnap.logs, query: "UDP-OK")
    try check(naOnlyRx.count == 1 && naOnlyRx[0].sessionId == 2
              && naOnlyS0.count == 2 && naByQuery.count == 1 && naByQuery[0].sequence == 3,
              "网络调试助手通信日志按会话编号、TX/RX/SYS 方向与载荷关键字过滤")
    let naMod1 = ModuleSpec.template(.networkAssistant)
    var naMod2 = ModuleSpec.template(.networkAssistant); naMod2.name = "网络调试助手副本"
    let naRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(naMod1))
    try check((try? WiringValidator.validate([w5500Mod1, phyMod1, swMod1, naMod1]))?.count == 4
              && (try? WiringValidator.validate([naMod1, naMod2])) == nil
              && naRT.networkAssistant == naMod1.networkAssistant,
              "网络调试助手单实例约束、与 W5500/PHY/交换机全套共存及 ModuleSpec JSON 往返持久化")

    let mqttCfg = try MQTTConfiguration().checked()
    var mqttBadIP = MQTTConfiguration(); mqttBadIP.brokerIP = "999.1.1.1"
    var mqttBadLWT = MQTTConfiguration(); mqttBadLWT.lwtTopic = "stm32/+/status"
    var mqttDupSub = MQTTConfiguration()
    mqttDupSub.subscriptions.append(MQTTSubscriptionConfig(topicFilter: "stm32/cmd/#", qos: .qos0))
    try check(mqttCfg.brokerName == "MQTT-Lab-0" && mqttCfg.brokerPort == 1883 && mqttCfg.subscriptions.count == 2
              && (try? mqttBadIP.checked()) == nil
              && (try? mqttBadLWT.checked()) == nil
              && (try? mqttDupSub.checked()) == nil,
              "MQTT 实验环境默认参数、Broker IPv4、遗嘱主题禁止通配符与重复订阅拦截")
    let mqttRemEnc = MQTTTopicMatcher.encodeRemainingLength(321)
    let mqttRemDec = mqttRemEnc.flatMap { MQTTTopicMatcher.decodeRemainingLength($0) }
    let mqttConnPkt = MQTTTopicMatcher.buildConnectPacket(clientId: "stm32", cleanSession: true, keepAlive: 60)
    let mqttPubPkt = MQTTTopicMatcher.buildPublishPacket(topic: "a/b", payload: Data("hi".utf8), qos: .qos1, retain: true, packetId: 7)
    try check(MQTTTopicMatcher.matches(filter: "stm32/cmd/#", topic: "stm32/cmd/led/1")
              && MQTTTopicMatcher.matches(filter: "stm32/telemetry/+", topic: "stm32/telemetry/temp")
              && !MQTTTopicMatcher.matches(filter: "stm32/telemetry/+", topic: "stm32/telemetry/temp/1")
              && !MQTTTopicMatcher.isValidFilter("stm32/#/led")
              && mqttRemEnc == Data([0xC1, 0x02]) && mqttRemDec?.value == 321 && mqttRemDec?.consumed == 2
              && mqttConnPkt.first == 0x10 && mqttPubPkt.first == 0x33,
              "MQTT 3.1.1 通配符 (+/#) 匹配、变长剩余长度编解码与 CONNECT/PUBLISH 报文构造")
    let mqttRaw = "MQTT-Lab-0,192.168.1.50,1883,stm32f407-node-01,reconnecting,0,60,1,3000,2,1,1,3,2,1|stm32/cmd/#,1,2;stm32/telemetry/+,0,0|stm32/status,1,7,6F66666C696E65|1,CONN,stm32f407-node-01,0,0,0,CONNACK_OK;2,PUB_TX,stm32/cmd/led,1,1,2,4F4E;3,LWT,stm32/status,1,1,7,6F66666C696E65"
    let mqttSnap = try MQTTSnapshot.parse(mqttRaw)
    try check(mqttSnap.brokerName == "MQTT-Lab-0" && mqttSnap.state == .reconnecting
              && mqttSnap.subscriptions.count == 2 && mqttSnap.retainedMessages.count == 1
              && mqttSnap.retainedMessages[0].displayPayload == "offline"
              && mqttSnap.events.count == 3 && mqttSnap.events[1].displayPayload == "ON"
              && (try? MQTTSnapshot.parse("BAD")) == nil,
              "MQTT 15 字段头部、订阅表、Retained 保留消息与事件日志快照解析")
    let mqttOnlyLwt = MQTTTopicMatcher.filterEvents(mqttSnap.events, eventType: .lwt)
    let mqttQuery = MQTTTopicMatcher.filterEvents(mqttSnap.events, query: "led")
    try check(mqttOnlyLwt.count == 1 && mqttOnlyLwt[0].topic == "stm32/status"
              && mqttQuery.count == 1 && mqttQuery[0].eventType == .pubTx,
              "MQTT 事件日志按事件类型与主题/载荷关键字过滤")
    let mqttMod1 = ModuleSpec.template(.mqttLab)
    var mqttMod2 = ModuleSpec.template(.mqttLab); mqttMod2.name = "MQTT 实验环境副本"
    let mqttRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(mqttMod1))
    try check((try? WiringValidator.validate([w5500Mod1, phyMod1, swMod1, naMod1, mqttMod1]))?.count == 5
              && (try? WiringValidator.validate([mqttMod1, mqttMod2])) == nil
              && mqttRT.mqttLab == mqttMod1.mqttLab,
              "MQTT 实验环境单实例约束、与 W5500/PHY/交换机/网络调试助手共存及 JSON 往返持久化")

    let mbtcpCfg = try ModbusTCPConfiguration().checked()
    var mbtcpBadIP = ModbusTCPConfiguration(); mbtcpBadIP.listenIP = "999.1.1.1"
    var mbtcpBadPort = ModbusTCPConfiguration(); mbtcpBadPort.listenPort = 0
    var mbtcpBadUnit = ModbusTCPConfiguration(); mbtcpBadUnit.unitId = 256
    try check(mbtcpCfg.serverName == "PLC-ModbusTCP-0" && mbtcpCfg.listenPort == 502 && mbtcpCfg.unitId == 1
              && (try? mbtcpBadIP.checked()) == nil
              && (try? mbtcpBadPort.checked()) == nil
              && (try? mbtcpBadUnit.checked()) == nil,
              "Modbus TCP 服务器默认配置、IPv4 地址、端口号与 Unit ID 合法性校验")
    let mbtcpReq03 = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 0x001A, unitId: 1, start: 0, count: 4)
    let mbtcpParsed03 = try ModbusTCPCodec.parseMBAPFrame(mbtcpReq03)
    let mbtcpReq10 = ModbusTCPCodec.buildWriteMultipleRegisters(transactionId: 0x001B, unitId: 1, start: 4, values: [0x1234, 0x5678])
    let mbtcpResp03 = ModbusTCPCodec.buildMBAPFrame(transactionId: 0x001A, unitId: 1, pdu: Data([0x03, 0x04, 0x00, 0xFA, 0x02, 0x08]))
    let mbtcpVals = try ModbusTCPCodec.parseRegisterResponse(try ModbusTCPCodec.parseMBAPFrame(mbtcpResp03))
    let mbtcpExc = ModbusTCPCodec.buildMBAPFrame(transactionId: 0x001C, unitId: 1, pdu: Data([0x83, 0x02]))
    let mbtcpExcParsed = try ModbusTCPCodec.parseMBAPFrame(mbtcpExc)
    try check(mbtcpParsed03.transactionId == 0x001A && mbtcpParsed03.functionCode == 0x03
              && mbtcpReq10.count == 17 && mbtcpVals == [250, 520]
              && mbtcpExcParsed.isException && mbtcpExcParsed.exceptionCode == 0x02,
              "Modbus TCP MBAP 7 字节帧头、FC 0x03/0x10 编解码与异常响应解析")
    let mbtcpCoils = "10000000000000000000000000000000"
    let mbtcpDI = "10000000000000000000000000000000"
    let mbtcpHR = (["1388", "00FA", "03E8", "0001"] + Array(repeating: "0000", count: 28)).joined(separator: ",")
    let mbtcpIR = (["1388", "00FA", "03E8", "0001"] + Array(repeating: "0000", count: 28)).joined(separator: ",")
    let mbtcpRaw = "PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,5,4,1,0|\(mbtcpCoils)|\(mbtcpDI)|\(mbtcpHR)|\(mbtcpIR)|1,1,192.168.1.100:50200,1,3,0,0,000100000006010300000003,000100000009010306138800FA03E8;2,2,192.168.1.100:50200,1,3,1,2,0002000000060103001E0008,000200000003018302"
    let mbtcpSnap = try ModbusTCPSnapshot.parse(mbtcpRaw)
    try check(mbtcpSnap.serverName == "PLC-ModbusTCP-0" && mbtcpSnap.running && mbtcpSnap.coils[0]
              && mbtcpSnap.holdingRegisters[0] == 5000 && mbtcpSnap.holdingRegisters[2] == 1000
              && mbtcpSnap.logs.count == 2 && mbtcpSnap.logs[1].isException && mbtcpSnap.logs[1].exceptionCode == 0x02
              && (try? ModbusTCPSnapshot.parse("BAD")) == nil,
              "Modbus TCP 10 字段头部、四类寄存器区与 MBAP 事务日志快照解析")
    let mbtcpExcLogs = ModbusTCPCodec.filterLogs(mbtcpSnap.logs, onlyExceptions: true)
    let mbtcpFc03Logs = ModbusTCPCodec.filterLogs(mbtcpSnap.logs, functionCode: 0x03)
    try check(mbtcpExcLogs.count == 1 && mbtcpExcLogs[0].exceptionCode == 0x02
              && mbtcpFc03Logs.count == 2 && mbtcpFc03Logs[0].sequence == 1,
              "Modbus TCP 事务日志按异常状态与功能码过滤")
    let mbtcpMod1 = ModuleSpec.template(.modbusTCP)
    var mbtcpMod2 = ModuleSpec.template(.modbusTCP); mbtcpMod2.name = "Modbus TCP 副本"
    let mbtcpRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(mbtcpMod1))
    try check((try? WiringValidator.validate([w5500Mod1, phyMod1, swMod1, naMod1, mqttMod1, mbtcpMod1]))?.count == 6
              && (try? WiringValidator.validate([mbtcpMod1, mbtcpMod2])) == nil
              && mbtcpRT.modbusTCP == mbtcpMod1.modbusTCP,
              "Modbus TCP 单实例约束、与第五阶段全套以太网/物联网模块共存及 JSON 往返持久化")

    let i2sCfg = try I2SConfiguration().checked()
    var i2sDupPin = I2SConfiguration(); i2sDupPin.ckPin = "PA15"
    var i2sOddBuf = I2SConfiguration(); i2sOddBuf.dmaBufferFrames = 127
    var i2sBadAddr = I2SConfiguration(); i2sBadAddr.dmaBufferAddress = 0x2001FE00
    try check(i2sCfg.bus == .i2s3 && i2sCfg.wsPin == "PA15" && i2sCfg.dmaBufferBytes == 1024
              && (try? i2sDupPin.checked()) == nil
              && (try? i2sOddBuf.checked()) == nil
              && (try? i2sBadAddr.checked()) == nil,
              "I²S 控制器引脚去重、DMA 双缓冲偶数帧数与 SRAM 边界校验")
    let i2sClk = I2SClockModel.computePrescaler(i2sClkHz: 86_000_000, sampleRateHz: 48000, channelBits: 16, mckEnabled: true)
    let i2sCfgr = I2SClockModel.encodeI2SCFGR(mode: .masterTx, standard: .philips, dataFormat: .bits16, enabled: true)
    try check(i2sClk.i2sdiv == 3 && i2sClk.odd && i2sClk.mclkHz == 12_288_000 && i2sClk.bclkHz == 1_536_000
              && i2sClk.i2sprRegister == 0x0303 && i2sCfgr == 0x0E00,
              "STM32F407 I²S 分频器 (I2SDIV/ODD/MCKOE) 与 SPI_I2SCFGR/I2SPR 寄存器编码")
    let i2sPcm = I2SAudioCodec.generateStereoPCM16(tone: .sine, freqHz: 1000, sampleRateHz: 48000, frames: 480, amplitudePermille: 1000)
    let i2sBytes = I2SAudioCodec.encodeInterleavedLE(i2sPcm)
    let i2sMetrics = I2SAudioCodec.computeMetrics(interleavedStereo: i2sPcm)
    try check(i2sPcm.count == 960 && I2SAudioCodec.decodeInterleavedLE(i2sBytes) == i2sPcm
              && i2sMetrics.peakLeft > 32000 && i2sMetrics.dbfsLeft > -4.0 && i2sMetrics.dbfsLeft < -2.5,
              "I²S 立体声 PCM16 测试音生成、小端字节序编解码与峰值/dBFS 计量")
    let i2sRaw = "I2S3-Audio,3,master_tx,philips,16,48000,1,1,1,circular,20004000,256,1,0E00,0303,128,0,1,0,0,0,26214,26214,18536,18536|0:0;16384:16384;-16384:-16384|1,START,0,48000Hz;2,DMA_HT,128,0x20004000;3,UDR,0,TX_UNDERRUN"
    let i2sSnap = try I2SSnapshot.parse(i2sRaw)
    let i2sUdr = I2SAudioCodec.filterEvents(i2sSnap.events, eventType: "UDR")
    try check(i2sSnap.bus == .i2s3 && i2sSnap.streaming && i2sSnap.dmaHalfCount == 1
              && i2sSnap.previewSamples.count == 3 && i2sUdr.count == 1
              && (try? I2SSnapshot.parse("BAD")) == nil,
              "I²S 控制器 25 字段头部、采样预览与 DMA/故障事件日志快照解析")
    let i2sMod1 = ModuleSpec.template(.i2sController)
    var i2sMod2 = ModuleSpec.template(.i2sController); i2sMod2.name = "I2S3 副本"
    i2sMod2.i2sController?.wsPin = "PA4"; i2sMod2.i2sController?.ckPin = "PB3"; i2sMod2.i2sController?.sdPin = "PB5"; i2sMod2.i2sController?.mckEnabled = false
    let i2sRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(i2sMod1))
    try check((try? WiringValidator.validate([i2sMod1, w5500Mod1]))?.count == 2
              && (try? WiringValidator.validate([i2sMod1, i2sMod2])) == nil
              && i2sRT.i2sController == i2sMod1.i2sController,
              "I²S 控制器通道互斥约束、与 W5500 零冲突共存及 ModuleSpec JSON 往返持久化")

    let micCfg = try INMP441Configuration().checked()
    var micBadSpl = INMP441Configuration(); micBadSpl.splDb = 130.0
    var micBadFreq = INMP441Configuration(); micBadFreq.frequencyHz = 20000
    var micBadGain = INMP441Configuration(); micBadGain.digitalGainDb = 30.0
    try check(micCfg.bus == .i2s3 && micCfg.channel == .left && micCfg.splDb == 94.0
              && (try? micBadSpl.checked()) == nil
              && (try? micBadFreq.checked()) == nil
              && (try? micBadGain.checked()) == nil,
              "INMP441 麦克风声压级 (30–125 dB SPL)、频响 (60–15000 Hz) 与数字增益边界校验")
    let dbfs94 = INMP441AcousticModel.splToDbfs(splDb: 94.0)
    let packed24 = INMP441AcousticModel.pack24BitI2SWord(-1234567)
    let unpacked24 = INMP441AcousticModel.unpack24BitI2SWord(packed24)
    try check(abs(dbfs94 - (-26.0)) < 0.001 && abs(INMP441AcousticModel.dbfsToSpl(dbfs: -26.0) - 94.0) < 0.001
              && INMP441AcousticModel.isOverloaded(splDb: 121.0) && !INMP441AcousticModel.isOverloaded(splDb: 118.0)
              && unpacked24 == -1234567,
              "INMP441 声学灵敏度 (-26 dBFS @ 94 dB SPL)、120 dB AOP 过载判据与 24-bit I²S 字打包")
    let micSamples = INMP441AcousticModel.synthesize24Bit(source: .sine, splDb: 94.0, frequencyHz: 1000, secondaryFrequencyHz: 2500, digitalGainDb: 0.0, sampleRateHz: 48000, frames: 480, noiseFloorEnabled: false, muted: false)
    let micMetrics = INMP441AcousticModel.computeMetrics(micSamples)
    try check(micSamples.count == 480 && micMetrics.dbfs > -27.0 && micMetrics.dbfs < -25.0 && !micMetrics.clipped,
              "INMP441 24-bit 1 kHz 94 dB SPL 正弦声源合成与 RMS dBFS/SPL 声学计量")
    let micRaw = "INMP441-L,3,left,sine,940,1000,2500,0,1,1,0,1,48000,256,0,593100,419400,-260,940,090C4000|0;1638;-1638|1,CAPTURE,256,SPL=94.0dB;2,CLAP,128,PEAK=118dB"
    let micSnap = try INMP441Snapshot.parse(micRaw)
    let micClapEvents = INMP441AcousticModel.filterEvents(micSnap.events, eventType: "CLAP")
    try check(micSnap.micName == "INMP441-L" && micSnap.linkedToI2S && micSnap.capturedFrames == 256
              && abs(micSnap.dbfs - (-26.0)) < 0.1 && micSnap.previewSamples.count == 3 && micClapEvents.count == 1
              && (try? INMP441Snapshot.parse("BAD")) == nil,
              "INMP441 20 字段声学快照、24-bit 波形预览与采集/拍手事件日志解析")
    let micModL = ModuleSpec.template(.inmp441)
    var micModR = ModuleSpec.template(.inmp441); micModR.name = "INMP441 右声道"; micModR.inmp441?.micName = "INMP441-R"; micModR.inmp441?.channel = .right
    var micModLDup = ModuleSpec.template(.inmp441); micModLDup.name = "INMP441 左声道副本"
    let micRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(micModR))
    try check((try? WiringValidator.validate([micModL])) == nil
              && (try? WiringValidator.validate([i2sMod1, micModL, micModR]))?.count == 3
              && (try? WiringValidator.validate([i2sMod1, micModL, micModLDup])) == nil
              && micRT.inmp441 == micModR.inmp441,
              "INMP441 依赖父级 I²S 控制器、立体声 L/R 双麦共存、同声道冲突拦截及 JSON 往返持久化")

    let wmCfg = try WM8978Configuration().checked()
    var wmBadAddr = WM8978Configuration(); wmBadAddr.i2cAddress = 0x1B
    var wmBadVol = WM8978Configuration(); wmBadVol.headphoneVolume = 64
    var wmBadEq = WM8978Configuration(); wmBadEq.eqBandDb = [0, 0, 15, 0, 0]
    try check(wmCfg.i2cAddress == 0x1A && wmCfg.bus == .i2s3 && wmCfg.eqBandDb.count == 5
              && (try? wmBadAddr.checked()) == nil
              && (try? wmBadVol.checked()) == nil
              && (try? wmBadEq.checked()) == nil,
              "WM8978 固定 I²C2 地址 (0x1A)、耳机/扬声器音量与 5 段 EQ 边界校验")
    let wmEnc = WM8978RegisterCodec.encodeI2CWrite(register: 52, value: 0x139)
    let wmDec = WM8978RegisterCodec.decodeI2CWrite(wmEnc)
    let wmR4 = WM8978RegisterCodec.encodeR4(format: .philips, wordLength: .bits24)
    try check(wmEnc == Data([0x69, 0x39]) && wmDec?.register == 52 && wmDec?.value == 0x139
              && WM8978RegisterCodec.outputVolumeDb(step: 57) == 0
              && abs(WM8978RegisterCodec.micGainDb(step: 16) - 0.0) < 0.001
              && WM8978RegisterCodec.eqDbFromRegField(WM8978RegisterCodec.eqRegField(db: -6)) == -6
              && wmR4 == 0x050,
              "WM8978 2 字节 I²C 9 位寄存器编解码、音量/MIC 增益 dB 映射、EQ 字段与 R4 格式编码")
    let wmRaw = "WM8978-Codec,3,26,1,48000,1,1,1,1,50,45,35,mic,0,0,8,6/3/0/-3/6,4,256,128,20000,20000,12000,12000|R4=010;R52=132;R54=12D|1,I2C_WR,R52=0x132;2,DAC_PLAY,256f_PK=20000/20000"
    let wmSnap = try WM8978Snapshot.parse(wmRaw)
    let wmPlayEvents = WM8978RegisterCodec.filterEvents(wmSnap.events, eventType: "DAC_PLAY")
    try check(wmSnap.codecName == "WM8978-Codec" && wmSnap.linkedToI2S && wmSnap.headphoneVolume == 50
              && wmSnap.eqBandDb == [6, 3, 0, -3, 6] && wmSnap.threeDDepth == 8
              && wmSnap.keyRegisters[52] == 0x132 && wmPlayEvents.count == 1
              && (try? WM8978Snapshot.parse("BAD")) == nil,
              "WM8978 24 字段编解码快照、关键寄存器表与 DAC/ADC 事件日志解析")
    let wmMod1 = ModuleSpec.template(.wm8978)
    var wmMod2 = ModuleSpec.template(.wm8978); wmMod2.name = "WM8978 副本"
    let wmRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(wmMod1))
    try check((try? WiringValidator.validate([wmMod1])) == nil
              && (try? WiringValidator.validate([i2sMod1, wmMod1, tmp1]))?.count == 3
              && (try? WiringValidator.validate([i2sMod1, wmMod1, wmMod2])) == nil
              && wmRT.wm8978 == wmMod1.wm8978,
              "WM8978 依赖 I²S 控制器、与 TMP102 共享 I²C2 总线、0x1A 地址冲突拦截及 JSON 往返持久化")
    var i2cConflict = ModuleSpec.template(.i2c); i2cConflict.address = 0x1A
    try check((try? WiringValidator.validate([i2sMod1, wmMod1, i2cConflict])) == nil,
              "WM8978 拦截与通用 I²C2 从机在同一地址 0x1A 的总线冲突")

    let specCfg = try SpectrumAnalyzerConfiguration().checked()
    var specBadRate = SpectrumAnalyzerConfiguration(); specBadRate.sampleRateHz = 50
    var specBadNyq = SpectrumAnalyzerConfiguration(); specBadNyq.sampleRateHz = 800; specBadNyq.primaryFreqHz = 500.0
    var specBadHarm = SpectrumAnalyzerConfiguration(); specBadHarm.harmonicRatioPermille = 1200
    try check(specCfg.fftSize == .n512 && abs(specCfg.binResolutionHz - 93.75) < 0.01
              && (try? specBadRate.checked()) == nil
              && (try? specBadNyq.checked()) == nil
              && (try? specBadHarm.checked()) == nil,
              "频谱分析仪采样率、奈奎斯特主频与谐波比例边界校验")
    let specAudioSamples = SpectrumFFTProcessor.synthesizeTestSignal(sampleRateHz: 48_000, count: 1024, primaryFreqHz: 1500.0, secondaryFreqHz: 4500.0, harmonicRatioPermille: 250, noiseFloorDb: -90.0)
    let specAudioRes = SpectrumFFTProcessor.analyze(samples: specAudioSamples, sampleRateHz: 48_000, window: .hann, isVibration: false)
    try check(abs(specAudioRes.dominantFreqHz - 1500.0) < 20.0 && specAudioRes.peakDb > -10.0
              && specAudioRes.thdPercent > 20.0 && specAudioRes.thdPercent < 32.0 && specAudioRes.snrDb > 25.0,
              "纯 Swift 基-2 FFT 音频双音 (1.5 kHz + 4.5 kHz) 频率精度、THD 与 SNR 计算")
    let specVibSamples = SpectrumFFTProcessor.synthesizeTestSignal(sampleRateHz: 800, count: 512, primaryFreqHz: 50.0, secondaryFreqHz: 150.0, harmonicRatioPermille: 300, noiseFloorDb: -80.0)
    let specVibRes = SpectrumFFTProcessor.analyze(samples: specVibSamples, sampleRateHz: 800, window: .blackman, isVibration: true)
    try check(abs(specVibRes.dominantFreqHz - 50.0) < 1.5 && specVibRes.midBandDb > specVibRes.lowBandDb
              && specVibRes.topPeaks.count >= 2,
              "振动加速度 800 Hz 采样 Blackman 窗 FFT 主频 (50 Hz) 与三频段能量分布")
    let specBars = Array(repeating: "-600", count: 64).joined(separator: ";")
    let specRaw = "SPEC_FFT-Spectrum-0,audio_i2s,3,1,512,hann,48000,1,3,10000,-32,2500,485,18500,-420,-85,-350,10000,30000|\(specBars)|\(specBars)|10000:-32;30000:-152|1,FFT,f=1000.0Hz;2,CLR_PEAK,OK"
    let specSnap = try SpectrumAnalyzerSnapshot.parse(specRaw)
    let specClrEv = SpectrumFFTProcessor.filterEvents(specSnap.events, typeFilter: "CLR_PEAK")
    try check(specSnap.analyzerName == "FFT-Spectrum-0" && specSnap.linkedToI2S && specSnap.analyzedFrames == 3
              && abs(specSnap.dominantFreqHz - 1000.0) < 0.1 && specSnap.spectrumBarsDb.count == 64
              && specSnap.topPeaks.count == 2 && specClrEv.count == 1
              && (try? SpectrumAnalyzerSnapshot.parse("BAD")) == nil,
              "频谱分析仪 19 字段头部、64 段频谱/峰值保持、Top 峰值与事件日志快照解析")
    let specMod1 = ModuleSpec.template(.spectrumAnalyzer)
    var specMod2 = ModuleSpec.template(.spectrumAnalyzer); specMod2.name = "频谱分析仪副本"
    let specRT = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(specMod1))
    try check((try? WiringValidator.validate([specMod1]))?.count == 1
              && (try? WiringValidator.validate([i2sMod1, micModL, wmMod1, specMod1]))?.count == 4
              && (try? WiringValidator.validate([specMod1, specMod2])) == nil
              && specRT.spectrumAnalyzer == specMod1.spectrumAnalyzer,
              "频谱分析仪零引脚共存、单实例互斥约束及 ModuleSpec JSON 往返持久化")

    try check(try LineEnding.none.encode("LED1 ON", hexMode: false) == Data("LED1 ON".utf8), "串口默认无换行")
    try check(try LineEnding.crlf.encode("00 7f FF", hexMode: true) == Data([0, 127, 255, 13, 10]), "串口 HEX 与 CRLF")
    try check((try? LineEnding.none.encode("ABC", hexMode: true)) == nil
              && (try? LineEnding.none.encode("ZZ", hexMode: true)) == nil, "拒绝无效 HEX")
    try check(decodeSerialText(Data([0xD1, 0xD3, 0xCA, 0xB1])) == "延时", "Keil 字符串的 GB18030 解码")

    let cfgr: UInt32 = (2 << 0) | (2 << 2) | (5 << 10) | (4 << 13)
    let pll: UInt32 = (7 << 24) | (1 << 22) | (336 << 6) | 25
    let tree = ClockTree(configuration: cfgr, pll: pll)
    try check(tree.system == 168_000_000 && tree.ahb == 168_000_000
              && tree.apb1 == 42_000_000 && tree.apb2 == 84_000_000
              && tree.timAPB1 == 84_000_000 && tree.timAPB2 == 168_000_000
              && tree.pll48 == 48_000_000 && tree.pll.validationIssues().isEmpty
              && tree.timerClockHz(forTimer: 2) == 84_000_000
              && tree.timerClockHz(forTimer: 1) == 168_000_000
              && tree.uartClockHz(forUART: 1) == 84_000_000
              && tree.uartClockHz(forUART: 2) == 42_000_000, "RCC 理论时钟树与定时器倍频输入计算")
    let switchingTree = ClockTree(cr: ClockTree.resetCR | (1 << 16), pllcfgr: pll, cfgr: 0x0000_0002)
    try check(switchingTree.requestedSource == .pll && switchingTree.effectiveSource == .hsi
              && switchingTree.isSwitching && switchingTree.hseState == .stabilizing
              && switchingTree.system == 16_000_000 && switchingTree.requestedSystem == 168_000_000,
              "RCC 区分请求源 (SW) 与实际生效源 (SWS) 及起振中状态")
    let hsiTimUS = ClockTree.expectedTimerPeriodUS(timerClockHz: 16_000_000, psc: 15, arr: 999) ?? 0
    let pllTimUS = ClockTree.expectedTimerPeriodUS(timerClockHz: 84_000_000, psc: 83, arr: 999) ?? 0
    let uartByteUS = ClockTree.expectedUARTByteIntervalUS(pclkHz: 16_000_000, brr: 139) ?? 0
    try check(abs(hsiTimUS - 1000.0) < 0.01 && abs(pllTimUS - 1000.0) < 0.01 && abs(uartByteUS - 86.875) < 0.1,
              "RCC 定时器周期与 UART 字节间隔理论推算")
    let rccSnapRaw = "03030083 07405419 0000940A 25000000 1 1 1 1 1 1 0|usart1,dynamic,84000000,84000000,-;usart2,dynamic,42000000,42000000,-;tim_apb1,dynamic,84000000,84000000,-;tim_apb2,dynamic,168000000,168000000,-;systick,static_only,168000000,16000000,Renode NVIC SysTick 频率固定"
    let rccSnap = try ClockTreeSnapshot.parse(rccSnapRaw)
    try check(rccSnap.tree.system == 168_000_000 && rccSnap.dynamicEnabled && rccSnap.switchCount == 1
              && rccSnap.spuriousTimerUpdates == 0 && rccSnap.endpoints.count == 5
              && rccSnap.endpoints.last?.reclockMode == .staticOnly
              && rccSnap.endpoints.last?.limitation != nil
              && (try? ClockTreeSnapshot.parse("BAD")) == nil,
              "XYDRCC 运行时快照与静态受限端点解析")

    let afPB6I2C = PinAlternateFunctions.validate(pin: Pin("PB6")!, af: 4, profile: .xyd407)
    let afPB6Bad = PinAlternateFunctions.validate(pin: Pin("PB6")!, af: 5, profile: .xyd407)
    let afF103Bad = PinAlternateFunctions.validate(pin: Pin("PA9")!, af: 7, profile: .mini103)
    try check(afPB6I2C.isValid && !afPB6Bad.isValid && afPB6Bad.warning != nil && !afF103Bad.isValid,
              "按板型校验 GPIO 复用号（STM32F407VET6 AF4/非法 AF5 与 F103 AFIO 约束）")
    let odReleased = PinElectricalResolution.resolve(mode: .output, outputType: .openDrain, internalPull: .none, outputHigh: true, externalDrive: .highZ, externalPull: .pullUp)
    let odExtLow = PinElectricalResolution.resolve(mode: .output, outputType: .openDrain, internalPull: .none, outputHigh: true, externalDrive: .driveLow, externalPull: .pullUp)
    let odFloating = PinElectricalResolution.resolve(mode: .output, outputType: .openDrain, internalPull: .none, outputHigh: true, externalDrive: .highZ, externalPull: .none)
    let ppConflict = PinElectricalResolution.resolve(mode: .output, outputType: .pushPull, internalPull: .none, outputHigh: true, externalDrive: .driveLow, externalPull: .none)
    try check(odReleased.lineState == .high && odReleased.effectiveHigh
              && odExtLow.lineState == .low && !odExtLow.effectiveHigh && odExtLow.mcuDrive == .highZ
              && odFloating.lineState == .floating && odFloating.isFloating && !odFloating.effectiveHigh
              && ppConflict.lineState == .conflict && ppConflict.isPushPullConflict,
              "GPIO 开漏双端释放、外设单端拉低、撤掉上拉浮空与推挽总线冲突电气解析")
    let wireSnap = try PinWireSnapshot.parse("WIRE_7 1 1 0 1 0 0 0 -1 1 low 0")
    let wireConflict = try PinWireSnapshot.parse("WIRE_7 1 0 0 1 0 0 1 -1 1 conflict 2")
    try check(wireSnap.pinNumber == 7 && wireSnap.outputType == .openDrain && wireSnap.outputHigh && !wireSnap.inputHigh
              && wireSnap.externalDrive == .driveLow && wireConflict.lineState == .conflict && wireConflict.conflictCount == 2
              && (try? PinWireSnapshot.parse("BAD")) == nil,
              "XYDPortB 引脚电气线电平与冲突计数快照解析")

    let grp2 = NVICPriorityGrouping(prigroup: 5)
    let pLow = grp2.split(priorityByte: 0x80)
    let pHigh = grp2.split(priorityByte: 0x40)
    let pSameA = grp2.split(priorityByte: 0x90)
    let pSameB = grp2.split(priorityByte: 0x80)
    try check(grp2.groupNumber == 2 && grp2.preemptBits == 2 && grp2.subPriorityBits == 2
              && pLow == (2, 0) && pHigh == (1, 0) && pSameA == (2, 1) && pSameB == (2, 0)
              && grp2.canPreempt(incoming: 0x40, active: 0x80)
              && !grp2.canPreempt(incoming: 0x80, active: 0x90)
              && !NVICPriorityGrouping(prigroup: 7).canPreempt(incoming: 0x00, active: 0xF0),
              "NVIC PRIGROUP 分组拆分与同抢占级不抢占判据")
    let irqRaw = """
    1,0,5,0,0,0,0,0
    1000,22,0,-1,REQ
    1000,22,0,-1,PEND
    1100,22,1,-1,ENTER
    1200,23,1,-1,REQ
    1200,23,1,-1,PEND
    1300,23,2,-1,ENTER
    1500,23,2,200,EXIT
    1700,22,1,600,EXIT
    2000,24,0,-1,REQ
    2000,24,0,-1,PEND
    2100,24,1,-1,ENTER
    2200,25,1,-1,REQ
    2200,25,1,-1,PEND
    2400,24,1,300,EXIT
    2500,25,1,-1,ENTER
    2700,25,1,200,EXIT
    3000,26,0,-1,REQ
    3000,26,0,-1,PEND
    3500,26,1,-1,ENTER
    3700,26,1,200,EXIT
    """
    let nvicTL = try IRQTimeline(irqRaw)
    let fwWords: [UInt32] = [
        IRQFirmwareRingLog.magic, 64, 11, 0x0001_0507,
        1, 0x80001216, 2, 0x40001217, 3, 0x40001417, 4, 0x80001416,
        5, 0x90002218, 6, 0x90002418, 7, 0x80002219, 8, 0x80002419,
        9, 0x4001381A, 10, 0x4000321A, 11, 0x4000341A
    ]
    let fwLog = try IRQFirmwareRingLog.parse(words: fwWords)
    let cross = IRQNestingAnalyzer.crossCheck(firmwareLog: fwLog, timeline: nvicTL)
    let droppedTL = try IRQTimeline(irqRaw.replacingOccurrences(of: "1,0,5,0,0,0,0,0", with: "1,2,5,0,0,0,0,0"))
    let droppedRep = IRQNestingAnalyzer.analyze(timeline: droppedTL)
    try check(nvicTL.priorityGrouping?.prigroup == 5 && !nvicTL.hasDroppedEvents
              && IRQNestingAnalyzer.verifyPreemption(in: nvicTL, outerVector: 22, innerVector: 23)
              && IRQNestingAnalyzer.verifySameGroupNonPreemption(in: nvicTL, firstVector: 24, secondVector: 25)
              && IRQNestingAnalyzer.verifyMaskedPendingThenHandled(in: nvicTL, vector: 26)
              && cross.canInferCompleteNesting && cross.matchedExecutionEvents == 10
              && droppedRep.evidenceStatus == .incompleteDueToDrops(dropped: 2)
              && !droppedRep.canInferCompleteNesting && droppedRep.nestedPairs.isEmpty
              && !IRQNestingAnalyzer.verifyPreemption(in: droppedTL, outerVector: 22, innerVector: 23),
              "IRQTimeline 四类事件解析、SRAM 环形表对照及丢事件拒绝推断完整嵌套守卫")

    let capTim1 = TimerRegisters.capability(forTimer: 1)
    let capTim5 = TimerRegisters.capability(forTimer: 5)
    let capTim6 = TimerRegisters.capability(forTimer: 6)
    let edgeTim6 = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: 16_000_000, psc: 15, arr: 499, counterBits: 16) ?? 0
    let edgeTim5 = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: 16_000_000, psc: 0, arr: 0x0001_387F, counterBits: 32) ?? 0
    let centerTim1 = TimerTimebaseModel.centerAlignedPrediction(timerClockHz: 16_000_000, psc: 15, arr: 200, rcr: 1, counterBits: 16)
    let timSnap = try TimerBaseSnapshot.parse("TIM_1 16 16000000 1 1 0 0 0 3 0 1 00000064 0000000F 0000000F 000000C8 000000C8 00000001 00000001 00000001 00000001 25 25 25 25 1")
    try check(TimerRegisters.capabilities.count == 14
              && capTim1?.category == .advanced && capTim1?.supportsRepetitionCounter == true
              && capTim5?.category == .general32 && capTim5?.counterBits == 32
              && capTim6?.category == .basic && capTim6?.supportsDownCount == false
              && abs(edgeTim6 - 500.0) < 0.01 && abs(edgeTim5 - 5000.0) < 0.01
              && centerTim1?.topBoundary == 200 && centerTim1?.bottomBoundary == 0
              && abs((centerTim1?.updateEventPeriodUS ?? 0) - 400.0) < 0.01
              && timSnap.instance == 1 && timSnap.isCenterAligned && timSnap.uif && timSnap.uie
              && timSnap.centerTopHits == 25 && timSnap.centerBottomHits == 25
              && (try? TimerBaseSnapshot.parse("BAD")) == nil,
              "TimerRegisters 14 实例能力表、边沿/中心对齐周期预测与 XYDTimer 快照解析")

    let chSnap = try TimerChannelSnapshot.parse("TIMCH_4 0 0 0 0 0|1,0,6,1,0,00000000,00000000,0,0,0,0;2,0,6,1,1,000001F4,000001F4,0,0,0,25;3,0,6,1,1,000003E8,000003E8,0,0,0,0;4,0,0,0,0,00000000,00000000,0,0,0,0")
    let capBudget = TimerCaptureErrorBudget(timerClockHz: 16_000_000, psc: 15, injectionQuantizationUS: 2.0)
    try check(abs(TimerPWMModel.dutyCycle(ccr: 0, arr: 999) - 0.0) < 1e-6
              && abs(TimerPWMModel.dutyCycle(ccr: 500, arr: 999) - 0.5) < 1e-6
              && abs(TimerPWMModel.dutyCycle(ccr: 1000, arr: 999) - 1.0) < 1e-6
              && abs(TimerPWMModel.servoAngleDegrees(pulseWidthUS: 1500.0) - 90.0) < 0.01
              && capBudget.withinBudget(measuredUS: 2351.0, expectedUS: 2350.0)
              && TimerCaptureErrorBudget.elapsedTicks(start: 850, end: 200, arr: 999, wrapCount: 2, counterBits: 32) == 1350
              && abs(TimerCaptureErrorBudget.ultrasonicDistanceCM(echoPulseUS: 1176.47) - 20.0) < 0.05
              && TimerEncoderDecoder.step(from: false, false, to: true, false) == 1
              && TimerEncoderDecoder.step(from: false, false, to: false, true) == -1
              && TimerEncoderDecoder.step(from: false, false, to: true, true) == 0
              && chSnap.instance == 4 && chSnap.channels[1].isPWM && chSnap.channels[1].compareMatches == 25
              && (try? TimerChannelSnapshot.parse("BAD")) == nil,
              "PWM 0%/50%/100% 占空比、舵机角度、跨回绕捕获误差预算、编码器格雷码与通道快照解析")

    let dtMain = TraceSeries(start: 0, end: 100_000, initial: 0,
                             events: [TraceEvent(time: 10_000, source: 8, value: 1), TraceEvent(time: 50_000, source: 8, value: 0)])
    let dtComp = TraceSeries(start: 0, end: 100_000, initial: 1,
                             events: [TraceEvent(time: 2_000, source: 29, value: 0), TraceEvent(time: 58_000, source: 29, value: 1)])
    let dtReport = TimerComplementaryAnalyzer.analyze(mainSeries: dtMain, compSeries: dtComp, mainActiveLow: false, compActiveLow: false)
    let dtSnap = try TimerBreakDeadTimeSnapshot.parse("TIMBDTR_1 0000B080 1 0 1 1 0 0 128 0 8000 1 1 0 8000 0|1,1,0,1,0,1,0,1,0;2,0,0,0,0,0,0,0,0;3,0,0,0,0,0,0,0,0")
    let bdtrReg = Register.all.first { $0.name == "TIM1_BDTR" }!
    let bdtrFields = TimerRegisters.fields(bdtrReg, value: 0xB080)
    try check(TimerDeadTimeModel.dtsTicks(dtg: 0x00) == 0
              && TimerDeadTimeModel.dtsTicks(dtg: 0x7F) == 127
              && TimerDeadTimeModel.dtsTicks(dtg: 0x80) == 128
              && TimerDeadTimeModel.dtsTicks(dtg: 0xBF) == 254
              && TimerDeadTimeModel.dtsTicks(dtg: 0xC0) == 256
              && TimerDeadTimeModel.dtsTicks(dtg: 0xDF) == 504
              && TimerDeadTimeModel.dtsTicks(dtg: 0xE0) == 512
              && TimerDeadTimeModel.dtsTicks(dtg: 0xFF) == 1008
              && TimerDeadTimeModel.coreTicks(dtg: 0x80, ckd: 2) == 512
              && abs(TimerDeadTimeModel.deadTimeNS(timerClockHz: 16_000_000, dtg: 0x80, ckd: 0) - 8000.0) < 0.01
              && dtReport.overlapCount == 0 && dtReport.transitionCount == 2 && dtReport.minDeadTimeNS == 8_000
              && dtSnap.instance == 1 && dtSnap.moe && dtSnap.cancelledEdges == 1 && dtSnap.lastMeasuredDeadTimeNS == 8_000
              && bdtrFields.count == 8 && TimerDeadTimeModel.digitalSimulationScopeNote.contains("数字波形")
              && (try? TimerBreakDeadTimeSnapshot.parse("BAD")) == nil,
              "TIM1/TIM8 死区四分段边界、CKD 缩放、有效极性重叠分析、BDTR 字段与快照解析")

    let dmaInvRaw = "DMAINV_2|" + (0..<8).map { i in
        if i == 0 {
            return "0,managed_copy,MEM2MEM,0,0,2,normal,0,32,32,1,1,20000104,20000204,00000000,4,0,30,1,1,0,0,0,none"
        }
        if i == 2 {
            return "2,managed_copy,MEM2MEM,0,0,2,double_buffer,1,32,32,1,1,20000104,20000404,20000424,2,2,20,2,2,0,2,0,none"
        }
        if i == 7 {
            return "7,managed_tx,USART1_TX(CH3!),3,0,1,normal,0,8,8,0,1,40011004,20000104,00000000,4,4,08,0,0,1,0,0,invalid_channel"
        }
        return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
    }.joined(separator: ";")
    let dmaInv = try DMAControllerSnapshot.parse(dmaInvRaw)
    try check(dmaInv.controller == 2 && dmaInv.streams.count == 8
              && dmaInv.stream(0)?.pathOwnership == .managedCopy && dmaInv.stream(0)?.htif == true && dmaInv.stream(0)?.tcif == true
              && dmaInv.stream(2)?.workMode == .doubleBuffer && dmaInv.stream(2)?.memory1Address == 0x2000_0424 && dmaInv.stream(2)?.switchCount == 2
              && dmaInv.stream(7)?.lastError == .invalidChannel && dmaInv.stream(7)?.teif == true
              && DMATransferValidator.validate(controller: 1, stream: 0, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0104, m0ar: 0x2000_0204) == .dma1M2MUnsupported
              && DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0104, m0ar: 0x1000_0000) == .outOfBounds
              && DMATransferValidator.validate(controller: 2, stream: 0, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0102, m0ar: 0x2000_0204) == .misaligned
              && DMATransferValidator.validate(controller: 2, stream: 7, cr: 0x0600_0441, ndtr: 4, par: 0x4001_1004, m0ar: 0x2000_0104) == .invalidChannel
              && DMATransferValidator.validate(controller: 2, stream: 0, cr: 0x0004_5681, ndtr: 2, par: 0x2000_0104, m0ar: 0x2000_0404, m1ar: 0x2000_0424) == .none
              && (try? DMAControllerSnapshot.parse("BAD")) == nil,
              "DMA1/DMA2 16 路流盘点解析、普通/双缓冲模式与非法通道/越界/DMA1 M2M 校验")

    let adcCircRaw = "ADCCIRC_0 12 1 1 1 1 0 0 16 8 32 2 2 2 0 1 0 0 0|10,11|3,4|1,10,400,0,0,0;2,11,3600,1,0,0;9,10,560,8,1,0;10,11,3360,9,1,0"
    let adcCircSnap = try ADCCircularSnapshot.parse(adcCircRaw)
    let r1: [UInt16] = [400, 3600, 440, 3540, 480, 3480, 520, 3420, 560, 3360, 600, 3300, 640, 3240, 680, 3180]
    let r2: [UInt16] = [720, 3120, 760, 3060, 800, 3000, 840, 2940, 880, 2880, 920, 2820, 960, 2760, 1000, 2700]
    try check(adcCircSnap.resolution == .bits12 && adcCircSnap.sequence == [10, 11]
              && adcCircSnap.sampleCycles == [56, 84] && adcCircSnap.wholeGroupsPerHalf
              && adcCircSnap.drReadsByInspector == 0
              && !ADCSnapshot.inspectedADCRegisters.contains(ADCSnapshot.adcDataRegisterAddress)
              && ADCCircularAnalyzer.verifyChannelOrder(adcCircSnap.recentTransfers, sequence: [10, 11], bufferLength: 16)
              && ADCCircularAnalyzer.verifyDualSlopes(r1, ch0Increasing: true, ch1Increasing: false)
              && ADCCircularAnalyzer.verifyRound2Overwrite(round1: r1, round2: r2)
              && (try? ADCCircularSnapshot.parse("BAD")) == nil,
              "ADC1 12 位两通道 16 半字循环采集快照解析、通道斜率、二轮覆盖与面板禁读 DR 守卫")

    let busJ2 = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,6,0,33,dma_tx_done;2,USART1,7,LINE_TC,6,0,33,uart_line_tc;3,SPI1,0,SPI_RX_TC,12,0,168,cs_low;4,USART1,7,ABORT,8,24,-1,mid_transfer_disable")
    let busJ1 = try BusDMAJournalSnapshot.parse("BUSDMA_1|1,I2C1,6,REG_PTR,1,4,4,reg_ptr;2,I2C1,0,TAIL_NACK,8,1,-1,last_nack;3,I2C1,0,I2C_RX_TC,8,0,184,last_nack")
    try check(busJ2.controller == 2 && busJ1.controller == 1
              && BusDMACorrelator.verifyMonotonicSequences(busJ2.entries)
              && BusDMACorrelator.verifyMonotonicSequences(busJ1.entries)
              && BusDMACorrelator.verifyBufferAndLastByte(busJ2.entries, bus: .usart1, phase: "LINE_TC", expectedLength: 6, expectedLastByte: 0x21)
              && BusDMACorrelator.verifyBufferAndLastByte(busJ2.entries, bus: .spi1, phase: "SPI_RX_TC", expectedLength: 12, expectedLastByte: 0xA8)
              && BusDMACorrelator.verifyBufferAndLastByte(busJ1.entries, bus: .i2c1, phase: "I2C_RX_TC", expectedLength: 8, expectedLastByte: 0xB8)
              && BusDMACorrelator.verifyExactCompletions(busJ2.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC", expectedCount: 1)
              && BusDMACorrelator.verifyMidTransferRevoke(busJ2.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC")
              && DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0600_0441, ndtr: 8, par: 0x4001_300C, m0ar: 0x2000_0240) == .none
              && DMATransferValidator.validate(controller: 2, stream: 3, cr: 0x0000_0441, ndtr: 8, par: 0x4001_300C, m0ar: 0x2000_0240) == .invalidChannel
              && DMATransferValidator.validate(controller: 1, stream: 6, cr: 0x0200_0441, ndtr: 5, par: 0x4000_5410, m0ar: 0x2000_02C0) == .none
              && DMATransferValidator.validate(controller: 1, stream: 6, cr: 0x0800_0441, ndtr: 5, par: 0x4000_5410, m0ar: 0x2000_02C0) == .invalidChannel
              && DMATransferValidator.validate(controller: 1, stream: 2, cr: 0x0E00_0401, ndtr: 2, par: 0x4000_5810, m0ar: 0x2000_02E0) == .none
              && (try? BusDMAJournalSnapshot.parse("BAD")) == nil,
              "UART/SPI/I2C 联动 DMA 同序号关联日志、缓存长度/末字节、撤销防重入与通道校验")

    let image = try Firmware(url: fixture)
    try check(image.vectorAddress == 0x08000000 && image.stackPointer == 0x20020000
              && image.entry == image.resetVector && image.loadBytes > 400, "解析可复现的 Cortex-M4 ELF 和启动向量")

    // v0.26.0 SPL / HAL / LL / 寄存器 4×4 兼容矩阵离线自检
    let fwDir = fixture.deletingLastPathComponent()
    let compatFiles: [(FirmwareLibraryFlavor, String, String)] = [
        (.register, "compat-reg-demo.elf", "RCC_ALL->GPIO->TIM4->USART1->DMA2_ADC1->NVIC"),
        (.spl, "compat-spl-demo.elf", "SystemInit->GPIO_Init->USART_Init->DMA_ADC_Init->TIM4_Init->NVIC"),
        (.hal, "compat-hal-demo.elf", "HAL_Init->SystemClock_Config->HAL_MspInit->TIM4->UART->ADC_DMA->NVIC"),
        (.ll, "compat-ll-demo.elf", "LL_RCC->PreConfigAll->BatchEnable->NVIC->ADC_LED_UART")
    ]
    let refBehavior = ObservableBehaviorSnapshot(
        ledStates: [true, false, true, false],
        uartBootBytes: Array("SYNC-OK\n".utf8),
        uartEchoBytes: Array("PING".utf8),
        adcSamples: [600, 3200, 630, 3160, 660, 3120, 690, 3080, 720, 3040, 750, 3000, 780, 2960, 810, 2920],
        adcHalfTransfers: 2,
        adcFullTransfers: 2,
        pwmPeriodUS: 1000.0,
        pwmDutyPercent: 50.0,
        pwmEnabled: true,
        irqCount: 8,
        selfReportedPass: true
    )
    var compatCells: [CompatibilityMatrixCell] = []
    var compatMetaCount = 0
    for (flavor, name, orderTag) in compatFiles {
        let fw = try Firmware(url: fwDir.appendingPathComponent(name))
        let meta = FirmwareBuildMetadata(
            compiler: "clang arm-none-eabi",
            libraryFlavor: flavor,
            libraryVersion: flavor.displayName,
            optimizationLevel: "-O0",
            initSequenceTag: orderTag,
            firmwareName: name,
            linkerLayout: LinkerLayoutSummary.from(firmware: fw)
        )
        if meta.linkerLayout.vectorTableAddress == 0x0800_0000 && meta.linkerLayout.initialSP == 0x2002_0000 {
            compatMetaCount += 1
        }
        for feature in CompatibilityFeature.allCases {
            compatCells.append(CompatibilityMatrixEvaluator.evaluateCell(
                feature: feature,
                flavor: flavor,
                metadata: meta,
                stageMask: CompatibilityProbeStage.allMask,
                virtualTimeUS: 50_000,
                lastPC: 0x0800_0180,
                timeoutMS: 45,
                timedOut: false,
                waitingFlag: nil,
                behavior: refBehavior,
                referenceBehavior: flavor == .register ? nil : refBehavior
            ))
        }
    }
    let compatReport = CompatibilityMatrixReport(cells: compatCells)
    let missingCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .pwm, flavor: .hal, metadata: nil, stageMask: 0,
        virtualTimeUS: 0, lastPC: 0, timeoutMS: 0, timedOut: false,
        waitingFlag: nil, behavior: nil, missingReason: "未提供 HAL 版 PWM 工程"
    )
    let stallFlag = CompatibilityMatrixEvaluator.identifyWaitingFlag(waitFlagCode: 9, rccCR: 0x0303_0083)
    let stallCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .uart, flavor: .hal, metadata: compatCells.first?.metadata,
        stageMask: 0x0F, virtualTimeUS: 45_000, lastPC: 0x0800_0244, timeoutMS: 45,
        timedOut: true, waitingFlag: stallFlag, behavior: refBehavior
    )
    let spoofBehavior = ObservableBehaviorSnapshot(
        ledStates: [false, false, false, false], uartBootBytes: [], uartEchoBytes: [],
        adcSamples: [], adcHalfTransfers: 0, adcFullTransfers: 0,
        pwmPeriodUS: 0, pwmDutyPercent: 0, pwmEnabled: false, irqCount: 0, selfReportedPass: true
    )
    let spoofCell = CompatibilityMatrixEvaluator.evaluateCell(
        feature: .led, flavor: .hal, metadata: compatCells.first?.metadata,
        stageMask: CompatibilityProbeStage.allMask, virtualTimeUS: 10_000,
        lastPC: 0x0800_0180, timeoutMS: 45, timedOut: false, waitingFlag: nil,
        behavior: spoofBehavior
    )
    try check(compatMetaCount == 4
              && compatReport.passedCount == 16 && compatReport.markdownTable().contains("| ADC DMA |")
              && missingCell.status == .notExecuted
              && stallCell.status == .stalled && stallCell.stall?.lastPC == 0x0800_0244
              && stallCell.stall?.waitingFlag.contains("PLLI2SRDY") == true && stallCell.stall?.timeoutMS == 45
              && spoofCell.status == .failed && spoofCell.firstDifference?.summary.contains("拒绝固件自报成功标志") == true,
              "SPL/HAL/LL/寄存器四版 4×4 兼容矩阵、缺失工程单列未执行、卡死诊断与反自报成功守卫")

    // v0.26.1 Keil 课堂工程回归离线自检：相对别名清单、ELF/符号/结构布局静态核对、去符号黑盒、6 分组与四分类报告
    let bundledManifest = fwDir.appendingPathComponent("keil-classroom-manifest.json")
    let keilManifestURL = FileManager.default.fileExists(atPath: bundledManifest.path)
        ? bundledManifest : fwDir.deletingLastPathComponent().appendingPathComponent("Tests/Headless/keil-classroom-manifest.json")
    let keilManifest = try JSONDecoder().decode(ClassroomManifest.self, from: Data(contentsOf: keilManifestURL))
    try keilManifest.validate()
    let badAbsManifest = ClassroomManifest(
        description: "bad",
        entries: [ClassroomManifestEntry(alias: "abs", group: .dma, title: "bad", relativePath: "/Users/private/a.axf", isPrivate: true)]
    )
    let badTraversalManifest = ClassroomManifest(
        description: "bad",
        entries: [ClassroomManifestEntry(alias: "trav", group: .dma, title: "bad", relativePath: "../secret/a.axf", isPrivate: true)]
    )
    let keilProbeURL = fwDir.appendingPathComponent("keil-classroom-demo.elf")
    let keilProbeFW = try Firmware(url: keilProbeURL)
    let keilPre = FirmwarePreflightInspector.inspect(keilProbeFW)
    let rawProbeBytes = try Data(contentsOf: keilProbeURL)
    let symELFBytes = FirmwarePreflightInspector.appendSyntheticSymtab(to: rawProbeBytes, symbols: [
        (name: "usart1_info", address: 0x2000_0300, size: 20, type: 1),
        (name: "usart2_info", address: 0x2000_0320, size: 20, type: 1)
    ])!
    let overlapELFBytes = FirmwarePreflightInspector.appendSyntheticSymtab(to: rawProbeBytes, symbols: [
        (name: "usart1_info", address: 0x2000_0300, size: 32, type: 1),
        (name: "usart2_info", address: 0x2000_0310, size: 32, type: 1)
    ])!
    let tmpKeilDir = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-keil-check-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpKeilDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpKeilDir) }
    let symURL = tmpKeilDir.appendingPathComponent("with-sym.axf")
    let overlapURL = tmpKeilDir.appendingPathComponent("overlap-sym.axf")
    let strippedURL = tmpKeilDir.appendingPathComponent("stripped.elf")
    try symELFBytes.write(to: symURL)
    try overlapELFBytes.write(to: overlapURL)
    try FirmwarePreflightInspector.stripSymbols(from: symELFBytes)!.write(to: strippedURL)
    let layoutRules = [
        FirmwareStructLayoutExpectation(symbolName: "usart1_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart2_info"]),
        FirmwareStructLayoutExpectation(symbolName: "usart2_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart1_info"])
    ]
    let symPre = FirmwarePreflightInspector.inspect(try Firmware(url: symURL), expectedLayouts: layoutRules)
    let overlapPre = FirmwarePreflightInspector.inspect(try Firmware(url: overlapURL), expectedLayouts: layoutRules)
    let strippedPre = FirmwarePreflightInspector.inspect(try Firmware(url: strippedURL), expectedLayouts: layoutRules)
    let sampleReport = ClassroomRegressionReport(results: [
        ClassroomCaseResult(alias: "keil-dma-7byte-tx", group: .dma, title: "DMA", bucket: .passed, usedPublicProbeFallback: true, blackBoxMode: true, summary: "7B OK", detail: "48656C6C6F2100"),
        ClassroomCaseResult(alias: "keil-bad-layout", group: .uart, title: "UART", bucket: .firmwareConfigError, usedPublicProbeFallback: false, blackBoxMode: false, summary: "缓冲重叠", detail: "usart1_info/usart2_info 重叠"),
        ClassroomCaseResult(alias: "keil-sim-gap", group: .timer, title: "TIM", bucket: .simulatorGap, usedPublicProbeFallback: true, blackBoxMode: true, summary: "缺口", detail: "模拟缺口"),
        ClassroomCaseResult(alias: "keil-no-axf", group: .rtos, title: "RTOS", bucket: .insufficientEvidence, usedPublicProbeFallback: false, blackBoxMode: true, summary: "缺私有 AXF", detail: "仅本地运行")
    ])
    let sampleMD = sampleReport.markdownReport()
    try check(Set(keilManifest.entries.map(\.group)) == Set(ClassroomCaseGroup.allCases)
              && (try? badAbsManifest.validate()) == nil
              && (try? badTraversalManifest.validate()) == nil
              && keilPre.isRunnable && keilPre.blackBoxModeRequired
              && symPre.hasSymbols && symPre.structLayoutValid && symPre.resolvedSymbols["usart1_info"] == 0x2000_0300 && symPre.resolvedSymbols["usart2_info"] == 0x2000_0320
              && overlapPre.hasSymbols && !overlapPre.structLayoutValid && overlapPre.bucket == .firmwareConfigError
              && !strippedPre.hasSymbols && strippedPre.blackBoxModeRequired && strippedPre.isRunnable
              && sampleReport.passed.count == 1 && sampleReport.firmwareConfigErrors.count == 1
              && sampleReport.simulatorGaps.count == 1 && sampleReport.insufficientEvidence.count == 1
              && sampleMD.contains("## 已通过") && sampleMD.contains("## 固件配置错误")
              && sampleMD.contains("## 模拟器缺口") && sampleMD.contains("## 证据不足"),
              "Keil 课堂工程相对别名清单、ELF/符号/结构布局核对、去符号黑盒切换与四分类回归报告")

    // v0.27.0 C 源码定位离线自检：debug-demo.elf 符号/行表对照、同名 C 文件消歧、Windows/中文重映射、异常诊断保留地址视图与摘要缓存隔离
    let demoFW = try Firmware(url: fwDir.appendingPathComponent("debug-demo.elf"))
    let srcCache = SourceIndexCache()
    let demoLines = srcCache.index(for: demoFW)
    let demoSymbols = Set(DebugWatch.symbols(demoFW).map(\.name))
    let demoEntry = demoFW.resetVector & ~1
    let tmpSrc = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-src-core-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpSrc.appendingPathComponent("工程/模块A"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpSrc.appendingPathComponent("工程/模块B"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpSrc.appendingPathComponent("工程/传感器"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpSrc) }
    let fA = tmpSrc.appendingPathComponent("工程/模块A/utils.c")
    let fB = tmpSrc.appendingPathComponent("工程/模块B/utils.c")
    let fCN = tmpSrc.appendingPathComponent("工程/传感器/采样.c")
    try "int a(void) { return 1; }\n".write(to: fA, atomically: true, encoding: .utf8)
    try "int b(void) { return 2; }\n".write(to: fB, atomically: true, encoding: .utf8)
    try "int sample(void) { return 3; }\n".write(to: fCN, atomically: true, encoding: .utf8)
    let synELFData = SourceLines.buildSyntheticDebugLineELF(baseFirmware: demoFW, units: [
        SyntheticDWARFUnit(
            includeDirectories: ["C:\\Proj\\工程\\模块A"],
            files: [.init(name: "utils.c", directoryIndex: 1)],
            rows: [
                .init(address: 0x0800_0200, fileIndex: 1, line: 10),
                .init(address: 0x0800_0204, fileIndex: 1, line: 22),
                .init(address: 0x0800_0208, fileIndex: 1, line: 12)
            ],
            endAddress: 0x0800_020C
        ),
        SyntheticDWARFUnit(
            includeDirectories: ["D:\\Proj\\工程\\模块B", "C:\\Proj\\工程\\传感器"],
            files: [
                .init(name: "utils.c", directoryIndex: 1),
                .init(name: "采样.c", directoryIndex: 2),
                .init(name: "missing.c", directoryIndex: 2)
            ],
            rows: [
                .init(address: 0x0800_0220, fileIndex: 1, line: 10),
                .init(address: 0x0800_0224, fileIndex: 2, line: 15),
                .init(address: 0x0800_0228, fileIndex: 3, line: 30)
            ],
            endAddress: 0x0800_022C
        )
    ])!
    let synELFURL = tmpSrc.appendingPathComponent("multi-cu.elf")
    try synELFData.write(to: synELFURL)
    let synFW = try Firmware(url: synELFURL)
    let synLines = srcCache.index(for: synFW)
    let remap = SourcePathRemapper(projectRoot: tmpSrc)
    srcCache.setRemapper(remap, for: synFW.sha256)
    let rA = synLines.resolve(0x0800_0200, remapper: remap)
    let rB = synLines.resolve(0x0800_0220, remapper: remap)
    let rCN = synLines.resolve(0x0800_0224, remapper: remap)
    let rMiss = synLines.resolve(0x0800_0228, remapper: remap)
    let rUncov = synLines.resolve(0x0800_0214, remapper: remap)
    let rJump = synLines.resolve(0x0800_0208, remapper: remap, previous: synLines.lookup(0x0800_0204), previousPC: 0x0800_0204)
    let baseSnap = DebugSnapshot(pc: 0x0800_0200, array: nil, elements: [], watched: [:], frames: [],
                                 registers: ["PC": 0x0800_0200], instructions: [], memory: Data(), base: 0x2000_0000,
                                 pauseSequence: 3, firmwareSHA256: synFW.sha256, sourceResolution: rA)
    let roSnap = baseSnap.markedReadOnly()
    var missAndUncovOK = false
    if case .sourceFileMissing = rMiss.status, case .noLineCoverage = rUncov.status {
        missAndUncovOK = rMiss.preservesAddressView && rMiss.reason != nil && rUncov.preservesAddressView && rUncov.reason != nil
    }
    try check(!demoLines.compilationUnits.isEmpty && demoLines.lookup(demoEntry)?.basename == "debug-demo.c"
              && demoSymbols.isSuperset(of: ["input_value", "sum", "doubled"])
              && synLines.compilationUnits.count == 2
              && rA.location?.fileID != rB.location?.fileID
              && rA.localURL?.standardizedFileURL == fA.standardizedFileURL
              && rB.localURL?.standardizedFileURL == fB.standardizedFileURL
              && rCN.fileDescriptor?.windowsDrive == "C:"
              && rCN.localURL?.standardizedFileURL == fCN.standardizedFileURL
              && missAndUncovOK
              && rJump.isOptimizedJump && rJump.preservesAddressView && !synLines.detectOptimizedLineJumps().isEmpty
              && srcCache.remapper(for: demoFW.sha256).projectRoot == nil
              && srcCache.remapper(for: synFW.sha256).projectRoot == tmpSrc
              && !baseSnap.isReadOnly && roSnap.isReadOnly && roSnap.pauseSequence == 3,
              "C 源码定位：编译单元与行表索引、同名 C 文件消歧、Windows/中文根目录重映射、优化跳跃/缺文件诊断及摘要隔离缓存")

    // v0.27.1 断点、条件和单步离线自检：debug-step-demo.elf、源码行解析、无副作用安全条件求值、用户/临时断点隔离与取消令牌
    let stepFW = try Firmware(url: fwDir.appendingPathComponent("debug-step-demo.elf"))
    let stepLines = srcCache.index(for: stepFW)
    let stepEntry = stepFW.resetVector & ~1
    let stepSymbols = Set(DebugWatch.symbols(stepFW).map(\.name))
    let stepFileID = stepLines.lookup(stepEntry)?.fileID ?? ""
    var bpTable = DebugBreakpointTable()
    let line23Set = bpTable.toggleSourceLine(fileID: stepFileID, line: 23, lines: stepLines)
    let safeCond = DebugCondition(watch: DebugWatch(name: "loop_counter", address: 0x2000_0000), comparison: .equal, threshold: 5)
    let mmioCond = DebugCondition(watch: DebugWatch(name: "USART1_DR", address: 0x4001_1004), comparison: .equal, threshold: 0)
    for addr in line23Set { bpTable.setCondition(safeCond, at: addr) }
    bpTable.addTemporaryBreakpoint(at: stepEntry)
    let tempBefore = bpTable.temporaryAddresses
    bpTable.clearTemporaryBreakpoints()
    let evalHit = safeCond.evaluate { _ in 5 }
    let evalMiss = safeCond.evaluate { _ in 3 }
    let evalMMIO = mmioCond.evaluate { _ in 0 }
    var evalOK = false
    if case .matched(5) = evalHit, case .notMatched(3) = evalMiss, case .unreadable = evalMMIO {
        evalOK = true
    }
    let cancelTok = DebugCancellationToken()
    let beforeCancel = cancelTok.isCancelled
    cancelTok.cancel()
    let afterCancel = cancelTok.isCancelled
    cancelTok.reset()
    let irqFrame = DebugFrame(call: stepEntry, destination: stepEntry + 4, resume: stepEntry,
                              stackPointer: 0x2001_FFE0, kind: .interrupt, exceptionNumber: 16)
    try check(stepSymbols.isSuperset(of: ["loop_counter", "accum_sum", "fact_result", "irq_count"])
              && stepLines.lookup(stepEntry)?.basename == "debug-step-demo.c"
              && !line23Set.isEmpty && tempBefore == [stepEntry]
              && bpTable.temporaryAddresses.isEmpty && bpTable.userAddresses == line23Set
              && bpTable.userConditions.count == line23Set.count
              && DebugCondition.isSafeReadableAddress(0x2000_0000)
              && DebugCondition.isSafeReadableAddress(0x0800_0200)
              && DebugCondition.isSafeReadableAddress(0x1000_0000)
              && !DebugCondition.isSafeReadableAddress(0x2000_0001)
              && !DebugCondition.isSafeReadableAddress(0x4001_1004)
              && !DebugCondition.isSafeReadableAddress(0xE000_ED04)
              && evalOK && !beforeCancel && afterCancel && !cancelTok.isCancelled
              && irqFrame.kind == .interrupt && irqFrame.exceptionNumber == 16,
              "断点、条件和单步：debug-step-demo 符号/行表、源码行断点集合、无副作用安全条件求值、用户/临时断点隔离与取消令牌")

    // v0.27.2 变量、结构体和指针离线自检：debug-vars-demo.elf DWARF 类型索引、成员地址、有符号值、同名局部变量、空指针、自引用链表、数组越界、已优化变量与字节上限
    let varsFW = try Firmware(url: fwDir.appendingPathComponent("debug-vars-demo.elf"))
    let varsTypeIndex = DebugTypeIndex(firmware: varsFW)
    let varsLines = srcCache.index(for: varsFW)
    let varsEntry = varsFW.resetVector & ~1
    let varsFileID = varsLines.lookup(varsEntry)?.fileID ?? ""
    let innerPC = varsLines.breakpoints(fileID: varsFileID)[65]?.first ?? 0x0800_02C4

    // 构造模拟 SRAM：与 debug-vars-demo.c 运行至内层词法块时的内存与栈帧一致
    var mockRAM = [UInt32: UInt8]()
    func writeU16(_ addr: UInt32, _ val: UInt16) {
        mockRAM[addr] = UInt8(val & 0xFF)
        mockRAM[addr &+ 1] = UInt8((val >> 8) & 0xFF)
    }
    func writeU32(_ addr: UInt32, _ val: UInt32) {
        for i in 0..<4 { mockRAM[addr &+ UInt32(i)] = UInt8((val >> (8 * i)) & 0xFF) }
    }
    let pktBase = varsTypeIndex.memberAddress(globalName: "g_packet", memberPath: []) ?? 0
    let nodeABase = varsTypeIndex.memberAddress(globalName: "g_node_a", memberPath: []) ?? 0
    let nodeBBase = varsTypeIndex.memberAddress(globalName: "g_node_b", memberPath: []) ?? 0
    let nullPtrBase = varsTypeIndex.memberAddress(globalName: "g_null_ptr", memberPath: []) ?? 0
    writeU16(pktBase, UInt16(bitPattern: -25))
    writeU16(pktBase &+ 2, 0xA501)
    writeU32(pktBase &+ 4, UInt32(bitPattern: -123456))
    for i in 0..<4 { writeU32(pktBase &+ 8 &+ UInt32(i * 4), UInt32((i + 1) * 10)) }
    writeU32(nodeABase, 101); writeU32(nodeABase &+ 4, nodeBBase)
    writeU32(nodeBBase, 202); writeU32(nodeBBase &+ 4, nodeABase)
    writeU32(nullPtrBase, 0)
    let mockSP: UInt32 = 0x2001_FF00
    writeU32(mockSP &+ 0, 77)                          // inner shadow_val
    writeU32(mockSP &+ 4, UInt32(bitPattern: -15))     // sum
    writeU32(mockSP &+ 8, UInt32(bitPattern: -15))     // outer shadow_val
    writeU32(mockSP &+ 12, UInt32(bitPattern: -10))    // seed
    let mockReader: DebugVariableEvaluator.MemoryReader = { addr, count in
        var d = Data(capacity: count)
        for i in 0..<count { d.append(mockRAM[addr &+ UInt32(i)] ?? 0) }
        return d
    }
    let varsEval = DebugVariableEvaluator.evaluateAll(
        index: varsTypeIndex, pc: innerPC, registers: ["SP": mockSP, "PC": innerPC],
        pauseSequence: 7, readBytes: mockReader
    )
    let vPkt = varsEval.globals.first { $0.name == "g_packet" }
    let vNull = varsEval.globals.first { $0.name == "g_null_ptr" }
    let vNodeA = varsEval.globals.first { $0.name == "g_node_a" }
    let vShadows = varsEval.locals.filter { $0.name == "shadow_val" }
    let u32ID = varsTypeIndex.types.first(where: { if case .unsignedInt(32) = $0.value.kind { return true }; return false })?.key ?? -1
    let vOOB = DebugVariableEvaluator.evaluateArrayElement(
        name: "g_packet.samples", baseAddress: pktBase &+ 8, elementTypeID: u32ID,
        declaredCount: 4, index: 4, typeIndex: varsTypeIndex, readBytes: mockReader
    )
    let vTight = DebugVariableEvaluator.evaluateAll(
        index: varsTypeIndex, pc: innerPC, registers: ["SP": mockSP, "PC": innerPC],
        limits: DebugEvaluationLimits(maxTotalBytes: 20, maxDepth: 1), readBytes: mockReader
    )
    var varsEvalOK = false
    if case .scalarSigned(-25, _, 16) = vPkt?.children.first(where: { $0.name == "temp_c" })?.state,
       case .scalarSigned(-123456, _, 32) = vPkt?.children.first(where: { $0.name == "delta" })?.state,
       case .pointer(0, true, false, false) = vNull?.state,
       case .pointer(nodeABase, false, true, false) = vNodeA?.children.first(where: { $0.name == "next" })?.children.first?.children.first(where: { $0.name == "next" })?.state,
       vShadows.count == 2, !vShadows[0].isShadowed, vShadows[1].isShadowed,
       case .scalarSigned(77, _, 32) = vShadows[0].state,
       case .scalarSigned(-15, _, 32) = vShadows[1].state {
        varsEvalOK = true
    }
    try check(varsTypeIndex.hasDWARFInfo
              && varsTypeIndex.memberAddress(globalName: "g_packet", memberPath: ["samples[2]"]) == pktBase &+ 16
              && varsEvalOK
              && vOOB.state.isUnavailable && vOOB.state.editableUInt32 == nil
              && vTight.bytesRead <= 20 && vTight.budgetTruncated
              && !DebugVariableEvaluator.isSafeByteRange(0x4001_1004, count: 4),
              "变量、结构体和指针：DWARF 类型索引、有符号成员、同名局部变量遮蔽、空指针、自引用链表截断、越界不可用与字节预算守卫")

    // v0.27.3 调用栈与反汇编离线自检：三级调用、递归、IRQ/PendSV MSP+PSP 异常栈帧、损坏 SP 停止、缺元数据推测上限与防数据区误判、混合宽度无源码边界反汇编与双向定位
    let stackFW = try Firmware(url: fwDir.appendingPathComponent("debug-stack-demo.elf"))
    let fnIdx = DebugFunctionIndex(firmware: stackFW)
    let stackLines = srcCache.index(for: stackFW)
    let fnReset = fnIdx.functions.first { $0.name == "reset" }!
    let fnL1 = fnIdx.functions.first { $0.name == "level1_top" }!
    let fnL2 = fnIdx.functions.first { $0.name == "level2_mid" }!
    let fnL3 = fnIdx.functions.first { $0.name == "level3_leaf" }!
    let fnRec = fnIdx.functions.first { $0.name == "recurse_sum" }!
    let fnPendSV = fnIdx.functions.first { $0.name == "pendsv_handler" }!
    let fnTaskW = fnIdx.functions.first { $0.name == "task_worker" }!
    let fnTaskE = fnIdx.functions.first { $0.name == "task_entry" }!
    let fnNoSrc = fnIdx.functions.first { $0.name == "mixed_nosource_entry" }!

    func firstReturnSite(in fn: DebugFunctionSymbol) -> UInt32 {
        var addr = fn.startAddress
        while addr + 4 < fn.endAddress {
            if fnIdx.isValidReturnSite((addr &+ 4) | 1) { return (addr &+ 4) | 1 }
            addr &+= 2
        }
        return (fn.startAddress &+ 4) | 1
    }
    let retInReset = firstReturnSite(in: fnReset)
    let retInL1 = firstReturnSite(in: fnL1)
    let retInL2 = firstReturnSite(in: fnL2)
    let retInRec = firstReturnSite(in: fnRec)
    let retInTaskE = firstReturnSite(in: fnTaskE)

    // 1) 三级调用链模拟栈展开
    var csStack = [UInt32: UInt32]()
    let spL3: UInt32 = 0x2001_FE00
    let spL2 = spL3 &+ UInt32(fnL3.prologue!.frameSize)
    let spL1 = spL2 &+ UInt32(fnL2.prologue!.frameSize)
    let spReset = spL1 &+ UInt32(fnL1.prologue!.frameSize)
    if let lrOff = fnL3.prologue?.lrOffsetFromSP { csStack[spL3 &+ UInt32(lrOff)] = retInL2 }
    if let lrOff = fnL2.prologue?.lrOffsetFromSP { csStack[spL2 &+ UInt32(lrOff)] = retInL1 }
    if let lrOff = fnL1.prologue?.lrOffsetFromSP { csStack[spL1 &+ UInt32(lrOff)] = retInReset }
    if let lrOff = fnReset.prologue?.lrOffsetFromSP { csStack[spReset &+ UInt32(lrOff)] = 0xFFFF_FFFF }
    let csReader: DebugCallStackUnwinder.WordReader = { addr, count in
        (0..<count).map { csStack[addr &+ UInt32($0 * 4)] ?? 0 }
    }
    let cs3 = DebugCallStackUnwinder.unwind(
        registers: ["PC": fnL3.startAddress &+ UInt32(fnL3.prologue!.prologueBytes), "SP": spL3, "MSP": spL3, "LR": retInL2, "XPSR": 0],
        functionIndex: fnIdx, lines: stackLines, readWords: csReader
    )
    let cs3Names = cs3.frames.compactMap(\.functionName)

    // 2) PendSV 任务切换现场 (Handler on MSP -> EXC_RETURN=0xFFFFFFFD -> PSP task_worker -> task_entry)
    let mspPend: UInt32 = 0x2001_FD00
    let pspExc: UInt32 = 0x2000_00E0
    let pspTaskW = pspExc &+ 32
    let pspTaskE = pspTaskW &+ UInt32(fnTaskW.prologue?.frameSize ?? 0)
    if let lrOff = fnPendSV.prologue?.lrOffsetFromSP { csStack[mspPend &+ UInt32(lrOff)] = 0xFFFF_FFFD }
    csStack[pspExc &+ 20] = retInTaskE
    csStack[pspExc &+ 24] = fnTaskW.startAddress &+ UInt32(fnTaskW.prologue?.prologueBytes ?? 0)
    csStack[pspExc &+ 28] = 0x0100_0000
    if let lrOff = fnTaskW.prologue?.lrOffsetFromSP { csStack[pspTaskW &+ UInt32(lrOff)] = retInTaskE }
    if let lrOff = fnTaskE.prologue?.lrOffsetFromSP { csStack[pspTaskE &+ UInt32(lrOff)] = 0xFFFF_FFFF }
    let csPend = DebugCallStackUnwinder.unwind(
        registers: ["PC": fnPendSV.startAddress &+ UInt32(fnPendSV.prologue?.prologueBytes ?? 0),
                    "SP": mspPend, "MSP": mspPend, "PSP": pspExc, "LR": 0xFFFF_FFFD, "CONTROL": 2, "XPSR": 14],
        functionIndex: fnIdx, lines: stackLines, readWords: csReader
    )

    // 3) 损坏 SP 立即停止 + 缺元数据推测深度上限 + 防数据区误判
    let csBadSP = DebugCallStackUnwinder.unwind(
        registers: ["PC": fnL3.startAddress, "SP": 0x2001_FFF1, "MSP": 0x2001_FFF1, "LR": retInL2, "XPSR": 0],
        functionIndex: fnIdx, lines: stackLines, readWords: csReader
    )
    var badSPStopped = false
    if case .corruptedStackPointer = csBadSP.stopReason, csBadSP.frames.count == 1 { badSPStopped = true }
    let noMetaIdx = fnIdx.strippingFunctionMetadata()
    let specMockWords: [UInt32] = [0x2000_0101, 0x0800_0005, retInL2, 0xDEAD_BEEF, retInL1, retInRec, retInReset]
    let csSpec = DebugCallStackUnwinder.unwind(
        registers: ["PC": fnNoSrc.startAddress, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "LR": 0, "XPSR": 0],
        functionIndex: noMetaIdx, lines: nil,
        limits: DebugUnwindLimits(maxFrames: 16, maxSpeculativeDepth: 2, maxStackScanBytes: 64)
    ) { _, count in Array(specMockWords.prefix(count)) }
    var specOK = false
    if case .speculativeLimitReached(2) = csSpec.stopReason,
       csSpec.frames.filter({ $0.confidence == .candidate }).count == 2 { specOK = true }

    // 4) 混合 16/32 位无源码区域已验证边界反汇编 + 源码区双向定位
    let flashReader: (UInt32, Int) throws -> Data = { addr, count in
        var out = Data(capacity: count)
        var p = addr
        while out.count < count {
            let hw = fnIdx.readFlashHalfword(at: p) ?? 0
            out.append(UInt8(hw & 0xFF))
            if out.count < count { out.append(UInt8((hw >> 8) & 0xFF)) }
            p &+= 2
        }
        return out
    }
    let disNoSrc = DebugDisassemblyWindow.build(pc: fnNoSrc.startAddress, functionIndex: fnIdx, lines: stackLines, readBytes: flashReader)
    let disL1 = DebugDisassemblyWindow.build(pc: fnL1.startAddress, functionIndex: fnIdx, lines: stackLines, readBytes: flashReader)
    let bidirRow = disL1.rows.first { $0.sourceLocation != nil }
    let bidirOK = bidirRow.flatMap { r in
        r.sourceLocation.map { loc in
            disL1.rows(forFileID: loc.fileID, line: loc.line).contains(where: { $0.instruction.address == r.instruction.address })
                && disL1.sourceLocation(forAddress: r.instruction.address) == loc
        }
    } ?? false
    try check(cs3Names == ["level3_leaf", "level2_mid", "level1_top", "reset"]
              && csPend.activeStack == .msp
              && csPend.frames.contains(where: { $0.confidence == .exceptionFrame && $0.stackKind == .psp })
              && csPend.frames.compactMap(\.functionName).contains("task_worker")
              && badSPStopped && specOK
              && !fnIdx.isValidReturnSite(0x2000_0101) && !fnIdx.isValidReturnSite(0x0800_0005)
              && !disNoSrc.hasSourceCoverage
              && disNoSrc.rows.contains(where: { $0.width == 2 })
              && disNoSrc.rows.contains(where: { $0.width == 4 })
              && bidirOK,
              "调用栈与反汇编：三级调用、PendSV/PSP 异常栈帧、损坏 SP 停止、推测深度上限、防数据区误判与混合宽度双向定位")

    // v0.28.0 寄存器浏览离线自检：F407/F103 独立分层目录、宽度/访问/读副作用、多窗口去重只采一次、危险项镜像与未映射零访问
    let f407Cat = RegisterCatalogIndex.f407
    let f103Cat = RegisterCatalogIndex.f103
    let allLegacyCovered = Register.all.allSatisfy { f407Cat.register(at: $0.address)?.name == $0.name }
    var regBusCalls: [UInt32] = []
    let regBatch = try RegisterRefreshCoordinator.execute(
        requests: [
            RegisterRefreshRequest(windowID: "w1", addresses: [0x4002_0800, 0x4001_1004, 0x4001_204C, 0x4002_F000]),
            RegisterRefreshRequest(windowID: "w2", addresses: [0x4002_0800, 0x4002_0814, 0x4001_2C80, 0x4002_F000])
        ],
        catalog: f407Cat,
        mirror: [0x4001_1004: 0x0055, 0x4001_204C: 0x0FFF, 0x4001_2C80: 0xCAFE_BABE]
    ) { addrs in
        regBusCalls.append(contentsOf: addrs)
        return addrs.map { $0 & 0xFFFF }
    }
    try check(allLegacyCovered
              && f407Cat.register(named: "GPIOA_MODER")?.address == 0x4002_0000
              && f103Cat.register(named: "GPIOA_CRL")?.address == 0x4001_0800
              && f103Cat.register(named: "GPIOA_MODER") == nil
              && f407Cat.register(named: "AFIO_MAPR") == nil
              && f103Cat.register(named: "AFIO_MAPR")?.address == 0x4001_0004
              && f407Cat.register(at: 0x4002_0000)?.name == "GPIOA_MODER"
              && f103Cat.register(at: 0x4002_0000)?.name == "DMA1_ISR"
              && regBusCalls == [0x4002_0800, 0x4002_0814]
              && regBatch.busReadCount == 2 && regBatch.plan.deduplicatedCount == 2
              && Set(regBatch.plan.hazardousMirrorAddresses) == Set([0x4001_1004, 0x4001_204C, 0x4001_2C80])
              && regBatch.plan.unmappedSkippedAddresses == [0x4002_F000]
              && regBatch.mirrorValues[0x4001_1004] == 0x0055
              && regBatch.mirrorValues[0x4001_204C] == 0x0FFF
              && regBatch.mirrorValues[0x4001_2C80] == 0xCAFE_BABE,
              "寄存器浏览：F407/F103 独立分层索引、多窗口去重只采一次、危险项仅历史镜像与未映射零总线访问")

    // v0.28.1 中文位域说明离线自检：零值/最大合法值/保留编码、跨位提取、只写与写一清零、时钟树联动及未核实字段守卫
    let bfClk407 = RegisterBitfieldCatalog.defaultClockTree(for: .xyd407)
    let bfClk103 = RegisterBitfieldCatalog.defaultClockTree(for: .mini103)
    let bfPllZero = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "RCC_PLLCFGR")!, value: 0, clockTree: bfClk407)
    let bfPllMax = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "RCC_PLLCFGR")!, value: (15 << 24) | (1 << 22) | (3 << 16) | (432 << 6) | 63, clockTree: bfClk407)
    let bfCfgrRes = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "RCC_CFGR")!, value: 0x3, clockTree: bfClk407)
    let bfBrr = RegisterBitfieldCatalog.decode(
        descriptor: f407Cat.register(named: "USART1_BRR")!,
        value: 0x02D9,
        allValues: [f407Cat.register(named: "USART1_CR1")!.address: 0x200C],
        clockTree: bfClk407
    )
    let bfTim = RegisterBitfieldCatalog.decode(
        descriptor: f407Cat.register(named: "TIM2_PSC")!,
        value: 83,
        allValues: [f407Cat.register(named: "TIM2_ARR")!.address: 999],
        clockTree: bfClk407
    )
    let bfAdc = RegisterBitfieldCatalog.decode(
        descriptor: f407Cat.register(named: "ADC1_SQR3")!,
        value: 10 | (11 << 5),
        allValues: [
            f407Cat.register(named: "ADC1_SQR1")!.address: 1 << 20,
            f407Cat.register(named: "ADC_COMMON_CCR")!.address: 1 << 16
        ],
        clockTree: bfClk407
    )
    let bfDma = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "DMA2_S7CR")!, value: (4 << 25) | (1 << 6) | 1, clockTree: bfClk407)
    let bfBsrr = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "GPIOC_BSRR")!, value: 0x0010_0000, clockTree: bfClk407)
    let bfExti = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "EXTI_PR")!, value: 0x0000_0004, clockTree: bfClk407)
    let bfUnv = RegisterBitfieldCatalog.decode(descriptor: f407Cat.register(named: "SDIO_STA")!, value: 0x0010_0040, clockTree: bfClk407)
    let bfF103Cr1 = RegisterBitfieldCatalog.decode(descriptor: f103Cat.register(named: "USART1_CR1")!, value: 0x200C, clockTree: bfClk103)
    try check(bfPllZero.field(named: "PLLM")?.isReserved == true
              && bfPllMax.field(named: "PLLN")?.state == .valid
              && bfCfgrRes.field(named: "SW")?.isReserved == true
              && bfBrr.field(named: "DIV_Mantissa")?.rawValue == 0x2D
              && bfBrr.field(named: "DIV_Fraction")?.rawValue == 0x9
              && bfBrr.linkage?.summary.contains("115226") == true
              && bfTim.linkage?.summary.contains("1000.00 µs") == true
              && bfAdc.linkage?.summary.contains("IN10 → IN11") == true
              && bfDma.linkage?.summary.contains("USART1_TX") == true
              && bfBsrr.field(named: "BR")?.descriptor.access == .w
              && bfExti.field(named: "PR2")?.descriptor.access == .rc_w1
              && !bfUnv.isFullyVerified && bfUnv.rawHex == "0x00100040"
              && bfUnv.unverifiedRegions.first?.isUnverified == true
              && bfF103Cr1.field(named: "OVER8") == nil,
              "中文位域说明：零值/最大合法值/保留编码、跨位提取、只写与写一清零、时钟树联动与未核实原始值守卫")

    // v0.28.2 变化高亮与历史离线自检：同一位置位再清零（快照标明可能漏变 vs 总线追踪保留两条）、重复刷新幂等、复位开启新段不跨段差分、按位筛选与导出
    let odrAddr: UInt32 = 0x4002_0814 // GPIOC_ODR
    var snapHist = RegisterHistory(sessionID: "self-snap")
    snapHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 1000)
    // 同一位 (bit 8) 在两次快照之间置位再清零后，下一次快照值仍为 0xF0
    snapHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 2000)
    // 再有一次可见变化 (bit 5 翻转)
    snapHist.record([odrAddr: 0x0000_00D0], virtualTimeUS: 3000)
    let snapEntries = snapHist.filteredChanges(for: odrAddr)

    var busHist = RegisterHistory(sessionID: "self-bus")
    busHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 1000)
    busHist.recordBusWrites([
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_00F0, after: 0x0000_01F0, virtualTimeUS: 1200, note: "bit8 置位"),
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_01F0, after: 0x0000_00F0, virtualTimeUS: 1600, note: "bit8 清零")
    ])
    // 后续重复刷新不增加变化条目
    busHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 2000)
    busHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 2500)
    let busEntriesBeforeReset = busHist.filteredChanges(for: odrAddr)
    // 复位开启新段，首次采样建立新基线，不与上一轮做无意义差分
    busHist.beginResetSegment(virtualTimeUS: 3000, reason: "硬件复位")
    busHist.record([odrAddr: 0x0000_0000], virtualTimeUS: 3010)
    let busEntriesAfterResetBase = busHist.filteredChanges(for: odrAddr)
    let bit8Only = busHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(bitIndex: 8))
    let csvExport = busHist.exportCSV(catalog: f407Cat)
    let jsonExport = try busHist.exportJSON(catalog: f407Cat)
    let jsonDecoder = JSONDecoder()
    jsonDecoder.dateDecodingStrategy = .iso8601
    let decodedExport = try jsonDecoder.decode(RegisterHistoryExportPayload.self, from: jsonExport)
    try check(snapEntries.count == 1
              && snapEntries[0].source == .snapshotDiff && snapEntries[0].mayMissTransient
              && snapHist.hasSnapshotCaveat(for: odrAddr)
              && snapHist.lastChangedMask[odrAddr] == 0x20
              && busEntriesBeforeReset.count == 2
              && busEntriesBeforeReset.allSatisfy { $0.source == .busTrace && !$0.mayMissTransient && $0.mask == 0x0100 }
              && busHist.currentSegmentIndex == 1
              && busEntriesAfterResetBase.count == 2
              && busHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(segmentIndex: 1)).isEmpty
              && bit8Only.count == 2
              && csvExport.contains("GPIOC_ODR") && csvExport.contains("bus_trace")
              && decodedExport.sessionID == "self-bus" && decodedExport.entries.count == 2,
              "变化高亮与历史：快照漏变标注与总线追踪保留双事件、重复刷新幂等、复位新段无跨轮差分、按位筛选与 CSV/JSON 导出")

    // v0.28.3 DMA 数据流离线自检：UART TX (TC 与 LINE_TC 分离)、ADC 环形 RX (大块聚合与 HT/TC 缓冲区定位)、错误通道零搬运与 CSV 导出
    let dfDma2 = try DMAControllerSnapshot.parse("DMAINV_2|" + (0..<8).map { i in
        switch i {
        case 0: return "0,observe_native,ADC1,0,2,0,circular,1,16,16,0,1,4001204C,20000100,00000000,16,8,30,2,1,0,0,0,none"
        case 7: return "7,managed_tx,USART1_TX,4,1,1,normal,0,8,8,0,1,40011004,20000200,00000000,12,0,30,1,1,0,0,0,none"
        default: return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
        }
    }.joined(separator: ";"))
    let dfDma1 = try DMAControllerSnapshot.parse("DMAINV_1|" + (0..<8).map { i in
        i == 6
            ? "6,managed_tx,USART2_TX(CH7!),7,0,1,normal,0,8,8,0,1,40004404,20000300,00000000,8,8,08,0,0,1,0,0,invalid_channel"
            : "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
    }.joined(separator: ";"))
    let dfUartTxRec = dfDma2.stream(7)!
    let dfAdcRec = dfDma2.stream(0)!
    let dfBadRec = dfDma1.stream(6)!
    let dfEvents: [DMAFlowEvent] = [
        DMAFlowEvent(id: 0, time: 1_000, stream: DMAStream(2, 7)!, mode: "TX", action: "TC", remaining: 0, bank: 0, source: 0x2000_0200, target: 0x4001_1004),
        DMAFlowEvent(id: 1, time: 1_100, stream: DMAStream(2, 7)!, mode: "IRQ", action: "ENTER", remaining: 0, bank: 0, source: 0, target: 0),
        DMAFlowEvent(id: 2, time: 1_200, stream: DMAStream(2, 7)!, mode: "IRQ", action: "EXIT", remaining: 0, bank: 0, source: 0, target: 0),
        DMAFlowEvent(id: 3, time: 1_300, stream: DMAStream(1, 6)!, mode: "TX", action: "ERROR", remaining: 8, bank: 0, source: 0x2000_0300, target: 0x4000_4404)
    ]
    let dfJournalNoLine = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done")
    let dfJournalLine = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done;2,USART1,7,LINE_TC,12,0,33,uart_line_tc")
    let dfAdcRows = (0..<20).map { "\($0 + 1),\($0 % 2 == 0 ? 10 : 11),\(400 + $0 * 20),\($0 % 16),\(($0 % 16) < 8 ? 0 : 1),\($0 / 16)" }.joined(separator: ";")
    let dfAdcSnap = try ADCCircularSnapshot.parse("ADCCIRC_0 12 1 1 1 1 0 0 16 8 32 2 1 1 0 0 0 0 0|10,11|3,4|\(dfAdcRows)")
    let dfMid = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 0, events: dfEvents),
                                        streams: [dfUartTxRec, dfAdcRec, dfBadRec],
                                        journals: [dfJournalNoLine], adcCircular: dfAdcSnap, samplePreviewLimit: 6)
    let dfDone = DMAFlowAggregator.build(flow: DMAFlow(recording: true, dropped: 0, events: dfEvents),
                                         streams: [dfUartTxRec, dfAdcRec, dfBadRec],
                                         journals: [dfJournalLine], adcCircular: dfAdcSnap, samplePreviewLimit: 6)
    let dfTxMid = dfMid.segment(controller: 2, stream: 7)
    let dfTxDone = dfDone.segment(controller: 2, stream: 7)
    let dfAdcSeg = dfDone.segment(controller: 2, stream: 0)
    let dfBadSeg = dfDone.segment(controller: 1, stream: 6)
    let dfHT = dfAdcSeg.flatMap { dfDone.bufferLocation(forSegmentID: $0.id, moment: .halfTransfer) }
    let dfTC = dfAdcSeg.flatMap { dfDone.bufferLocation(forSegmentID: $0.id, moment: .transferComplete) }
    try check(dfTxMid?.tcReached == true && dfTxMid?.peripheralLineCompleted == false
              && dfTxDone?.tcReached == true && dfTxDone?.peripheralLineCompleted == true
              && dfTxDone?.irqEnterCount == 1 && dfTxDone?.irqExitCount == 1
              && dfAdcSeg?.sampleSlices.count == 6 && dfAdcSeg?.truncatedSampleCount == 14
              && dfHT?.startAddress == 0x2000_0100 && dfHT?.inclusiveEndAddress == 0x2000_010F
              && dfTC?.startAddress == 0x2000_0110 && dfTC?.inclusiveEndAddress == 0x2000_011F
              && dfBadSeg?.isErrorRejected == true && dfBadSeg?.transferredUnits == 0
              && dfBadSeg?.htBuffer == nil && dfBadSeg?.tcBuffer == nil && dfBadSeg?.sampleSlices.isEmpty == true
              && dfDone.rejectedStreamCount == 1
              && dfDone.exportCSV().contains("dma_tc_reached,peripheral_line_complete,peripheral_line_idle"),
              "DMA 数据流：UART TX 发送完成与外设线路分离、ADC 环形 RX 区段采样与 HT/TC 缓冲区定位、错误通道零搬运")

    // v0.29.0 HardFault 现场分析离线自检：未定义指令升级映射、精确 vs 非精确访问错误地址守卫、损坏栈帧拦截、PSP 浮点扩展帧、平台未产生异常守卫与固件记录交叉核对
    let hfFW = try Firmware(url: fwDir.appendingPathComponent("debug-hardfault-demo.elf"))
    let hfFns = DebugFunctionIndex(firmware: hfFW)
    let hfLines = srcCache.index(for: hfFW)
    let hfFnUndef = hfFns.functions.first { $0.name == "trigger_undef_instr" }!
    let hfFnAccess = hfFns.functions.first { $0.name == "trigger_access_fault" }!
    let hfFnDisp = hfFns.functions.first { $0.name == "dispatch_fault_scenario" }!
    let hfRetLR = (hfFnDisp.startAddress &+ 8) | 1
    let hfUndefWords: [UInt32] = [0, 0, 0, 0, 0, hfRetLR, hfFnUndef.startAddress &+ 2, 0x0100_0000]
    let hfUndefSCB = HardFaultSCBRegisters(icsr: 3, shcsr: 0, cfsr: 1 << 16, hfsr: 1 << 30, bfar: 0xDEAD_BEEF)
    let hfFWRec = try HardFaultFirmwareRecord.parse(words: [
        HardFaultFirmwareRecord.magicValue, 1, 0xFFFF_FFF9, 0x2001_FE00, 0x2001_FE00, 0,
        hfUndefSCB.cfsr, hfUndefSCB.hfsr, 0, hfUndefSCB.bfar, 0, 3, 1,
        hfUndefWords[0], hfUndefWords[1], hfUndefWords[2], hfUndefWords[3],
        hfUndefWords[4], hfUndefWords[5], hfUndefWords[6], hfUndefWords[7], 1
    ])
    let hfUndefRep = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
        scb: hfUndefSCB, functionIndex: hfFns, lines: hfLines, firmwareRecord: hfFWRec, pauseSequence: 1
    ) { _, _ in hfUndefWords }
    let hfPreciseRep = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
        scb: HardFaultSCBRegisters(icsr: 3, cfsr: (1 << 9) | (1 << 15), hfsr: 1 << 30, bfar: 0xE00F_FFFC),
        functionIndex: hfFns, lines: hfLines, pauseSequence: 2
    ) { _, _ in [0, 0, 0, 0, 0, hfRetLR, hfFnAccess.startAddress &+ 4, 0x0100_0000] }
    let hfImpreciseRep = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
        scb: HardFaultSCBRegisters(icsr: 3, cfsr: 1 << 10, hfsr: 1 << 30, bfar: 0xE00F_FFFC),
        functionIndex: hfFns, lines: hfLines, pauseSequence: 3
    ) { _, _ in hfUndefWords }
    let hfCorruptRep = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FFC0, "MSP": 0x2001_FFC0, "PSP": 0x2002_0004, "LR": 0xFFFF_FFFD],
        scb: HardFaultSCBRegisters(icsr: 3, cfsr: 1 << 12, hfsr: 1 << 30, bfar: 0x2002_0004),
        functionIndex: hfFns, lines: hfLines, pauseSequence: 4
    ) { _, _ in [] }
    let hfFpuRep = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "PSP": 0x2000_0100, "LR": 0xFFFF_FFED],
        scb: HardFaultSCBRegisters(icsr: 6, shcsr: 1 << 18, cfsr: 1 << 19, hfsr: 0),
        functionIndex: hfFns, lines: hfLines, pauseSequence: 5
    ) { _, _ in [0, 0, 0, 0, 0, hfRetLR, hfFnUndef.startAddress &+ 2, 0x0100_0200] }
    let hfSilentRep = HardFaultAnalyzer.analyze(
        registers: ["PC": hfFnAccess.startAddress, "SP": 0x2001_FF80, "MSP": 0x2001_FF80, "LR": hfRetLR],
        scb: HardFaultSCBRegisters(icsr: 0, cfsr: 0, hfsr: 0, mmfar: 0xDEAD_BEEF, bfar: 0xCAFE_BABE),
        functionIndex: hfFns, lines: hfLines, pauseSequence: 6
    ) { _, _ in hfUndefWords }
    try check(hfUndefRep.escalation.isEscalated
              && hfUndefRep.faultPCMapping?.functionName == "trigger_undef_instr"
              && hfUndefRep.callerLRMapping?.functionName == "dispatch_fault_scenario"
              && hfUndefRep.confirmedFaultAddress == nil
              && hfUndefRep.crossCheck?.isConsistent == true
              && hfPreciseRep.confirmedFaultAddress == 0xE00F_FFFC
              && hfImpreciseRep.confirmedFaultAddress == nil
              && !hfCorruptRep.frameValidity.isValid && hfCorruptRep.faultPCMapping == nil && hfCorruptRep.confirmedFaultAddress == nil
              && hfFpuRep.selectedStack == DebugStackKind.psp.rawValue && hfFpuRep.frameLayout == .extendedFPU104 && hfFpuRep.stackedFrame?.totalFrameBytes == 108 && !hfFpuRep.escalation.isEscalated
              && hfSilentRep.confirmedFaultAddress == nil
              && hfUndefRep.exportMarkdown().contains("HardFault 现场分析报告"),
              "HardFault 现场分析：未定义指令升级、精确/非精确地址守卫、损坏栈帧拦截、PSP 浮点扩展帧、平台未产生异常守卫与固件记录交叉核对")

    // 29. v0.29.1 内存越界与栈溢出（离线构建地图、最后一个合法字节、跨边界写、DMA 越界、任务栈接近上限与未知堆边界）
    let mgFw = try Firmware(url: fwDir.appendingPathComponent("debug-memguard-demo.elf"))
    let mgUser = UserMemoryRegionSpec(name: "user_dma_rx", base: 0x2000_0400, byteLength: 32, writable: true, isReservedSentinelZone: false)
    let mgTask = TaskStackDescriptor(
        name: "worker_task",
        base: 0x2000_0040,
        initialTop: 0x2000_0140,
        capacityBytes: 256,
        currentSP: 0x2000_0060,
        scannedFreeBytes: 32,
        warningRemainingPercent: 20,
        guardSentinelBase: 0x2000_0030,
        guardSentinelWords: 4
    )
    let mgMap = MemoryMapBuilder.build(firmware: mgFw, taskStacks: [mgTask], userRegions: [mgUser])
    let mgLastLegal = MemoryGuardAnalyzer.evaluateWrite(
        MemoryWriteEvent(address: 0x2000_001F, byteLength: 1, source: .cpu, virtualTimeUS: 100, expectedRegionName: "g_guarded_buf"),
        in: mgMap
    )
    let mgCross = MemoryGuardAnalyzer.evaluateWrite(
        MemoryWriteEvent(address: 0x2000_001E, byteLength: 4, source: .cpu, virtualTimeUS: 250, expectedRegionName: "g_guarded_buf"),
        in: mgMap
    )
    let mgDMA = MemoryGuardAnalyzer.evaluateWrite(
        MemoryWriteEvent(address: 0x2000_041C, byteLength: 8, source: .dma(controller: 2, stream: 0), virtualTimeUS: 400, expectedRegionName: "user_dma_rx"),
        in: mgMap
    )
    let mgHeap = MemoryGuardAnalyzer.evaluateWrite(
        MemoryWriteEvent(address: 0x2000_0150, byteLength: 8, source: .cpu, virtualTimeUS: 500),
        in: mgMap
    )
    let mgReport = MemoryGuardAnalyzer.analyze(
        memoryMap: mgMap,
        observationMode: .observeOnly,
        virtualTimeUS: 600,
        writeEvents: [mgLastLegal.event, mgCross.event, mgDMA.event, mgHeap.event],
        sentinelZones: [
            MemorySentinelZone(name: "g_guarded_buf", base: 0x2000_0010, wordCount: 4, expectedPattern: 0xA5A5_5A5A, isReservedSentinelZone: false),
            MemorySentinelZone(name: "g_task_stack_guard", base: 0x2000_0030, wordCount: 4, expectedPattern: 0xCAFE_BABE, isReservedSentinelZone: true)
        ],
        taskStacks: [mgTask],
        readWord: { addr in addr == 0x2000_0030 ? 0xCAFE_BABE : 0xCAFE_BABE }
    )
    try check(mgMap.region(named: "g_guarded_buf") != nil
              && mgMap.region(named: "user_dma_rx") != nil
              && mgLastLegal.verdict == .legalLastByte && !mgLastLegal.verdict.isViolation
              && mgCross.verdict == .crossBoundaryWrite && mgCross.firstOverflowAddress == 0x2000_0020 && mgCross.overflowBytes == 2
              && mgDMA.verdict == .dmaOutOfBounds && mgDMA.firstOverflowAddress == 0x2000_0420 && mgDMA.overflowBytes == 4
              && mgHeap.verdict == .unknownHeapBoundary && !mgHeap.canDetermineBounds
              && !mgReport.mutatesUserMemory
              && mgReport.sentinelReports.first?.status.isRejected == true
              && mgReport.stackReports.first?.state == .nearLimit
              && mgReport.markdownReport().contains("内存越界与栈溢出诊断报告"),
              "内存越界与栈溢出：内存地图、最后一个合法字节、CPU 跨边界写、DMA 越界、任务栈接近上限、未知堆对象边界无法判断及只读观察守卫")

    // 30. v0.33.0 六类传感器量程、符号、饱和、字节序换算表与量化步长容差校验
    let convSensors = Set(SensorConversionTable.entries.map(\.sensor))
    let tmp12Spec = SensorConversionTable.entry(id: "tmp102.temp12")
    let adxl2gSpec = SensorConversionTable.entry(id: "adxl345.accel_2g_full")
    let mpu4gSpec = SensorConversionTable.entry(id: "mpu6050.accel_4g")
    let cmpOk = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: -25.5, expected: -25.5, stepMultiplier: 1.0)
    let cmpFail = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: -25.3, expected: -25.5, stepMultiplier: 1.0)
    let ina180Step = SensorConversionTable.ina180CurrentStepMA(gain: 20, shuntMilliOhm: 100)
    let vdivStep = SensorConversionTable.voltageDividerInputStepMV(r1Ohm: 30_000, r2Ohm: 7_500)
    try check(convSensors == Set(["TMP102", "INA219", "ADXL345", "MPU6050", "INA180", "VoltageDivider"])
              && tmp12Spec?.byteOrder == .bigEndian && tmp12Spec?.signFormat == .twoComplement12
              && tmp12Spec?.saturationMaxRaw == 2047
              && adxl2gSpec?.byteOrder == .littleEndian && adxl2gSpec?.saturationMinRaw == -512
              && mpu4gSpec?.byteOrder == .bigEndian && mpu4gSpec?.signFormat == .twoComplement16
              && cmpOk.passed && !cmpFail.passed
              && abs(ina180Step - (3300.0 / 4095.0 / 2.0)) < 1e-6
              && abs(vdivStep - (3300.0 / 4095.0 * 5.0)) < 1e-6,
              "传感器换算表：六类传感器量程/符号/饱和/字节序规格与量化步长容差校验")

    // 31. v0.33.1 电机编码器硬件定时器路由与固件 PID 闭环阶跃/扰动指标分析校验
    let encRouteTim3 = MotorEncoderTimerRoute.resolve(pinA: "pb4", pinB: "PB5")
    let encRouteSwapped = MotorEncoderTimerRoute.resolve(pinA: "PB5", pinB: "PB4")
    let encRouteNone = MotorEncoderTimerRoute.resolve(pinA: "PC0", pinB: "PC1")
    let pidSamples: [MotorPIDSample] = [
        MotorPIDSample(tick: 1, targetDeciRPM: 1500, measuredDeciRPM: 400, dutyPermille: 400),
        MotorPIDSample(tick: 2, targetDeciRPM: 1500, measuredDeciRPM: 1100, dutyPermille: 600),
        MotorPIDSample(tick: 3, targetDeciRPM: 1500, measuredDeciRPM: 1680, dutyPermille: 580),
        MotorPIDSample(tick: 4, targetDeciRPM: 1500, measuredDeciRPM: 1520, dutyPermille: 545),
        MotorPIDSample(tick: 5, targetDeciRPM: 1500, measuredDeciRPM: 1505, dutyPermille: 540),
        MotorPIDSample(tick: 6, targetDeciRPM: 1500, measuredDeciRPM: 1500, dutyPermille: 540)
    ]
    let pidMetrics = MotorPIDAnalyzer.analyzeStep(samples: pidSamples, targetRPM: 150.0, periodMS: 10, settlingBandRPM: 15.0, steadyWindowSamples: 3)
    try check(encRouteTim3 == MotorEncoderTimerRoute(timerDevice: "timer3", timerInstance: 3, channelA: 0, channelB: 1)
              && encRouteSwapped == MotorEncoderTimerRoute(timerDevice: "timer3", timerInstance: 3, channelA: 1, channelB: 0)
              && encRouteNone == nil
              && pidMetrics.sampleCount == 6
              && abs(pidMetrics.overshootPercent - 12.0) < 0.01
              && pidMetrics.settlingTimeMS == 30
              && pidMetrics.steadyStateErrorRPM < 1.0
              && pidMetrics.finalDirection == .cw && pidMetrics.finalDutyPermille == 540,
              "电机 PID 闭环：编码器 TIM 硬件引脚路由表与阶跃误差/超调/稳定时间/占空比指标分析")

    // 32. v0.34.0 SDIO 快照（18/20 字段）、临时镜像副本 SHA-256 不变性与 511/512/513/多块只读比对校验
    let sdioLegacy = try SDIOSnapshot.parse("1 33554432 0 4 4 17 24 8 6 8 6 4096 3072 161 0000009B 00000500 00000000 0")
    let sdioExt = try SDIOSnapshot.parse("1 33554432 0 4 4 24 30 8 6 8 6 4096 3072 161 00000099 00000008 00000000 2 1 1")
    let sdioTmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-selftest-sdio-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: sdioTmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sdioTmpDir) }
    let origCard = sdioTmpDir.appendingPathComponent("user-orig.img")
    try FatFsImageBuilder.createImage(at: origCard, capacity: .mb32)
    let isoCard = try FatFsValidator.makeIsolatedCopy(from: origCard)
    defer { isoCard.cleanup() }
    let testLengths: [(String, Int, UInt8)] = [("F511.BIN", 511, 1), ("F512.BIN", 512, 2), ("F513.BIN", 513, 3), ("MULTI.BIN", 2560, 4)]
    var allVerified = true
    for (fname, flen, fseed) in testLengths {
        var payload = Data(count: flen)
        for i in 0..<flen { payload[i] = UInt8((Int(fseed) * 29 + i * 7 + (i >> 8)) & 0xFF) }
        try FatFsValidator.writeTestFile(url: isoCard.copyURL, name: fname, content: payload)
        let vr = try FatFsValidator.verifyFile(url: isoCard.copyURL, name: fname, expected: payload)
        if !vr.passed { allVerified = false }
    }
    let mismatchCheck = try FatFsValidator.verifyFile(url: isoCard.copyURL, name: "F511.BIN", expected: Data(repeating: 0xAA, count: 511))
    let origUnchanged = try isoCard.verifyOriginalUnchanged()
    try check(!sdioLegacy.readOnly && !sdioLegacy.timeoutInjected
              && sdioExt.readOnly && sdioExt.timeoutInjected && sdioExt.errorCount == 2
              && allVerified && !mismatchCheck.passed && mismatchCheck.firstMismatchOffset == 0
              && origUnchanged,
              "SDIO 与 FatFs：20 字段快照解析、511/512/513/2560 B 独立只读比对与原镜像 SHA-256 隔离保护")

    // 33. v0.34.1 Flash 掉电与文件恢复（裸介质范围 vs 应用层 WAL 日志分离验证、阶段快照与严格 FatFs 损坏报错）
    let norBusySt = try NORPowerCutStatus.parse("NORPWRCUT_1 page_program 000200 32 none 000000 0 0")
    let norCutSt = try NORPowerCutStatus.parse("NORPWRCUT_0 idle 000000 0 sector_erase 001000 4096 2048")
    let rawPageCut = NORRawMediaCutOutcome.evaluate(model: .w25q64, operation: .pageProgram, address: 0x000200, requestedLength: 32, cutPercent: 50)
    let rawEraseCut = NORRawMediaCutOutcome.evaluate(model: .w25q64, operation: .sectorErase, address: 0x001234, requestedLength: 4096, cutPercent: 50)
    let stageSnap = try PowerCutStageSnapshot.parse("PWRCUT_STAGE_cross_page_program 000200 256 16 torn_write raw_nor_page_and")
    var walImage = Data(repeating: 0xFF, count: 0x2000)
    let rec1Bytes = FlashWALRecord.encode(sequence: 1, payload: Data("REC1-COMMIT!".utf8))
    let rec2Bytes = FlashWALRecord.encode(sequence: 2, payload: Data("REC2-COMMIT!".utf8))
    let rec3Bytes = FlashWALRecord.encode(sequence: 3, payload: Data("REC3-CROSSPAGE-UNCOMMITTED!!".utf8))
    walImage.replaceSubrange(0x000000..<rec1Bytes.count, with: rec1Bytes)
    walImage.replaceSubrange(0x000100..<(0x000100 + rec2Bytes.count), with: rec2Bytes)
    // 跨页写 Rec3 在第 32 字节（Page 2 中途）断电：保留前 32 字节，尾部仍为 0xFF
    walImage.replaceSubrange(0x0001F0..<(0x0001F0 + 32), with: rec3Bytes.prefix(32))
    let walRep = FlashLogRecoveryAnalyzer.analyzeSlots(image: walImage, slots: [(0x000000, 32), (0x000100, 32), (0x0001F0, 48), (0x000300, 32)])
    let isoFatSync = try FatFsValidator.makeIsolatedCopy(from: origCard)
    defer { isoFatSync.cleanup() }
    try FatFsPowerCutVerifier.injectDataSyncCut(imageURL: isoFatSync.copyURL)
    let diagSync = try FatFsPowerCutVerifier.diagnose(imageURL: isoFatSync.copyURL)
    let isoFatDir = try FatFsValidator.makeIsolatedCopy(from: origCard)
    defer { isoFatDir.cleanup() }
    try FatFsPowerCutVerifier.injectDirUpdateCut(imageURL: isoFatDir.copyURL, fileName: "TORNDIR.BIN", declaredSize: 4096)
    let diagDir = try FatFsPowerCutVerifier.diagnose(imageURL: isoFatDir.copyURL)
    try check(norBusySt.busy && norBusySt.inflightOperation == .pageProgram
              && !norCutSt.busy && norCutSt.lastCutOperation == .sectorErase && norCutSt.lastAffectedRange == 0x001000..<0x002000
              && rawPageCut.alignedRange == 0x000200..<0x000300 && rawPageCut.completedBytes == 16 && rawPageCut.outsideRangePreserved
              && rawEraseCut.alignedRange == 0x001000..<0x002000 && rawEraseCut.completedBytes == 2048
              && stageSnap.stage == .crossPageProgram && stageSnap.affectedRange == 0x000200..<0x000300
              && walRep.committedRecords.map(\.sequence) == [1, 2]
              && walRep.incompleteTails.count == 1 && walRep.incompleteTails[0].offset == 0x0001F0
              && walRep.erasedSlotOffsets == [0x000300] && walRep.nextAppendOffset == 0x000300
              && !diagSync.isHealthy && !diagSync.autoFormatted && !diagSync.fabricatedRecovery && diagSync.imageUntouched
              && !diagDir.isHealthy && diagDir.errors.contains { $0.contains("TORNDIR.BIN") }
              && !diagDir.autoFormatted && !diagDir.fabricatedRecovery && diagDir.imageUntouched
              && (try isoFatSync.verifyOriginalUnchanged()) && (try isoFatDir.verifyOriginalUnchanged()),
              "Flash 掉电与文件恢复：裸介质范围、应用层 WAL 确认/尾部识别与 FatFs 同步/目录断电严格报错守卫")

    // 34. v0.35.0 Ethernet MAC/PHY/DMA 后端选型、描述符诊断、TDES0/RDES0 位域解码与最小固件核实
    let ethBackend = EthernetMACBackendComparison.active
    let ethDiag = try EthernetDMADiagnostics.parse("ETHDIAG_20000400,20000440,20000430,20000470,20000980,20000B80,2,2,1,1,1,00008400,002A0300,9")
    let tdesOk = EthernetDescriptorWord.decodeTX(0x7020_0000)
    let tdesDrop = EthernetDescriptorWord.decodeTX(0x7000_8400)
    let rdesOk = EthernetDescriptorWord.decodeRX(0x002A_0300)
    let ethFW = try Firmware(url: fwDir.appendingPathComponent("eth-mac-dma.elf"))
    try check(ethBackend.selected == .xydSTM32EthMAC && ethBackend.selected.supportsIsolatedVirtualSwitch
              && !ethBackend.selected.usesHostPhysicalNetwork
              && ethBackend.candidates.count == 2 && !ethBackend.rationale.isEmpty
              && ethDiag.dmatdlar == 0x2000_0400 && ethDiag.dmardlar == 0x2000_0440
              && ethDiag.txRingWraps == 2 && ethDiag.rxRingWraps == 2
              && ethDiag.tbuEvents == 1 && ethDiag.rbuEvents == 1 && ethDiag.txLinkDrops == 1
              && ethDiag.irqCount == 9 && (try? EthernetDMADiagnostics.parse("BAD")) == nil
              && !tdesOk.ownedByDMA && !tdesOk.errorSummary && !tdesOk.noCarrier && tdesOk.endOfRing
              && !tdesDrop.ownedByDMA && tdesDrop.errorSummary && tdesDrop.noCarrier
              && !rdesOk.ownedByDMA && rdesOk.firstDescriptor && rdesOk.lastDescriptor && rdesOk.frameLength == 42
              && ethFW.vectorAddress == 0x0800_0000 && ethFW.stackPointer == 0x2002_0000 && ethFW.loadBytes > 400,
              "Ethernet MAC/PHY/DMA：XYDSTM32EthMAC 后端选型、14 字段描述符诊断、TDES0/RDES0 位域解码与 eth-mac-dma.elf 固件加载")

    // 35. v0.35.1 LwIP 协议栈：静态 IP 隔离配置、32 字 SRAM 遥测解码、UDP/TCP/DROP 抓包解析、会话一致性审计与 lwip-stack.elf 固件加载
    let lwipCfg = try LwIPNetifConfig.defaultIsolated.checked()
    var lwipHostCfg = LwIPNetifConfig.defaultIsolated
    lwipHostCfg.usesHostPhysicalNetwork = true
    let lwipWords: [UInt32] = [
        LwIPStackTelemetry.expectedMagic, 8, 0, 7, 140, 1, 3, 18, 15,
        18, 18, 0, 420, 15, 15, 140,
        1, 1, 0xC0A8_0114,
        2, 2, 202,
        2, 2, 2,
        LwIPTCPState.closed.rawValue, 8, 6, 1, 1, 2, 2
    ]
    let lwipTel = try LwIPStackTelemetry.decode(words: lwipWords)
    let lwipSwRaw = "LAN-SW0,4,300,0,0,1,20,1600,15,2,3,1,0,2,18|0,STM32-ETH,eth_mac,02-00-40-7E-01-01,192.168.1.101,1,0,18,15,0;2,PLC-Node,virtual_node,02-00-5E-00-00-20,192.168.1.20,1,1,15,18,0|02-00-40-7E-01-01,0,18;02-00-5E-00-00-20,2,15|" + [
        "1,0,14,FLOOD,ARP,42,02-00-40-7E-01-01,FF-FF-FF-FF-FF-FF,REQ:192.168.1.101->192.168.1.20",
        "2,2,1,FWD,ARP,42,02-00-5E-00-00-20,02-00-40-7E-01-01,REPLY:192.168.1.20->192.168.1.101",
        "3,0,4,FWD,ICMP,56,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101->192.168.1.20",
        "4,2,1,FWD,ICMP,56,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20->192.168.1.101",
        "5,0,4,FWD,ICMP,56,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101->192.168.1.20",
        "6,2,1,FWD,ICMP,56,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20->192.168.1.101",
        "7,0,4,FWD,UDP,51,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:5001->192.168.1.20:7000[len=9]",
        "8,2,1,FWD,UDP,51,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:5001[len=9]",
        "9,0,4,FWD,UDP,51,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:5001->192.168.1.20:7000[len=9]",
        "10,2,1,FWD,UDP,51,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:5001[len=9]",
        "11,0,0,DROP,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49153->192.168.1.20:7000[SYN:len=0]",
        "12,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[SYN:len=0]",
        "13,2,1,FWD,TCP,54,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[SYN+ACK:len=0]",
        "14,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[ACK:len=0]",
        "15,0,4,FWD,TCP,63,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[PSH+ACK:len=9]",
        "16,2,1,FWD,TCP,63,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[PSH+ACK:len=9]",
        "17,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[FIN+ACK:len=0]",
        "18,2,1,FWD,TCP,54,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[FIN+ACK:len=0]"
    ].joined(separator: ";")
    let lwipSwSnap = try VirtualSwitchSnapshot.parse(lwipSwRaw)
    let lwipAudit = LwIPSessionAudit.verify(telemetry: lwipTel, switchSnapshot: lwipSwSnap)
    let lwipFW = try Firmware(url: fwDir.appendingPathComponent("lwip-stack.elf"))
    try check(!lwipCfg.usesHostPhysicalNetwork && lwipCfg.mtu == 1500
              && (try? lwipHostCfg.checked()) == nil
              && lwipTel.magic == LwIPStackTelemetry.expectedMagic
              && lwipTel.isPbufBalanced && lwipTel.formattedResolvedIP == "192.168.1.20"
              && lwipTel.tcpRetransmitCount == 1 && lwipTel.tcpTimeoutCount == 1
              && lwipAudit.mcuSourceMACMatched && lwipAudit.countsConsistent
              && lwipAudit.udpPackets == 4 && lwipAudit.tcpPackets == 8 && lwipAudit.droppedPackets == 1
              && lwipFW.vectorAddress == 0x0800_0000 && lwipFW.stackPointer == 0x2002_0000 && lwipFW.loadBytes > 400,
              "LwIP 协议栈：隔离静态 IP 配置、32 字遥测解码、UDP/TCP/DROP 抓包审计与 lwip-stack.elf 固件加载")

    // 36. v0.35.2 MQTT 与 Modbus TCP 字节流诊断、固件遥测解码、端到端交叉审计、无自行业务更新守卫与 mqtt-modbus-client.elf 加载
    let mqttStreamDiag = try MQTTStreamDiagnostics.parse("12,240,180,9,2,1,2,3,1,2,1,1")
    let mbStreamDiag = try ModbusTCPStreamDiagnostics.parse("10,132,120,7,1,1,1,1,1")
    let mqmbWords: [UInt32] = [
        MQTTModbusClientTelemetry.expectedMagic, 6, 6, 6,
        1, 1, 2, 3, 2, 1, 2, 1, 1, 1, 2,
        1, 5000, 250, 1000, 1, 1, 2, 1, 1, 5, 0,
        1, 3, 20, 22, 120, 0
    ]
    let mqmbTel = try MQTTModbusClientTelemetry.decode(words: mqmbWords)
    let mqmbMqttSnap = try MQTTSnapshot.parse("MQTT-Lab-0,192.168.1.50,1883,stm32f407-node-01,connected,0,60,0,3000,2,1,1,5,3,2|stm32/cmd/#,1,3|stm32/status,1,7,6F66666C696E65|1,CONN,stm32f407-node-01,0,0,0,CONNACK_OK;2,LWT,stm32/status,1,1,7,6F66666C696E65")
    let mqmbMqttMutated = try MQTTSnapshot.parse("MQTT-Lab-0,192.168.1.50,1883,stm32f407-node-01,connected,0,60,0,3000,2,1,1,6,3,2|stm32/cmd/#,1,3|stm32/status,1,7,6F66666C696E65|1,CONN,stm32f407-node-01,0,0,0,CONNACK_OK")
    let mqmbHR = (["1388", "00FA", "0613", "0001"] + Array(repeating: "0000", count: 28)).joined(separator: ",")
    let mqmbMbSnap = try ModbusTCPSnapshot.parse("PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,7,5,2,0|\(mbtcpCoils)|\(mbtcpDI)|\(mqmbHR)|\(mbtcpIR)|1,1,192.168.1.101:42001,1,3,0,0,001100000006010300000003,001100000009010306138800FA03E8")
    let mqmbMbMutated = try ModbusTCPSnapshot.parse("PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,8,6,2,0|\(mbtcpCoils)|\(mbtcpDI)|\(mqmbHR)|\(mbtcpIR)|1,1,192.168.1.101:42001,1,3,0,0,001100000006010300000003,001100000009010306138800FA03E8")
    let mqmbAuditPass = MQTTModbusSessionAudit.verifyEndToEnd(
        telemetry: mqmbTel, mqttSnap: mqmbMqttSnap, mqttStream: mqttStreamDiag,
        modbusSnap: mqmbMbSnap, modbusStream: mbStreamDiag
    )
    let mqmbIdlePass = MQTTModbusSessionAudit.verifyNoAutonomousUpdates(
        beforeMqtt: mqmbMqttSnap, afterMqtt: mqmbMqttSnap,
        beforeModbus: mqmbMbSnap, afterModbus: mqmbMbSnap
    )
    let mqmbIdleFail = MQTTModbusSessionAudit.verifyNoAutonomousUpdates(
        beforeMqtt: mqmbMqttSnap, afterMqtt: mqmbMqttMutated,
        beforeModbus: mqmbMbSnap, afterModbus: mqmbMbMutated
    )
    let mqmbFW = try Firmware(url: fwDir.appendingPathComponent("mqtt-modbus-client.elf"))
    try check(mqttStreamDiag.splitPacketReassemblies == 2 && mqttStreamDiag.coalescedPacketBatches == 1
              && mqttStreamDiag.pubAckDroppedCount == 1 && mqttStreamDiag.qos1DupCount == 1
              && (try? MQTTStreamDiagnostics.parse("BAD")) == nil
              && mbStreamDiag.splitFrameReassemblies == 1 && mbStreamDiag.coalescedFrameBatches == 1
              && mbStreamDiag.busyExceptions == 1 && mbStreamDiag.badProtocolResponses == 1
              && (try? ModbusTCPStreamDiagnostics.parse("BAD")) == nil
              && mqmbTel.isValid && mqmbTel.arpResolvedMask == 3 && mqmbTel.modbusTidMismatchCount == 0
              && mqmbAuditPass.passed && mqmbIdlePass.passed
              && !mqmbIdleFail.passed && mqmbIdleFail.issues.count == 2
              && mqmbFW.vectorAddress == 0x0800_0000 && mqmbFW.stackPointer == 0x2002_0000 && mqmbFW.loadBytes > 400,
              "MQTT 与 Modbus TCP：TCP 字节流诊断解析、32 字客户端遥测、端到端审计、关闭网络任务无自行更新守卫与 mqtt-modbus-client.elf 加载")

    // 37. v0.36.0 I²S、DMA 与 FFT：固件 MMIO/DMA 诊断解析、32 字 FFT 遥测解码、端到端频谱/声道审计、停流零自行更新守卫与 i2s-dma-fft.elf 加载
    let i2sFwDiag = try I2SFirmwareDiagnostics.parse("I2SFW_12,8,0F00,030A,0061,0003,1,1,1,20004000,20004400,512,3,3,6,0,0,6,1")
    let i2sFwStopped0 = try I2SFirmwareDiagnostics.parse("I2SFW_12,10,0B00,030A,0000,0000,0,0,0,20004000,20004400,512,3,3,6,0,0,6,0")
    let i2sFwStoppedMut = try I2SFirmwareDiagnostics.parse("I2SFW_12,10,0B00,030A,0000,0000,0,0,0,20004000,20004400,512,4,3,7,0,0,7,0")
    let i2sFftWords: [UInt32] = [
        I2SFFTClientTelemetry.expectedMagic, 3, 2, 2, 0,
        16_000, 256, 8, 0x136,
        0x0F00, 0x030A, 0x0061,
        3, 3, 6, 1,
        1000, 16, 4200, 3000, 1800,
        5200, 12, 7400, 20,
        0, 0, 2, 0,
        120, 0, 1
    ]
    let i2sFftTel = try I2SFFTClientTelemetry.decode(words: i2sFftWords)
    let i2sWmSnap = try WM8978Snapshot.parse("WM8978-Codec,3,26,1,16000,1,1,1,1,54,45,40,mic,0,0,0,0/0/0/0/0,8,0,0,0,0,0,0|R4=010;R52=136|1,I2C_WR,R52=0x136")
    let i2sSpecSnap = try SpectrumAnalyzerSnapshot.parse("SPEC_FFT-Spectrum-0,audio_i2s,3,1,256,hann,16000,1,2,10000,-60,120,420,15000,-500,-120,-400,10000,30000|\(specBars)|\(specBars)|10000:-60;30000:-120|1,FFT,f=1000.0Hz")
    let i2sAuditPass = I2SDMAFFTAudit.evaluate(
        telemetry: i2sFftTel,
        diagnostics: i2sFwDiag,
        wm8978: i2sWmSnap,
        spectrum: i2sSpecSnap,
        expectedPrimaryHz: 1000.0,
        expectedSecondaryHz: 3000.0,
        requireLeftDominant: true
    )
    let i2sStopPass = I2SDMAFFTAudit.verifyStoppedGuard(
        beforeTelemetry: i2sFftTel, afterTelemetry: i2sFftTel,
        beforeDiag: i2sFwStopped0, afterDiag: i2sFwStopped0
    )
    let i2sStopFail = I2SDMAFFTAudit.verifyStoppedGuard(
        beforeTelemetry: i2sFftTel, afterTelemetry: i2sFftTel,
        beforeDiag: i2sFwStopped0, afterDiag: i2sFwStoppedMut
    )
    let i2sFftFW = try Firmware(url: fwDir.appendingPathComponent("i2s-dma-fft.elf"))
    try check(i2sFwDiag.dmaDoubleBuffer && i2sFwDiag.dmaM0Address == 0x2000_4000 && i2sFwDiag.dmaM1Address == 0x2000_4400
              && (try? I2SFirmwareDiagnostics.parse("BAD")) == nil
              && i2sFftTel.isReady && i2sFftTel.dominantFreqHz == 1000 && i2sFftTel.secondaryFreqHz == 3000
              && i2sAuditPass.passed && i2sAuditPass.channelSeparationRatio > 100.0
              && i2sStopPass.isEmpty && !i2sStopFail.isEmpty
              && i2sFftFW.vectorAddress == 0x0800_0000 && i2sFftFW.stackPointer == 0x2002_0000 && i2sFftFW.loadBytes > 400,
              "I²S、DMA 与 FFT：19 字段固件诊断解析、32 字 FFT 遥测、双音与声道分离审计、停流零自行更新守卫与 i2s-dma-fft.elf 加载")

    // 38. v0.37.0 STM32F103C8T6 外设深化：72 MHz 时钟树与超频检出、AFIO/EXTI 路由、6 类外设快照解析、24 字遥测审计与 f103-peripherals.elf 加载
    let f103HsiTree = F103ClockTree()
    let f103Cfgr72: UInt32 = (7 << 18) | (1 << 16) | (2 << 14) | (4 << 8) | (2 << 2) | 2
    let f103Cr72: UInt32 = 0x0303_0083
    let f103Pll72Tree = F103ClockTree(cr: f103Cr72, cfgr: f103Cfgr72)
    let f103Overclock = F103ClockTree(cr: f103Cr72, cfgr: (10 << 18) | (1 << 16) | (0 << 14) | (0 << 8) | (2 << 2) | 2)
    let f103RccSnap = try F103RCCSnapshot.parse("F103RCC_03030083 001D840A 00000001 0000523D 00240001 8000000 72000000 72000000 36000000 72000000 12000000 72000000 72000000 1 1 1")
    let f103AfioSnap = try F103AFIOSnapshot.parse("F103AFIO_00000000 00000001 00000010 00000000 00000000 00000000 00000000")
    let f103DmaSnap = try F103DMASnapshot.parse("F103DMA1_00000007 4 1 0|1,1,1,0,0,20000100,20000120,4;2,0,0,0,0,00000000,00000000,0;3,0,0,0,0,00000000,00000000,0;4,0,0,0,0,00000000,00000000,0;5,0,0,0,0,00000000,00000000,0;6,0,0,0,0,00000000,00000000,0;7,0,0,0,0,00000000,00000000,0")
    let f103AdcSnap = try F103ADCSnapshot.parse("F103ADC1_00000010 00000020 001E0001 00000000 00000005 09A4 1 1 5")
    let f103SpiSnap = try F103SPISnapshot.parse("F103SPI1_0344 0040 0002 2 2 C3 C3 1")
    let f103I2cSnap = try F103I2CSnapshot.parse("F103I2C1_0001 0024 0000 0000 00B4 4 2 1 52")
    let f103Words: [UInt32] = [
        F103PeripheralTelemetry.expectedMagic, 0x3FF, f103Cr72, f103Cfgr72,
        0x0000_0001, 0x0000_0010, 1,
        3, 500,
        1, 2468, 1,
        1, 0xC3, 2,
        1, 0xA5, 0x5A, 1,
        0x7, 4, 1,
        1, 0
    ]
    let f103Tel = try F103PeripheralTelemetry.decode(words: f103Words)
    let f103AuditOk = F103PeripheralAudit.evaluate(
        telemetry: f103Tel, rcc: f103RccSnap, afio: f103AfioSnap,
        dma: f103DmaSnap, adc: f103AdcSnap, spi: f103SpiSnap, i2c: f103I2cSnap,
        expectedAdcRaw: 2468
    )
    let f103AuditMismatch = F103PeripheralAudit.evaluate(
        telemetry: f103Tel, rcc: f103RccSnap, afio: f103AfioSnap,
        dma: f103DmaSnap, adc: f103AdcSnap, spi: f103SpiSnap, i2c: f103I2cSnap,
        expectedAdcRaw: 1234
    )
    let f103FW = try Firmware(url: fwDir.appendingPathComponent("f103-peripherals.elf"), profile: .mini103)
    try check(f103HsiTree.sysclkHz == 8_000_000 && f103HsiTree.validationIssues().isEmpty
              && f103Pll72Tree.sysclkHz == 72_000_000 && f103Pll72Tree.pclk1Hz == 36_000_000
              && f103Pll72Tree.adcClkHz == 12_000_000 && f103Pll72Tree.validationIssues().isEmpty
              && f103Overclock.validationIssues().count >= 3
              && f103AfioSnap.config.extiPortName(forLine: 1) == "PB" && f103AfioSnap.config.spi1Remapped
              && f103DmaSnap.channel(1)?.transfers == 4 && f103AdcSnap.dr == 2468
              && f103SpiSnap.lastRx == 0xC3 && f103I2cSnap.nackCount == 1
              && (try? F103RCCSnapshot.parse("BAD")) == nil
              && f103AuditOk.passed && !f103AuditMismatch.passed
              && f103FW.vectorAddress == 0x0800_0000 && f103FW.stackPointer == 0x2000_5000 && f103FW.loadBytes > 400,
              "STM32F103C8T6 外设深化：72 MHz 时钟树与超频检出、AFIO/EXTI、6 类外设快照解析、24 字遥测审计与 f103-peripherals.elf 加载")

    // 39. v0.37.1 多 MCU 共享虚拟总线联调：2–4 节点 RS485/CAN1 拓扑校验、帧级快照解析、16 字遥测审计与 5 份多板固件加载
    let mbRs485Snap = try MultiMCUBusSnapshot.parse("MULTIBUS_RS485 3 6 0 1 0 4|1 120000 n0 RS485 len=6 01030001C5CD 0 0|2 180000 n1 RS485 len=6 01831234ABCD 0 1")
    let mbCanSnap = try MultiMCUBusSnapshot.parse("MULTIBUS_CAN1 2 4 1 0 0 0|1 250000 n0 CAN1 id=0x101,dlc=4 A5000001 0 0|2 310000 n1 CAN1 id=0x201,dlc=4 5A000001 1 0")
    let mbMasterTel = try MultiMCUNodeTelemetry.decode(words: [
        MultiMCUNodeTelemetry.expectedMagic, 1, 0, 1, 6, 4, 4, 1, 0, 2, 0x0001_0002, 0, 6, 0x7, 0, 0
    ])
    let mbSlave1Tel = try MultiMCUNodeTelemetry.decode(words: [
        MultiMCUNodeTelemetry.expectedMagic, 2, 1, 1, 2, 4, 2, 0, 0, 1, 0, 0, 2, 0x1, 0, 0
    ])
    let mbSlave2Tel = try MultiMCUNodeTelemetry.decode(words: [
        MultiMCUNodeTelemetry.expectedMagic, 2, 2, 1, 2, 4, 2, 0, 0, 2, 0, 0, 2, 0x1, 0, 0
    ])
    let mbCanF407Tel = try MultiMCUNodeTelemetry.decode(words: [
        MultiMCUNodeTelemetry.expectedMagic, 1, 0x101, 2, 4, 3, 3, 1, 1, 0x201, 0x5A00_0001, 0, 4, 0x9, 4, 0
    ])
    let mbCanF103Tel = try MultiMCUNodeTelemetry.decode(words: [
        MultiMCUNodeTelemetry.expectedMagic, 2, 0x201, 2, 3, 3, 3, 0, 0, 0x101, 0xA500_0001, 0, 3, 0x1, 3, 0
    ])
    let mbRs485Audit = MultiMCUBusAudit.evaluateRS485ThreeNode(master: mbMasterTel, slave1: mbSlave1Tel, slave2: mbSlave2Tel, bus: mbRs485Snap)
    let mbCanAudit = MultiMCUBusAudit.evaluateCANHeterogeneous(nodeF407: mbCanF407Tel, nodeF103: mbCanF103Tel, bus: mbCanSnap)
    let mbFwM485URL = fwDir.appendingPathComponent("multi-rs485-master-f407.elf")
    let mbFwS1URL = fwDir.appendingPathComponent("multi-rs485-slave1-f103.elf")
    let mbFwS2URL = fwDir.appendingPathComponent("multi-rs485-slave2-f103.elf")
    let mbFwCF407URL = fwDir.appendingPathComponent("multi-can-f407.elf")
    let mbFwCF103URL = fwDir.appendingPathComponent("multi-can-f103.elf")
    let mbNet3RS485 = BoardNetwork(nodes: [
        try BoardNode(profile: .xyd407, name: "Master", url: mbFwM485URL),
        try BoardNode(profile: .mini103, name: "Slave1", url: mbFwS1URL),
        try BoardNode(profile: .mini103, name: "Slave2", url: mbFwS2URL)
    ], link: .rs485)
    let mbNet3UART = BoardNetwork(nodes: mbNet3RS485.nodes, link: .uart1)
    let mbFwM485 = try Firmware(url: mbFwM485URL, profile: .xyd407)
    let mbFwS1 = try Firmware(url: mbFwS1URL, profile: .mini103)
    let mbFwS2 = try Firmware(url: mbFwS2URL, profile: .mini103)
    let mbFwCF407 = try Firmware(url: mbFwCF407URL, profile: .xyd407)
    let mbFwCF103 = try Firmware(url: mbFwCF103URL, profile: .mini103)
    try check(BoardLink.rs485.isSharedMultiNodeBus && BoardLink.can1.isSharedMultiNodeBus && !BoardLink.uart1.isSharedMultiNodeBus
              && (try? mbNet3RS485.validate()) != nil && (try? mbNet3UART.validate()) == nil
              && mbRs485Snap.kind == .rs485 && mbRs485Snap.nodeCount == 3 && mbRs485Snap.isNodeDisconnected(2) && !mbRs485Snap.isNodeDisconnected(0)
              && mbRs485Snap.events.count == 2 && mbRs485Snap.events[1].corrupted
              && mbCanSnap.kind == .can1 && mbCanSnap.droppedFrames == 1 && mbCanSnap.events[1].dropped
              && (try? MultiMCUBusSnapshot.parse("BAD")) == nil
              && mbRs485Audit.passed && mbCanAudit.passed
              && mbFwM485.vectorAddress == 0x0800_0000 && mbFwM485.stackPointer == 0x2002_0000
              && mbFwS1.stackPointer == 0x2000_5000 && mbFwS2.stackPointer == 0x2000_5000
              && mbFwCF407.stackPointer == 0x2002_0000 && mbFwCF103.stackPointer == 0x2000_5000,
              "多 MCU 共享虚拟总线联调：2–4 节点 RS485/CAN1 拓扑校验、帧级快照解析、16 字遥测审计与 5 份跨板固件加载")

    // 40. v0.37.2 F103 独立三维模型与多板型视图切换：板型资源描述、2×20 双排针与供电/地线核对、引脚搜索与切换零残留
    let f407Desc = Board3DDescriptor.xyd407
    let f103Desc = Board3DDescriptor.mini103
    let f103J1 = f103Desc.headers.first { $0.id == "J1" }
    let f103J2 = f103Desc.headers.first { $0.id == "J2" }
    let f103SWD = f103Desc.headers.first { $0.id == "SWD" }
    let f103PC13 = f103Desc.placement(forPin: "pc13")
    let f103SearchPC13 = f103Desc.searchPins("PC13")
    let f103Overlay = f103Desc.overlayConfigJSON()
    var viewerState = Board3DViewerState(profile: .xyd407)
    viewerState.savedCamera = "0.1,0.2,120"
    viewerState.selectedPart = "L1"
    viewerState.focusedPin = "PC4"
    viewerState.ledStates = [true, false, true, false]
    viewerState.buzzerActive = true
    viewerState.uartRxActive = true
    viewerState.uartTxActive = true
    viewerState.checkedWires = "[{\"pin\":\"PC4\"}]"
    viewerState.switchProfile(to: .mini103)
    let switchedClean = viewerState.activeProfile == .mini103
        && viewerState.savedCamera == nil
        && viewerState.selectedPart == nil
        && viewerState.focusedPin == nil
        && viewerState.ledStates == [false]
        && !viewerState.buzzerActive
        && !viewerState.uartRxActive
        && !viewerState.uartTxActive
        && viewerState.checkedWires.isEmpty
    try check(f407Desc.validate().isEmpty && f103Desc.validate().isEmpty
              && f103Desc.dimensions.approximate && f103Desc.dimensions.referenceNote.contains("近似")
              && f103J1?.pins.count == 20 && f103J2?.pins.count == 20 && f103SWD?.pins.count == 4
              && abs(((f103J2?.originX ?? 0) - (f103J1?.originX ?? 0)) - 15.24) < 0.01
              && f103J1?.pins.first?.label == "VBAT" && f103J1?.pins.last?.label == "GND"
              && f103J2?.pins.first?.label == "PB12" && f103J2?.pins.last?.label == "3V3"
              && f103PC13?.headerId == "J1" && f103PC13?.pinIndex == 2 && f103PC13?.gpio == Pin("PC13")
              && f103SearchPC13 == [f103PC13!]
              && f103Desc.placement(forPin: "PE2") == nil
              && f103Overlay.contains("STM32F103C8T6-BluePill") && f103Overlay.contains("22.86")
              && switchedClean,
              "F103 独立三维模型：板型资源描述、2×20 双排针与供电/地线核对、引脚搜索与板型切换零残留")

    // 41. v0.37.3 多 MCU 装载与调试：独立节点上下文、同 SRAM 地址隔离、单节点复位、统一虚拟时间协调接口与缺文件/交换固件/临时目录清理
    let mdF103URL = fwDir.appendingPathComponent("mini103.elf")
    let mdF407URL = fwDir.appendingPathComponent("link407.elf")
    let mdNet = try MultiMCULoadValidator.validate(
        specs: [
            MultiMCUNodeSpec(profile: .mini103, name: "F103-Dbg", firmwareURL: mdF103URL),
            MultiMCUNodeSpec(profile: .xyd407, name: "F407-Dbg", firmwareURL: mdF407URL)
        ],
        link: .uart1
    )
    var mdReg = try MultiMCUDebugRegistry(network: mdNet)
    let mdID103 = mdNet.nodes[0].id
    let mdID407 = mdNet.nodes[1].id
    mdReg.updateMemorySample(boardID: mdID103, address: 0x2000_0000, value: 0x00F1_03C8)
    mdReg.updateMemorySample(boardID: mdID407, address: 0x2000_0000, value: 0x00F4_0701)
    let mdBp103Set = mdReg.setUserBreakpoint(boardID: mdID103, address: 0x0800_0010)
    let mdBp407Set = mdReg.setUserBreakpoint(boardID: mdID407, address: 0x0800_0020)
    let mdReset103 = mdReg.applySingleNodeReset(boardID: mdID103)
    let mdPeer407 = mdReg.context(for: mdID407)

    let mdInFlight = InFlightBusMessage(
        sourceBoardID: mdID103, targetBoardID: mdID407, channel: "USART1",
        enqueuedAtNS: 0, deliveryTimeNS: 500_000, payloadHex: "A5"
    )
    mdReg.coordinator.enqueueInFlightMessage(mdInFlight)
    let mdStepDir = mdReg.coordinator.beginSingleNodeStep(boardID: mdID103)
    mdReg.coordinator.finishSingleNodeStep(boardID: mdID103, instructionCount: 2, estimatedDeltaNS: 250)
    let mdHeldAfterStep = mdReg.coordinator.pendingInFlightMessages.count
    let mdDeliveredGlobal = mdReg.coordinator.advanceGlobal(byNS: 1_000_000, reason: "sync_1ms")
    let mdObs = mdReg.coordinator.recordObservation(
        boardID: mdID407, boardName: "F407-Dbg", resetGeneration: 0,
        source: .firmwareExecution, payload: "sram0=0x00F40701", quality: .exact
    )

    var mdMissingOK = false
    do {
        _ = try MultiMCULoadValidator.validate(specs: [
            MultiMCUNodeSpec(profile: .mini103, name: "F103", firmwareURL: mdF103URL),
            MultiMCUNodeSpec(profile: .xyd407, name: "Missing", firmwareURL: fwDir.appendingPathComponent("missing-node.elf"))
        ])
    } catch let e as MultiMCULoadError {
        mdMissingOK = (e.kind == .missingFirmwareFile && e.nodeIndex == 1 && e.nodeName == "Missing")
    }
    var mdSwapOK = false
    do {
        _ = try MultiMCULoadValidator.validate(specs: [
            MultiMCUNodeSpec(profile: .mini103, name: "Swapped-F103", firmwareURL: mdF407URL),
            MultiMCUNodeSpec(profile: .xyd407, name: "Swapped-F407", firmwareURL: mdF103URL)
        ])
    } catch let e as MultiMCULoadError {
        mdSwapOK = (e.kind == .profileFirmwareMismatch && e.nodeIndex == 0 && e.detail.contains("交换固件"))
    }
    let mdGuard = try MultiMCUSessionLifecycleGuard(prefix: "selftest-md-")
    let mdGuardExisted = mdGuard.exists
    let mdGuardCleaned = mdGuard.cleanup()

    try check(mdBp103Set && mdBp407Set
              && mdReg.context(for: mdID103)?.firmwareSHA256 != mdPeer407?.firmwareSHA256
              && mdReset103?.resetGeneration == 1 && mdReset103?.markerWord == nil
              && mdPeer407?.resetGeneration == 0 && mdPeer407?.markerWord == 0x00F4_0701
              && mdPeer407?.breakpoints.userAddresses == [0x0800_0020]
              && mdStepDir.peersFrozen && mdStepDir.holdInFlightMessages
              && mdHeldAfterStep == 1 && mdDeliveredGlobal.count == 1
              && mdReg.coordinator.pauseState.isGloballyPaused
              && mdObs.boardID == mdID407 && mdObs.runID == mdReg.coordinator.runID
              && mdMissingOK && mdSwapOK && mdGuardExisted && mdGuardCleaned && !mdGuard.exists,
              "多 MCU 装载与调试：独立上下文、同 SRAM 隔离、单节点复位、统一虚拟时间协调与缺文件/交换固件/临时目录清理")

    // 42. v0.38.0 可视化接线：加载双示例工程、显式迁移、被动探针共享、撤销/重做、保存重开保真及非法连接拦截
    let repoOrSourceRoot = fwDir.deletingLastPathComponent()
    let exCandidate1 = repoOrSourceRoot.appendingPathComponent("Source/Examples", isDirectory: true)
    let exCandidate2 = repoOrSourceRoot.appendingPathComponent("Examples", isDirectory: true)
    let examplesDir = FileManager.default.fileExists(atPath: exCandidate1.path) ? exCandidate1 : exCandidate2
    let vwDoc1 = try ProjectDocument.read(examplesDir.appendingPathComponent("F103-F407-USART1.stm32lab"))
    let vwDoc2 = try ProjectDocument.read(examplesDir.appendingPathComponent("F103-F407-USART2.stm32lab"))
    let vwMig1 = vwDoc1.network.resolvedTopology()
    let vwMig2 = vwDoc2.network.resolvedTopology()
    var vwEditor = WiringTopologyEditor(topology: vwMig1.topology)
    let vwNodeA = vwEditor.current.nodes[0]
    let vwNodeB = vwEditor.current.nodes[1]
    let vwOrigIDs = vwDoc1.network.nodes.map(\.id)
    let vwOrigDigests = vwDoc1.network.nodes.map(\.digest)
    try vwEditor.renameNode(id: vwNodeA.id, displayName: "传感节点-F103")
    let vwProbe1 = try vwEditor.addPassiveProbe(name: "逻辑分析仪探针-1")
    _ = try vwEditor.connect(fromNodeID: vwProbe1, fromPortID: "PROBE_IN", toNodeID: vwNodeA.id, toPortID: "PA9")
    let vwProbe2 = try vwEditor.addPassiveProbe(name: "示波器探针-2")
    _ = try vwEditor.connect(fromNodeID: vwProbe2, fromPortID: "PROBE_IN", toNodeID: vwNodeA.id, toPortID: "PA9")
    let vwProbesValid = vwEditor.current.validate().isValid
    let vwUndo1 = vwEditor.undo() != nil
    let vwUndo2 = vwEditor.undo() != nil
    let vwCountAfterUndo = vwEditor.current.nodes.count
    let vwRedo1 = vwEditor.redo() != nil
    let vwCountAfterRedo = vwEditor.current.nodes.count
    var vwSavedDoc = vwDoc1
    vwSavedDoc.network.topology = vwEditor.current
    vwSavedDoc.network.link = vwEditor.current.inferredLegacyLink()
    let vwTmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-wiring-\(UUID().uuidString).stm32lab")
    defer { try? FileManager.default.removeItem(at: vwTmpURL) }
    try vwSavedDoc.write(to: vwTmpURL, embed: true)
    let vwReopened = try ProjectDocument.read(vwTmpURL)

    let vwIdA = UUID(), vwIdB = UUID()
    let vwTestA = WiringNode(id: vwIdA, kind: .mcuF103, displayName: "F103", ports: WiringPortCatalog.standardPorts(for: .mini103))
    var vwPortsB = WiringPortCatalog.standardPorts(for: .xyd407)
    vwPortsB.append(WiringPort(id: "EXT_5V", displayName: "5V IO", direction: .input, voltageDomain: .logic5V, busType: .gpio))
    vwPortsB.append(WiringPort(id: "ISO_IN", displayName: "隔离输入", direction: .input, voltageDomain: .logic3V3, busType: .gpio, powerReference: "ISO_GND"))
    let vwTestB = WiringNode(id: vwIdB, kind: .mcuF407, displayName: "F407", ports: vwPortsB)
    var vwBadEditor = WiringTopologyEditor(topology: WiringTopology(nodes: [vwTestA, vwTestB], nets: []))
    func catchesViolation(_ expected: WiringViolationKind, _ block: () throws -> Void) -> Bool {
        do { try block(); return false } catch let issue as WiringValidationIssue { return issue.kind == expected } catch { return false }
    }
    let vwRejSelf = catchesViolation(.selfConnection) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PA9", toNodeID: vwIdA, toPortID: "PA10") }
    let vwRejPP = catchesViolation(.pushPullContention) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PC13", toNodeID: vwIdB, toPortID: "PC4") }
    let vwRejMiss = catchesViolation(.missingNode) { _ = try vwBadEditor.connect(fromNodeID: UUID(), fromPortID: "PA9", toNodeID: vwIdB, toPortID: "PA10") }
    let vwRejVolt = catchesViolation(.voltageDomainMismatch) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PC13", toNodeID: vwIdB, toPortID: "EXT_5V") }
    let vwRejRef = catchesViolation(.powerReferenceMismatch) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PC13", toNodeID: vwIdB, toPortID: "ISO_IN") }
    let vwRejBus = catchesViolation(.busTypeMismatch) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PA9", toNodeID: vwIdB, toPortID: "PB6") }
    let vwUndoClean = vwBadEditor.undoStack.isEmpty && vwBadEditor.current.nets.isEmpty
    _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PB6", toNodeID: vwIdB, toPortID: "PB6")
    let vwRejDup = catchesViolation(.duplicateEndpoint) { _ = try vwBadEditor.connect(fromNodeID: vwIdA, fromPortID: "PB6", toNodeID: vwIdB, toPortID: "PB7") }

    try check(vwDoc1.network.link == .uart1 && vwDoc2.network.link == .uart2
              && vwMig1.ruleVersion == WiringTopologyMigrator.ruleVersion
              && vwMig1.topology.nets.count == 3 && vwMig2.topology.nets.count == 3
              && vwMig1.topology.validate().isValid && vwMig2.topology.validate().isValid
              && vwEditor.current.node(id: vwNodeA.id)?.displayName == "传感节点-F103"
              && vwProbesValid && vwUndo1 && vwUndo2 && vwCountAfterUndo == 3 && vwRedo1 && vwCountAfterRedo == 4
              && vwReopened.network.nodes.map(\.id) == vwOrigIDs
              && vwReopened.network.nodes.map(\.digest) == vwOrigDigests
              && vwReopened.network.topology == vwEditor.current
              && vwReopened.network.topology?.node(id: vwNodeB.id)?.id == vwNodeB.id
              && vwRejSelf && vwRejPP && vwRejMiss && vwRejVolt && vwRejRef && vwRejBus && vwUndoClean && vwRejDup,
              "可视化接线：双示例迁移、被动探针共享、撤销重做、保存重开保真及非法自连/推挽硬连/丢失节点/电气与重复端点拦截")

    // 43. v0.38.1 多 MCU UART 时序：旧工程默认字节流兼容、寄存器帧解码、线级采样波特率/校验/字长/错接判据、连续帧排队与中途复位清理
    let utDoc1Legacy = vwDoc1.network.uartTimingMode == .byteStream
    let utDoc2Legacy = vwDoc2.network.uartTimingMode == .byteStream
    var utRoundTripDoc = vwDoc1
    utRoundTripDoc.network.uartTimingMode = .timedFrame
    let utTmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-uarttiming-\(UUID().uuidString).stm32lab")
    defer { try? FileManager.default.removeItem(at: utTmpURL) }
    try utRoundTripDoc.write(to: utTmpURL, embed: true)
    let utReopened = try ProjectDocument.read(utTmpURL)

    let utF407Reg = UARTFrameFormat.fromRegisters(
        profile: .xyd407, clockHz: 16_000_000, brr: (17 << 4) | 3,
        cr1: (1 << 15) | (1 << 13) | (1 << 12) | (1 << 10) | (1 << 3) | (1 << 2),
        cr2: (2 << 12)
    )
    let utF103Reg = UARTFrameFormat.fromRegisters(
        profile: .mini103, clockHz: 8_000_000, brr: 0x0045,
        cr1: (1 << 15) | (1 << 13) | (1 << 10) | (1 << 9) | (1 << 3) | (1 << 2),
        cr2: (3 << 12)
    )
    let utTx115 = UARTFrameFormat.nominal(profile: .mini103, clockHz: 8_000_000, baudRate: 115_200)
    let utRx115 = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200)
    let utRxDriftOk = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 117_000)
    let utRxBadBaud = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 9_600)
    let utTxEven = UARTFrameFormat.nominal(profile: .mini103, clockHz: 8_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .even)
    let utRxOdd = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .odd)
    let utRx9N1 = UARTFrameFormat.nominal(profile: .xyd407, clockHz: 16_000_000, baudRate: 115_200, wordLength9Bit: true, parity: .none)

    let utOk = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: utTx115, rxFormat: utRx115)
    let utOkTol = UARTFrameTimingModel.analyzeFrame(txValue: 0x5A, txFormat: utTx115, rxFormat: utRxDriftOk)
    let utBadBaud = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: utTx115, rxFormat: utRxBadBaud)
    let utBadParity = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: utTxEven, rxFormat: utRxOdd)
    let utBadWord = UARTFrameTimingModel.analyzeFrame(txValue: 0xA5, txFormat: utTx115, rxFormat: utRx9N1)

    var utSim = UARTTimedLinkSimulator(wiringConnected: true)
    let utBurst: [UInt16] = [0x41, 0x42, 0x43, 0x44]
    var utPrevEnd: Int64 = 0
    var utBackToBackSequential = true
    for b in utBurst {
        let f = utSim.enqueueTx(fromNode: 0, value: b, atNS: 1_000, txFormat: utTx115, rxFormat: utRx115)
        if utPrevEnd > 0 && f.startNS != utPrevEnd { utBackToBackSequential = false }
        utPrevEnd = f.endNS
    }
    _ = utSim.advance(toNS: utPrevEnd)
    let utMid = utSim.enqueueTx(fromNode: 0, value: 0xEE, atNS: utPrevEnd + 5_000, txFormat: utTx115, rxFormat: utRx115)
    let utAborts = utSim.resetNode(0, atNS: (utMid.startNS + utMid.endNS) / 2)
    _ = utSim.advance(toNS: utMid.endNS + 100_000)
    let utPeerClean = utSim.receivedByNode[1] == utBurst
    let utPost = utSim.enqueueTx(fromNode: 0, value: 0x7F, atNS: utMid.endNS + 100_000, txFormat: utTx115, rxFormat: utRx115)
    _ = utSim.advance(toNS: utPost.endNS)

    let utMiswiredTopo = WiringTopology(
        nodes: [vwTestA, vwTestB],
        nets: [WiringNet(displayName: "TX_TX", busType: .uartTx, voltageDomain: .logic3V3, endpoints: [
            .init(nodeID: vwIdA, portID: "PA9", role: .driver),
            .init(nodeID: vwIdB, portID: "PA9", role: .driver)
        ])]
    )
    let utWireTxTx = UARTWiringResolver.evaluate(networkLink: .uart1, topology: utMiswiredTopo, firmwarePeripheral: "usart1")
    let utWirePortDiff = UARTWiringResolver.evaluate(networkLink: .uart2, topology: nil, firmwarePeripheral: "usart1")
    let utSnap = try MultiMCUUartTimingSnapshot.parse(
        "MULTIUART_TIMED 2 4 1 1 0 1 1 0|1 87000 F103 F407 A5 A5 115942 115108 86250 OK|2 174000 F407 F103 5A 5A 115108 115942 86875 OK"
    )

    try check(utDoc1Legacy && utDoc2Legacy && utReopened.network.uartTimingMode == .timedFrame
              && UARTTimingMode.byteStream.accuracyNote.contains("按字节")
              && UARTTimingMode.timedFrame.accuracyNote.contains("BRR/CR1/CR2")
              && utF407Reg.over8 && utF407Reg.parity == .even && utF407Reg.stopBits == .two
              && !utF103Reg.over8 && utF103Reg.parity == .odd && utF103Reg.stopBits == .oneAndHalf
              && utOk.delivered && utOk.sampledValue == 0xA5 && utOkTol.delivered
              && !utBadBaud.delivered && utBadBaud.mismatch == .baudRateDeviation && utBadBaud.framingError
              && !utBadParity.delivered && utBadParity.mismatch == .parityError && utBadParity.parityError
              && !utBadWord.delivered && utBadWord.mismatch == .wordLengthMismatch
              && utBackToBackSequential && utAborts.count == 1 && utAborts[0].mismatch == .transmitterResetMidFrame
              && utPeerClean && utSim.receivedByNode[1] == utBurst + [0x7F]
              && utWireTxTx.isMiswired && utWireTxTx.firmwarePeripheral == "usart1"
              && utWirePortDiff.isMiswired && utWirePortDiff.firmwarePeripheral == "usart1"
              && utSnap.deliveredFrames == 4 && utSnap.baudErrors == 1 && utSnap.resetAborts == 1
              && (try? MultiMCUUartTimingSnapshot.parse("BAD")) == nil,
              "多 MCU UART 时序：默认字节流兼容、BRR/OVER8/校验/停止位帧建模、波特率与校验不匹配检出、错接隔离、连续帧排队与中途复位清理")

    // 44. v0.38.2 多 MCU RS485：共享半双工总线语义、一主两从轮询、未寻址从机静默、广播无应答、重复地址与发送重叠显式冲突（不静默串行化）及恢复、单节点断连隔离、接线收发端追踪与详细快照解析
    var rsSim = MultiMCURS485BusSimulator(
        netID: "net-rs485-selftest",
        nodes: [
            RS485NodeConfig(nodeID: "m0", nodeName: "F407-Master", role: .master, stationAddress: 0),
            RS485NodeConfig(nodeID: "s1", nodeName: "F103-Slave1", role: .slave, stationAddress: 1),
            RS485NodeConfig(nodeID: "s2", nodeName: "F103-Slave2", role: .slave, stationAddress: 2)
        ]
    )
    let rsP1 = rsSim.pollSlave(masterID: "m0", targetAddress: 1)
    let rsP2 = rsSim.pollSlave(masterID: "m0", targetAddress: 2)
    let rsBcast = rsSim.pollSlave(masterID: "m0", targetAddress: 0, functionCode: 0x06)
    // 重复地址冲突：将 s2 临时改为站号 1，轮询 1 必触发显式冲突而不静默串行化
    rsSim.setStationAddress("s2", address: 1)
    let rsDup = rsSim.pollSlave(masterID: "m0", targetAddress: 1)
    // 恢复站号 2 后验证再次轮询可恢复
    rsSim.setStationAddress("s2", address: 2)
    let rsDupRec = rsSim.pollSlave(masterID: "m0", targetAddress: 2)
    // 发送重叠冲突：s1 与 s2 同时驱动总线，严禁静默串行化
    let rsT0 = rsSim.currentTimeNS + 500_000
    let rsStateBusy = rsSim.beginTransmit(nodeID: "s1", frame: RS485ModbusCodec.makeFrame(address: 1, function: 0x03, payload: [0x02, 0x00, 0x01]), at: rsT0)
    let rsStateCol = rsSim.beginTransmit(nodeID: "s2", frame: RS485ModbusCodec.makeFrame(address: 2, function: 0x03, payload: [0x02, 0x00, 0x02]), at: rsT0 + 200_000)
    let rsOvEv = rsSim.finishActiveTransmissions()
    let rsOvRec = rsSim.pollSlave(masterID: "m0", targetAddress: 1)
    // 单从机断连隔离与重连恢复
    rsSim.setNodeConnected("s2", connected: false)
    let rsIsoS1 = rsSim.pollSlave(masterID: "m0", targetAddress: 1)
    let rsIsoS2 = rsSim.pollSlave(masterID: "m0", targetAddress: 2)
    rsSim.setNodeConnected("s2", connected: true)
    let rsReconnS2 = rsSim.pollSlave(masterID: "m0", targetAddress: 2)
    let rsMetrics = rsSim.metrics
    let rsDetSnap = try MultiMCURS485DetailedSnapshot.parse(
        "MULTIRS485_ 3 12 1 2 0 2 8400000 12600000 450000 0 4|1 120000 F407-Master 6 1 0 0 0 010300010001D5CA|2 570000 F103-Slave1 5 1 0 0 450000 01030200117848|3 900000 F407-Master 6 0 1 0 0 000600010001181B|4 1500000 F103-Slave1+F103-Slave2 1 0 0 1 0 -"
    )
    let rsNodeRoundTrip = try JSONDecoder().decode(
        BoardNode.self,
        from: try JSONEncoder().encode(try BoardNode(profile: .mini103, name: "S1", url: mbFwS1URL, rs485StationAddress: 1))
    )

    try check(!rsP1.collided && rsP1.respondedNodeIDs == ["s1"] && rsP1.silentSlaveIDs == ["s2"]
              && !rsP2.collided && rsP2.respondedNodeIDs == ["s2"] && rsP2.silentSlaveIDs == ["s1"]
              && rsP1.requestEvent.wiringTrace.transmitterNodeID == "m0"
              && rsP1.requestEvent.wiringTrace.receiverNodeIDs == ["s1", "s2"]
              && rsSim.nodeStats(for: "s1")?.unaddressedSilences ?? 0 >= 1
              && rsSim.nodeStats(for: "s2")?.unaddressedSilences ?? 0 >= 1
              && !rsBcast.collided && !rsBcast.timedOut && rsBcast.responseEvent == nil && rsBcast.respondedNodeIDs.isEmpty
              && rsSim.nodeStats(for: "s1")?.broadcastRxCount == 1 && rsSim.nodeStats(for: "s2")?.broadcastRxCount == 1
              && rsDup.collided && rsDup.responseEvent?.kind == .collision
              && Set(rsDup.responseEvent?.wiringTrace.collidedDriverIDs ?? []) == Set(["s1", "s2"])
              && !rsDupRec.collided && rsDupRec.respondedNodeIDs == ["s2"]
              && rsStateBusy == .busy(driverNodeID: "s1") && rsStateCol.isCollision
              && rsOvEv?.kind == .collision && rsSim.currentBusState == .idle
              && !rsOvRec.collided && rsOvRec.respondedNodeIDs == ["s1"]
              && !rsIsoS1.timedOut && !rsIsoS1.collided && rsIsoS2.timedOut && !rsReconnS2.timedOut
              && rsMetrics.totalBusyNS > 0 && rsMetrics.totalIdleNS > 0 && rsMetrics.collisionCount == 2
              && rsMetrics.broadcastCount == 1 && (rsMetrics.averageResponseLatencyNS ?? 0) > 0
              && rsDetSnap.nodeCount == 3 && rsDetSnap.broadcastFrames == 1 && rsDetSnap.collisionCount == 2
              && rsDetSnap.isNodeDisconnected(2) && !rsDetSnap.isNodeDisconnected(1)
              && rsDetSnap.events.count == 4 && rsDetSnap.events[2].isBroadcast && rsDetSnap.events[3].collided
              && (try? MultiMCURS485DetailedSnapshot.parse("BAD")) == nil
              && rsNodeRoundTrip.rs485StationAddress == 1,
              "多 MCU RS485：共享半双工一主两从轮询、未寻址静默、广播无应答、重复地址与发送重叠冲突不串行化及恢复、断连隔离与快照解析")

    // 45. v0.38.3 多 MCU CAN：共享 v0.32.2 仲裁与错误状态机、节点独立邮箱/过滤器/接收队列、被动监听器不提供 ACK、缺应答错误路径与恢复及快照解析
    var canSim = MultiMCUCANBusSimulator(
        busName: "CAN1-SelfTest",
        nodes: [
            MultiMCUCANNodeConfig(nodeID: "tx_hi", nodeName: "F407-HighID", role: .normal),
            MultiMCUCANNodeConfig(nodeID: "tx_lo", nodeName: "F103-LowID", role: .normal),
            MultiMCUCANNodeConfig(
                nodeID: "rx_ok",
                nodeName: "F103-RX",
                role: .normal,
                filters: [
                    .standardMask(bankIndex: 0, id: 0x120, mask: 0x7FF, fifoIndex: 0),
                    .standardMask(bankIndex: 1, id: 0x300, mask: 0x7FF, fifoIndex: 1)
                ]
            ),
            MultiMCUCANNodeConfig(nodeID: "mon_ro", nodeName: "F103-Monitor", role: .listenOnly)
        ]
    )
    let canMonTxRejected = canSim.enqueueTx(nodeID: "mon_ro", id: 0x100, data: [0x01]) == nil
    let canEnqHi = canSim.enqueueTx(nodeID: "tx_hi", id: 0x300, data: [0xB2, 0x01]) != nil
    let canEnqLo = canSim.enqueueTx(nodeID: "tx_lo", id: 0x120, data: [0xA1, 0x02]) != nil
    let canR1 = canSim.runArbitrationRound(at: 100_000)
    let canHiTecAfterLoss = canSim.nodeState(for: "tx_hi")?.tec ?? -1
    let canR2 = canSim.runArbitrationRound(at: 350_000)
    let canRxState = canSim.nodeState(for: "rx_ok")!
    let canMonState = canSim.nodeState(for: "mon_ro")!
    // 去掉有效应答节点（断开 tx_lo 与 rx_ok，仅剩被动监听器 mon_ro 在线）验证 ACK 错误路径不误判 Bus-Off
    canSim.setNodeConnected("tx_lo", connected: false)
    canSim.setNodeConnected("rx_ok", connected: false)
    _ = canSim.enqueueTx(nodeID: "tx_hi", id: 0x301, data: [0xEE])
    var canNoAckSeen = true
    for step in 0..<20 {
        let r = canSim.runArbitrationRound(at: Int64(500_000 + step * 100_000))
        if r.acknowledged || !r.ackProviderIDs.isEmpty { canNoAckSeen = false }
    }
    let mcanErrPassive = canSim.nodeState(for: "tx_hi")!
    // 恢复有效应答节点 rx_ok 检查通信恢复
    canSim.setNodeConnected("rx_ok", connected: true)
    let canRecRound = canSim.runArbitrationRound(at: 3_000_000)
    let canAfterRec = canSim.nodeState(for: "tx_hi")!
    // 独立非 ACK 错误触发 Bus-Off 与显式恢复
    for _ in 0..<32 { _ = canSim.injectNonAckBusError(nodeID: "tx_hi", errorType: .bitDominant) }
    let canBusOffState = canSim.nodeState(for: "tx_hi")?.errorState
    let canBusOffRecovered = canSim.recoverBusOff(nodeID: "tx_hi")
    let canDetSnap = try MultiMCUCANDetailedSnapshot.parse(
        "MULTICAN_ 3 10 2 2 4 0 12 3 4 2 1|1 120000 F103-TX2 101 0 0 4 1 5 0 A1000001|2 370000 F407-TX1 201 0 0 4 0 0 3 B2000002"
    )
    let canNodeRT = try JSONDecoder().decode(
        BoardNode.self,
        from: try JSONEncoder().encode(try BoardNode(profile: .mini103, name: "CAN-Mon", url: mbFwCF103URL, canListenOnly: true))
    )
    try check(canMonTxRejected && canEnqHi && canEnqLo
              && canR1.winnerNodeID == "tx_lo" && canR1.winnerFrameID == 0x120
              && canR1.loserNodeIDs == ["tx_hi"] && canHiTecAfterLoss == 0
              && canR1.acknowledged && !canR1.ackProviderIDs.contains("mon_ro")
              && canR2.winnerNodeID == "tx_hi" && canR2.winnerFrameID == 0x300 && canR2.acknowledged
              && canRxState.filterHitCount == 2 && canRxState.rxDeliveredCount == 2
              && canRxState.fifo0.first?.sourceNodeID == "tx_lo" && canRxState.fifo1.first?.sourceNodeID == "tx_hi"
              && canMonState.rxDeliveredCount == 2 && canMonState.fifo0.first?.sourceNodeName == "F103-LowID"
              && canNoAckSeen && mcanErrPassive.lastError == .ack && mcanErrPassive.errorState == .errorPassive
              && mcanErrPassive.tec == 128 && mcanErrPassive.busOffCount == 0
              && canRecRound.acknowledged && canAfterRec.errorState == .errorActive && canAfterRec.tec == 127
              && canBusOffState == .busOff && canBusOffRecovered && canSim.nodeState(for: "tx_hi")?.errorState == .errorActive
              && canDetSnap.nodeCount == 3 && canDetSnap.isNodeListenOnly(2) && canDetSnap.isNodeDisconnected(1)
              && canDetSnap.ackErrors == 4 && canDetSnap.events.count == 2
              && (try? MultiMCUCANDetailedSnapshot.parse("BAD")) == nil
              && canNodeRT.canListenOnly == true,
              "多 MCU CAN：逐位仲裁与失败重试、独立邮箱/过滤器/接收队列、被动监听器无 ACK、缺应答错误与恢复及快照解析")

    // 46. v0.38.4 多 MCU I²C 和 SPI：从机能力确认与启动前拦截、独立 I²C/SPI 网络、递增数据缓冲与抓包核对、重复地址/NACK/错误片选/模式不匹配/双从机同时选中、F103 MMIO 单主剥离与快照解析
    let cap407I2C7 = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: .xyd407, mode: .sevenBitAddress).isSupported
    let cap103I2CStretch = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: .mini103, mode: .clockStretching).isSupported
    let cap103I2C10Bit = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: .mini103, mode: .tenBitAddress).isSupported
    let cap407SPI8 = MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: .xyd407, mode: .standardFullDuplex8Bit).isSupported
    let cap103SPITI = MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: .mini103, mode: .tiSynchronousMode).isSupported
    let cap407SPI16 = MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: .xyd407, mode: .frame16Bit).isSupported

    var i2cPreLaunchErr = false
    do {
        _ = try MultiMCUI2CNetworkSimulator(nodes: [
            MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
            MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-S", profile: .mini103, role: .slave, address7Bit: 0x21, slaveModes: [.tenBitAddress])
        ])
    } catch is MultiMCUSlaveCapabilityError {
        i2cPreLaunchErr = true
    }
    var spiPreLaunchErr = false
    do {
        _ = try MultiMCUSPINetworkSimulator(nodes: [
            MultiMCUSPINodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
            MultiMCUSPINodeConfig(nodeIndex: 1, nodeName: "F103-S", profile: .mini103, role: .slave, csChannel: 0, slaveModes: [.hardwareCRC])
        ])
    } catch is MultiMCUSlaveCapabilityError {
        spiPreLaunchErr = true
    }

    // 独立 I²C 网络仿真：单主多从、开漏线、Repeated START、时钟拉伸、递增数据核对、NACK、重复地址冲突
    var i2cSim = try MultiMCUI2CNetworkSimulator(nodes: [
        MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
        MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-S1", profile: .mini103, role: .slave, address7Bit: 0x21, slaveModes: [.sevenBitAddress, .clockStretching], clockStretchUS: 40, initialSeed: 0x20),
        MultiMCUI2CNodeConfig(nodeIndex: 2, nodeName: "F103-S2", profile: .mini103, role: .slave, address7Bit: 0x22, slaveModes: [.sevenBitAddress], clockStretchUS: 0, initialSeed: 0x50)
    ])
    let i2cOk = i2cSim.masterWriteThenRepeatedStartRead(address: 0x21, registerOffset: 0x04, readCount: 4)
    let i2cCapturedReadBytes = i2cOk.events.compactMap { $0.kind == .dataRead ? $0.byte : nil }
    let i2cS1Snap = i2cOk.slaveSnapshots.first(where: { $0.nodeIndex == 1 })
    let i2cNack = i2cSim.masterReadIncrementing(address: 0x5A, count: 2)
    i2cSim.setPullUp(scl: false, sda: true)
    let i2cOdFault = i2cSim.masterReadIncrementing(address: 0x21, count: 2)
    i2cSim.setPullUp(scl: true, sda: true)
    var i2cDupSim = try MultiMCUI2CNetworkSimulator(nodes: [
        MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
        MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-S1", profile: .mini103, role: .slave, address7Bit: 0x21),
        MultiMCUI2CNodeConfig(nodeIndex: 2, nodeName: "F103-S2", profile: .mini103, role: .slave, address7Bit: 0x21)
    ])
    let i2cDup = i2cDupSim.masterReadIncrementing(address: 0x21, count: 2)

    // 独立 SPI 网络仿真：显式四线与各自 CS、Mode 0–3、递增数据核对、错误片选、模式不匹配、双从机同时选中
    var spiSim = try MultiMCUSPINetworkSimulator(nodes: [
        MultiMCUSPINodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master, mode: .mode0),
        MultiMCUSPINodeConfig(nodeIndex: 1, nodeName: "F103-S1", profile: .mini103, role: .slave, mode: .mode0, csChannel: 0, initialSeed: 0x40),
        MultiMCUSPINodeConfig(nodeIndex: 2, nodeName: "F103-S2", profile: .mini103, role: .slave, mode: .mode3, csChannel: 1, initialSeed: 0x80)
    ])
    let spiOk = spiSim.transfer(assertedCSChannels: [0], masterTxBytes: [0x01, 0x02, 0x03, 0x04])
    let spiS1Snap = spiOk.slaveSnapshots.first(where: { $0.nodeIndex == 1 })
    let spiWrongCS = spiSim.transfer(assertedCSChannels: [3], masterTxBytes: [0xAA, 0xBB])
    let spiMismatch = spiSim.transfer(assertedCSChannels: [1], masterTxBytes: [0x11, 0x22])
    let spiDualCS = spiSim.transfer(assertedCSChannels: [0, 1], masterTxBytes: [0x55, 0x66])

    // BoardNetwork 启动前拦截 + F103 单主 MMIO 剥离 + 拓扑迁移 + 快照解析
    let i2cNetValid = BoardNetwork(nodes: [
        try BoardNode(profile: .xyd407, name: "M", url: mdF407URL, i2cRole: .master),
        try BoardNode(profile: .mini103, name: "S1", url: mdF103URL, i2cRole: .slave, i2cAddress: 0x21, i2cSlaveModes: [.sevenBitAddress, .clockStretching], i2cClockStretchUS: 40)
    ], link: .i2c1)
    let i2cNetBad = BoardNetwork(nodes: [
        try BoardNode(profile: .xyd407, name: "M", url: mdF407URL, i2cRole: .master),
        try BoardNode(profile: .mini103, name: "S1", url: mdF103URL, i2cRole: .slave, i2cAddress: 0x21, i2cSlaveModes: [.smbusAlert])
    ], link: .i2c1)
    let spiNetValid = BoardNetwork(nodes: [
        try BoardNode(profile: .xyd407, name: "M", url: mdF407URL, spiRole: .master, spiMode: .mode0),
        try BoardNode(profile: .mini103, name: "S1", url: mdF103URL, spiRole: .slave, spiMode: .mode0, spiCSChannel: 0, spiSlaveModes: [.standardFullDuplex8Bit])
    ], link: .spi1)
    var i2cBoardValidateRejected = false
    do { try i2cNetBad.validate() } catch is MultiMCUSlaveCapabilityError { i2cBoardValidateRejected = true }

    let tmpReplDir = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-repl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpReplDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpReplDir) }
    let f103ReplRes = Board.asset("MinimumF103", "repl")!
    let strippedI2CRepl = tmpReplDir.appendingPathComponent("f103-i2c.repl")
    let strippedSPIRepl = tmpReplDir.appendingPathComponent("f103-spi.repl")
    try BoardNetwork.preparePlatformRepl(resource: f103ReplRes, profile: .mini103, link: .i2c1, destination: strippedI2CRepl)
    try BoardNetwork.preparePlatformRepl(resource: f103ReplRes, profile: .mini103, link: .spi1, destination: strippedSPIRepl)
    let strippedI2CText = try String(contentsOf: strippedI2CRepl, encoding: .utf8)
    let strippedSPIText = try String(contentsOf: strippedSPIRepl, encoding: .utf8)

    let i2cTopoMig = WiringTopologyMigrator.migrate(from: i2cNetValid)
    let spiTopoMig = WiringTopologyMigrator.migrate(from: spiNetValid)
    let i2cDetSnap = try MultiMCUI2CDetailedSnapshot.parse(
        "MULTII2C_ 3 3 1 1 1 1 4 0|1 10000 F407-M 21 1 1 0 160 20212223|2 20000 F407-M 5A 1 0 0 0 -|3 30000 F103-S1+F103-S2 21 1 0 1 0 -"
    )
    let spiDetSnap = try MultiMCUSPIDetailedSnapshot.parse(
        "MULTISPI_ 3 4 1 1 1 1|1 10000 F407-M 1 0 0 0 0 A1A2A3A4 40414243|2 20000 F407-M 8 0 1 0 0 A1A2 FFFF|3 30000 F407-M 1 0 0 1 0 A1A2 B5B4|4 40000 F407-M 3 0 0 0 1 A1A2 E1E0"
    )
    let i2cNodeRT = try JSONDecoder().decode(BoardNode.self, from: try JSONEncoder().encode(i2cNetValid.nodes[1]))
    let spiNodeRT = try JSONDecoder().decode(BoardNode.self, from: try JSONEncoder().encode(spiNetValid.nodes[1]))

    try check(cap407I2C7 && cap103I2CStretch && !cap103I2C10Bit && cap407SPI8 && !cap103SPITI && !cap407SPI16
              && i2cPreLaunchErr && spiPreLaunchErr && i2cBoardValidateRejected
              && i2cOk.acked && i2cOk.repeatedStartUsed && i2cOk.openDrainValid
              && i2cOk.clockStretchCount == 4 && i2cOk.totalStretchUS == 160
              && i2cOk.masterRxBuffer == [0x20, 0x21, 0x22, 0x23]
              && i2cS1Snap?.txGeneratedBytes == i2cOk.masterRxBuffer
              && i2cCapturedReadBytes == i2cOk.masterRxBuffer
              && !i2cNack.acked && !i2cNack.duplicateAddressConflict && i2cNack.masterRxBuffer.isEmpty
              && !i2cOdFault.openDrainValid
              && i2cDup.duplicateAddressConflict && !i2cDup.acked
              && !spiOk.wrongCSUnaddressed && !spiOk.modeMismatchDetected && !spiOk.dualCSContentionDetected
              && spiOk.masterRxBuffer == [0x40, 0x41, 0x42, 0x43]
              && spiS1Snap?.txGeneratedBytes == spiOk.masterRxBuffer
              && spiOk.capture.misoBytes == spiOk.masterRxBuffer
              && spiWrongCS.wrongCSUnaddressed && spiWrongCS.masterRxBuffer == [0xFF, 0xFF]
              && spiMismatch.modeMismatchDetected && spiMismatch.masterRxBuffer != [0x80, 0x81]
              && spiDualCS.dualCSContentionDetected && spiDualCS.selectedSlaveIndices == [1, 2]
              && !strippedI2CText.contains("\ni2c1:") && strippedI2CText.contains("spi1:")
              && !strippedSPIText.contains("\nspi1:") && strippedSPIText.contains("i2c1:")
              && i2cTopoMig.topology.inferredLegacyLink() == .i2c1 && i2cTopoMig.topology.validate().isValid
              && spiTopoMig.topology.inferredLegacyLink() == .spi1 && spiTopoMig.topology.validate().isValid
              && i2cDetSnap.repeatedStarts == 1 && i2cDetSnap.duplicateAddressConflicts == 1 && i2cDetSnap.events.count == 3
              && spiDetSnap.wrongCSCount == 1 && spiDetSnap.modeMismatchCount == 1 && spiDetSnap.dualCSContentionCount == 1 && spiDetSnap.events.count == 4
              && (try? MultiMCUI2CDetailedSnapshot.parse("BAD")) == nil
              && (try? MultiMCUSPIDetailedSnapshot.parse("BAD")) == nil
              && i2cNodeRT.i2cAddress == 0x21 && i2cNodeRT.i2cClockStretchUS == 40
              && spiNodeRT.spiMode == .mode0 && spiNodeRT.spiCSChannel == 0,
              "多 MCU I²C 和 SPI：从机能力确认与启动前拦截、递增数据缓冲与抓包核对、Repeated START/时钟拉伸/开漏线、重复地址/NACK/错误片选/模式不匹配/双从机竞争与快照解析")

    // 47. v0.39.0 统一虚拟时间与同步调试：Renode 同步命令固化、下一次可见事件推进与仲裁、暂停/继续/单步/停止零提前投递、零延迟事件循环守卫、10 次冷启动重放对比与首个差异定位、4 节点联合样例引脚复用/收发器/隔离网络前检与重放
    let syncCfg = RenodeSyncConfiguration(globalQuantumUS: 500, serialExecution: true, randomSeed: 42, maxZeroDelayEventsPerTimestamp: 12)
    let syncCmds = syncCfg.renodeSyncCommands()
    var syncEng = MultiMCUSyncTimeEngine(nodeNames: ["F407-M", "F103-1", "F103-2"], syncConfig: syncCfg)
    syncEng.scheduleMessage(sourceNodeIndex: 2, targetNodeIndex: 0, channel: "CAN1", payloadHex: "0201", propagationDelayNS: 300_000, priorityKey: 0x201)
    syncEng.scheduleMessage(sourceNodeIndex: 1, targetNodeIndex: 0, channel: "CAN1", payloadHex: "0101", propagationDelayNS: 300_000, priorityKey: 0x101)
    // 暂停、继续、单节点步进与提前检查：绝不提前投递未到期消息
    syncEng.pause(reason: .userPause)
    syncEng.resume()
    let stepFreezeDelivered = try syncEng.stepSingleNode(nodeIndex: 0, instructions: 3, policy: .freezePeersAndHoldInFlight)
    let noPrematureBeforeSync = (syncEng.deliveredByNode[0]?.isEmpty ?? true) && syncEng.currentVirtualTimeNS == 0
    let syncDelivered = try syncEng.advanceToNextVisibleEvent()
    let syncArb = syncEng.trace.first(where: { $0.kind == .arbitrationResolved })?.arbitration
    syncEng.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "RS485", payloadHex: "AA55", propagationDelayNS: 1_000_000, priorityKey: 1)
    syncEng.stop()
    let noPrematureAfterStop = (syncEng.deliveredByNode[1]?.isEmpty ?? true) && syncEng.prematureDeliveryCount == 0

    // 零延迟事件循环守卫
    var syncLoopEng = MultiMCUSyncTimeEngine(nodeNames: ["A", "B"], syncConfig: syncCfg)
    syncLoopEng.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "ZERO_LOOP", payloadHex: "FF", propagationDelayNS: 0, triggersZeroDelayCascade: true)
    var syncLoopCaught = false
    do {
        _ = try syncLoopEng.advanceToNextVisibleEvent()
    } catch let err as ZeroDelayLoopGuardError {
        syncLoopCaught = (err.limit == 12 && err.countAtTimestamp == 13 && syncLoopEng.zeroDelayLoopTriggered && syncLoopEng.lastPauseReason == .zeroDelayLoopGuard)
    }

    // 4 节点联合样例（F407 主站 + RS485 双 F103 + CAN 第四 F407 + 隔离虚拟交换机 MQTT/Modbus TCP）前检与 10 次冷启动重放
    let jointValidIssues = JointCoSimPinTransceiverValidator.validate(.standardFourNode)
    var jointConflictNodes = JointCoSimTopologySpec.standardFourNode.nodes
    jointConflictNodes[0] = JointCoSimNodeBlueprint(
        nodeIndex: 0, name: "F407-冲突", profile: .xyd407, role: .f407MasterGateway,
        rs485StationAddress: 0, canNodeID: 0x101,
        pinBindings: [
            JointCoSimPinBinding(peripheral: "RS485_USART2", signal: "TX", pin: "PA2", alternateFunction: 7),
            JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "MDIO", pin: "PA2", alternateFunction: 11)
        ],
        transceivers: ["RS485-SP3485", "RS485-SP3485"]
    )
    let jointBadIssues = JointCoSimPinTransceiverValidator.validate(
        JointCoSimTopologySpec(
            name: "BadJoint",
            nodes: jointConflictNodes,
            virtualNetwork: JointCoSimVirtualNetworkConfig(isolatedLocalOnly: false)
        )
    )
    let jointBadKinds = Set(jointBadIssues.map(\.kind))
    let (jointRuns, jointReplayRep) = try JointCoSimScenarioRunner.runColdReplaySuite(count: 10, syncConfig: syncCfg)

    // 故意篡改 Run #6 事件载荷验证精准输出首个差异
    var tamperedJoint = jointRuns
    var badEvs = tamperedJoint[6].events
    badEvs[3] = NormalizedSyncEvent(
        sequence: badEvs[3].sequence, virtualTimeNS: badEvs[3].virtualTimeNS,
        nodeIndex: badEvs[3].nodeIndex, nodeName: badEvs[3].nodeName,
        kind: badEvs[3].kind, channel: badEvs[3].channel, payloadHex: "BADC0FFE"
    )
    tamperedJoint[6] = SyncReplayRunTrace(
        runIndex: 6, randomSeed: tamperedJoint[6].randomSeed, globalQuantumUS: tamperedJoint[6].globalQuantumUS,
        events: badEvs, sramDigests: tamperedJoint[6].sramDigests
    )
    let tamperedDiff = SyncReplayComparator.compare(runs: tamperedJoint)

    try check(syncCmds == ["emulation SetGlobalSerialExecution true", "emulation SetGlobalQuantum \"0.000500\"", "emulation SetSeed 42"]
              && stepFreezeDelivered.isEmpty && noPrematureBeforeSync && noPrematureAfterStop
              && syncEng.currentVirtualTimeNS == 300_000
              && syncDelivered.map(\.payloadHex) == ["0101", "0201"]
              && syncArb?.winnerNodeIndex == 1 && syncArb?.loserNodeIndices == [2]
              && syncLoopCaught
              && jointValidIssues.isEmpty
              && jointBadKinds.contains(.pinMultiplexConflict)
              && jointBadKinds.contains(.duplicateTransceiver)
              && jointBadKinds.contains(.hostNetworkForbidden)
              && jointReplayRep.totalRuns == 10 && jointReplayRep.matchedRuns == 10
              && jointReplayRep.isDeterministic && jointReplayRep.firstDivergence == nil
              && jointReplayRep.baselineSRAMDigests.count == 4
              && !tamperedDiff.isDeterministic
              && tamperedDiff.firstDivergence?.runIndex == 6
              && tamperedDiff.firstDivergence?.kind == .messagePayloadMismatch
              && tamperedDiff.firstDivergence?.eventIndex == 3,
              "统一虚拟时间与同步调试：Renode 同步命令固化、可见事件推进与仲裁、暂停/单步零提前投递、零延迟循环守卫、10 次冷启动重放与首个差异定位及 4 节点联合样例前检")

    // 48. v0.40.0 示波器 2.0：固定采集区间、缺失原因区分、按像素极值包络降采样（含 1 s 内单个 2 µs 窄脉冲桶内与跨桶边界）、总/交流 RMS、探头衰减、来源标注与旧工程兼容
    let s20Gpio = TraceSource.gpio(Pin("PA0")!)
    let s20Analog = TraceSource.analog(Pin("PC0")!)

    // (1) 恒定 1.650 V：Vpp 0、总 RMS 1.650 V、交流 RMS 0 V、频率 nil（绝非 0 Hz），探头 ×10 等比缩放
    var s20ConstInit = Array(repeating: Int32(0), count: 262)
    s20ConstInit[s20Analog.id] = 1650
    let s20ConstFrame = TraceFrame(state: .complete, start: 0, end: 10_000_000, trigger: nil,
                                   overwritten: 0, availableFrom: 0, omitted: 0, initial: s20ConstInit, events: [])
    let s20ConstM = s20ConstFrame.measureScope(s20Analog)
    let s20ConstM10 = s20ConstFrame.measureScope(s20Analog, probeAttenuation: 10.0)

    // (2) 1 kHz、25% 占空比方波：周期 1 ms、高脉宽 250 µs；0–3.3 V 模型模拟整周期总 RMS 1.65 V；GPIO 标为逻辑电平
    var s20SqDigEv: [TraceEvent] = []
    var s20SqAnaEv: [TraceEvent] = []
    for c in 0..<4 {
        let base = Int64(c) * 1_000_000
        s20SqDigEv.append(TraceEvent(time: base, source: s20Gpio.id, value: 1))
        s20SqDigEv.append(TraceEvent(time: base + 250_000, source: s20Gpio.id, value: 0))
        s20SqAnaEv.append(TraceEvent(time: base, source: s20Analog.id, value: 3300))
        s20SqAnaEv.append(TraceEvent(time: base + 250_000, source: s20Analog.id, value: 0))
    }
    let s20SqDigM = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                               overwritten: 0, availableFrom: 0, omitted: 0,
                               initial: Array(repeating: 0, count: 262), events: s20SqDigEv).measureScope(s20Gpio)
    let s20SqAnaM = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                               overwritten: 0, availableFrom: 0, omitted: 0,
                               initial: Array(repeating: 0, count: 262), events: s20SqAnaEv).measureScope(s20Analog)

    // (3) 1 kHz、1.65 V 偏置、1.0 V 峰值正弦：Vpp 2.0 V、总 RMS ~1.795 V、交流 RMS ~0.707 V、频率 1000 Hz
    var s20SineEv: [TraceEvent] = []
    for i in 0..<4000 {
        let phase = 2.0 * Double.pi * Double(i) / 1000.0
        s20SineEv.append(TraceEvent(time: Int64(i) * 1_000, source: s20Analog.id, value: Int32((1650.0 + 1000.0 * sin(phase)).rounded())))
    }
    let s20SineM = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                              overwritten: 0, availableFrom: 0, omitted: 0,
                              initial: s20ConstInit, events: s20SineEv).measureScope(s20Analog)

    // (4) 1 s 内单个 2 µs 窄脉冲：桶内与跨桶边界在 320/960/1920 px 宽度下均可见，完整记录恢复 2000 ns 脉宽且频率 nil
    let s20PulseInside = TraceFrame(state: .complete, start: 0, end: 1_000_000_000, trigger: nil,
                                    overwritten: 0, availableFrom: 0, omitted: 0,
                                    initial: Array(repeating: 0, count: 262),
                                    events: [TraceEvent(time: 500_100_000, source: s20Gpio.id, value: 1),
                                             TraceEvent(time: 500_102_000, source: s20Gpio.id, value: 0)])
    let s20PulseBoundary = TraceFrame(state: .complete, start: 0, end: 1_000_000_000, trigger: nil,
                                      overwritten: 0, availableFrom: 0, omitted: 0,
                                      initial: Array(repeating: 0, count: 262),
                                      events: [TraceEvent(time: 499_999_000, source: s20Gpio.id, value: 1),
                                               TraceEvent(time: 500_001_000, source: s20Gpio.id, value: 0)])
    let s20PulseM1 = s20PulseInside.measureScope(s20Gpio)
    let s20PulseM2 = s20PulseBoundary.measureScope(s20Gpio)
    var s20PulseVisibleAll = true
    for pf in [s20PulseInside, s20PulseBoundary] {
        for w in [320, 960, 1920] {
            let dec = ScopeDisplayDecimator.decimate(series: pf.series(s20Gpio), source: s20Gpio, window: 0...1_000_000_000, pixelWidth: w)
            let peakRaw = dec.segments.flatMap { $0 }.map(\.rawValue).max() ?? 0
            if peakRaw != 1 || dec.transitionMarkers.isEmpty { s20PulseVisibleAll = false }
        }
    }

    // (5) 预览省略重算（同批次通过、异批次拒绝）、前段覆盖不补零、中途缺口不跨缺口连线、旧工程配置向后兼容
    let s20PreviewOmit = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                                    overwritten: 0, availableFrom: 0, omitted: 10,
                                    initial: Array(repeating: 0, count: 262), events: Array(s20SqDigEv.prefix(1)))
    let s20FullSq = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                               overwritten: 0, availableFrom: 0, omitted: 0,
                               initial: Array(repeating: 0, count: 262), events: s20SqDigEv)
    let s20OtherBatch = TraceFrame(state: .complete, start: 10, end: 4_000_010, trigger: nil,
                                   overwritten: 0, availableFrom: 10, omitted: 0,
                                   initial: Array(repeating: 0, count: 262), events: s20SqDigEv)
    let s20OmitNoRaw = s20PreviewOmit.measureScope(s20Gpio)
    let s20OmitWrong = s20PreviewOmit.measureScope(s20Gpio, fullFrameProvider: { s20OtherBatch })
    let s20OmitOk = s20PreviewOmit.measureScope(s20Gpio, fullFrameProvider: { s20FullSq })
    let s20OverFrame = TraceFrame(state: .complete, start: 0, end: 2_000_000, trigger: nil,
                                  overwritten: 55, availableFrom: 600_000, omitted: 0,
                                  initial: Array(repeating: 1, count: 262), events: [])
    let s20OverM = s20OverFrame.measureScope(s20Gpio, window: 0...2_000_000)
    let s20GapFrame = TraceFrame(state: .complete, start: 0, end: 1_000_000, trigger: nil,
                                 overwritten: 0, availableFrom: 0, omitted: 0,
                                 initial: Array(repeating: 1, count: 262),
                                 events: [TraceEvent(time: 300_000, source: s20Gpio.id, value: Int32.min),
                                          TraceEvent(time: 600_000, source: s20Gpio.id, value: 1)])
    let s20GapDec = ScopeDisplayDecimator.decimate(series: s20GapFrame.series(s20Gpio), source: s20Gpio, window: 0...1_000_000, pixelWidth: 320)
    let s20LegacySettingsJSON = """
    {"logic":false,"decoder":"UART","decoderPins":[null,null,null,null],"baud":115200,"bits":8,"stops":1,"spiMode":0,"parity":"无","msb":true,"csHigh":false,"scopeConfig":{"sources":[36,0],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"logicConfig":{"sources":[0,36],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"styles":{"0":{"name":"CH1","volts":1.0,"shift":0.5}},"scopeCursors":[0.3,0.7],"logicCursors":[0.3,0.7],"scopeZoom":0,"logicZoom":0}
    """
    let s20LegacySettings = try JSONDecoder().decode(InstrumentSettings.self, from: Data(s20LegacySettingsJSON.utf8))

    try check(s20ConstM.integrity.isComplete && abs((s20ConstM.peakToPeakVolts ?? -1) - 0.0) < 1e-9
              && abs((s20ConstM.totalRMSVolts ?? 0) - 1.650) < 1e-6 && abs((s20ConstM.acRMSVolts ?? -1) - 0.0) < 1e-9
              && s20ConstM.frequencyHz == nil && abs((s20ConstM10.totalRMSVolts ?? 0) - 16.50) < 1e-5
              && s20SqDigM.signalOrigin == .digitalLogicLevel && !s20SqDigM.signalOrigin.isRealAnalogVoltage
              && s20SqDigM.periodNS == 1_000_000 && s20SqDigM.highPulseNS == 250_000
              && abs((s20SqAnaM.totalRMSVolts ?? 0) - 1.65) < 1e-3
              && abs((s20SineM.peakToPeakVolts ?? 0) - 2.0) < 0.005
              && abs((s20SineM.totalRMSVolts ?? 0) - 1.7951) < 0.005
              && abs((s20SineM.acRMSVolts ?? 0) - 0.7071) < 0.005
              && abs((s20SineM.frequencyHz ?? 0) - 1000.0) < 2.0
              && s20PulseM1.highPulseNS == 2_000 && s20PulseM1.frequencyHz == nil
              && s20PulseM2.highPulseNS == 2_000 && s20PulseM2.frequencyHz == nil
              && s20PulseVisibleAll
              && s20OmitNoRaw.integrity.reason == .previewOmitted && s20OmitNoRaw.frequencyHz == nil
              && !s20OmitWrong.usedFullRawRecord && s20OmitWrong.integrity.reason == .previewOmitted
              && s20OmitOk.usedFullRawRecord && s20OmitOk.periodNS == 1_000_000
              && s20OverM.integrity.reason == .bufferOverwritten && s20OverM.integrity.availableFrom == 600_000
              && abs((s20OverM.minVolts ?? 0) - 3.3) < 1e-6
              && s20GapDec.segments.count == 2 && !s20GapDec.gapRanges.isEmpty
              && s20LegacySettings.styles[0]?.probeAttenuation == 1.0 && s20LegacySettings.scopeEnvelopeDecimation,
              "示波器 2.0：恒定直流/方波/正弦/2 µs 窄脉冲验收矩阵、320/960/1920 px 极值包络降采样、预览省略同批重算、前段覆盖与缺口不补零及旧工程兼容")

    // 49. v0.40.1 逻辑分析仪 2.0：16 路时间戳+变化位掩码存储、同时翻转、连续短脉冲与跨块事件、通道分组总线数值、多条件触发、丢失区间不跨缺口合成脉冲与 VCD 核对
    let laSources = Array(TraceSource.pins.prefix(16))
    let laBlank = Array(repeating: Int32(0), count: 262)

    // (1) 16 路同时翻转聚合 + 时间块索引随机点查 + VCD 核对
    var laSimEvents: [TraceEvent] = []
    for src in laSources { laSimEvents.append(TraceEvent(time: 1_000, source: src.id, value: 1)) }
    for (idx, src) in laSources.enumerated() where idx % 2 == 0 {
        laSimEvents.append(TraceEvent(time: 2_500, source: src.id, value: 0))
    }
    let laSimStore = LogicCaptureStore(
        frame: TraceFrame(state: .complete, start: 0, end: 10_000, trigger: 1_000,
                          overwritten: 0, availableFrom: 0, omitted: 0, initial: laBlank, events: laSimEvents),
        sources: laSources, blockDurationNS: 2_000
    )
    let laSimVCD = laSimStore.exportVCD()

    // (2) 连续短脉冲（20×50 ns）+ 跨采集块长脉冲（[4_500, 7_500) = 3_000 ns）
    var laPulseEvents: [TraceEvent] = []
    var laT: Int64 = 900
    for _ in 0..<20 {
        laPulseEvents.append(TraceEvent(time: laT, source: laSources[0].id, value: 1))
        laPulseEvents.append(TraceEvent(time: laT + 50, source: laSources[0].id, value: 0))
        laT += 100
    }
    laPulseEvents.append(TraceEvent(time: 4_500, source: laSources[0].id, value: 1))
    laPulseEvents.append(TraceEvent(time: 7_500, source: laSources[0].id, value: 0))
    let laPulseStore = LogicCaptureStore(
        frame: TraceFrame(state: .complete, start: 0, end: 10_000, trigger: nil,
                          overwritten: 0, availableFrom: 0, omitted: 0, initial: laBlank, events: laPulseEvents),
        sources: Array(laSources.prefix(2)), blockDurationNS: 1_000
    )
    let laShortHigh = laPulseStore.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true, minWidthNS: 40, maxWidthNS: 60))
    let laLongHigh = laPulseStore.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true, minWidthNS: 2_000))

    // (3) 通道分组总线数值 + 多条件触发（AND + minHoldNS / OR）
    let laBusEvents: [TraceEvent] = [
        TraceEvent(time: 1_000, source: laSources[0].id, value: 1),
        TraceEvent(time: 1_000, source: laSources[2].id, value: 1),
        TraceEvent(time: 2_000, source: laSources[1].id, value: 1),
        TraceEvent(time: 2_000, source: laSources[3].id, value: 1),
        TraceEvent(time: 2_200, source: laSources[3].id, value: 0),
        TraceEvent(time: 4_000, source: laSources[3].id, value: 1)
    ]
    let laBusStore = LogicCaptureStore(
        frame: TraceFrame(state: .complete, start: 0, end: 8_000, trigger: nil,
                          overwritten: 0, availableFrom: 0, omitted: 0, initial: laBlank, events: laBusEvents),
        sources: Array(laSources.prefix(4)), blockDurationNS: 1_500
    )
    let laGroupHex = LogicChannelGroup(name: "DATA4", sourceIDs: laSources.prefix(4).map(\.id), msbFirst: false, radix: .hex)
    let laGroupSigned = LogicChannelGroup(name: "S4", sourceIDs: laSources.prefix(4).map(\.id), msbFirst: false, radix: .signedDecimal)
    let laBusHex = laBusStore.busSegments(for: laGroupHex).map(\.formattedValue)
    let laBusSigned = laBusStore.busSegments(for: laGroupSigned).map(\.formattedValue)
    let laTrigHold = laBusStore.evaluateTrigger(LogicMultiTriggerCondition(channelConditions: [0: .high, 2: .high, 3: .rising], requireAll: true, minHoldNS: 1_000))
    let laTrigOr = laBusStore.evaluateTrigger(LogicMultiTriggerCondition(channelConditions: [0: .rising, 3: .falling], requireAll: false))

    // (4) 缓冲溢出前段覆盖 + 中途未知缺口：报告丢失区间、绝不跨缺口合成脉冲、VCD 输出 x 与 lost_ranges
    let laGapEvents: [TraceEvent] = [
        TraceEvent(time: 2_500, source: laSources[0].id, value: 1),
        TraceEvent(time: 3_000, source: laSources[0].id, value: 0),
        TraceEvent(time: 4_000, source: laSources[0].id, value: 1),
        TraceEvent(time: 4_500, source: laSources[0].id, value: Int32.min),
        TraceEvent(time: 6_000, source: laSources[0].id, value: 0),
        TraceEvent(time: 7_000, source: laSources[0].id, value: 1),
        TraceEvent(time: 7_400, source: laSources[0].id, value: 0)
    ]
    let laGapStore = LogicCaptureStore(
        frame: TraceFrame(state: .complete, start: 0, end: 10_000, trigger: nil,
                          overwritten: 128, availableFrom: 2_000, omitted: 0, initial: laBlank, events: laGapEvents),
        sources: Array(laSources.prefix(2)), blockDurationNS: 2_000
    )
    let laGapPulses = laGapStore.filterPulses(channelIndex: 0, filter: LogicPulseFilter(high: true))
    let laGapVCD = laGapStore.exportVCD(groups: [laGroupHex])

    try check(laSimStore.transitions.count == 2
              && laSimStore.transitions[0].changedMask == 0xFFFF && laSimStore.transitions[0].valueMask == 0xFFFF
              && laSimStore.transitions[1].changedMask == 0x5555 && laSimStore.transitions[1].valueMask == 0xAAAA
              && laSimStore.state(at: 2_500)?.valueMask == 0xAAAA
              && laSimVCD.contains("$var wire 1 c15 \(laSources[15].name) $end") && laSimVCD.contains("#1000\n1c0\n")
              && laPulseStore.blocks.count == 10
              && laPulseStore.edgeCount(channelIndex: 0, direction: .either) == 42
              && laShortHigh.count == 20 && laShortHigh.allSatisfy { $0.widthNS == 50 }
              && laLongHigh.count == 1 && laLongHigh[0].widthNS == 3_000 && laLongHigh[0].crossesBlockBoundary
              && laBusHex == ["0x0", "0x5", "0xF", "0x7", "0xF"] && laBusSigned[2] == "-1"
              && laTrigHold.map(\.timeNS) == [4_000] && laTrigOr.map(\.timeNS) == [1_000, 2_200]
              && laGapStore.hasLostData && laGapStore.lostRanges.count == 2
              && laGapStore.lostRanges[0].reason == .bufferOverwritten && laGapStore.lostRanges[0].endNS == 2_000
              && laGapStore.lostRanges[1].reason == .unknownSignalGap && laGapStore.lostRanges[1].startNS == 4_500 && laGapStore.lostRanges[1].endNS == 6_000
              && laGapStore.state(at: 1_000) == nil
              && laGapPulses.map(\.widthNS) == [500, 400]
              && laGapStore.edgeCount(channelIndex: 0, direction: .either) == 5
              && laGapVCD.contains("overwritten=128 available_from_ns=2000")
              && laGapVCD.contains("#0\n$dumpvars\nxc0\nxc1\n$end")
              && laGapVCD.contains("#4500\nxc0")
              && s20LegacySettings.logicGroups.isEmpty,
              "逻辑分析仪 2.0：16 路时间戳+变化位掩码存储、同时翻转、连续短脉冲与跨块事件、通道分组总线数值、多条件触发、丢失区间不跨缺口合成脉冲与 VCD 核对")

    // 50. v0.40.2 信号发生器 2.0：扫频/相位/偏置/突发/CSV、模拟量与数字线驱动约束、ADC/TIM 固件换算对照、超量程/过高频率/非法数据/推挽争用拦截及停止取消恢复无遗留事件
    let sgPhaseSpec = GeneratorAnalogSpec(
        shape: .sine, offsetMillivolts: 1650, amplitudePeakToPeakMillivolts: 2000,
        frequencyHz: 1000, phaseDegrees: 90
    )
    try sgPhaseSpec.validate()
    let sgMv0 = sgPhaseSpec.evaluateMillivolts(atNS: 0) ?? -1
    let sgAdcExpected = UInt32((sgMv0 * 4095 + 1650) / 3300)
    let sgAdcOk = GeneratorVerificationComparison.compareADC(targetMillivolts: sgMv0, observedRaw12Bit: sgAdcExpected)
    let sgAdcBad = GeneratorVerificationComparison.compareADC(targetMillivolts: sgMv0, observedRaw12Bit: sgAdcExpected + 15)

    let sgLinSweep = GeneratorSweepSpec(startHz: 100, endHz: 1000, durationNS: 100_000_000, mode: .linear, repeatSweep: false)
    let sgLogSweep = GeneratorSweepSpec(startHz: 100, endHz: 1000, durationNS: 100_000_000, mode: .logarithmic, repeatSweep: false)
    try sgLinSweep.validate(maxFrequencyHz: 50_000)
    try sgLogSweep.validate(maxFrequencyHz: 50_000)

    let sgDigBurst = GeneratorDigitalBurstSpec(idleHigh: false, widthNS: 25_000, gapNS: 75_000, pulseCount: 4, driveMode: .pushPull)
    var sgEngine = VirtualSignalGeneratorEngine()
    try sgEngine.startDigitalBurst(
        channelID: "sg-pa0", pin: "PA0", burst: sgDigBurst,
        preAttachState: .digital(pin: "PA0", high: false, driveMode: .pushPull, previousOwner: nil)
    )
    let sgDigOut = sgEngine.advance(toVirtualTimeNS: 500_000)
    let sgDigEdges = sgDigOut.filter { !$0.isRestoreEvent }
    let sgPinSrc = TraceSource.gpio(Pin("PA0")!)
    let sgDigTrace = TraceFrame(
        state: .complete, start: 0, end: 500_000, trigger: nil,
        overwritten: 0, availableFrom: 0, omitted: 0,
        initial: Array(repeating: 0, count: 262),
        events: sgDigEdges.map { TraceEvent(time: $0.timeNS, source: sgPinSrc.id, value: ($0.digitalHigh ?? false) ? 1 : 0) }
    )
    let sgObserved = sgDigTrace.measureScope(sgPinSrc)
    let sgTimOk = GeneratorVerificationComparison.compareTIMCapture(expectedPeriodNS: sgDigBurst.periodNS, observedPeriodNS: sgObserved.periodNS ?? 0)
    let sgTimBad = GeneratorVerificationComparison.compareTIMCapture(expectedPeriodNS: sgDigBurst.periodNS, observedPeriodNS: 120_000)

    let sgCsvAnalog = try GeneratorCSVParser.parse("time_ms,voltage_v\n0,0.5\n1,1.5\n2,2.5", domain: .analog)
    let sgCsvDigital = try GeneratorCSVParser.parse("time_us,logic\n0,0\n10,1\n35,0", domain: .digital)
    let sgRejOverVolt = (try? GeneratorAnalogSpec(shape: .sine, offsetMillivolts: 2500, amplitudePeakToPeakMillivolts: 2000, frequencyHz: 100).validate()) == nil
    let sgRejHighFreq = (try? GeneratorAnalogSpec(shape: .sine, offsetMillivolts: 1650, amplitudePeakToPeakMillivolts: 1000, frequencyHz: 80_000).validate()) == nil
    let sgRejBadCsv = (try? GeneratorCSVParser.parse("0,1000\n10,1500\n10,2000", domain: .analog)) == nil
        && (try? GeneratorCSVParser.parse("0,3500", domain: .analog)) == nil
        && (try? GeneratorCSVParser.parse("0,0\n10,2", domain: .digital)) == nil
        && (try? GeneratorCSVParser.parse("time_ns,logic\n0,0\n500,1", domain: .digital)) == nil

    sgEngine.registerExternalDriver(pin: "PA1", owner: "TIM2_CH2", driveMode: .pushPull)
    var sgRejContention = false
    do {
        try sgEngine.startDigitalBurst(
            channelID: "sg-pa1", pin: "PA1", burst: sgDigBurst,
            preAttachState: .digital(pin: "PA1", high: false, driveMode: .pushPull, previousOwner: "TIM2_CH2")
        )
    } catch GeneratorValidationError.pushPullContention(pin: "PA1", existingOwner: "TIM2_CH2") {
        sgRejContention = true
    }
    sgEngine.registerExternalDriver(pin: "PB7", owner: "I2C1_SDA", driveMode: .openDrain)
    let sgOdBurst = GeneratorDigitalBurstSpec(widthNS: 10_000, gapNS: 10_000, pulseCount: 25, driveMode: .openDrain)
    try sgEngine.startDigitalBurst(
        channelID: "sg-pb7", pin: "PB7", burst: sgOdBurst,
        preAttachState: .digital(pin: "PB7", high: true, driveMode: .openDrain, previousOwner: "I2C1_SDA")
    )
    _ = try sgEngine.startAnalog(
        channelID: "sg-pc0", pin: "PC0", spec: sgPhaseSpec,
        preAttachState: .analog(restoreLevel: 65, millivolts: 2145, wasWaveActive: false),
        sampleStepNS: 100_000
    )
    _ = sgEngine.advance(toVirtualTimeNS: 700_000)
    let sgCancelEv = sgEngine.cancel(channelID: "sg-pc0", atVirtualTimeNS: 750_000)
    let sgStopEv = sgEngine.stop(channelID: "sg-pb7", atVirtualTimeNS: 750_000)
    let sgTrailing = sgEngine.advance(toVirtualTimeNS: 3_000_000)

    try check(sgMv0 == 2650 && sgAdcOk.passed && !sgAdcBad.passed
              && abs(sgLinSweep.instantaneousFrequencyHz(atNS: 50_000_000) - 550.0) < 0.1
              && abs(sgLogSweep.instantaneousFrequencyHz(atNS: 50_000_000) - sqrt(100.0 * 1000.0)) < 0.1
              && sgDigEdges.count == 8 && sgDigOut.last?.isRestoreEvent == true
              && sgObserved.periodNS == 100_000 && sgObserved.highPulseNS == 25_000
              && sgTimOk.passed && !sgTimBad.passed
              && sgCsvAnalog.evaluateMillivolts(atNS: 500_000) == 1000
              && sgCsvDigital.evaluateDigital(atNS: 15_000) && !sgCsvDigital.evaluateDigital(atNS: 40_000)
              && sgRejOverVolt && sgRejHighFreq && sgRejBadCsv && sgRejContention
              && sgCancelEv?.isRestoreEvent == true && sgCancelEv?.millivolts == 2145
              && sgStopEv?.isRestoreEvent == true && sgStopEv?.digitalHigh == true
              && sgEngine.channels["sg-pc0"]?.status == .cancelled
              && sgEngine.channels["sg-pb7"]?.status == .stopped
              && sgTrailing.isEmpty,
              "信号发生器 2.0：扫频/相位/偏置/突发/CSV、模拟与数字驱动约束、ADC/TIM 换算对照、越界/高频/非法数据/推挽争用拦截及停止取消恢复无遗留事件")

    // 51. v0.40.3 虚拟数字万用表：已知电源与分压节点、INA219 双向电流支路、无源网络电阻求解、已知采样窗口 RMS、探头交换极性、悬空/超量程/参考点缺失/不支持独立状态与无可解电路不显示 0 Ω/0 A 守卫
    var dmmCtx = DMMCircuitContext()
    let dmmPsuSnap = try DCPowerSupplySnapshot.parse("12000 12000 2000 650 0 650 7800 650 7800 0 cv 1 0 1")
    dmmCtx.addDCPowerSupply(snapshot: dmmPsuSnap)
    let dmmDivSnap = try VoltageDividerSnapshot.parse("12000 30000 7500 3300 2400 2978 320 6000 0 1")
    dmmCtx.addVoltageDivider(snapshot: dmmDivSnap, powered: true)
    let dmmInaFwd = try INA219Snapshot.parse("12000 500 100 399F 1000 5000 5DC2 5000 3000 0 1 0")
    dmmCtx.addINA219(snapshot: dmmInaFwd, powered: true)
    let dmmInaNeg = try INA219Snapshot.parse("12000 -800 100 399F 1000 -8000 5DC2 -8000 4800 0 2 0")
    dmmCtx.addINA219(prefix: "INA_NEG", snapshot: dmmInaNeg, powered: true)
    dmmCtx.addReferenceNode(id: "ISO_5V", label: "隔离 5V", voltageVolts: 5.0, referenceDomain: "ISO_GND")
    dmmCtx.addFloatingNode(id: "FLOAT_PT", label: "悬空节点")

    // (1) 直流电压：电源 12 V、分压节点 2.4 V、R1 压降 9.6 V 与交换探头符号取反
    let dmmPsuP = DMMProbePair(redNodeID: "PSU:VOUT", blackNodeID: "PSU:GND")
    let dmmDivP = DMMProbePair(redNodeID: "VDIV:VOUT", blackNodeID: "VDIV:GND")
    let dmmR1P = DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:VOUT")
    let dmmVOk = DMMVerificationComparison.compare(label: "PSU", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmPsuP), expected: 12.0, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "PSU_S", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmPsuP.swapped()), expected: -12.0, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "DIV", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmDivP), expected: 2.4, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "DIV_S", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmDivP.swapped()), expected: -2.4, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "R1", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmR1P), expected: 9.6, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "R1_S", reading: DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmR1P.swapped()), expected: -9.6, tolerance: 1e-6).passed

    // (2) 直流电流：INA219 正反向支路与探头交换，及无支路绝不显示 0 A
    let dmmInaP = DMMProbePair(redNodeID: "INA219:IN+", blackNodeID: "INA219:IN-")
    let dmmInaNegP = DMMProbePair(redNodeID: "INA_NEG:IN+", blackNodeID: "INA_NEG:IN-")
    let dmmNoBranch = DigitalMultimeter.measureDCCurrent(in: dmmCtx, probes: DMMProbePair(redNodeID: "INA219:IN+", blackNodeID: "INA219:GND"))
    var dmmNoBranchOk = false
    if case .noSolvableCircuit = dmmNoBranch.status {
        dmmNoBranchOk = (dmmNoBranch.value == nil && !dmmNoBranch.formattedValue.contains("0.000 A"))
    }
    let dmmIOk = DMMVerificationComparison.compare(label: "I+", reading: DigitalMultimeter.measureDCCurrent(in: dmmCtx, probes: dmmInaP), expected: 0.5, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "I+_S", reading: DigitalMultimeter.measureDCCurrent(in: dmmCtx, probes: dmmInaP.swapped()), expected: -0.5, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "I-", reading: DigitalMultimeter.measureDCCurrent(in: dmmCtx, probes: dmmInaNegP), expected: -0.8, tolerance: 1e-6).passed
        && DMMVerificationComparison.compare(label: "I-_S", reading: DigitalMultimeter.measureDCCurrent(in: dmmCtx, probes: dmmInaNegP.swapped()), expected: 0.8, tolerance: 1e-6).passed
        && dmmNoBranchOk

    // (3) 电阻：带电拒绝 (.unsupported)、断电无源串/并联精确求解且交换表笔不变、空电路拒绝 (.noSolvableCircuit 且不显示 0 Ω)
    let dmmPoweredR = DigitalMultimeter.measureResistance(in: dmmCtx, probes: DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:GND"))
    var dmmPoweredRej = false
    if case .unsupported = dmmPoweredR.status { dmmPoweredRej = (dmmPoweredR.value == nil) }
    var dmmPassiveCtx = DMMCircuitContext()
    dmmPassiveCtx.addVoltageDivider(snapshot: dmmDivSnap, powered: false)
    dmmPassiveCtx.addPassiveNetwork(DMMPassiveNetwork(
        id: "PAR",
        label: "并联网络",
        resistors: [
            DMMPassiveResistor(id: "RA", label: "RA", nodeA: "N1", nodeB: "N2", resistanceOhm: 30_000),
            DMMPassiveResistor(id: "RB", label: "RB", nodeA: "N1", nodeB: "N2", resistanceOhm: 7_500)
        ],
        isPowered: false
    ))
    let dmmRSerP = DMMProbePair(redNodeID: "VDIV:VIN", blackNodeID: "VDIV:GND")
    let dmmEmptyR = DigitalMultimeter.measureResistance(in: DMMCircuitContext(), probes: DMMProbePair(redNodeID: "X", blackNodeID: "Y"))
    var dmmEmptyROk = false
    if case .noSolvableCircuit = dmmEmptyR.status {
        dmmEmptyROk = (dmmEmptyR.value == nil && !dmmEmptyR.formattedValue.contains("0"))
    }
    let dmmROk = dmmPoweredRej && dmmEmptyROk
        && DMMVerificationComparison.compare(label: "R_ser", reading: DigitalMultimeter.measureResistance(in: dmmPassiveCtx, probes: dmmRSerP), expected: 37_500.0, tolerance: 1e-3).passed
        && DMMVerificationComparison.compare(label: "R_ser_S", reading: DigitalMultimeter.measureResistance(in: dmmPassiveCtx, probes: dmmRSerP.swapped()), expected: 37_500.0, tolerance: 1e-3).passed
        && DMMVerificationComparison.compare(label: "R2", reading: DigitalMultimeter.measureResistance(in: dmmPassiveCtx, probes: DMMProbePair(redNodeID: "VDIV:VOUT", blackNodeID: "VDIV:GND")), expected: 7_500.0, tolerance: 1e-3).passed
        && DMMVerificationComparison.compare(label: "R_par", reading: DigitalMultimeter.measureResistance(in: dmmPassiveCtx, probes: DMMProbePair(redNodeID: "N1", blackNodeID: "N2")), expected: 6_000.0, tolerance: 1e-3).passed

    // (4) 已知采样窗口 RMS：AC+DC 总 RMS、AC 交流 RMS 与极性反转
    let dmmRmsFrame = TraceFrame(state: .complete, start: 0, end: 4_000_000, trigger: nil,
                                 overwritten: 0, availableFrom: 0, omitted: 0,
                                 initial: s20ConstInit, events: s20SineEv)
    let dmmRmsTot = DigitalMultimeter.measureRMSVoltage(source: s20Analog, frame: dmmRmsFrame, window: 0...4_000_000, coupling: .totalACDC)
    let dmmRmsAC = DigitalMultimeter.measureRMSVoltage(source: s20Analog, frame: dmmRmsFrame, window: 0...4_000_000, coupling: .acOnly)
    let dmmRmsInv = DigitalMultimeter.measureRMSVoltage(source: s20Analog, frame: dmmRmsFrame, window: 0...4_000_000, coupling: .totalACDC, invertedPolarity: true)
    let dmmRmsOk = DMMVerificationComparison.compare(label: "RMS_tot", reading: dmmRmsTot, expected: sqrt(1.65 * 1.65 + 0.5), tolerance: 0.005).passed
        && DMMVerificationComparison.compare(label: "RMS_ac", reading: dmmRmsAC, expected: 1.0 / sqrt(2.0), tolerance: 0.005).passed
        && abs((dmmRmsTot.signedMeanVolts ?? 0) - 1.65) < 0.005
        && abs((dmmRmsInv.signedMeanVolts ?? 0) + 1.65) < 0.005

    // (5) 四类独立异常状态：悬空、超量程、参考点缺失（隔离域 + 未接黑表笔）、不支持（总线通道 RMS）
    let dmmFloat = DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: DMMProbePair(redNodeID: "FLOAT_PT", blackNodeID: "PSU:GND"))
    let dmmOver = DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: dmmPsuP, range: .manual(maxMagnitude: 2.0))
    let dmmIso = DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: DMMProbePair(redNodeID: "ISO_5V", blackNodeID: "PSU:GND"))
    let dmmNoBlk = DigitalMultimeter.measureDCVoltage(in: dmmCtx, probes: DMMProbePair(redNodeID: "PSU:VOUT", blackNodeID: nil))
    let dmmBusRms = DigitalMultimeter.measureRMSVoltage(source: TraceSource.buses[0], frame: nil)
    var dmmDiagOk = false
    if case .floating = dmmFloat.status,
       case .overRange = dmmOver.status,
       case .missingReference = dmmIso.status,
       case .missingReference = dmmNoBlk.status,
       case .unsupported = dmmBusRms.status {
        dmmDiagOk = (dmmFloat.value == nil && dmmOver.value == nil && dmmIso.value == nil && dmmNoBlk.value == nil && dmmBusRms.value == nil)
    }

    try check(dmmVOk && dmmIOk && dmmROk && dmmRmsOk && dmmDiagOk,
              "虚拟数字万用表：已知电源/分压节点与探头交换、INA219 双向电流支路、无源电阻求解与带电拦截、采样窗口 RMS、四类异常独立显示及无可解电路不显示 0 Ω/0 A 守卫")

    // 52. v0.40.4 虚拟可调电源：逐步加载与电机模型联动、斜坡/欠压/过流日志、三种上电恢复策略、网络供电域支路隔离保持久态与未接入供电模型 MCU 不声称欠压复位
    let vpsuLegacyJSON = #"{"setVoltageMV":12000,"currentLimitMA":2000,"outputEnabled":true,"ocpEnabled":false,"benchLoadMA":100}"#
    let vpsuLegacyCfg = try JSONDecoder().decode(DCPowerSupplyConfiguration.self, from: Data(vpsuLegacyJSON.utf8))
    let vpsuLegacyOk = vpsuLegacyCfg.rampRateMVPerMS == 0
        && vpsuLegacyCfg.underVoltageThresholdMV == 9_000
        && vpsuLegacyCfg.recoveryPolicy == .softRamp
        && vpsuLegacyCfg.boundNetName == "VM_RAIL"

    let vpsuEngine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
        setVoltageMV: 12_000, currentLimitMA: 1_200, outputEnabled: true,
        ocpEnabled: false, benchLoadMA: 0, rampRateMVPerMS: 0,
        underVoltageThresholdMV: 9_000, recoveryPolicy: .softRamp, boundNetName: "VM_RAIL"
    ))
    let vpsuMotorCfg = DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA)
    vpsuEngine.attachBranch(PowerDomainBranch(
        id: "motor-a", name: "GA25-370 电机", netName: "VM_RAIL", kind: .motorDriver,
        connected: true, affectedByPowerLoss: true,
        motorConfig: vpsuMotorCfg, motorDriverMode: .cw, motorDutyPermille: 1_000,
        persistentState: ["trim": "cal-a"], volatileState: ["pwm": "100%"]
    ))
    vpsuEngine.attachBranch(PowerDomainBranch(
        id: "flash-nv", name: "W25Q64 NOR Flash", netName: "VM_RAIL", kind: .nonVolatileStorage,
        connected: true, affectedByPowerLoss: true, staticLoadMA: 40,
        persistentState: ["sector0_sha": "abc123", "records": "42"], volatileState: ["cache": "warm"]
    ))
    for _ in 0..<15 { vpsuEngine.advance(byMS: 50) }
    let vpsuCV = vpsuEngine.state()
    let vpsuSteadyRPM = vpsuCV.branches.first(where: { $0.id == "motor-a" })?.motorRPM ?? 0

    try vpsuEngine.setBenchLoad(milliamps: 1_800)
    for _ in 0..<10 { vpsuEngine.advance(byMS: 50) }
    let vpsuCC = vpsuEngine.state()
    let vpsuCCRPM = vpsuCC.branches.first(where: { $0.id == "motor-a" })?.motorRPM ?? 999

    vpsuEngine.setOCPEnabled(true)
    for _ in 0..<15 { vpsuEngine.advance(byMS: 50) }
    let vpsuOCP = vpsuEngine.state()
    let vpsuCoastRPM = vpsuOCP.branches.first(where: { $0.id == "motor-a" })?.motorRPM ?? 999

    let vpsuLoadOk = vpsuCV.mode == .cv && vpsuCV.actualVoltageMV == 12_000 && vpsuSteadyRPM > 250.0
        && vpsuCC.mode == .cc && vpsuCC.actualCurrentMA == 1_200 && vpsuCC.underVoltageActive && vpsuCCRPM < vpsuSteadyRPM
        && vpsuCC.recentLogs.contains(where: { $0.kind == .overCurrentCCEntered })
        && vpsuCC.recentLogs.contains(where: { $0.kind == .underVoltageEntered })
        && vpsuOCP.mode == .ocp && vpsuOCP.ocpTripped && vpsuOCP.actualVoltageMV == 0 && vpsuCoastRPM < 5.0
        && vpsuOCP.recentLogs.contains(where: { $0.kind == .overCurrentOCPTripped })

    // 斜坡软启动 + 欠压解除 + 斜坡完成日志
    let vpsuRampEng = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
        setVoltageMV: 12_000, currentLimitMA: 2_000, outputEnabled: true,
        ocpEnabled: false, benchLoadMA: 200, rampRateMVPerMS: 100,
        underVoltageThresholdMV: 9_000, recoveryPolicy: .softRamp, boundNetName: "VM_RAIL"
    ))
    let vpsuR0 = vpsuRampEng.state()
    vpsuRampEng.advance(byMS: 50)
    let vpsuR50 = vpsuRampEng.state()
    vpsuRampEng.advance(byMS: 50)
    let vpsuR100 = vpsuRampEng.state()
    vpsuRampEng.advance(byMS: 20)
    let vpsuR120 = vpsuRampEng.state()
    let vpsuRampOk = vpsuR0.isRamping && vpsuR0.actualVoltageMV == 0 && vpsuR0.underVoltageActive
        && vpsuR50.actualVoltageMV == 5_000 && vpsuR50.underVoltageActive
        && vpsuR100.actualVoltageMV == 10_000 && !vpsuR100.underVoltageActive
        && vpsuR100.recentLogs.contains(where: { $0.kind == .underVoltageCleared })
        && vpsuR120.actualVoltageMV == 12_000 && !vpsuR120.isRamping
        && vpsuR120.recentLogs.contains(where: { $0.kind == .rampCompleted })

    // 三种上电恢复策略：immediate / softRamp / manualResetRequired
    let vpsuImm = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
        setVoltageMV: 12_000, currentLimitMA: 2_000, outputEnabled: true, recoveryPolicy: .immediate
    ))
    vpsuImm.setOutputEnabled(false)
    vpsuImm.setOutputEnabled(true)
    let vpsuMan = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
        setVoltageMV: 12_000, currentLimitMA: 500, outputEnabled: true, ocpEnabled: true,
        benchLoadMA: 800, recoveryPolicy: .manualResetRequired
    ))
    try vpsuMan.setBenchLoad(milliamps: 100)
    vpsuMan.clearOCPAndRecover()
    let vpsuManDeferred = !vpsuMan.state().ocpTripped && !vpsuMan.state().outputEnabled && vpsuMan.state().pendingManualRecovery
    vpsuMan.confirmManualPowerOn()
    let vpsuPolicyOk = vpsuImm.state().actualVoltageMV == 12_000 && !vpsuImm.state().isRamping
        && vpsuManDeferred && vpsuMan.state().outputEnabled && vpsuMan.state().actualVoltageMV == 12_000

    // 断开单支路不得清空其他设备（或本设备）持久状态 + 未接入供电模型的 MCU 不声称欠压复位
    let vpsuIso = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
        setVoltageMV: 5_000, currentLimitMA: 1_000, outputEnabled: true,
        underVoltageThresholdMV: 4_200, boundNetName: "VDD_SYS"
    ))
    vpsuIso.attachBranch(PowerDomainBranch(
        id: "br-motor", name: "电机支路", netName: "VDD_SYS", kind: .motorDriver,
        connected: true, affectedByPowerLoss: true, staticLoadMA: 200,
        persistentState: ["trim": "cal-1"], volatileState: ["pwm": "on"]
    ))
    vpsuIso.attachBranch(PowerDomainBranch(
        id: "br-nv", name: "外部 Flash", netName: "VDD_SYS", kind: .nonVolatileStorage,
        connected: true, affectedByPowerLoss: true, staticLoadMA: 30,
        persistentState: ["cfg": "v2"], volatileState: ["cache": "warm"]
    ))
    vpsuIso.attachBranch(PowerDomainBranch(
        id: "mcu-unmodeled", name: "未建模 MCU", netName: "VDD_SYS", kind: .mcuCore,
        connected: true, affectedByPowerLoss: false, powerModelAttached: false, brownOutThresholdMV: 2_700
    ))
    vpsuIso.attachBranch(PowerDomainBranch(
        id: "mcu-modeled", name: "已建模 MCU", netName: "VDD_SYS", kind: .mcuCore,
        connected: true, affectedByPowerLoss: true, powerModelAttached: true, brownOutThresholdMV: 2_700
    ))
    vpsuIso.setBranchConnected(id: "br-motor", connected: false)
    let vpsuAfterDisc = vpsuIso.state()
    let brMotor = vpsuAfterDisc.branches.first(where: { $0.id == "br-motor" })
    let brNV = vpsuAfterDisc.branches.first(where: { $0.id == "br-nv" })
    try vpsuIso.setVoltage(millivolts: 2_000)
    let vpsuLow = vpsuIso.state()
    let mcuUnm = vpsuLow.branches.first(where: { $0.id == "mcu-unmodeled" })
    let mcuMod = vpsuLow.branches.first(where: { $0.id == "mcu-modeled" })
    let vpsuDomainOk = brMotor?.connected == false && brMotor?.volatileState.isEmpty == true
        && brMotor?.persistentState["trim"] == "cal-1"
        && brNV?.powered == true && brNV?.persistentState["cfg"] == "v2" && brNV?.volatileState["cache"] == "warm"
        && mcuUnm?.mcuResetClaim == .notClaimedUnmodeledMCU
        && mcuMod?.mcuResetClaim == .brownOutReset
        && vpsuLow.recentLogs.contains(where: { $0.kind == .mcuBrownOutNotClaimed })
        && vpsuLow.recentLogs.contains(where: { $0.kind == .mcuBrownOutReset })

    try check(vpsuLegacyOk && vpsuLoadOk && vpsuRampOk && vpsuPolicyOk && vpsuDomainOk,
              "虚拟可调电源：逐步加载与电机联动、斜坡/欠压/过流日志、三种上电策略、支路断开保持久态及未建模 MCU 不声称欠压复位")

    try checkProtocolDecode()
    try checkSyncTrigger()
    try checkCaptureBundle()
    try checkExperimentReport()
    try checkIndustrialEdgeProject()
    try checkIndustrialEdgeRTOS()
    try checkIndustrialEdgeMultiSensor()
    try checkIndustrialEdgeMotorControl()
    try checkIndustrialEdgeSDLogging()
    try checkIndustrialEdgeParallelComms()
    try checkIndustrialEdgeMQTTReporting()
    try checkIndustrialEdgeBackfill()
    try checkIndustrialEdgeFaultRecovery()
    try checkIndustrialEdgeEndurance()
    try checkWorkbenchUIContract()
    try checkPerformanceBenchmark()
    try checkProjectTemplateCenter()
    try checkTeachingCurriculum()
    try checkFullCompatibilityMatrix()
    try checkReleaseBetaGovernance()
    try checkReleaseCandidateGovernance()
    try checkOfficialReleaseGovernance()
}
