import Foundation
import LabCore

/// 离线自检第 55 项（v0.41.2 · 录制与离线回放）：
/// 验证带格式版本的分块捕获包原子写盘、脱离 Renode 重开后的事件摘要/测量值/解码条目一致性、
/// 尾部截断仅恢复完整块与明确提示、旧版 v1 `trace.bin` 兼容读取及离线波形回放与固件执行模式区分。
func checkCaptureBundle() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-labcheck-cap-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let scopePin = TraceSource.analog(Pin("PC0")!)
    let canPin = TraceSource.gpio(Pin("PD1")!)
    let uartPin = TraceSource.gpio(Pin("PA9")!)
    let sources = [scopePin, canPin, uartPin]

    var events: [TraceEvent] = []
    for step in 0..<10 {
        events.append(TraceEvent(time: Int64(step) * 500_000, source: scopePin.id, value: step % 2 == 0 ? 500 : 2_500))
    }
    events.append(contentsOf: TraceProtocolSampleGenerator.canLineSeries(
        source: canPin, id: 0x180, isExtended: false, isRemote: false,
        payload: [0xEE, 0x01, 0x07, 0x08], bitrate: 500_000, startNS: 1_000_000
    ).events)
    events.append(contentsOf: TraceProtocolSampleGenerator.uartLineSeries(
        source: uartPin, frames: [[0x4F, 0x4B]], baud: 115_200, startNS: 2_000_000
    ).events)
    events.sort { $0.time < $1.time }

    var initial = Array(repeating: Int32.min, count: 264)
    initial[scopePin.id] = 500
    initial[canPin.id] = 1
    initial[uartPin.id] = 1

    let frame = TraceFrame(
        state: .complete, start: 0, end: 5_000_000, trigger: 1_000_000,
        overwritten: 0, availableFrom: 0, omitted: 0, initial: initial, events: events
    )

    // 1. 分块写入临时文件后原子提交，关闭 Renode 后重开比对事件摘要、测量值与解码条目
    let bundleURL = dir.appendingPathComponent("capture.stm32cap")
    let written = try CaptureBundleWriter.write(
        frame: frame, sources: sources,
        origin: CaptureDataOrigin(sourceKind: .liveCapture, boardName: "STM32F407VET6", firmwareHash: "cafebabe01"),
        eventsPerChunk: 24, to: bundleURL
    )
    let dirEntries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    let atomicOk = dirEntries == ["capture.stm32cap"] && written.chunkIndex.count >= 3 && written.checksum.digestVerified

    let replay = try OfflineReplaySession(url: bundleURL)
    let origCAN = TraceDecoder.canFromLine(frame.series(canPin), bitrate: 500_000).map(\.annotation.text)
    let origUART = TraceDecoder.uart(frame.series(uartPin), baud: 115_200, bits: 8, parity: .none, stops: 1).map(\.text)
    let repCAN = replay.decodeCAN(source: canPin, bitrate: 500_000).map(\.annotation.text)
    let repUART = replay.decodeUART(source: uartPin, baud: 115_200).map(\.text)
    let cmp = OfflineReplaySession.compare(
        originalFrame: frame, reopened: replay, scopeSources: [scopePin],
        originalDecodedTexts: origCAN + origUART, reopenedDecodedTexts: repCAN + repUART
    )
    let modeOk = replay.executionMode == .offlineWaveformReplay
        && !replay.executesFirmware
        && !replay.requiresRenode
        && ReplayExecutionMode.liveFirmwareExecution.executesFirmware
        && replay.modeBanner.contains("不执行固件")

    // 2. 跳转与倍速回放（纯游标推进，不执行固件）
    let trigPos = replay.jumpToTrigger()
    replay.setPlaybackRate(2.0)
    let stepped2x = replay.stepPlayback(realDeltaMS: 0.5)
    replay.setPlaybackRate(0.5)
    let steppedHalf = replay.stepPlayback(realDeltaMS: 1.0)
    let navOk = trigPos == 1_000_000 && stepped2x == 2_000_000 && steppedHalf == 2_500_000 && replay.jumpToChunk(0) != nil

    // 3. 尾部截断时仅回放完整块并显式提示 + 写入缺口
    let cutPoint = Int(written.chunkIndex[2].fileOffset) + Int(written.chunkIndex[2].byteLength) / 2
    let rawBytes = try Data(contentsOf: bundleURL)
    let truncatedURL = dir.appendingPathComponent("truncated.stm32cap")
    try rawBytes.prefix(cutPoint).write(to: truncatedURL)
    let rec = try CaptureBundleReader.open(url: truncatedURL)
    let expectedRecoveredCount = Int(written.chunkIndex[0].eventCount + written.chunkIndex[1].eventCount)
    let truncOk = rec.isTruncated
        && rec.warningMessage != nil
        && rec.chunkIndex.count == 2
        && rec.frame.events.count == expectedRecoveredCount
        && rec.gaps.contains(where: { $0.reason == .tailTruncated })
        && !rec.checksum.digestVerified

    // 4. 保留旧格式 v1 trace.bin 读取能力
    let legacyURL = dir.appendingPathComponent("legacy-trace.bin")
    try CaptureBundleWriter.writeLegacyTraceBin(frame: frame, to: legacyURL)
    let legacyReplay = try OfflineReplaySession(url: legacyURL)
    let legacyOk = legacyReplay.bundle.formatVersion == .legacyV1
        && legacyReplay.bundle.origin.sourceKind == .legacyTraceBin
        && legacyReplay.bundle.frame.events.count == frame.events.count
        && legacyReplay.bundle.checksum.eventDigestSHA256 == CaptureBundleWriter.eventDigestSHA256(events: frame.events)
        && legacyReplay.measureScope(for: scopePin) == frame.measureScope(scopePin)

    try check(
        atomicOk && cmp.allMatched && modeOk && navOk && truncOk && legacyOk,
        "录制与离线回放：v2 分块捕获包原子写盘、脱离 Renode 摘要/测量/解码一致、尾部截断仅回放完整块、旧格式 v1 兼容及只读回放模式区分"
    )
}
