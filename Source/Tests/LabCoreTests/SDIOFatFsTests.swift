import XCTest
@testable import LabCore

final class SDIOFatFsTests: XCTestCase {
    private func makePattern(length: Int, seed: UInt8) -> Data {
        var data = Data(count: length)
        let base = Int(seed) * 29
        for i in 0..<length {
            data[i] = UInt8((base + i * 7 + (i >> 8)) & 0xFF)
        }
        return data
    }

    func testSDIOSnapshotParsesLegacy18AndExtended20Fields() throws {
        let legacy = try SDIOSnapshot.parse("1 33554432 0 4 4 17 24 8 6 8 6 4096 3072 161 0000009B 00000500 00000000 0")
        XCTAssertTrue(legacy.inserted)
        XCTAssertEqual(legacy.busWidth, .fourBit)
        XCTAssertFalse(legacy.readOnly)
        XCTAssertFalse(legacy.timeoutInjected)

        let extended = try SDIOSnapshot.parse("1 33554432 0 4 4 24 30 8 6 8 6 4096 3072 161 00000099 00000008 00000000 3 1 1")
        XCTAssertTrue(extended.inserted)
        XCTAssertTrue(extended.readOnly)
        XCTAssertTrue(extended.timeoutInjected)
        XCTAssertEqual(extended.errorCount, 3)
    }

    func testIsolatedCopyPreservesOriginalSHA256AndVerifiesCrossBlockFiles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("stm32-sdio-xctest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let orig = dir.appendingPathComponent("user-card.img")
        try FatFsImageBuilder.createImage(at: orig, capacity: .mb32)
        let isolated = try FatFsValidator.makeIsolatedCopy(from: orig)
        defer { isolated.cleanup() }

        let cases: [(String, Int, UInt8)] = [
            ("F511.BIN", 511, 1),
            ("F512.BIN", 512, 2),
            ("F513.BIN", 513, 3),
            ("MULTI.BIN", 2560, 4)
        ]
        for (name, len, seed) in cases {
            let payload = makePattern(length: len, seed: seed)
            try FatFsValidator.writeTestFile(url: isolated.copyURL, name: name, content: payload)
            let check = try FatFsValidator.verifyFile(url: isolated.copyURL, name: name, expected: payload)
            XCTAssertTrue(check.passed, "Expected \(name) (\(len) B) to verify cleanly")
            XCTAssertEqual(check.actualLength, len)
            XCTAssertTrue(check.fatConsistent)
            XCTAssertNil(check.firstMismatchOffset)
        }

        let badCheck = try FatFsValidator.verifyFile(url: isolated.copyURL, name: "F513.BIN", expected: Data(repeating: 0x00, count: 513))
        XCTAssertFalse(badCheck.passed)
        XCTAssertNotNil(badCheck.firstMismatchOffset)

        let missingCheck = try FatFsValidator.verifyFile(url: isolated.copyURL, name: "NONE.BIN", expected: Data([1, 2, 3]))
        XCTAssertFalse(missingCheck.exists)
        XCTAssertFalse(missingCheck.passed)

        XCTAssertTrue(try isolated.verifyOriginalUnchanged())
    }
}
