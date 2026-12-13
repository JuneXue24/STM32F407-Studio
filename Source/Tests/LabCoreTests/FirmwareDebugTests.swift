import XCTest
@testable import LabCore

final class FirmwareDebugTests: XCTestCase {
    func testMemoryBounds() {
        for range in [Board.flash, Board.ccm, Board.sram] {
            XCTAssertTrue(DebugAddress.readable(range.upperBound - 64, count: 64))
            XCTAssertFalse(DebugAddress.readable(range.upperBound - 60, count: 64))
        }
        for address: UInt32 in [0, 0x40000000, 0x20000001, .max] {
            XCTAssertFalse(DebugAddress.readable(address, count: 64))
        }
        XCTAssertEqual(DebugAddress.parse(" 0X08000200 "), 0x08000200)
        XCTAssertNil(DebugAddress.parse("100000000"))
    }

    func testThumbWidthsAndBranches() {
        let code = Data([0x40,0xf2,7,0, 0xfe,0xe7, 0x70,0x47, 0x08,0x47, 0xff,0xff])
        let rows = DebugInstruction.decode(code, at: 0x08000200)
        XCTAssertEqual(rows.map(\.assembly), ["movw r0, #7", "b 0x08000204", "bx lr", "bx r1"])
        XCTAssertEqual(rows.last?.address, 0x08000208)
    }
}
