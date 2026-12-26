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
