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
