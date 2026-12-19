import Foundation
import XCTest
@testable import LabCore

final class MicroSDTests: XCTestCase {
    func testCapacityGeometryAndSDHCThreshold() {
        XCTAssertEqual(MicroSDCapacity.mb32.capacityBytes, 32 * 1024 * 1024)
        XCTAssertFalse(MicroSDCapacity.mb32.isHighCapacity)
        XCTAssertEqual(MicroSDCapacity.mb32.imageFilename, "tf.img")

        XCTAssertEqual(MicroSDCapacity.gb2.capacityBytes, 2 * 1024 * 1024 * 1024)
        XCTAssertFalse(MicroSDCapacity.gb2.isHighCapacity)

        XCTAssertEqual(MicroSDCapacity.gb4.capacityBytes, 4 * 1024 * 1024 * 1024)
        XCTAssertTrue(MicroSDCapacity.gb4.isHighCapacity)
        XCTAssertEqual(MicroSDCapacity.gb4.imageFilename, "tf-4g.img")

        XCTAssertEqual(MicroSDCapacity.gb16.capacityBytes, 16 * 1024 * 1024 * 1024)
        XCTAssertTrue(MicroSDCapacity.gb16.isHighCapacity)
        XCTAssertEqual(MicroSDCapacity.gb16.totalSectors, 33_554_432)
    }

    func testSDIOSnapshotParsing() throws {
        let raw = "1 4294967296 1 4 4 18 24 16 4 12 4 6144 2048 2048 0000009B 00000500 00000900 0"
        let snap = try SDIOSnapshot.parse(raw)
        XCTAssertTrue(snap.inserted)
        XCTAssertEqual(snap.capacityBytes, 4_294_967_296)
        XCTAssertTrue(snap.highCapacity)
        XCTAssertEqual(snap.busWidth, .fourBit)
        XCTAssertEqual(snap.cardState, .transfer)
        XCTAssertEqual(snap.lastCommand, 18)
        XCTAssertEqual(snap.dmaRxBlocks, 12)
        XCTAssertEqual(snap.dmaTxBlocks, 4)
        XCTAssertEqual(snap.dmaRxBytes, 6144)
        XCTAssertEqual(snap.dmaTxBytes, 2048)
        XCTAssertTrue(snap.dmaEnabled)
        XCTAssertTrue(snap.transferActive)
        XCTAssertEqual(snap.errorCount, 0)
    }

    func testFAT16ImageAndFatFsRoundTrip() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sd-fat16-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("tf.img")
        try FatFsImageBuilder.createImage(at: img, capacity: .mb32)

        let report = try FatFsValidator.inspect(url: img)
        XCTAssertTrue(report.isValid)
        XCTAssertEqual(report.fsType, .fat16)
        XCTAssertTrue(report.fatCopiesConsistent)
        XCTAssertEqual(report.volumeLabel, "VIRTUAL LAB")

        let payload = Data("STM32F407 FAT16 SDIO Test Payload 1234567890!".utf8)
        try FatFsValidator.writeTestFile(url: img, name: "LOG01.TXT", content: payload)
        let after = try FatFsValidator.inspect(url: img)
        XCTAssertTrue(after.isValid)
        XCTAssertEqual(after.rootEntries.first?.name, "LOG01.TXT")
        let readBack = try FatFsValidator.readFile(url: img, name: "LOG01.TXT")
        XCTAssertEqual(readBack, payload)
    }

    func testLargeSparseFAT32SDHCAndRoundTrip() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sd-fat32-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("tf-4g.img")
        try FatFsImageBuilder.createImage(at: img, capacity: .gb4, volumeLabel: "SDHC4G")

        let report = try FatFsValidator.inspect(url: img)
        XCTAssertTrue(report.isValid)
        XCTAssertEqual(report.fsType, .fat32)
        XCTAssertTrue(report.fatCopiesConsistent)
        XCTAssertTrue(report.fsInfoValid)
        XCTAssertEqual(report.volumeLabel, "SDHC4G")
        XCTAssertGreaterThan(report.totalClusters, 65525)

        // Multi-cluster payload (> 8 KiB cluster size)
        let payload = Data(repeating: 0x5A, count: 12_000)
        try FatFsValidator.writeTestFile(url: img, name: "DATA.BIN", content: payload)
        let readBack = try FatFsValidator.readFile(url: img, name: "DATA.BIN")
        XCTAssertEqual(readBack, payload)
    }

    func testProjectManifestBackwardCompatibility() throws {
        let legacy = try JSONDecoder().decode(ProjectManifest.self, from: Data("{\"version\":1}".utf8))
        XCTAssertEqual(legacy.sdCapacity, .mb32)
        var modern = ProjectManifest()
        modern.sdCapacity = .gb4
        let decoded = try JSONDecoder().decode(ProjectManifest.self, from: try JSONEncoder().encode(modern))
        XCTAssertEqual(decoded.sdCapacity, .gb4)
    }
}
