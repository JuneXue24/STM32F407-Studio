import XCTest
@testable import LabCore

final class SerialBytesTests: XCTestCase {
    func testCodecsAndSplitCharacters() throws {
        let gbk = Data([0xD1,0xD3,0xCA,0xB1])
        XCTAssertEqual(try SerialCodec.gbk.encode("延时"), gbk)
        XCTAssertEqual(try LineEnding.crlf.encode("延时", hexMode: false, codec: .gbk), gbk + Data([13,10]))
        XCTAssertEqual(try LineEnding.none.encode("FF 00", hexMode: true, codec: .gbk), Data([255,0]))
        XCTAssertEqual(try SerialCodec.automatic.encode("延时"), Data("延时".utf8))
        XCTAssertThrowsError(try SerialCodec.gbk.encode("🧪"))
        for codec in [SerialCodec.gbk,.automatic] {
            XCTAssertEqual(codec.decodeParts(gbk.map { Data([$0]) }).joined(), "延时")
        }
        let sample = "读取字符串为：SPI OK！🧪"
        let parts = Data(sample.utf8).map { Data([$0]) }
        for codec in [SerialCodec.utf8, .automatic] {
            XCTAssertEqual(codec.decodeParts(parts).joined(), sample)
        }
    }

    func testFileAndCRC() {
        let original = Data("123456789".utf8)
        XCTAssertEqual(SerialBytes.crc32(original), 0xcbf43926)
        XCTAssertEqual(SerialBytes.crc32(Data()), 0)
        XCTAssertEqual(SerialBytes.hex(Data([0,255,0x1f])), "00 FF 1F")
        let short = SerialFileCheck(received: Data("12345".utf8), file: original)
        XCTAssertEqual(short.first, 5)
        XCTAssertEqual(short.missing, 4)
        XCTAssertEqual(short.mismatches, 0)
        let extra = SerialFileCheck(received: Data("12X4567890".utf8), file: original)
        XCTAssertEqual(extra.extra, 1)
        XCTAssertEqual(extra.first, 2)
        XCTAssertEqual(extra.mismatches, 1)
        XCTAssertNil(SerialFileCheck(received: original, file: original).first)
    }

    func testSerialRange() throws {
        let data = Data([1,2,3,4])
        XCTAssertEqual(try SerialBytes.payload(data, received: 104, offset: 101, count: 3), Data([2,3,4]))
        for start in [0,99,103,Int.max] {
            XCTAssertThrowsError(try SerialBytes.payload(data, received: 104, offset: start, count: 2))
        }
        XCTAssertThrowsError(try SerialBytes.payload(data, received: 4, offset: 1, count: Int.max))
    }

    func testThreeWayCSV() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        defer { try? FileManager.default.removeItem(at: url) }
        let image = Data(repeating: 0xff, count: MediaChip.nor.imageSize)
        let rx = try SerialReference(uart: 2, data: Data([0,0,0xaa,255,0xbb,0xee]), received: 6, offset: 2, count: 4)
        let result = try FlashComparison(image: image, address: 254, file: Data([255,1,0xbb,0xef]),
                                         ramBase: 0x20000001, serial: rx)
        XCTAssertEqual(result.mismatches, 4)
        XCTAssertEqual(result.flashReferenceDifferences, 3)
        XCTAssertEqual(result.ramSerialDifferences, 3)
        XCTAssertEqual(result.flashSerialDifferences, 3)
        XCTAssertEqual(result.first, 254)
        XCTAssertEqual(result.serialByte, 0xaa)
        try result.exportCSV(to: url)
        let csv = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(csv.contains("0,0x0000FE,0x20000001,2,0xAA,0xFF,0xFF\r\n"))
        XCTAssertEqual(csv.split(whereSeparator: \.isNewline).count, 5)
        XCTAssertThrowsError(try FlashComparison(image: image, address: 0, file: Data([1]), ramBase: 0x20000000, serial: rx))
    }

    func testOfflinePatch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for chip in [MediaChip.eeprom, .nor] {
            let url = chip.imageURL(in: folder)
            let original = Data(repeating: 255, count: chip.imageSize)
            try original.write(to: url)
            let patch = try ImagePatch(address: 253, input: "48 69 00", ascii: false, chip: chip)
            let backup = try patch.save(chip: chip, folder: folder, original: original)
            XCTAssertEqual(try chip.readImage(backup), original)
            let updated = try chip.readImage(url)
            XCTAssertEqual(ImagePatch.ascii(updated.subdata(in: 253..<256)), "Hi.")
            XCTAssertEqual(updated[252], 255)
            XCTAssertThrowsError(try patch.save(chip: chip, folder: folder, original: original))
            XCTAssertThrowsError(try ImagePatch(address: chip.imageSize-1, input: "AB", ascii: true, chip: chip))
            XCTAssertThrowsError(try ImagePatch(address: 0, input: "中文", ascii: true, chip: chip))
            XCTAssertThrowsError(try ImagePatch(address: 0, input: "0", ascii: false, chip: chip))
            XCTAssertEqual(try ImagePatch(address: 0, input: "ABC", ascii: true, chip: chip).bytes, Data([65,66,67]))
        }
    }
}
