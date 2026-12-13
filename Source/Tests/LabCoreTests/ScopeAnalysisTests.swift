import XCTest
@testable import LabCore

final class ScopeAnalysisTests: XCTestCase {
    let a = TraceSource.analog(Pin("PC0")!)
    let b = TraceSource.analog(Pin("PC1")!)

    private func frame(_ events: [TraceEvent], omitted: Int = 0, trigger: Int64? = nil, start: Int64 = 0) -> TraceFrame {
        TraceFrame(state: .complete, start: start, end: 1_000_000_000, trigger: trigger,
                   overwritten: 0, availableFrom: start, omitted: omitted,
                   initial: Array(repeating: 0, count: 262), events: events)
    }

    func testSpectrumScalingAndDC() throws {
        let events = (0..<2048).map { i -> TraceEvent in
            let phase = 2 * Double.pi * Double(i) * 64 / 2048
            let mv = Int32((1500 + 1200 * sin(phase)).rounded())
            return TraceEvent(time: Int64(i) * 100_000, source: a.id, value: mv)
        }
        let fft = try frame(events).spectrum(a, window: 0...204_800_000)
        XCTAssertEqual(fft.peak, 64)
        XCTAssertEqual(fft.spacingHz * 64, 312.5, accuracy: 0.00001)
        XCTAssertEqual(fft.amplitudes[64], 1.2, accuracy: 0.001)
        XCTAssertEqual(fft.meanVolts, 1.5, accuracy: 0.001)
        XCTAssertNil(try frame(events).spectrum(b, window: 0...204_800_000).peak)
    }

    func testIntervalWeighting() throws {
        let frame = frame([TraceEvent(time: 100, source: a.id, value: 3000),
                           TraceEvent(time: 1100, source: a.id, value: 0)])
        let fft = try frame.spectrum(a, window: 50...10_050)
        XCTAssertEqual(fft.meanVolts, 0.3, accuracy: 1e-8)
    }

    func testConcurrentXY() throws {
        let f = frame([TraceEvent(time: 5, source: a.id, value: 1000),
                       TraceEvent(time: 5, source: b.id, value: 2000),
                       TraceEvent(time: 7, source: a.id, value: 3000)])
        let points = try f.xy(a, b, window: 3...9)
        XCTAssertEqual(points.map(\.x), [0,1,3])
        XCTAssertEqual(points.map(\.y), [0,2,2])
        XCTAssertEqual(try f.xy(b, a, window: 6...7).first?.y, 1)
        XCTAssertThrowsError(try f.xy(a, a, window: 0...9))
    }

    func testMissingSamples() {
        let f = frame([], omitted: 1)
        XCTAssertThrowsError(try f.spectrum(a, window: 0...10000))
        XCTAssertThrowsError(try f.xy(a,b,window: 0...10000))
        XCTAssertThrowsError(try frame([]).spectrum(a, window: 0...1000))
        XCTAssertThrowsError(try frame([]).spectrum(TraceSource.buses[0], window: 0...10000))
    }

    func testAlignment() {
        let f = frame([], trigger: 900, start: 100)
        let previous = frame([], trigger: 700, start: 200)
        XCTAssertEqual(f.alignmentShift(from: previous, preferTrigger: true), 200)
        XCTAssertEqual(f.alignmentShift(from: previous, preferTrigger: false), -100)
        XCTAssertEqual(f.alignmentShift(from: frame([], start: 300), preferTrigger: true), -200)
    }
}
