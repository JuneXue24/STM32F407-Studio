import Foundation
import LabCore

func checkJoint(install: RenodeInstallation, firmware: Firmware, template: URL) throws {
    let modules = try ModuleMigration.decode(Data(contentsOf: template))
    var options = BoardOptions()
    options.attachModules(modules)
    guard let bench = options.motorBenches.first?.id, let motor = options.dcMotors.first?.id,
          let adapter = options.usbCANAdapters.first?.id, let server = options.modbusTCPServers.first?.id,
          let mqtt = options.mqttLabs.first?.id, let encoder = options.motorEncoders.first?.id,
          let sensor = options.adxl345Sensors.first?.id else { throw LabFailure("联合实验模板缺少设备。") }
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 20)
    try session.motorBenchStep(bench, milliseconds: 2000)
    let normal = try session.publishMotorTelemetry(bench)
    let speed = try session.motorEncoderSnapshot(encoder).measuredRPM
    let vibration = try session.adxl345Snapshot(sensor).vibrationAmplitudeMG
    try check(!normal.faultLatched && abs(speed - 200) < 15 && abs(speed - normal.measuredRPM) < 1
              && vibration == normal.vibrationAmpMG, "联合机架的电机、编码器和 ADXL345 读数一致")

    let read = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 91, unitId: 1, start: 16, count: 4)
    let response = try session.modbusTCPExecuteFrame(server, request: read)
    let frame = try ModbusTCPCodec.parseMBAPFrame(response)
    let words = try ModbusTCPCodec.parseRegisterResponse(frame)
    let hex = frame.pdu.dropFirst(2).map { String(format: "%02X", $0) }.joined()
    let can = try session.usbCANSnapshot(adapter)
    let received = try session.mqttSnapshot(mqtt)
    try check(words.map(Int.init) == [normal.measuredRPMDeci, normal.currentMA, normal.tempDeciC, vibration]
              && can.idStats.contains { $0.id == 0x321 && $0.count == 1 }
              && can.frames.contains { $0.identifier == 0x321 && $0.data == Data(frame.pdu.dropFirst(2)) }
              && received.pubRxCount == 1 && received.events.contains {
                  $0.topic == "stm32/telemetry/motor" && $0.payloadHexOrTag.uppercased() == hex
              }, "USB-CAN 捕获 0x321，Modbus TCP 读回值与 MQTT 订阅载荷一致")

    try session.modbusTCPSetFaultMode(server, mode: .busy)
    var rejected = false
    do { _ = try session.publishMotorTelemetry(bench) } catch is LabFailure { rejected = true }
    let blockedCAN = try session.usbCANSnapshot(adapter)
    let blockedMQTT = try session.mqttSnapshot(mqtt)
    try check(rejected && blockedCAN.rxCount == can.rxCount && blockedMQTT.pubTxCount == received.pubTxCount,
              "PLC 忙时停止后续转发")
    try session.modbusTCPSetFaultMode(server, mode: .none)
    try session.dcMotorSetStalled(motor, stalled: true)
    try session.motorBenchStep(bench, milliseconds: 100)
    let fault = try session.publishMotorTelemetry(bench)
    let plc = try session.modbusTCPSnapshot(server)
    let finalMQTT = try session.mqttSnapshot(mqtt)
    try check(fault.faultLatched && plc.holdingRegisters[19] & 0x8000 != 0 && finalMQTT.pubRxCount == 2,
              "恢复通信后，堵转保护状态同步到 PLC 和 MQTT")
}
