import XCTest
@testable import LabCore

final class StorageInspectorTests: XCTestCase {
    func testSearchAcrossPagesAndWrap() throws {
        var data = Data(repeating: 0xff, count: 512)
        for start in [0, 255, 510] { data[start] = 0xef; data[start+1] = 0x40 }
        let snap = StorageSnapshot(bytes: data)
        XCTAssertEqual(try snap.find("ef 40", after: 0), 255)
        XCTAssertEqual(try snap.find("EF40", after: 255), 510)
        XCTAssertEqual(try snap.find("ef40", after: 510), 0)
        XCTAssertNil(try snap.find("12", after: -1))
        for bad in ["", "0", "ZZ", String(repeating: "AA", count: 257)] {
            XCTAssertThrowsError(try snap.find(bad, after: -1))
        }
    }

    func testImageReplacement() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let chip = MediaChip.eeprom
        let original = Data(repeating: 1, count: 256)
        let file = chip.imageURL(in: dir)
        try original.write(to: file)
        let input = dir.appendingPathComponent("input.bin")
        try Data(repeating: 7, count: 257).write(to: input)
        XCTAssertThrowsError(try chip.importImage(input, into: dir))
        try Data([1]).write(to: input)
        XCTAssertThrowsError(try chip.importImage(input, into: dir))
        XCTAssertEqual(try chip.readImage(file), original)
        let updated = Data(repeating: 2, count: 256)
        try updated.write(to: input)
        try chip.importImage(input, into: dir)
        XCTAssertEqual(try chip.readImage(file), updated)
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.pathExtension == "bak" })
        XCTAssertEqual(try chip.readImage(backup), original)
    }

    func testSimultaneousChipSelects() {
        let values: [Int32] = [0x200, 0x9f4ff, 0x4ef, 0x201, 0x200, 0x64ff, 0x201]
        func capture(_ values: [Int32]) -> TraceFrame {
            TraceFrame(state: .complete, start: 0, end: 1000, trigger: nil, overwritten: 0,
                       availableFrom: 0, omitted: 0, initial: Array(repeating: 0, count: 262),
                       events: values.map { TraceEvent(time: 10, source: 261, value: $0) })
        }
        let event = "10:9F00 FFEF 2"
        XCTAssertNotNil(StorageSnapshot.spiInterval(event, in: capture(values)))
        XCTAssertNil(StorageSnapshot.spiInterval(event, in: capture(values + values)))
        XCTAssertNil(StorageSnapshot.spiInterval("10:9F00 FFAA 2", in: capture(values)))
    }

    func testJournal() {
        let snap = StorageSnapshot(bytes: Data(), report: "00 00 READY|1:06 FF 1|3:9F000000 FFEF4017 4")
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertTrue(StorageSnapshot.describe(snap.events[0], chip: .nor).contains("JEDEC ID"))
        XCTAssertTrue(StorageSnapshot.describe("4:GPIO WRITE 07AABB WRAP", chip: .eeprom).contains("页内回绕"))
    }
}

final class NORStatusTests: XCTestCase {
    func testProtection() throws {
        let s = try XCTUnwrap(NORStatus("27 40 BUSY 020000-7FFFFF"))
        XCTAssertTrue(s.enabled && s.bottom && s.busy && s.inverted)
        XCTAssertEqual(s.bp, 1)
        XCTAssertFalse(s.sectors)
        XCTAssertEqual(s.protectedRange, 0x20000...0x7fffff)
        XCTAssertNil(NORStatus("00 00 READY 000000-800000"))
        XCTAssertNil(NORStatus("00 00 READY 001000-000000"))
        XCTAssertNil(try XCTUnwrap(NORStatus("00 00 READY NONE")).protectedRange)
    }

    func testRefusalReason() {
        XCTAssertTrue(StorageSnapshot.describe("15:0200003000 FFFFFFFFFF 5 PROTECTED", chip: .nor).contains("地址受保护"))
        XCTAssertTrue(StorageSnapshot.describe("20:06 FF 1 BUSY", chip: .nor).contains("芯片忙"))
    }
}
