import XCTest
@testable import LabCore

final class RegisterHistoryTests: XCTestCase {
    func testChangeOnlyAndIndependentAddresses() {
        var h = RegisterHistory()
        h.record([0: 7, 4: 0])
        h.record([0: 7])
        XCTAssertTrue(h.changes.isEmpty)
        h.record([4: 0x80000001])
        h.record([0: 3])
        XCTAssertEqual(h.changes[4]?.first?.mask, 0x80000001)
        XCTAssertEqual(h.changes[0]?.first?.mask, 4)
        XCTAssertEqual(h.changed, [0,4])
        h.record([4: 0x80000001])
        XCTAssertEqual(h.changed, [0])
    }
    func testLimitAndOrder() {
        var h = RegisterHistory(maxEntriesPerAddress: 32)
        for n in 0...40 { h.record([0: UInt32(n)]) }
        XCTAssertEqual(h.changes[0]?.count, 32)
        XCTAssertEqual(h.changes[0]?.first?.after, 40)
        XCTAssertEqual(h.changes[0]?.last?.before, 8)
    }
    func testDefaultCapacity() {
        var h = RegisterHistory()
        for n in 0...130 { h.record([4: UInt32(n)]) }
        XCTAssertEqual(h.changes[4]?.count, 128)
        XCTAssertEqual(h.changes[4]?.first?.after, 130)
        XCTAssertEqual(h.changes[4]?.last?.before, 2)
    }
    func testGPIOFields() {
        for n in 0...15 {
            let pin = Pin("PD\(n)")!
            let base = pin.gpioBase
            XCTAssertEqual(pin.field(at: base), (2*n)..<(2*n+2))
            XCTAssertEqual(pin.field(at: base + 20), n..<(n+1))
            XCTAssertEqual(pin.field(at: base + (n < 8 ? 32 : 36))?.lowerBound, n % 8 * 4)
            XCTAssertNil(pin.field(at: base + (n < 8 ? 36 : 32)))
            XCTAssertNil(pin.field(at: base - 1))
        }
    }
}
