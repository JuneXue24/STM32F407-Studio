import Foundation
import XCTest
@testable import LabCore

final class CaptureBundleTests: XCTestCase {
    private func makeTempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-cap-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeCompositeFixture() -> (frame: TraceFrame, sources: [TraceSource], scopePin: TraceSource, canPin: TraceSource, uartPin: TraceSource) {
        let scopePin = TraceSource.analog(Pin("PC0")!)
        let canPin = TraceSource.gpio(Pin("PD1")!)
        let uartPin = TraceSource.gpio(Pin("PA9")!)
        let sources = [scopePin, canPin, uartPin]

        var events: [TraceEvent] = []
        // 1. 1 kHz 方波模拟采样（0..5 ms，500 mV <-> 2500 mV）
        for step in 0..<10 {
            let t = Int64(step) * 500_000
            events.append(TraceEvent(time: t, source: scopePin.id, value: step % 2 == 0 ? 500 : 2_500))
        }
        // 2. 独立线级 CAN 标准帧（ID=0x180, payload=EE 01 07 08）
        let canSeries = TraceProtocolSampleGenerator.canLineSeries(
            source: canPin,
            id: 0x180,
            isExtended: false,
            isRemote: false,
            payload: [0xEE, 0x01, 0x07, 0x08],
            bitrate: 500_000,
            startNS: 1_000_000
        )
        events.append(contentsOf: canSeries.events)
        // 3. 独立线级 UART 字节（"OK" @ 115200 8N1）
        let uartSeries = TraceProtocolSampleGenerator.uartLineSeries(
            source: uartPin,
            frames: [[0x4F, 0x4B]],
            baud: 115_200,
            startNS: 2_000_000
        )
        events.append(contentsOf: uartSeries.events)
        events.sort { $0.time < $1.time }

        var initial = Array(repeating: Int32.min, count: 264)
        initial[scopePin.id] = 500
        initial[canPin.id] = 1
        initial[uartPin.id] = 1

        let frame = TraceFrame(
            state: .complete,
            start: 0,
            end: 5_000_000,
            trigger: 1_000_000,
            overwritten: 0,
            availableFrom: 0,
            omitted: 0,
            initial: initial,
            events: events
        )
        return (frame, sources, scopePin, canPin, uartPin)
    }

    func testRoundTripReloadWithoutRenodeMatchesDigestMeasurementsAndDecoding() throws {
        let dir = try makeTempDir("roundtrip")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fx = makeCompositeFixture()
        let url = dir.appendingPathComponent("motor-capture.stm32cap")
        let origin = CaptureDataOrigin(
            sourceKind: .liveCapture,
            boardName: "STM32F407VET6",
            firmwareHash: "deadbeef12345678",
            provenanceNote: "离线重开验收样本"
        )
        let written = try CaptureBundleWriter.write(
            frame: fx.frame,
            sources: fx.sources,
            origin: origin,
            timeUnit: .nanoseconds,
            eventsPerChunk: 32,
            to: url
        )

        // 确认无临时文件残留且分块索引多于 1 块
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(files, ["motor-capture.stm32cap"])
        XCTAssertGreaterThanOrEqual(written.chunkIndex.count, 2)
        XCTAssertTrue(written.checksum.digestVerified)

        // 模拟关闭 Renode 后离线重开录制
        let replay = try OfflineReplaySession(url: url)
        XCTAssertEqual(replay.executionMode, .offlineWaveformReplay)
        XCTAssertFalse(replay.executesFirmware)
        XCTAssertFalse(replay.requiresRenode)
        XCTAssertEqual(replay.bundle.formatVersion, .chunkedV2)
        XCTAssertEqual(replay.bundle.origin.firmwareHash, "deadbeef12345678")
        XCTAssertFalse(replay.bundle.isTruncated)
        XCTAssertNil(replay.bundle.warningMessage)

        let origCAN = TraceDecoder.canFromLine(fx.frame.series(fx.canPin), bitrate: 500_000).map(\.annotation.text)
        let origUART = TraceDecoder.uart(fx.frame.series(fx.uartPin), baud: 115_200, bits: 8, parity: .none, stops: 1).map(\.text)
        let repCAN = replay.decodeCAN(source: fx.canPin, bitrate: 500_000).map(\.annotation.text)
        let repUART = replay.decodeUART(source: fx.uartPin, baud: 115_200).map(\.text)

        let comparison = OfflineReplaySession.compare(
            originalFrame: fx.frame,
            reopened: replay,
            scopeSources: [fx.scopePin],
            originalDecodedTexts: origCAN + origUART,
            reopenedDecodedTexts: repCAN + repUART
        )
        XCTAssertTrue(comparison.allMatched, comparison.summary)
        XCTAssertEqual(repCAN.count, 1)
        XCTAssertEqual(repUART.count, 2)
    }

