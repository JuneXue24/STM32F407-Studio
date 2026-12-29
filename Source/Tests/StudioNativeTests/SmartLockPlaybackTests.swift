import Foundation
@testable import LabCore
import Testing

struct SmartLockPlaybackTests {
    private func event(_ ns: Int64, _ kind: UInt8, _ command: UInt8 = 0x12) -> Data {
        withUnsafeBytes(of: ns.littleEndian) { Data($0) } + Data([kind, command])
    }

    @Test func playbackAndBusyCollision() throws {
        let start = event(10, 0)
        let collision = event(1_000_000, 2, 0x80)
        let completed = start + collision + event(80_000_010, 1)
        for mode in [NV400Mode.normal, .inverted] {
            let idle: UInt8 = mode == .normal ? 0 : 1
            let playing = try NV400Report(mode: mode, snapshot: Data([1, idle ^ 1, 0]) + start)
            #expect(playing.high == (mode == .normal))
            let finished = try NV400Report(mode: mode, snapshot: Data([1, idle, 0]) + completed)
            #expect(finished.events.map(\.kind) == [.start, .rejected, .finish])
            #expect(finished.events.map(\.command) == [0x12, 0x80, 0x12])
            #expect(finished.events.last?.timeNS == 80_000_010)
        }
    }

    @Test func faultScenarios() throws {
        let stuck = try NV400Report(mode: .stuck, snapshot: Data([1, 1, 0]) + event(20, 0))
        #expect(stuck.high)
        let silent = try NV400Report(mode: .silent, snapshot: Data([1, 0, 0]) + event(20, 3))
        #expect(!silent.high)
        #expect(silent.events.first?.kind == .silent)
        let noRequest = try NV400Report(mode: .inverted, snapshot: Data([1, 1, 0]))
        #expect(noRequest.events.isEmpty)
    }

    @Test func rejectInvalidHistory() {
        let low = Data([1, 0, 0]), high = Data([1, 1, 0])
        let start = event(10, 0), finish = event(80_000_010, 1)
        let malformed: [Data] = [
            Data(), Data([2, 0, 0]), Data([1, 2, 0]), Data([1, 0, 1]), low + Data([0]),
            Data(repeating: 0, count: 10253), low + event(1, 4), low + event(1, 3),
            high + event(-1, 0), low + start, high + start + start, low + finish,
            low + event(10, 2), high + start + event(9, 2),
            low + start + event(13, 1), low + start + event(80_000_010, 1, 0x13)
        ]
        for snapshot in malformed {
            #expect(throws: LabFailure.self) { try NV400Report(mode: .normal, snapshot: snapshot) }
        }
        for mode in [NV400Mode.off, .stuck, .silent] {
            let completed = low + start + finish
            #expect(throws: LabFailure.self) { try NV400Report(mode: mode, snapshot: completed) }
        }
    }
}

extension SmartLockPlaybackTests {
    @Test func checkpointRequiresMatchingPinAndTime() throws {
        func row(_ high: Bool) -> SmartLockSample {
            SmartLockSample(milliseconds: 40, pc: 0, paIDR: 0, pbMode: 0, pbODR: 0,
                            reload: 0, ram0: 0, ram4: 0, exception: 0, hclk: nil,
                            lcd: SmartLockLCD(), pc4: high, ram18: 0)
        }
        for mode in [NV400Mode.normal, .inverted] {
            let high = mode == .normal
            let header = Data([1, high ? 1 : 0, 0])
            let report = try NV400Report(mode: mode, snapshot: header + event(30_000_000, 0))
            let point = try VoiceCheckpoint(sample: row(high), feedback: report)
            #expect(point.summary.contains("· 忙 ·"))
            #expect(throws: LabFailure.self) { try VoiceCheckpoint(sample: row(!high), feedback: report) }
            let future = try NV400Report(mode: mode, snapshot: header + event(40_000_001, 0))
            #expect(throws: LabFailure.self) { try VoiceCheckpoint(sample: row(high), feedback: future) }
        }
    }

    @Test func faultCheckpointsEndAfterTimeout() {
        #expect(VoiceCheckpoint.times(.off).isEmpty)
        #expect(VoiceCheckpoint.times(.silent) == [75])
        #expect(VoiceCheckpoint.times(.stuck) == [40,75,165])
        #expect(VoiceCheckpoint.times(.normal) == [40,75,125,165])
        #expect(VoiceCheckpoint.times(.inverted) == VoiceCheckpoint.times(.normal))
    }
}
