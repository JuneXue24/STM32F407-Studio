import Foundation
import XCTest
@testable import LabCore

final class FlashPowerCutTests: XCTestCase {
    func testNORPowerCutStatusParsingAndRawMediaGeometry() throws {
        let busy = try NORPowerCutStatus.parse("NORPWRCUT_1 page_program 000200 32 none 000000 0 0")
        XCTAssertTrue(busy.busy)
        XCTAssertEqual(busy.inflightOperation, .pageProgram)
        XCTAssertEqual(busy.inflightStart, 0x000200)
        XCTAssertEqual(busy.inflightLength, 32)
        XCTAssertNil(busy.lastAffectedRange)

        let afterErase = try NORPowerCutStatus.parse("NORPWRCUT_0 idle 000000 0 sector_erase 001000 4096 2048")
        XCTAssertFalse(afterErase.busy)
        XCTAssertEqual(afterErase.lastCutOperation, .sectorErase)
        XCTAssertEqual(afterErase.lastAffectedRange, 0x001000..<0x002000)
        XCTAssertEqual(afterErase.lastCutWritten, 2048)

        let pageOutcome = NORRawMediaCutOutcome.evaluate(
            model: .w25q64, operation: .pageProgram, address: 0x000200, requestedLength: 32, cutPercent: 50
        )
        XCTAssertEqual(pageOutcome.alignedRange, 0x000200..<0x000300)
        XCTAssertEqual(pageOutcome.completedBytes, 16)
        XCTAssertEqual(pageOutcome.uncommittedBytes, 16)
        XCTAssertTrue(pageOutcome.outsideRangePreserved)

        let eraseOutcome = NORRawMediaCutOutcome.evaluate(
            model: .w25q64, operation: .sectorErase, address: 0x001234, requestedLength: 4096, cutPercent: 50
        )
        XCTAssertEqual(eraseOutcome.alignedRange, 0x001000..<0x002000)
        XCTAssertEqual(eraseOutcome.completedBytes, 2048)
        XCTAssertEqual(eraseOutcome.uncommittedBytes, 2048)
        XCTAssertTrue(eraseOutcome.outsideRangePreserved)

        let idleOutcome = NORRawMediaCutOutcome.evaluate(
            model: .w25q64, operation: .idle, address: 0x000000, requestedLength: 0, cutPercent: 50
        )
        XCTAssertEqual(idleOutcome.completedBytes, 0)
        XCTAssertEqual(idleOutcome.alignedRange, 0..<0)
    }

    func testPowerCutStageSnapshotParsing() throws {
        let snap = try PowerCutStageSnapshot.parse("PWRCUT_STAGE_cross_page_program 000200 256 16 torn_write raw_nor_page_and")
        XCTAssertEqual(snap.stage, .crossPageProgram)
        XCTAssertEqual(snap.affectedRange, 0x000200..<0x000300)
        XCTAssertEqual(snap.writtenBytes, 16)
        XCTAssertEqual(snap.integrityState, .tornWrite)
        XCTAssertEqual(snap.recoveryPolicy, "raw_nor_page_and")
        XCTAssertThrowsError(try PowerCutStageSnapshot.parse("INVALID"))
    }

    func testApplicationLayerWALRecoverySeparatedFromRawMedia() {
        var image = Data(repeating: 0xFF, count: 0x2000)
        let rec1 = FlashWALRecord.encode(sequence: 1, payload: Data("REC1-COMMIT!".utf8))
        let rec2 = FlashWALRecord.encode(sequence: 2, payload: Data("REC2-COMMIT!".utf8))
        let rec3 = FlashWALRecord.encode(sequence: 3, payload: Data("REC3-CROSSPAGE-UNCOMMITTED!!".utf8))
        image.replaceSubrange(0x000000..<rec1.count, with: rec1)
        image.replaceSubrange(0x000100..<(0x000100 + rec2.count), with: rec2)
        // Truncated cross-page record: first 32 bytes written, commit marker missing
        image.replaceSubrange(0x0001F0..<(0x0001F0 + 32), with: rec3.prefix(32))

        let report = FlashLogRecoveryAnalyzer.analyzeSlots(
            image: image,
            slots: [(0x000000, 32), (0x000100, 32), (0x0001F0, 48), (0x000300, 32)]
        )
        XCTAssertEqual(report.committedRecords.map(\.sequence), [1, 2])
        XCTAssertEqual(report.incompleteTails.count, 1)
        XCTAssertEqual(report.incompleteTails[0].offset, 0x0001F0)
        XCTAssertEqual(report.affectedRange, 0x0001F0..<0x000220)
        XCTAssertEqual(report.erasedSlotOffsets, [0x000300])
        XCTAssertEqual(report.nextAppendOffset, 0x000300)
    }

    func testFatFsPowerCutVerifierReportsErrorsWithoutAutoFormatting() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-pwrcut-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let orig = tmpDir.appendingPathComponent("tf.img")
        try FatFsImageBuilder.createImage(at: orig, capacity: .mb32, volumeLabel: "PWRCUT")

        let isoSync = try FatFsValidator.makeIsolatedCopy(from: orig)
        defer { isoSync.cleanup() }
        try FatFsPowerCutVerifier.injectDataSyncCut(imageURL: isoSync.copyURL)
        let syncDiag = try FatFsPowerCutVerifier.diagnose(imageURL: isoSync.copyURL)
        XCTAssertFalse(syncDiag.isHealthy)
        XCTAssertFalse(syncDiag.errors.isEmpty)
        XCTAssertFalse(syncDiag.autoFormatted)
        XCTAssertFalse(syncDiag.fabricatedRecovery)
        XCTAssertTrue(syncDiag.imageUntouched)
        XCTAssertTrue(try isoSync.verifyOriginalUnchanged())

        let isoDir = try FatFsValidator.makeIsolatedCopy(from: orig)
        defer { isoDir.cleanup() }
        try FatFsPowerCutVerifier.injectDirUpdateCut(imageURL: isoDir.copyURL, fileName: "TORNDIR.BIN", declaredSize: 4096)
        let dirDiag = try FatFsPowerCutVerifier.diagnose(imageURL: isoDir.copyURL)
        XCTAssertFalse(dirDiag.isHealthy)
        XCTAssertTrue(dirDiag.errors.contains { $0.contains("TORNDIR.BIN") })
        XCTAssertFalse(dirDiag.autoFormatted)
        XCTAssertFalse(dirDiag.fabricatedRecovery)
        XCTAssertTrue(dirDiag.imageUntouched)
        XCTAssertTrue(try isoDir.verifyOriginalUnchanged())
    }
}
