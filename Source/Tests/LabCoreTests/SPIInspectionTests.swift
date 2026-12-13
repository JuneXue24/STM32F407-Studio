import XCTest
@testable import LabCore

final class SPIInspectionTests: XCTestCase {
    func testPagePlan() throws {
        let plan = try XCTUnwrap(NORWritePlan(address: 254, count: 300))
        XCTAssertEqual(plan.pages, 3)
        XCTAssertEqual(plan.chunk(0), 254..<256)
        XCTAssertEqual(plan.chunk(1), 256..<512)
        XCTAssertEqual(plan.chunk(2), 512..<554)
        XCTAssertNil(plan.chunk(3))
        XCTAssertNil(plan.chunk(-1))
        XCTAssertEqual(NORWritePlan(address: 0x7fff00, count: 256)?.pages, 1)
        XCTAssertNil(NORWritePlan(address: 0x7fff00, count: 257))
        XCTAssertNil(NORWritePlan(address: -1, count: 0))
        XCTAssertNil(NORWritePlan(address: 1, count: Int.max))
    }

    func testCommandPhases() throws {
        let read = try XCTUnwrap(NORTransaction("1:0B0000FF000000 FFFFFFFFFF1213 7 GPIO3"))
        XCTAssertEqual(read.phase(at: 1), "地址 A23–16")
        XCTAssertEqual(read.phase(at: 4), "空字节")
        XCTAssertTrue(read.phase(at: 6).contains("0x000100"))
        XCTAssertNil(read.diagnosis)
        XCTAssertTrue(NORTransaction("2:030001 FFFFFF 3")?.diagnosis?.contains("2/3") == true)
        let partial = try XCTUnwrap(NORTransaction("3:06 FF 1 INCOMPLETE BITS5 GPIO0"))
        XCTAssertTrue(partial.rejected)
        XCTAssertEqual(partial.trailingBits, 5)
        XCTAssertTrue(partial.diagnosis?.contains("5/8") == true)
        XCTAssertNotNil(NORTransaction("4:02000000 FFFFFFFF 4 INCOMPLETE")?.diagnosis)
        XCTAssertNotNil(NORTransaction("5:0B000000 FFFFFFFF 4")?.diagnosis)
        XCTAssertNotNil(NORTransaction("6:020000FF0102 FFFFFFFFFFFF 6 ACCEPT WRAP")?.diagnosis)
    }

    func testTimingRequiresMatchingEdgesAndSamples() throws {
        let tx = try XCTUnwrap(NORTransaction("100:06 FF 1 GPIO0"))
        func frame(_ corrupt: Bool, omitted: Int = 0) -> TraceFrame {
            var events = [TraceEvent(time: 1, source: 261, value: 0x200),TraceEvent(time: 2, source: 6, value: 1)]
            for i in 0..<8 {
                let t = Int64(5+i*10)
                events.append(TraceEvent(time: t, source: 7, value: (Int32(corrupt ? 7 : 6) >> (7-i)) & 1))
                events.append(TraceEvent(time: t+2, source: 5, value: 1))
                events.append(TraceEvent(time: t+7, source: 5, value: 0))
            }
            events.append(TraceEvent(time: 83, source: 261, value: 0x64ff))
            events.append(TraceEvent(time: 100, source: 261, value: 0x201))
            // A new clock transition after CS release must not count as a ninth bit.
            events.append(TraceEvent(time: 100, source: 30, value: 1))
            events.append(TraceEvent(time: 100, source: 5, value: 1))
            return TraceFrame(state: .complete, start: 0, end: 100, trigger: nil, overwritten: 0,
                              availableFrom: 0, omitted: omitted, initial: Array(repeating: 0, count: 262), events: events)
        }
        XCTAssertEqual(SPICapture(tx, frame: frame(false), config: SPICapture.config)?.samples.count, 8)
        XCTAssertNil(SPICapture(tx, frame: frame(true), config: SPICapture.config))
        XCTAssertNil(SPICapture(tx, frame: frame(false, omitted: 1), config: SPICapture.config))
        XCTAssertNil(SPICapture(tx, frame: frame(false), config: TraceConfig(sources:[TraceSource.buses[5]])))
    }
}
