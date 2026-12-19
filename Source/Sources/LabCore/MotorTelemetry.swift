import Foundation

extension LabSession {
    /// 由工作台在同一会话中采样一次，再投递到三种虚拟协议。不会访问宿主网络。
    package func publishMotorTelemetry(_ id: UUID) throws -> MotorBenchSnapshot {
        let sample = try motorBenchSnapshot(id)
        try forwardMotorTelemetry(sample)
        return sample
    }

    /// 离线补传须使用采样时的快照，不能在网络恢复后重新读取仪表。
    func forwardMotorTelemetry(_ sample: MotorBenchSnapshot) throws {
        guard let can = settings.canTransceivers.first(where: { $0.config.controller == 1 }),
              let server = settings.modbusTCPServers.first, let broker = settings.mqttLabs.first else {
            throw LabFailure("联合采样需要 CAN1 收发器、Modbus TCP 从站和 MQTT 实验环境。")
        }
        guard try mqttSnapshot(broker.id).state == .connected else {
            throw LabFailure("请先连接 MQTT。未发送本次采样。")
        }
        let plc = try modbusTCPSnapshot(server.id)
        guard plc.running, let unit = UInt8(exactly: plc.unitId) else {
            throw LabFailure("请先启动 Modbus TCP 从站。")
        }
        // 四个大端字。转速和温度采用有符号补码，振动的最高位表示故障锁存。
        guard let speed = Int16(exactly: sample.measuredRPMDeci),
              let current = UInt16(exactly: sample.currentMA),
              let temperature = Int16(exactly: sample.tempDeciC),
              let vibration = UInt16(exactly: sample.vibrationAmpMG), vibration < 0x8000 else {
            throw LabFailure("采样超出联合报文的 16 位量程，未发送。")
        }
        let words = [UInt16(bitPattern: speed), current, UInt16(bitPattern: temperature),
                     vibration | (sample.faultLatched ? 0x8000 : 0)]
        let payload = Data(words.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] })
        let tid = UInt16(truncatingIfNeeded: plc.requestCount)
        let request = ModbusTCPCodec.buildWriteMultipleRegisters(transactionId: tid, unitId: unit,
                                                                  start: 16, values: words)
        let reply = try modbusTCPExecuteFrame(server.id, request: request)
        guard !reply.isEmpty else { throw LabFailure("Modbus TCP 未响应，已停止转发。") }
        let ack = try ModbusTCPCodec.parseMBAPFrame(reply)
        guard ack.transactionId == tid, ack.unitId == unit, ack.protocolId == 0,
              ack.pdu == Data([0x10, 0, 16, 0, 4]) else {
            throw LabFailure("Modbus TCP 未确认 HR16–19 写入。未向 CAN 和 MQTT 转发。")
        }
        try canInjectFrame(can.id, identifier: 0x321, extended: false, data: payload)
        try mqttPublish(broker.id, topic: "stm32/telemetry/motor", payload: payload, qos: .qos1)
    }
}
