import XCTest
@testable import LabCore

final class SmartLockEntryTests: XCTestCase {
    // Change only the local symbol table for this test. Never ship this as a course build.
    private func fixture(duplicate: Bool = false) throws -> Data {
        let url = try XCTUnwrap(Board.asset("SmartLockVoiceProbe", "elf"))
        var bytes = try Data(contentsOf: url)
        for (old, new) in [("reset", "Task1"), ("delay", duplicate ? "Task1" : "Task2")] {
            let range = try XCTUnwrap(bytes.range(of: Data((old + "\0").utf8)))
            bytes.replaceSubrange(range, with: (new + "\0").utf8)
        }
        return bytes
    }

    func testOnlyUniqueDefinedFunctionsInExecutableFlash() throws {
        let url = try XCTUnwrap(Board.asset("SmartLockVoiceProbe", "elf"))
        let original = try SmartLockImage(url: url)
        let raw = try fixture()
        let image = try SmartLockImage(data: raw, name: "fixture")
        XCTAssertTrue(original.taskEntries.isEmpty)
        XCTAssertEqual(image.bytes, original.bytes)
        XCTAssertEqual(image.taskEntries.count, 2)
        XCTAssertEqual(image.taskEntries["Task1"], image.reset & ~1)
        XCTAssertEqual(try XCTUnwrap(image.taskEntries["Task2"]) % 2, 0)
        XCTAssertTrue(try SmartLockImage(data: fixture(duplicate: true), name: "duplicate").taskEntries.isEmpty)
        XCTAssertTrue(SmartLockEntry.symbols(Array(raw), loaded: [false, false]).isEmpty)
        var malformed = raw
        malformed.replaceSubrange(32..<36, with: [255, 255, 255, 255])
        let stripped = try SmartLockImage(data: malformed, name: "missing")
        XCTAssertTrue(stripped.taskEntries.isEmpty)
        XCTAssertEqual(stripped.bytes, original.bytes)
        var noExec = raw
        let offset = raw.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self))) }
        let stride = Int(raw[46]) | (Int(raw[47]) << 8)
        noExec[offset + stride + 8] &= ~4
        XCTAssertTrue(try SmartLockImage(data: noExec, name: "data only").taskEntries.isEmpty)
    }

    func testSchedulerEntriesAreIndependentOfTasks() throws {
        let entries: [String: UInt32] = ["vTaskStartScheduler": 0x08000010,
                                         "xPortStartScheduler": 0x08000020,
                                         "Start_TaskFunction": 0x08000030]
        let reply = "ENTRY_08000030_-1\nENTRY_08000020_100\nENTRY_08000010_100"
        let result = try SmartLockEntry.parse(reply, entries: entries, milliseconds: 1)
        XCTAssertEqual(result.map(\.name), ["vTaskStartScheduler", "xPortStartScheduler", "Start_TaskFunction"])
        XCTAssertEqual(result.map(\.timeNS), [100, 100, nil])
        XCTAssertThrowsError(try SmartLockEntry.parse(reply + "\nENTRY_08000020_101",
                                                      entries: entries, milliseconds: 1))
    }

    func testSnapshotIsCompleteAndBounded() throws {
        let entries: [String: UInt32] = ["Task1": 0x08000010, "Task2": 0x08000020]
        let first = "ENTRY_08000010_0"
        let last = "ENTRY_08000020_-1"
        let parsed = try SmartLockEntry.parse("ignored\n" + last + "\n" + first, entries: entries, milliseconds: 1)
        XCTAssertEqual(parsed.map(\.name), ["Task1", "Task2"])
        XCTAssertEqual(parsed.first?.timeNS, 0)
        XCTAssertNil(parsed.last?.timeNS)
        for bad in ["", last, "ENTRY_08000010_-2", "ENTRY_08000010_1000001",
                    "ENTRY_08000010_1_1", "ENTRY_08000012_1", first + "\n" + first] {
            XCTAssertThrowsError(try SmartLockEntry.parse(bad + "\n" + last, entries: entries, milliseconds: 1))
        }
    }
}
