import XCTest
@testable import LabCore

final class ADXL345Tests: XCTestCase {
    func testCodecFullResAnd10Bit() {
        XCTAssertEqual(ADXL345Codec.encodeAxis(mg: 1000, range: .g4, fullResolution: true), 256)
        XCTAssertEqual(ADXL345Codec.encodeAxis(mg: 1000, range: .g4, fullResolution: false), 128)
        XCTAssertEqual(ADXL345Codec.encodeAxis(mg: -2000, range: .g8, fullResolution: true), -512)
        XCTAssertEqual(ADXL345Codec.decodeAxisMG(raw: 256, range: .g4, fullResolution: true), 1000.0, accuracy: 0.01)
        XCTAssertEqual(ADXL345Codec.magnitudeG(axMG: 600, ayMG: 800, azMG: 0), 1.0, accuracy: 0.001)
    }

    func testConfigurationValidation() throws {
        let ok = try ADXL345Configuration(address: 0x1D, range: .g8, fifoMode: .fifo, watermark: 24, int1Pin: "pb5").checked()
        XCTAssertEqual(ok.address, 0x1D)
        XCTAssertEqual(ok.int1Pin, "PB5")

        XCTAssertThrowsError(try ADXL345Configuration(address: 0x50).checked())
        XCTAssertThrowsError(try ADXL345Configuration(watermark: 0).checked())
        XCTAssertThrowsError(try ADXL345Configuration(watermark: 32).checked())
        XCTAssertThrowsError(try ADXL345Configuration(vibrationFreqHz: 500).checked())
    }

    func testI2C2BusSharingAndConflictDetection() throws {
        let tmp = ModuleSpec.template(.tmp102)
        let ina = ModuleSpec.template(.ina219)
        let adxl1 = ModuleSpec.template(.adxl345)
        XCTAssertEqual(try WiringValidator.validate([tmp, ina, adxl1]).count, 3)

        var adxl2 = ModuleSpec.template(.adxl345)
        adxl2.name = "ADXL345 #2"
        adxl2.adxl345?.int1Pin = "PB4"
        XCTAssertThrowsError(try WiringValidator.validate([adxl1, adxl2]))

        adxl2.adxl345?.address = 0x1D
        XCTAssertEqual(try WiringValidator.validate([adxl1, adxl2]).count, 2)

        adxl2.adxl345?.int1Pin = "PB5"
        XCTAssertThrowsError(try WiringValidator.validate([adxl1, adxl2]))
    }

    func testSnapshotParsing() throws {
        let snap = try ADXL345Snapshot.parse("0 0 1000 4 1 1 2 18 16 82 1 500 25 0 12 4 0")
        XCTAssertEqual(snap.azMG, 1000)
        XCTAssertEqual(snap.range, .g4)
        XCTAssertTrue(snap.fullResolution)
        XCTAssertEqual(snap.fifoMode, .stream)
        XCTAssertEqual(snap.fifoEntries, 18)
        XCTAssertTrue(snap.watermarkReached)
        XCTAssertFalse(snap.overrunFlag)
        XCTAssertTrue(snap.int1High)
        XCTAssertEqual(snap.vibrationAmplitudeMG, 500)
        XCTAssertEqual(snap.vibrationFreqHz, 25)
    }
}
