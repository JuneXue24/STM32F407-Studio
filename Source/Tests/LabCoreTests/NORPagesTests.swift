import XCTest
@testable import LabCore

final class NORPagesTests: XCTestCase {
    func testExactAndOverflow() throws {
        let full = try XCTUnwrap(NORTransaction("2:02000000 FFFFFFFF 260 ACCEPT"))
        XCTAssertFalse(full.wraps)
        XCTAssertEqual(full.payloadCount, 256)
        XCTAssertEqual(full.destination(255), 255)
        XCTAssertNil(full.destination(256))
        let overflow = try XCTUnwrap(NORTransaction("3:020000FE123456 FFFFFFFFFFFFFF 7 ACCEPT WRAP"))
        XCTAssertTrue(overflow.wraps)
        XCTAssertEqual(overflow.destination(2), 0)
        XCTAssertEqual(overflow.payload, Data([0x12,0x34,0x56]))
        let rejected = try XCTUnwrap(NORTransaction("4:0200000000 FFFFFFFFFF 5 NO_WEL"))
        XCTAssertTrue(rejected.rejected)
    }

    func testReadWrapsAtChipEnd() throws {
        let read = try XCTUnwrap(NORTransaction("5:0B7FFFFF000000 FFFFFFFFFFAABB 7"))
        XCTAssertEqual(read.payload, Data([0xaa,0xbb]))
        XCTAssertEqual(read.destination(1), 0)
        XCTAssertFalse(read.wraps)
        XCTAssertNil(NORTransaction("1:06 FF 0"))
        XCTAssertNil(NORProgram("000000 256 00 FF"))
    }

    func testPageComparison() throws {
        let old = Data(repeating: 255, count: 1024)
        var current = old
        current[255] = 0
        current[768] = 0
        current[1023] = 1
        let delta = try XCTUnwrap(NORPageDiff(baseline: old, current: current))
        XCTAssertEqual(delta.pages, [0,3])
        XCTAssertEqual(delta.byteCount, 3)
        XCTAssertNil(NORPageDiff(baseline: old, current: Data()))
    }

    func testWaveformMatchChecksBeyondTwelveBytes() {
        let tx = [2,0,0,0] + Array(repeating: 17, count: 9)
        let values = [0x200] + tx.map { ($0 << 12) | 0x4ff } + [0x201]
        let frame = TraceFrame(state: .complete, start: 0, end: 1000, trigger: nil, overwritten: 0,
            availableFrom: 0, omitted: 0, initial: Array(repeating: 0, count: 262),
            events: values.map { TraceEvent(time: 10, source: 261, value: Int32($0)) })
        let prefix = "10:02000000" + String(repeating: "11", count: 8)
        let suffix = " " + String(repeating: "FF", count: 13) + " 13 ACCEPT"
        XCTAssertNotNil(StorageSnapshot.spiInterval(prefix + "11" + suffix, in: frame))
        XCTAssertNil(StorageSnapshot.spiInterval(prefix + "12" + suffix, in: frame))
    }
}
