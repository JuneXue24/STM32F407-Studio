import Foundation
import LabCore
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
