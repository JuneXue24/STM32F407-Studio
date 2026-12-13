import XCTest
@testable import LabCore

final class DebugInspectionTests: XCTestCase {
    func testUnsignedConditions() {
        let watch = DebugWatch(name: "sum", address: 0x20000004)
        func results(_ value: UInt32) -> [Bool] {
            DebugCondition.Comparison.allCases.map {
                DebugCondition(watch: watch, comparison: $0, threshold: 12).matches(value)
            }
        }
        XCTAssertEqual(results(12), [true, false, false, true, false, true])
        XCTAssertEqual(results(0), [false, true, true, true, false, false])
        XCTAssertEqual(results(.max), [false, true, false, false, true, true])
        XCTAssertEqual(DebugCondition.parse(" 12 "), 12)
        XCTAssertEqual(DebugCondition.parse("0x12"), 18)
        XCTAssertNil(DebugCondition.parse("-1"))
        XCTAssertNil(DebugCondition.parse("0x100000000"))
    }

    func testArrayBounds() {
        XCTAssertNotNil(DebugArray(address: Board.sram.upperBound - 1, count: 1, width: 1))
        XCTAssertNil(DebugArray(address: Board.sram.upperBound - 1, count: 2, width: 1))
        XCTAssertNil(DebugArray(address: 0x08000000, count: 1, width: 1))
        XCTAssertNil(DebugArray(address: 0x40000000, count: 1, width: 4))
        XCTAssertNil(DebugArray(address: 0x20000001, count: 1, width: 2))
        XCTAssertNil(DebugArray(address: 0x20000000, count: 65, width: 4))
        XCTAssertNil(DebugArray(address: .max, count: .max, width: 1))
        XCTAssertNotNil(DebugArray(address: Board.ccm.lowerBound, count: 64, width: 4))
    }

    func testLittleEndianArrays() throws {
        let bytes = Data([0,1,2,3,4,5,6,7])
        let half = try XCTUnwrap(DebugArray(address: 0x20000002, count: 2, width: 2))
        XCTAssertEqual(half.decode(bytes), [0x0302, 0x0504])
        let word = try XCTUnwrap(DebugArray(address: 0x20000000, count: 2, width: 4))
        XCTAssertEqual(word.decode(bytes), [0x03020100,0x07060504])
        let page = try XCTUnwrap(DebugArray(address: 0x20000003, count: 256, width: 1))
        XCTAssertEqual(page.length, 260)
        XCTAssertEqual(page.decode(Data(repeating: 17, count: 260)), [UInt32](repeating: 17, count: 256))
    }
}
