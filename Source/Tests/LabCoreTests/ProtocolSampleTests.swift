import XCTest
@testable import LabCore

final class ProtocolSampleTests: XCTestCase {
    private let clk = TraceSource.gpio(Pin("PA5")!)
    private let tx = TraceSource.gpio(Pin("PA7")!)
    private let rx = TraceSource.gpio(Pin("PA6")!)
    private let cs = TraceSource.gpio(Pin("PB14")!)

    private func frame(_ events: [TraceEvent], idle: Int32, inactive: Int32 = 1) -> TraceFrame {
        var initial = Array(repeating: Int32(1), count: 262)
        initial[clk.id] = idle
        initial[cs.id] = inactive
        return TraceFrame(state: .complete, start: 0, end: 1000, trigger: nil, overwritten: 0,
                          availableFrom: 0, omitted: 0, initial: initial, events: events)
    }

    func testSPIModesBitOrderAndPolarity() throws {
        for mode in 0...3 {
            let idle = Int32(mode / 2)
            for msb in [true, false] {
                let active: Int32 = msb ? 0 : 1
                var events = [TraceEvent(time: 1, source: cs.id, value: active)]
                for i in 0..<8 {
                    let bit = msb ? 7-i : i
                    let t = Int64(10 + 10*i)
                    events.append(TraceEvent(time: t-2, source: tx.id, value: Int32((0x9f >> bit) & 1)))
                    events.append(TraceEvent(time: t-1, source: rx.id, value: Int32((0xef >> bit) & 1)))
                    events.append(TraceEvent(time: t, source: clk.id, value: 1-idle))
                    events.append(TraceEvent(time: t+5, source: clk.id, value: idle))
                }
                let capture = frame(events, idle: idle, inactive: 1-active)
                let result = TraceDecoder.spi(capture, sck: clk, mosi: tx, miso: rx, cs: cs,
                                              mode: mode, msbFirst: msb, activeHigh: !msb)
                let word = try XCTUnwrap(result.first)
                XCTAssertEqual(word.text, "MOSI 9F  MISO EF")
                XCTAssertEqual(word.samples.count, 8)
                XCTAssertEqual(word.samples.first?.time, mode % 2 == 0 ? 10 : 15)
                XCTAssertEqual(word.samples.first?.bit, msb ? 7 : 0)
                XCTAssertEqual(word.samples.last?.time, word.end)
            }
        }
    }

    func testRepeatedStartAndNACK() {
        var events = [TraceEvent]()
        func send(_ source: TraceSource, _ value: Int32) {
            events.append(TraceEvent(time: Int64(events.count+1), source: source.id, value: value))
        }
        func byte(_ value: Int32, ack: Int32) {
            for bit in (0..<8).reversed() {
                send(clk,0); send(tx,(value >> bit) & 1); send(clk,1)
            }
            send(clk,0); send(tx,ack); send(clk,1)
        }
        send(tx,0)
        byte(0xa0, ack: 0)
        send(clk,0); send(tx,1); send(clk,1); send(tx,0)
        byte(0xa1, ack: 0)
        byte(0x5a, ack: 1)
        send(clk,0); send(tx,0); send(clk,1); send(tx,1)
        let result = TraceDecoder.i2c(frame(events, idle: 1), scl: clk, sda: tx)
        XCTAssertEqual(result.map(\.text), ["START","0x50 W ACK","Repeated START","0x50 R ACK","0x5A NACK","STOP"])
        XCTAssertEqual(result.map { $0.samples.count }, [0,9,0,9,9,0])
        XCTAssertEqual(result.dropLast().last?.samples.last?.label, "NACK")
    }
}
