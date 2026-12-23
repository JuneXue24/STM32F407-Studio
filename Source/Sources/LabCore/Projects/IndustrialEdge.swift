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

/// Phase 14 · v0.42.0 独立项目固件实验入口：
/// 先执行 `IndustrialEdgeProjectPreflight`（缺固件、错板型、缺设备或尝试用 `board-fixture.elf` 替代时立即阻断），
/// 再从复位向量运行至项目初始化里程碑，并核验 SRAM 遥测与 USART2 项目身份横幅。
public enum IndustrialEdgeProjectRunner {
    public static func runProjectFirmwareEntry(
        install: RenodeInstallation,
        firmwareURL: URL?,
        templateURL: URL,
        manifest: IndustrialEdgeBoardAdaptationManifest = .defaultF407Pro,
        selectedProfile: BoardProfile = .xyd407,
        bootAdvanceMS: Int = 50
    ) throws -> [String] {
        var options = BoardOptions()
        options.attachModules(try ModuleMigration.decode(Data(contentsOf: templateURL)))
        let (firmware, preflight) = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: firmwareURL,
            manifest: manifest,
            options: options,
            selectedProfile: selectedProfile
        )

        let session = try LabSession(install: install, firmware: firmware, options: options)
        try session.advance(milliseconds: max(10, bootAdvanceMS))

        let snap = try session.snapshot()
        let uart2Text = String(decoding: snap.uart.count > 1 ? snap.uart[1] : Data(), as: UTF8.self)
        let rawBytes = [UInt8](try session.readRAMBytes(
            manifest.buildRecord.expectedTelemetryAddress,
            count: 64
        ))
        var words: [UInt32] = []
        words.reserveCapacity(16)
        for idx in 0..<16 {
            let base = idx * 4
            guard base + 4 <= rawBytes.count else { break }
            let b0 = UInt32(rawBytes[base])
            let b1 = UInt32(rawBytes[base + 1]) << 8
            let b2 = UInt32(rawBytes[base + 2]) << 16
            let b3 = UInt32(rawBytes[base + 3]) << 24
            words.append(b0 | b1 | b2 | b3)
        }

        let verification = IndustrialEdgeIdentityVerifier.verify(
            telemetryWords: words,
            uartBanner: uart2Text,
            buildRecord: manifest.buildRecord
        )
        guard verification.passed else {
            throw LabFailure("项目固件初始化里程碑身份校验失败：" + verification.diagnostics.joined(separator: "；"))
        }

        var lines: [String] = [
            "模式 · \(IndustrialEdgeRunMode.projectFirmware.title)",
            "固件 · \(preflight.firmwareFilename) · SHA-256 \(String(preflight.firmwareSHA256.prefix(16)))… · 向量 \(hex(preflight.vectorAddress)) · MSP \(hex(preflight.stackPointer))",
            "身份 · 版本 v\(verification.firmwareVersion) · \(verification.isMinimalSubproject ? "最小可验证子工程" : "完整项目固件")",
            "横幅 · \(verification.matchedBanner)"
        ]
        if let blocker = preflight.blockerNote, !blocker.isEmpty {
            lines.append("说明 · \(blocker)")
        }
        return lines
    }
}
