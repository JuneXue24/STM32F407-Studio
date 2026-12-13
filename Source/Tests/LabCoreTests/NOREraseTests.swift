import XCTest
@testable import LabCore

final class NOREraseTests: XCTestCase {
    func testEraseSpans() {
        XCTAssertEqual(NORErase.region(opcode: 0x20, address: 0x7fffff), 0x7ff000..<0x800000)
        XCTAssertEqual(NORErase.region(opcode: 0x52, address: 0xffff), 0x8000..<0x10000)
        XCTAssertEqual(NORErase.region(opcode: 0xd8, address: 0x10fff), 0x10000..<0x20000)
        for op: UInt8 in [0xc7, 0x60] {
            XCTAssertEqual(NORErase.region(opcode: op, address: 0), 0..<0x800000)
        }
        XCTAssertNil(NORErase("DONE 20 1234 20000 4097"))
        XCTAssertNil(NORErase("BUSY 02 1234 2000"))
        XCTAssertNil(NORErase("DONE 20 800000 20000 1"))
    }

    func testVerificationAfterSubsequentWrite() throws {
        let info = try XCTUnwrap(NORErase("DONE 20 001234 20000 3"))
        var image = Data(repeating: 255, count: MediaChip.nor.imageSize)
        image[0xfff] = 0
        image[0x2000] = 0
        XCTAssertEqual(info.verify(image)?.failures, 0)
        image[0x1fff] = 1
        XCTAssertEqual(info.verify(image)?.first, 0x1fff)
        XCTAssertEqual(info.verify(image)?.failures, 1)
        XCTAssertEqual(info.changed, 3)
    }

    func testModeAndBusyDecoding() throws {
        let rejected = try XCTUnwrap(NORTransaction("200:20001234 FFFFFFFF 4 BUSY GPIO3"))
        XCTAssertEqual(rejected.gpioMode, 3)
        XCTAssertTrue(rejected.rejected)
        XCTAssertEqual(rejected.eraseRange, 0x1000..<0x2000)
        let valid = try XCTUnwrap(NORTransaction("300:06 FF 1 GPIO0"))
        XCTAssertTrue(valid.result.isEmpty)
        XCTAssertEqual(valid.gpioMode, 0)
        XCTAssertNil(NORTransaction("400:06 FF 1")?.gpioMode)
    }

    func testProgramCannotSetZeroBits() throws {
        let erased = String(repeating: "FF", count: 255)
        let raw = "0000FF 2 " + erased + "00 " + "12" + String(repeating: "FF", count: 254) + "00 FF12"
        let program = try XCTUnwrap(NORProgram(raw))
        XCTAssertEqual(program.verification?.failures, 1)
        XCTAssertEqual(program.verification?.first, 255)
        XCTAssertEqual(program.verification?.checked, 2)
    }
}
