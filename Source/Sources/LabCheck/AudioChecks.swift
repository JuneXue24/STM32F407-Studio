import Foundation
import LabCore

func checkI2S(install: RenodeInstallation, firmware: Firmware) throws {
    let i2sId = UUID()
    var options = BoardOptions()
    options.i2sControllers = [
        I2SAttachment(
            id: i2sId,
            name: "I²S3 音频控制器",
            config: I2SConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.i2sSnapshot(i2sId)
    try check(initSnap.controllerName == "I2S3-Audio" && initSnap.bus == .i2s3 && initSnap.streaming
              && initSnap.sampleRate == 48000 && initSnap.i2scfgr == 0x0E00,
              "I²S3 音频控制器挂载成功且 48 kHz 16-bit Philips DMA 循环模式就绪")

    // DMA RX half-transfer writes real PCM16 sine wave into SRAM 0x20004000, then second half into 0x20004200
    try lab.i2sTransferDMAHalf(i2sId, isRx: true, tone: .sine, freqHz: 1000, amplitudePermille: 800)
    let htSnap = try lab.i2sSnapshot(i2sId)
    try check(htSnap.rxFrames == 128 && htSnap.dmaHalfCount == 1 && htSnap.dmaCurrentHalf == 1 && htSnap.peakLeft > 20_000,
              "DMA RX 前半缓冲 (128 帧) 写入 SRAM 0x20004000 并触发 HT 计数与电平统计")

    try lab.i2sTransferDMAHalf(i2sId, isRx: true, tone: .square, freqHz: 1000, amplitudePermille: 500)
    let tcSnap = try lab.i2sSnapshot(i2sId)
    let wordInSram = try lab.readRAMWord(0x20004200)
    try check(tcSnap.rxFrames == 256 && tcSnap.dmaCompleteCount == 1 && tcSnap.dmaCurrentHalf == 0 && wordInSram != 0,
              "DMA RX 后半缓冲 (128 帧) 写入 SRAM 0x20004200 并触发 TC 回绕至前半区")

    // Inject raw PCM16 RX samples & UDR/OVR fault diagnostics
    let sampleBytes = I2SAudioCodec.encodeInterleavedLE([10000, -10000, 20000, -20000])
    try lab.i2sInjectRxSamples(i2sId, data: sampleBytes)
    try lab.i2sInjectFault(i2sId, fault: .underrun)
    let faultSnap = try lab.i2sSnapshot(i2sId)
    try check(faultSnap.rxFrames == 258 && faultSnap.underrunCount == 1
              && faultSnap.events.contains(where: { $0.eventType == "UDR" }),
              "原始 PCM16 样本注入与 TX 下溢 (UDR) 故障记录工作正常")
}

func checkINMP441(install: RenodeInstallation, firmware: Firmware) throws {
    let i2sId = UUID()
    let micLId = UUID()
    let micRId = UUID()
    var i2sCfg = I2SConfiguration()
    i2sCfg.mode = .masterRx
    var micRCfg = INMP441Configuration()
    micRCfg.micName = "INMP441-R"
    micRCfg.channel = .right
    micRCfg.source = .dualTone
    micRCfg.splDb = 100.0
    micRCfg.frequencyHz = 1000
    micRCfg.secondaryFrequencyHz = 2500

    var options = BoardOptions()
    options.i2sControllers = [I2SAttachment(id: i2sId, name: "I²S3 接收控制器", config: i2sCfg)]
    options.inmp441Mics = [
        INMP441Attachment(id: micLId, name: "INMP441 左声道", config: INMP441Configuration()),
        INMP441Attachment(id: micRId, name: "INMP441 右声道", config: micRCfg)
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let snapL0 = try lab.inmp441Snapshot(micLId)
    let snapR0 = try lab.inmp441Snapshot(micRId)
    try check(snapL0.linkedToI2S && snapL0.channel == .left && snapR0.linkedToI2S && snapR0.channel == .right,
              "INMP441 立体声双麦 (L/R) 挂载成功并自动绑定至 I²S3 控制器")

    try lab.inmp441CaptureFrames(micLId, frames: 256)
    let snapL1 = try lab.inmp441Snapshot(micLId)
    let i2sSnap1 = try lab.i2sSnapshot(i2sId)
    try check(snapL1.capturedFrames == 256 && i2sSnap1.rxFrames == 256 && i2sSnap1.peakLeft > 1000 && i2sSnap1.peakRight == 0,
              "左声道 INMP441 采集 256 帧并精准注入 I²S3 RX 左槽位")

    try lab.inmp441InjectClap(micRId, frames: 128)
    let snapR1 = try lab.inmp441Snapshot(micRId)
    let i2sSnap2 = try lab.i2sSnapshot(i2sId)
    try check(snapR1.capturedFrames == 128 && i2sSnap2.rxFrames == 384 && i2sSnap2.peakRight > 2000,
              "右声道 INMP441 注入拍手瞬态脉冲并驱动 I²S3 RX 右槽位电平")

    try lab.inmp441SetAcousticParams(micLId, splDb: 123.0, frequencyHz: 1000, secondaryFrequencyHz: 2500, digitalGainDb: 0.0)
    try lab.inmp441CaptureFrames(micLId, frames: 64)
    let snapOv = try lab.inmp441Snapshot(micLId)
    try check(snapOv.isOverloaded && snapOv.clippedSamples > 0,
              "声压级超过 120 dB SPL 声学过载点 (AOP) 触发削波保护与过载计数")
}

func checkWM8978(install: RenodeInstallation, firmware: Firmware) throws {
    let i2sId = UUID()
    let codecId = UUID()
    var i2sCfg = I2SConfiguration()
    i2sCfg.mode = .masterTx
    var codecCfg = WM8978Configuration()
    codecCfg.bus = .i2s3
    codecCfg.headphoneVolume = 50
    codecCfg.speakerVolume = 45
    codecCfg.micGain = 40

    var options = BoardOptions()
    options.i2sControllers = [I2SAttachment(id: i2sId, name: "I²S3 音频控制器", config: i2sCfg)]
    options.wm8978Codecs = [WM8978Attachment(id: codecId, name: "WM8978 音频编解码器", config: codecCfg)]

    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.wm8978Snapshot(codecId)
    try check(initSnap.linkedToI2S && initSnap.i2cAddress == 0x1A && initSnap.dacEnabled && initSnap.adcEnabled
              && initSnap.headphoneVolume == 50 && initSnap.speakerVolume == 45,
              "WM8978 挂载至 I²C2 (0x1A) 并自动绑定至 I²S3 音频控制器")

    try lab.wm8978WriteRegister(codecId, register: 52, value: 0x13A)
    let r52 = try lab.wm8978ReadRegister(codecId, register: 52)
    try check(r52 == 0x13A, "WM8978 9 位控制寄存器 (R52) 读写一致")

    try lab.wm8978SetEffects(codecId, eqBandDb: [6, 3, 0, -3, 6], threeDDepth: 10)
    let fxSnap = try lab.wm8978Snapshot(codecId)
    try check(fxSnap.eqBandDb == [6, 3, 0, -3, 6] && fxSnap.threeDDepth == 10,
              "WM8978 5 段均衡器与 3D 环绕音效寄存器更新生效")

    try lab.wm8978SetPaths(codecId, dacEnabled: true, adcEnabled: true, headphoneEnabled: true, speakerEnabled: true, inputSource: .dacLoopback, loopback: true)
    try lab.i2sPushTone(i2sId, tone: .sine, freqHz: 1000, frames: 256, amplitudePermille: 800)
    try lab.wm8978ProcessPlayback(codecId, frames: 256, fallbackFreqHz: 1000)
    let playSnap = try lab.wm8978Snapshot(codecId)
    let i2sSnap = try lab.i2sSnapshot(i2sId)
    try check(playSnap.playedFrames == 256 && playSnap.recordedFrames == 256 && playSnap.dacPeakLeft > 1000 && i2sSnap.rxFrames == 256,
              "WM8978 DAC 播放消耗 I²S TX 音频帧并在环回模式下回灌 I²S RX")

    try lab.wm8978CaptureAdc(codecId, frames: 128, freqHz: 1500)
    let recSnap = try lab.wm8978Snapshot(codecId)
    try check(recSnap.recordedFrames == 384 && recSnap.adcPeakLeft > 1000,
              "WM8978 ADC 麦克风通道录音采集 128 帧并更新峰值计量")
}

func checkSpectrumAnalyzer(install: RenodeInstallation, firmware: Firmware) throws {
    let i2sId = UUID()
    let specId = UUID()
    var i2sCfg = I2SConfiguration()
    i2sCfg.mode = .masterTx
    var specCfg = SpectrumAnalyzerConfiguration()
    specCfg.source = .audioI2S
    specCfg.i2sBus = .i2s3
    specCfg.fftSize = .n512
    specCfg.windowFunction = .hann
    specCfg.sampleRateHz = 48_000
    specCfg.primaryFreqHz = 1000.0
    specCfg.secondaryFreqHz = 3000.0
    specCfg.harmonicRatioPermille = 250

    var options = BoardOptions()
    options.i2sControllers = [I2SAttachment(id: i2sId, name: "I²S3 音频控制器", config: i2sCfg)]
    options.spectrumAnalyzers = [SpectrumAnalyzerAttachment(id: specId, name: "FFT 频谱分析仪", config: specCfg)]

    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.spectrumSnapshot(specId)
    try check(initSnap.linkedToI2S && initSnap.fftSize == .n512 && initSnap.windowFunction == .hann
              && initSnap.spectrumBarsDb.count == 64 && initSnap.peakHoldBarsDb.count == 64,
              "频谱分析仪挂载成功并绑定至 I²S3 控制器，64 段频谱与峰值保持缓冲就绪")

    try lab.i2sPushTone(i2sId, tone: .sine, freqHz: 2000, frames: 512, amplitudePermille: 800)
    try lab.spectrumAnalyzeFrame(specId)
    let audioSnap = try lab.spectrumSnapshot(specId)
    try check(audioSnap.analyzedFrames == 1 && abs(audioSnap.dominantFreqHz - 2000.0) < 120.0 && audioSnap.peakDb > -15.0,
              "频谱分析仪从 I²S3 音频流拉取 512 点并准确锁定 2 kHz 主峰")

    try lab.spectrumSetSource(specId, source: .vibrationAccel, sampleRateHz: 800)
    try lab.spectrumSetTestSignal(specId, primaryFreqHz: 50.0, secondaryFreqHz: 150.0, harmonicRatioPermille: 350, noiseFloorDb: -70.0)
    try lab.spectrumAnalyzeFrame(specId)
    let vibSnap = try lab.spectrumSnapshot(specId)
    try check(vibSnap.source == .vibrationAccel && abs(vibSnap.dominantFreqHz - 50.0) < 4.0 && vibSnap.thdPercent > 20.0,
              "频谱分析仪切换至 800 Hz 振动模式并检出 50 Hz 基频与 150 Hz 谐波失真")

    try lab.spectrumClearPeakHold(specId)
    let clearedSnap = try lab.spectrumSnapshot(specId)
    try check(clearedSnap.events.contains(where: { $0.eventType == "CLR_PEAK" }),
              "频谱分析仪峰值保持清除与分析日志记录正常")
}

func checkI2SDMAFFT(install: RenodeInstallation, firmware: Firmware) throws {
    let i2sId = UUID()
    let micLId = UUID()
    let codecId = UUID()
    let specId = UUID()

    var i2sCfg = I2SConfiguration()
    i2sCfg.bus = .i2s3
    i2sCfg.mode = .masterRx
    i2sCfg.sampleRate = .hz16000
    i2sCfg.dmaBufferFrames = 256

    var micLCfg = INMP441Configuration()
    micLCfg.micName = "INMP441-L"
    micLCfg.bus = .i2s3
    micLCfg.channel = .left
    micLCfg.source = .sine
    micLCfg.splDb = 108.0
    micLCfg.frequencyHz = 1000
    micLCfg.secondaryFrequencyHz = 3000
    micLCfg.noiseFloorEnabled = false

    var codecCfg = WM8978Configuration()
    codecCfg.bus = .i2s3

    var specCfg = SpectrumAnalyzerConfiguration()
    specCfg.source = .audioI2S
    specCfg.i2sBus = .i2s3
    specCfg.fftSize = .n256
    specCfg.windowFunction = .hann
    specCfg.sampleRateHz = 16_000

    var options = BoardOptions()
    options.i2sControllers = [I2SAttachment(id: i2sId, name: "I²S3 控制器", config: i2sCfg)]
    options.inmp441Mics = [INMP441Attachment(id: micLId, name: "INMP441 左声道", config: micLCfg)]
    options.wm8978Codecs = [WM8978Attachment(id: codecId, name: "WM8978 编解码器", config: codecCfg)]
    options.spectrumAnalyzers = [SpectrumAnalyzerAttachment(id: specId, name: "FFT 频谱仪", config: specCfg)]

    let lab = try LabSession(install: install, firmware: firmware, options: options)

    let telemBase = I2SFFTClientTelemetry.baseAddress
    let mboxBase = I2SFFTClientTelemetry.mailboxAddress

    func readTelemetry() throws -> I2SFFTClientTelemetry {
        var words: [UInt32] = []
        words.reserveCapacity(I2SFFTClientTelemetry.wordCount)
        for i in 0..<I2SFFTClientTelemetry.wordCount {
            words.append(try lab.readRAMWord(telemBase + UInt32(i * 4)))
        }
        return try I2SFFTClientTelemetry.decode(words: words)
    }

    var cmdSeq: UInt32 = 0
    func runCommand(_ cmd: UInt32, arg0: UInt32 = 0, maxSteps: Int = 45, stepMS: Int = 10) throws -> I2SFFTClientTelemetry {
        cmdSeq += 1
        let targetSeq = cmdSeq
        try lab.writeRAMWord(mboxBase + 0, value: cmd)
        try lab.writeRAMWord(mboxBase + 8, value: arg0)
        try lab.writeRAMWord(mboxBase + 12, value: 0)
        try lab.writeRAMWord(mboxBase + 4, value: targetSeq)
        for _ in 0..<maxSteps {
            try lab.advance(milliseconds: stepMS)
            let snap = try readTelemetry()
            if snap.cmdDone >= targetSeq { return snap }
        }
        let last = try readTelemetry()
        throw LabFailure("i2s-dma-fft 固件命令 \(cmd) (seq=\(targetSeq)) 超时未完成 (phase=\(last.phase), done=\(last.cmdDone), err=0x\(String(last.lastError, radix: 16)))")
    }

    // 1. 固件启动就绪检查
    var boot = try readTelemetry()
    for _ in 0..<20 {
        try lab.advance(milliseconds: 5)
        boot = try readTelemetry()
        if boot.isReady { break }
    }
    try checkCase("i2s_dma_fft.boot", source: .firmware,
                  boot.isReady && boot.fftSize == 256 && boot.lastError == 0,
                  "i2s-dma-fft 固件启动完成并建立 SRAM 遥测与邮箱接口")

    // 2. 固件配置 WM8978 (I2C2 @ 0x1A) + I2S3 (0x40003C00) + DMA1 Stream0 双缓冲 (0x20004000 / 0x20004400)
    let tInit = try runCommand(1, arg0: 16_000)
    let wmSnap = try lab.wm8978Snapshot(codecId)
    let diagInit = try lab.i2sFirmwareDiagnostics(i2sId)
    try checkCase("i2s_dma_fft.init_wm8978_i2s_dma", source: .mixed,
                  tInit.phase >= 2 && tInit.wm8978Writes >= 8 && tInit.wm8978R52 == 0x136
                  && wmSnap.i2cWrites >= 8 && wmSnap.headphoneVolume == 54
                  && diagInit.mmioWrites >= 3 && diagInit.dmaStreamEnabled && diagInit.dmaDoubleBuffer
                  && diagInit.dmaM0Address == 0x2000_4000 && diagInit.dmaM1Address == 0x2000_4400
                  && diagInit.dmaNdtrHalfWords == 512 && diagInit.streaming,
                  "固件经 I²C2 配置 WM8978、经 MMIO 配置 I²S3 与 DMA1 Stream0 双缓冲并启动采样流")

    // 3. 单音 1 kHz (左声道 INMP441)：验证 DMA HT/TC + IRQ 51 + 片上 256 点 FFT 与频谱仪主频一致性及左右声道隔离
    let tSingle = try runCommand(2, arg0: 3, maxSteps: 60, stepMS: 10)
    try lab.spectrumAnalyzeFrame(specId)
    let specSingle = try lab.spectrumSnapshot(specId)
    let diagSingle = try lab.i2sFirmwareDiagnostics(i2sId)
    let auditSingle = I2SDMAFFTAudit.evaluate(
        telemetry: tSingle,
        diagnostics: diagSingle,
        wm8978: wmSnap,
        spectrum: specSingle,
        expectedPrimaryHz: 1000.0,
        expectedSecondaryHz: nil,
        requireLeftDominant: true
    )
    try checkCase("i2s_dma_fft.single_tone_1khz_audit", source: .mixed,
                  auditSingle.passed && tSingle.fftRuns >= 1,
                  "1 kHz 左声道正弦激励：DMA 双缓冲 HT/TC 中断、片上 FFT (\(tSingle.dominantFreqHz) Hz) 与频谱仪 (\(Int(specSingle.dominantFreqHz)) Hz) 一致且左声道隔离显著")

    // 4. 双音 1 kHz + 3 kHz：切换 INMP441 声源为双音并验证片上 FFT 同时锁定主频与次峰
    try lab.inmp441SetSource(micLId, source: .dualTone)
    try lab.inmp441SetAcousticParams(micLId, splDb: 108.0, frequencyHz: 1000, secondaryFrequencyHz: 3000, digitalGainDb: 0.0)
    let tDual = try runCommand(2, arg0: 3, maxSteps: 60, stepMS: 10)
    try lab.spectrumAnalyzeFrame(specId)
    let specDual = try lab.spectrumSnapshot(specId)
    let diagDual = try lab.i2sFirmwareDiagnostics(i2sId)
    let auditDual = I2SDMAFFTAudit.evaluate(
        telemetry: tDual,
        diagnostics: diagDual,
        wm8978: wmSnap,
        spectrum: specDual,
        expectedPrimaryHz: 1000.0,
        expectedSecondaryHz: 3000.0,
        requireLeftDominant: true
    )
    try checkCase("i2s_dma_fft.dual_tone_1k_3k", source: .mixed,
                  auditDual.passed && tDual.fftRuns >= 2,
                  "1 kHz + 3 kHz 双音激励：片上 FFT 准确跟踪主峰 (\(tDual.dominantFreqHz) Hz) 与次峰 (\(tDual.secondaryFreqHz) Hz)")

    // 5. 停止 I²S3 与 DMA1 Stream0 后推进仿真 40 ms：严禁任何外设 DMA/定时或固件计数自行增长
    let tStopped0 = try runCommand(3)
    let diagStopped0 = try lab.i2sFirmwareDiagnostics(i2sId)
    try lab.advance(milliseconds: 40)
    let tStopped1 = try readTelemetry()
    let diagStopped1 = try lab.i2sFirmwareDiagnostics(i2sId)
    let stopIssues = I2SDMAFFTAudit.verifyStoppedGuard(
        beforeTelemetry: tStopped0,
        afterTelemetry: tStopped1,
        beforeDiag: diagStopped0,
        afterDiag: diagStopped1
    )
    try checkCase("i2s_dma_fft.stop_zero_autonomous_updates", source: .mixed,
                  stopIssues.isEmpty && tStopped1.stoppedTicks > tStopped0.stoppedTicks,
                  "停止 I²S3 与 DMA1 Stream0 后推进 40 ms，DMA HT/TC、定时器与 FFT 遥测零自行更新")

    // 6. 重启采样流并切换 2.5 kHz 单音验证恢复跟踪
    try lab.inmp441SetSource(micLId, source: .sine)
    try lab.inmp441SetAcousticParams(micLId, splDb: 108.0, frequencyHz: 2500, secondaryFrequencyHz: 3000, digitalGainDb: 0.0)
    _ = try runCommand(4, arg0: 16_000)
    let tRestart = try runCommand(2, arg0: 3, maxSteps: 60, stepMS: 10)
    try lab.spectrumAnalyzeFrame(specId)
    let specRestart = try lab.spectrumSnapshot(specId)
    let diagRestart = try lab.i2sFirmwareDiagnostics(i2sId)
    let auditRestart = I2SDMAFFTAudit.evaluate(
        telemetry: tRestart,
        diagnostics: diagRestart,
        wm8978: wmSnap,
        spectrum: specRestart,
        expectedPrimaryHz: 2500.0,
        expectedSecondaryHz: nil,
        requireLeftDominant: true
    )
    try checkCase("i2s_dma_fft.restart_2500hz", source: .mixed,
                  auditRestart.passed && tRestart.fftRuns >= 3,
                  "重启 I²S3/DMA 流后切换 2.5 kHz 单音，片上 FFT (\(tRestart.dominantFreqHz) Hz) 与频谱仪同步跟踪恢复")

    // 7. 故障注入验证：注入 UDR 与 OVR，固件通过 SPI3_SR/DR 观测并累加故障计数
    try lab.i2sInjectFault(i2sId, fault: .underrun)
    try lab.i2sInjectFault(i2sId, fault: .overrun)
    let tFault = try runCommand(5)
    let diagFault = try lab.i2sFirmwareDiagnostics(i2sId)
    try checkCase("i2s_dma_fft.fault_udr_ovr", source: .mixed,
                  diagFault.underrunCount >= 1 && diagFault.overrunCount >= 1
                  && (tFault.udrCount >= 1 || tFault.ovrCount >= 1),
                  "注入 I²S UDR/OVR 故障后外设状态位与固件中断/轮询故障计数同步捕获")
}

