import XCTest
@testable import LabCore

final class IRQTests: XCTestCase {
    func testWrappedWindowAndNestedReturn() throws {
        let t = try IRQTimeline("0,19\n30,15,2,-1\n35,15,2,5\n40,72,1,30")
        XCTAssertFalse(t.recording)
        XCTAssertEqual(t.events.map(\.id), [19,20,21])
        XCTAssertEqual(t.events.map(\.name), ["SysTick","SysTick","DMA2 Stream0"])
        XCTAssertEqual(t.events.map(\.duration), [nil,5,30])
    }

    func testRejectCorruptFrames() {
        for data in ["", "0,-1", "1,0\n10,15,0,2", "1,0\n10,15,1,11", "1,0\n10,99,1,-1"] {
            XCTAssertThrowsError(try IRQTimeline(data))
        }
    }
}
