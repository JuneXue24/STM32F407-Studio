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

    func testCallsAndBranches() {
        let code = Data([0,0xf0,0,0xf8, 0xff,0xf7,0xfe,0xff, 0,0xf0,0,0xb8, 0x98,0x47, 1,0xb5, 1,0xbd])
        let rows = DebugInstruction.decode(code, at: 0x08000200)
        XCTAssertEqual(rows.map(\.assembly), ["bl 0x08000204", "bl 0x08000204", "b.w 0x0800020C",
                                             "blx r3", "push {r0, lr}", "pop {r0, pc}"])
        XCTAssertEqual(DebugInstruction.callWidth(0x4798, 0), 2)
        XCTAssertEqual(DebugInstruction.callWidth(0xf000, 0xf800), 4)
        XCTAssertNil(DebugInstruction.callWidth(0xf000, 0xb800))
        XCTAssertNil(DebugInstruction.callWidth(0x4770, 0))
    }

    func testWatchPermissions() {
        XCTAssertTrue(DebugWatch.valid(Board.sram.upperBound - 4))
        XCTAssertTrue(DebugWatch.valid(Board.ccm.lowerBound))
        for address: UInt32 in [0x08000000, 0x40000000, 0x20000002, .max, Board.sram.upperBound] {
            XCTAssertFalse(DebugWatch.valid(address))
        }
    }
}
