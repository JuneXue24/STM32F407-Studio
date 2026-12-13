import XCTest
@testable import LabCore

final class EEPROMInspectionTests: XCTestCase {
    func testReplies() throws {
        let edges = " 10,20,30,40,50,60,70,80,90"
        let end = try XCTUnwrap(EEPROMEvent("10 GPIO READ 195 0 END" + edges, id: 1))
        XCTAssertEqual(end.ninth, true)
        XCTAssertFalse(end.hasIssue)
        XCTAssertEqual(end.samples.last, 90)
        let busy = try XCTUnwrap(EEPROMEvent("10 GPIO ADDR 160 -1 BUSY" + edges, id: 2))
        XCTAssertTrue(busy.hasIssue)
        XCTAssertEqual(busy.ninth, true)
        XCTAssertEqual(busy.title, "设备 0x50 · 写")
        let wrap = try XCTUnwrap(EEPROMEvent("10 GPIO WRITE 195 0 WRAP" + edges, id: 3))
        XCTAssertTrue(wrap.hasIssue)
        XCTAssertEqual(wrap.ninth, false)
        let hw = try XCTUnwrap(EEPROMEvent("10 I2C1 READ 255 0 UNKNOWN", id: 4))
        XCTAssertNil(hw.ninth)
        XCTAssertTrue(hw.samples.isEmpty)
        XCTAssertNotNil(EEPROMEvent("10 GPIO RESTART -1 -1 NONE", id: 5))
    }

    func testInvalidRecords() {
        for item in ["", "10 GPIO ADDR 160 -1 ACK", "10 GPIO ADDR 160 -1 ACK 10,20,30",
                     "10 GPIO READ 255 7 END 10,30,20,40,50,60,70,80,90",
                     "10 I2C1 WRITE 256 1 WP", "10 I2C1 WRITE 0 256 UNKNOWN", "0 GPIO START 1 2 NONE"] {
            XCTAssertNil(EEPROMEvent(item, id: 0))
        }
    }

    func testLongFiles() throws {
        for size in [3_000,30_000] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            var image = Data(repeating: 255, count: MediaChip.nor.imageSize)
            let start = image.count - size
            image.replaceSubrange(start..<image.count, with: data)
            let equal = try FlashComparison(image: image, address: start, file: data)
            XCTAssertEqual(equal.mismatches, 0)
            XCTAssertNil(equal.first)
            image[start+1024] = 0xa5
            image[image.count-1] ^= 1
            let diff = try FlashComparison(image: image, address: start, file: data)
            XCTAssertEqual(diff.mismatches, 2)
            XCTAssertEqual(diff.first, start+1024)
            XCTAssertEqual(diff.expected, 0)
            XCTAssertEqual(diff.actual, 0xa5)
            for offset in [-1, start+1, Int.max] {
                XCTAssertThrowsError(try FlashComparison(image: image, address: offset, file: data))
            }
            XCTAssertThrowsError(try FlashComparison(image: image, address: 0, file: Data()))
        }
    }
}
