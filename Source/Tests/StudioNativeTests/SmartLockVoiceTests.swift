import Foundation
import LabCore
import Testing

struct SmartLockVoiceTests {
    private func frame(_ command: UInt8, start: Int64 = 0) -> [TraceEvent] {
        var events = [TraceEvent(time: start, source: 37, value: 0)]
        var t = start + 5_000_000
        for bit in 0..<8 {
            events.append(TraceEvent(time: t, source: 37, value: 1))
            let high: Int64 = command & (1 << bit) != 0 ? 1_200_000 : 400_000
            events.append(TraceEvent(time: t+high, source: 37, value: 0))
            t += 1_600_000
        }
        events.append(TraceEvent(time: t, source: 37, value: 1))
        return events
    }

    @Test func allBytesAndMixedPins() {
        for byte in UInt8.min...UInt8.max {
            var edges = frame(byte)
            edges.insert(TraceEvent(time: 1, source: 24, value: 1), at: 1)
            #expect(SmartLockVoice.decode(edges).map(\.command) == [byte])
        }
        let two = frame(0x12) + frame(0x80, start: 22_000_000)
        #expect(SmartLockVoice.decode(two).map(\.command) == [0x12, 0x80])
    }

    @Test func recordedSimulationFrame() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let csv = try String(contentsOf: root.appendingPathComponent("docs/smartlock/NV400F-start.csv"), encoding: .utf8)
        var edges: [TraceEvent] = []
        for line in csv.split(whereSeparator: \.isNewline).dropFirst() {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            try #require(fields.count == 6)
            if fields[1] != "PC5" || fields[3] != "level" { continue }
            try #require(fields[2] == "captured" && fields[5] == "0")
            let ns = try #require(Int64(fields[0]))
            let value = try #require(Int32(fields[4]))
            edges.append(TraceEvent(time: ns, source: 37, value: value))
        }
        let commands = SmartLockVoice.decode(edges)
        #expect(commands.map(\.command) == [0x12])
        #expect(commands.first?.startNS == 602_466_550)
        #expect(commands.first?.leadNS == 15_052_170)
    }

    @Test func malformedPulsesAreIgnored() {
        var edges = frame(0x12)
        #expect(SmartLockVoice.decode(Array(edges.dropLast())).isEmpty)
        edges[2] = TraceEvent(time: 5_800_000, source: 37, value: 0)
        #expect(SmartLockVoice.decode(edges).isEmpty)
        edges = frame(0x12)
        edges[1] = TraceEvent(time: 5_000_000, source: 37, value: 0)
        #expect(SmartLockVoice.decode(edges).isEmpty)
    }
}
