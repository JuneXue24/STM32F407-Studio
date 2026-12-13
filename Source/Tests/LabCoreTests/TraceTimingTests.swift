import XCTest
@testable import LabCore

final class TraceTimingTests: XCTestCase {
    private func series(_ values: [Int32]) -> TraceSeries {
        TraceSeries(start: 0, end: Int64(values.count * 10), initial: values[0],
                    events: values.indices.dropFirst().map { TraceEvent(time: Int64($0 * 10), source: 0, value: values[$0]) })
    }

    func testOnlyCompletePulses() {
        let result = series([0,1,1,0,1,1,1,0,0]).pulses()
        XCTAssertEqual(result.map(\.width), [20,10,30])
        XCTAssertEqual(result.map(\.high), [true,false,true])
        XCTAssertTrue(series([0,1,.min,1,0]).pulses().isEmpty)
    }

    func testAnalogThresholds() {
        XCTAssertEqual(series([0,500,1000,499,501,0,500,1000]).analogPeriodNS(), 50)
        XCTAssertNil(series([0,1000,.min,0,1000]).analogPeriodNS())
        XCTAssertNil(series([500,509,500,509]).analogPeriodNS())
        XCTAssertNil(series([700,700,700]).analogPeriodNS())
    }

    func testGeneratedPeriod() {
        var wave = WaveSettings()
        for shape in [WaveSettings.Shape.sine, .triangle, .square, .saw] {
            wave.shape = shape
            let values = (0...wave.steps*4).map { Int32(wave.sample($0)) }
            XCTAssertEqual(series(values).statistics(digital: false).periodNS, Int64(wave.steps * 10))
        }
        XCTAssertEqual(wave.sample(31), wave.high)
        XCTAssertEqual(wave.sample(32), wave.low)
    }

    func testSquareDuty() {
        var wave = WaveSettings()
        wave.shape = .square
        for duty in [0,1,25,50,99,100] {
            wave.duty = duty
            XCTAssertEqual(wave.valid, (1...99).contains(duty))
            if wave.valid {
                XCTAssertEqual((0..<100).filter { wave.sample($0) == wave.high }.count, duty)
            }
        }
        for rate in WaveSettings.rates { XCTAssertEqual(3200000 % (wave.steps * rate), 0) }
    }
}
