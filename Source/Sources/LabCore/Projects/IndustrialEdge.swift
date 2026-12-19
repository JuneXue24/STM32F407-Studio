import Foundation

extension IndustrialTrial {
    /// R2 实验机架的自动验收。CPU 回显由示例固件完成，采样和补传由 Studio 驱动。
    package func runEdge() throws -> [String] {
        guard let encoder = lab.settings.motorEncoders.first?.id,
              let power = lab.settings.ina219Sensors.first?.id,
              let temperature = lab.settings.tmp102Sensors.first?.id,
              let mic = lab.settings.inmp441Mics.first?.id,
              let fft = lab.settings.spectrumAnalyzers.first?.id else {
            throw LabFailure("请选择 IndustrialEdge-F407-Pro 机架，缺少编码器、传感器或音频链路。")
        }
        _ = try lab.snapshot()
        try lab.send(Data([0x45]), uart: 2)
        try lab.advance(milliseconds: 20)
        guard try lab.snapshot().uart == [Data(), Data([0x45])] else {
            throw LabFailure("USART2 示例回显不匹配。")
        }
        var report = ["F407 · 示例固件 USART2 回显 0x45"]
        try lab.motorBenchStep(bench, milliseconds: 2000)
        let base = try lab.publishMotorTelemetry(bench)
        let rpm = try lab.motorEncoderSnapshot(encoder).measuredRPM
        let ina = try lab.ina219Snapshot(power)
        let temp = try lab.tmp102Snapshot(temperature).temperatureDeciC
        let vibration = try lab.adxl345Snapshot(accelerometer).vibrationAmplitudeMG
        guard !base.faultLatched, abs(rpm - 200) < 15, abs(rpm - base.measuredRPM) < 1,
              ina.busVoltageMV == 12000, ina.currentMA == base.currentMA,
              temp == base.tempDeciC, vibration == base.vibrationAmpMG else {
            throw LabFailure("稳态转速或传感器与电机模型不一致。")
        }
        report.append("稳态 · \(rpm) RPM · \(ina.busVoltageText) · \(ina.currentText) · \(base.temperatureText) · \(vibration) mg")

        try lab.inmp441CaptureFrames(mic, frames: 512)
        try lab.spectrumAnalyzeFrame(fft)
        let spectrum = try lab.spectrumSnapshot(fft)
        let microphone = try lab.inmp441Snapshot(mic)
        guard microphone.capturedFrames == 512, microphone.rms24Bit > 0, spectrum.sampleRateHz == 16000,
              spectrum.events.last?.detail.hasPrefix("I2S3_") == true,
              abs(spectrum.dominantFreqHz - 1500) <= 31.25 else {
            throw LabFailure("I²S3 麦克风采样来源或 FFT 主峰错误。")
        }
        report.append("INMP441 · RMS \(microphone.rms24Bit)（24 位）· 512 点 FFT 主峰 \(spectrum.dominantFreqHz) Hz")

        try lab.mqttDisconnect(broker, unexpected: true)
        let offline = try lab.mqttSnapshot(broker)
        let canBefore = try lab.usbCANSnapshot(adapter).rxCount
        let plcBefore = try lab.modbusTCPSnapshot(server).requestCount
        var pending: [MotorBenchSnapshot] = []
        for target in [150, 180, 200] {
            guard try lab.mqttSnapshot(broker).state == .reconnecting else {
                throw LabFailure("离线采样窗口提前结束。")
            }
            try lab.motorBenchSetTargetRPM(bench, rpm: target)
            try lab.motorBenchStep(bench, milliseconds: 1000)
            pending.append(try lab.motorBenchSnapshot(bench))
        }
        guard Set(pending.map(\.measuredRPMDeci)).count == 3, !pending.contains(where: \.faultLatched),
              try lab.usbCANSnapshot(adapter).rxCount == canBefore,
              try lab.modbusTCPSnapshot(server).requestCount == plcBefore,
              try lab.mqttSnapshot(broker).pubTxCount == offline.pubTxCount else {
            throw LabFailure("离线样本无效或发生意外转发。")
        }
        report.append("MQTT 离线 · 缓存 \(pending.count) 条 · 转速 \(pending.map(\.measuredRPM)) RPM")
        try lab.mqttTriggerReconnect(broker)
        for (index, sample) in pending.enumerated() {
            try lab.forwardMotorTelemetry(sample)
            // 逐笔核对三个接收端，避免只验证最后一笔或仅比较发送次数。
            let plc = try lab.modbusTCPSnapshot(server)
            let words = Array(plc.holdingRegisters[16...19])
            let bytes = Data(words.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] })
            let can = try lab.usbCANSnapshot(adapter)
            let mqtt = try lab.mqttSnapshot(broker)
            let message = mqtt.events.last { $0.eventType == .pubRx }
            guard words.map(Int.init) == [sample.measuredRPMDeci, sample.currentMA, sample.tempDeciC, sample.vibrationAmpMG],
                  plc.requestCount == plcBefore + index + 1,
                  can.rxCount == canBefore + index + 1, can.frames.last?.identifier == 0x321,
                  can.frames.last?.data == bytes, mqtt.pubRxCount == offline.pubRxCount + index + 1,
                  message?.topic == "stm32/telemetry/motor",
                  message?.payloadHexOrTag.uppercased() == bytes.map({ String(format: "%02X", $0) }).joined() else {
                throw LabFailure("第 \(index + 1) 条补传的顺序、计数或载荷不匹配。")
            }
        }
        report.append("重连 · 3 条按序补传 · CAN 0x321、PLC HR16–19 与 MQTT 订阅逐条一致")
        return report
    }
}