    func testTailTruncationRecoversOnlyCompleteChunksWithWarning() throws {
        let dir = try makeTempDir("truncated")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fx = makeCompositeFixture()
        let url = dir.appendingPathComponent("truncated.stm32cap")
        let full = try CaptureBundleWriter.write(
            frame: fx.frame,
            sources: fx.sources,
            eventsPerChunk: 20,
            to: url
        )
        XCTAssertGreaterThanOrEqual(full.chunkIndex.count, 3)

        // 在第 2 块（index=2）中间截断文件尾部
        let thirdChunk = full.chunkIndex[2]
        let cutOffset = Int(thirdChunk.fileOffset) + Int(thirdChunk.byteLength) / 2
        let fullData = try Data(contentsOf: url)
        let truncatedURL = dir.appendingPathComponent("truncated-cut.stm32cap")
        try fullData.prefix(cutOffset).write(to: truncatedURL)

        let recovered = try CaptureBundleReader.open(url: truncatedURL)
        XCTAssertTrue(recovered.isTruncated)
        XCTAssertNotNil(recovered.warningMessage)
        XCTAssertEqual(recovered.chunkIndex.count, 2)
        XCTAssertEqual(recovered.frame.events.count, Int(full.chunkIndex[0].eventCount + full.chunkIndex[1].eventCount))
        XCTAssertLessThan(recovered.frame.events.count, fx.frame.events.count)
        XCTAssertTrue(recovered.gaps.contains(where: { $0.reason == .tailTruncated }))
        XCTAssertFalse(recovered.checksum.digestVerified)
    }

    func testLegacyV1TraceBinBackwardCompatibility() throws {
        let dir = try makeTempDir("legacy")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fx = makeCompositeFixture()
        let legacyURL = dir.appendingPathComponent("trace.bin")
        try CaptureBundleWriter.writeLegacyTraceBin(frame: fx.frame, to: legacyURL)

        let replay = try OfflineReplaySession(url: legacyURL)
        XCTAssertEqual(replay.bundle.formatVersion, .legacyV1)
        XCTAssertEqual(replay.bundle.origin.sourceKind, .legacyTraceBin)
        XCTAssertFalse(replay.bundle.isTruncated)
        XCTAssertEqual(replay.bundle.frame.events.count, fx.frame.events.count)
        XCTAssertEqual(
            replay.bundle.checksum.eventDigestSHA256,
            CaptureBundleWriter.eventDigestSHA256(events: fx.frame.events)
        )
        XCTAssertEqual(replay.measureScope(for: fx.scopePin), fx.frame.measureScope(fx.scopePin))
        XCTAssertEqual(replay.decodeCAN(source: fx.canPin, bitrate: 500_000).count, 1)
    }

    func testOfflineReplayNavigationSpeedAndModeDistinction() throws {
        let dir = try makeTempDir("replay-nav")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fx = makeCompositeFixture()
        let url = dir.appendingPathComponent("nav.stm32cap")
        _ = try CaptureBundleWriter.write(frame: fx.frame, sources: fx.sources, eventsPerChunk: 25, to: url)

        let replay = try OfflineReplaySession(url: url)
        XCTAssertEqual(replay.executionMode, .offlineWaveformReplay)
        XCTAssertFalse(replay.executesFirmware)
        XCTAssertTrue(ReplayExecutionMode.liveFirmwareExecution.executesFirmware)
        XCTAssertTrue(replay.modeBanner.contains("不执行固件"))

        // 触发点跳转、分块跳转与倍速步进
        XCTAssertEqual(replay.jumpToTrigger(), 1_000_000)
        replay.setPlaybackRate(2.0)
        XCTAssertEqual(replay.stepPlayback(realDeltaMS: 0.5), 2_000_000)
        replay.setPlaybackRate(0.5)
        XCTAssertEqual(replay.stepPlayback(realDeltaMS: 1.0), 2_500_000)
        XCTAssertNotNil(replay.jumpToChunk(0))
        XCTAssertEqual(replay.seek(toTimeNS: 99_000_000), 5_000_000)
    }
}
