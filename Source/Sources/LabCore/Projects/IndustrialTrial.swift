import Foundation

package enum IndustrialFault: String, CaseIterable, Sendable {
    case imbalance, stall, mqttOffline, plcBusy, plcDrop, plcBadProtocol

    package var title: String {
        switch self {
        case .imbalance: "机械偏心"
        case .stall: "电机堵转"
        case .mqttOffline: "MQTT 异常断线"
        case .plcBusy: "PLC 忙"
        case .plcDrop: "PLC 丢包"
        case .plcBadProtocol: "PLC 响应协议 ID 错误"
        }
    }
}

/// 一次实验独占临时机架。失败时销毁会话，故障不进入用户工程。
package final class IndustrialTrial {
    let lab: LabSession
    let bench, motor, adapter, broker, server, accelerometer: UUID

    package init(install: RenodeInstallation, firmware: Firmware, template: URL) throws {
        var options = BoardOptions()
        options.attachModules(try ModuleMigration.decode(Data(contentsOf: template)))
        guard let bench = options.motorBenches.first?.id, let motor = options.dcMotors.first?.id,
              let adapter = options.usbCANAdapters.first?.id, let broker = options.mqttLabs.first?.id,
              let server = options.modbusTCPServers.first?.id, let sensor = options.adxl345Sensors.first?.id else {
            throw LabFailure("缺少电机实验台、电机、USB-CAN、MQTT、PLC 或 ADXL345。")
        }
        self.bench = bench
        self.motor = motor
        self.adapter = adapter
        self.broker = broker
        self.server = server
        self.accelerometer = sensor
        lab = try LabSession(install: install, firmware: firmware, options: options)
        try lab.advance(milliseconds: 20)
    }

    package func run(_ fault: IndustrialFault) throws -> String {
        try lab.motorBenchStep(bench, milliseconds: 2000)
        let base = try lab.publishMotorTelemetry(bench)
        guard !base.faultLatched, abs(base.measuredRPM - base.targetRPM) < 15, base.targetRPM > 0 else {
            throw LabFailure("注入前 PID 未稳定。")
        }
        let detail: String
        switch fault {
        case .imbalance:
            try lab.motorBenchSetImbalance(bench, enabled: true)
            try lab.motorBenchStep(bench, milliseconds: 200)
            let sample = try lab.publishMotorTelemetry(bench)
            let observed = try lab.adxl345Snapshot(accelerometer).vibrationAmplitudeMG
            guard observed == sample.vibrationAmpMG, observed >= 2 * base.vibrationAmpMG else {
                throw LabFailure("ADXL345 未观测到偏心振动。")
            }
            detail = "\(base.vibrationAmpMG) → \(observed) mg"
            try lab.motorBenchSetImbalance(bench, enabled: false)
        case .stall:
            try lab.dcMotorSetStalled(motor, stalled: true)
            try lab.motorBenchStep(bench, milliseconds: 100)
            let sample = try lab.publishMotorTelemetry(bench)
            guard sample.faultLatched, sample.faultReason == .overcurrent,
                  try lab.modbusTCPSnapshot(server).holdingRegisters[19] & 0x8000 != 0 else {
                throw LabFailure("堵转后未锁存过流或 PLC 未收到故障位。")
            }
            detail = "过流锁存，HR19 置位"
            try lab.dcMotorSetStalled(motor, stalled: false)
            try lab.motorBenchClearFault(bench)
        case .mqttOffline:
            try lab.mqttDisconnect(broker, unexpected: true)
            let offline = try lab.mqttSnapshot(broker)
            guard offline.state == .reconnecting, offline.events.contains(where: { $0.eventType == .lwt }) else {
                throw LabFailure("未观测到 MQTT 遗嘱或重连状态。")
            }
            try verifyBlocked(mode: .none)
            detail = "已发遗嘱，停止转发"
            try lab.mqttTriggerReconnect(broker)
        case .plcBusy, .plcDrop, .plcBadProtocol:
            let mode: ModbusTCPFaultMode = fault == .plcBusy ? .busy : (fault == .plcDrop ? .drop : .badProtocol)
            try lab.modbusTCPSetFaultMode(server, mode: mode)
            try verifyBlocked(mode: mode)
            detail = mode.title + "，停止转发"
            try lab.modbusTCPSetFaultMode(server, mode: .none)
        }
        try lab.motorBenchStep(bench, milliseconds: 2000)
        let canCount = try lab.usbCANSnapshot(adapter).rxCount
        let mqttCount = try lab.mqttSnapshot(broker).pubRxCount
        let end = try lab.publishMotorTelemetry(bench)
        guard !end.faultLatched, abs(end.measuredRPM - base.targetRPM) < 15,
              end.vibrationAmpMG < base.vibrationAmpMG * 2,
              try lab.modbusTCPSnapshot(server).holdingRegisters[19] & 0x8000 == 0,
              try lab.usbCANSnapshot(adapter).rxCount == canCount + 1,
              try lab.mqttSnapshot(broker).pubRxCount == mqttCount + 1 else {
            throw LabFailure("恢复后转速、振动、故障位或转发计数异常。")
        }
        return "\(fault.title) · \(base.measuredRPM) RPM → \(detail) → \(end.measuredRPM) RPM，通信恢复"
    }

    // 检查故障响应和转发计数，避免把任意执行异常误判为成功注入。
    private func verifyBlocked(mode: ModbusTCPFaultMode) throws {
        let can = try lab.usbCANSnapshot(adapter)
        let mqtt = try lab.mqttSnapshot(broker)
        let plc = try lab.modbusTCPSnapshot(server)
        var rejected = false
        do { _ = try lab.publishMotorTelemetry(bench) }
        catch is LabFailure { rejected = true }
        let after = try lab.modbusTCPSnapshot(server)
        let observed: Bool
        switch mode {
        case .none: observed = mqtt.state == .reconnecting && after.requestCount == plc.requestCount
        case .busy: observed = after.exceptionCount == plc.exceptionCount + 1 && after.logs.last?.exceptionCode == 6
        case .drop: observed = after.droppedCount == plc.droppedCount + 1
        case .badProtocol: observed = after.requestCount == plc.requestCount + 1 &&
            after.logs.last?.responseHex.dropFirst(4).prefix(4) == "0001"
        }
        guard rejected, observed, after.faultMode == mode,
              try lab.usbCANSnapshot(adapter).rxCount == can.rxCount,
              try lab.mqttSnapshot(broker).pubTxCount == mqtt.pubTxCount else {
            throw LabFailure("未观测到预期故障响应，或异常期间仍有转发。")
        }
    }
}
