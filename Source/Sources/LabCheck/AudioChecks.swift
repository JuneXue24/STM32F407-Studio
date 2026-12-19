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
