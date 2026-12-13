import XCTest
@testable import LabCore

final class NORComparisonTests: XCTestCase {
    func testBufferLimits() {
        for area in [Board.ccm, Board.sram] {
            XCTAssertTrue(FlashComparison.validBuffer(area.lowerBound, count: area.count))
            XCTAssertTrue(FlashComparison.validBuffer(area.upperBound-1, count: 1))
            XCTAssertFalse(FlashComparison.validBuffer(area.lowerBound, count: area.count+1))
            XCTAssertFalse(FlashComparison.validBuffer(area.upperBound-1, count: 2))
            XCTAssertFalse(FlashComparison.validBuffer(area.lowerBound, count: Int.max))
            XCTAssertFalse(FlashComparison.validBuffer(area.lowerBound, count: 0))
        }
        XCTAssertFalse(FlashComparison.validBuffer(0x40000000, count: 1))
        XCTAssertFalse(FlashComparison.validBuffer(UInt32.max, count: 2))
    }

    func testHistory() throws {
        let item = try XCTUnwrap(NORChange("2200000 PROGRAM 254 4 3"))
        XCTAssertTrue(item.wraps)
        XCTAssertEqual(item.changed, 3)
        XCTAssertEqual(item.address, 254)
        XCTAssertFalse(try XCTUnwrap(NORChange("3000000 PROGRAM 256 256 256")).wraps)
        XCTAssertTrue(try XCTUnwrap(NORChange("4000000 ERASE 4096 4096 2")).erase)
        for raw in ["", "0 ERASE 8388607 4096 2", "-1 ERASE 0 4096 3", "0 PROGRAM 0 2 3",
                    "0 PROGRAM 0 300 257", "0 WRITE 0 0 0", "0 PROGRAM -1 2 1"] {
            XCTAssertNil(NORChange(raw))
        }
    }

    func testCSVAndAddressMapping() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        var image = Data(repeating: 255, count: MediaChip.nor.imageSize)
        image[256] = 0x12
        let buffer = Data([255,0x34,255,0x00])
        let result = try FlashComparison(image: image, address: 255, file: buffer, ramBase: 0x20000001)
        XCTAssertEqual(result.first, 256)
        XCTAssertEqual(result.firstRAM, 0x20000002)
        image[256] = 0x34
        try result.exportCSV(to: url)
        let rows = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\r\n")
        XCTAssertEqual(rows, ["offset,flash_address,ram_address,ram_hex,flash_hex",
                              "1,0x000100,0x20000002,0x34,0x12", "3,0x000102,0x20000004,0x00,0xFF",""])
        let big = try FlashComparison(image: image, address: 0, file: Data(repeating: 0xEE, count: 30000))
        try big.exportCSV(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("offset,flash_address,reference_hex,flash_hex\r\n"))
        XCTAssertEqual(text.split(whereSeparator: \.isNewline).count, 30001)
        XCTAssertTrue(text.hasSuffix("29999,0x00752F,0xEE,0xFF\r\n"))
    }
}
