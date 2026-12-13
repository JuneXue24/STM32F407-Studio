import XCTest
@testable import LabCore

final class DMAFlowTests: XCTestCase {
    func testFlowPreservesSimultaneousEvents() throws {
        let feed = try DMAFlow("1,9\n20,2,2,RX,TC,0,0,1073811460,536871687\n20,2,2,RX,SWITCH,8,1,1073811460,536871936\n21,2,2,IRQ,ENTER,0,0,0,0")
        XCTAssertTrue(feed.recording)
        XCTAssertEqual(feed.events.map(\.id), [9,10,11])
        XCTAssertEqual(feed.events.map(\.action), ["TC","SWITCH","ENTER"])
        XCTAssertEqual(feed.events[1].bank, 1)
        XCTAssertEqual(feed.events[2].stream.irq, 58)
    }

    func testMalformedEvents() throws {
        XCTAssertTrue(try DMAFlow("0,0").events.isEmpty)
        for row in ["1,2,8,TX,TC,0,0,0,0", "1,1,5,TX,ENTER,0,0,0,0", "1,2,2,RX,SWITCH,8,2,0,0",
                    "0,1,2,COPY,HT,65536,0,0,0", "0,1,2,COPY,HT,1,0,-1,0"] {
            XCTAssertThrowsError(try DMAFlow("1,0\n" + row))
        }
        XCTAssertThrowsError(try DMAFlow("1,\(Int.max)"))
    }

    func testDoubleBufferBoundaries() throws {
        let header = "2 \(0x080c0519) 4 2 1073811460 536871680 0 8220 64 6 1 0 6 0 01020304 "
        let rx = try SerialDMAState(uart: 1, report: header + "536871936 05060000")
        XCTAssertEqual(rx.bank, 1)
        XCTAssertEqual(rx.cursor, 2)
        XCTAssertEqual(rx.secondBytes, Data([5,6,0,0]))
        XCTAssertTrue(rx.warnings.isEmpty)
        XCTAssertFalse(try SerialDMAState(uart: 1, report: header + "536871681 02030405").warnings.isEmpty)
        XCTAssertThrowsError(try SerialDMAState(uart: 1, report: header + "537001983 05060000"))
    }
}
