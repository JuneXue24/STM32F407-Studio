import Foundation
import XCTest
@testable import LabCore

final class NORFlashModelTests: XCTestCase {
    func testModelsGeometryAndJEDEC() {
        XCTAssertEqual(NORFlashModel.allCases, [.w25q16, .w25q32, .w25q64, .w25q128])
        XCTAssertEqual(NORFlashModel.w25q16.capacityBytes, 2 * 1024 * 1024)
        XCTAssertEqual(NORFlashModel.w25q32.capacityBytes, 4 * 1024 * 1024)
        XCTAssertEqual(NORFlashModel.w25q64.capacityBytes, 8 * 1024 * 1024)
        XCTAssertEqual(NORFlashModel.w25q128.capacityBytes, 16 * 1024 * 1024)

        XCTAssertEqual(NORFlashModel.w25q128.title, "W25Q128")
        XCTAssertEqual(NORFlashModel.w25q128.blockCount, 256)
        XCTAssertEqual(NORFlashModel.w25q128.sectorCount, 4096)
        XCTAssertEqual(NORFlashModel.w25q128.pageCount, 65536)
        XCTAssertEqual(NORFlashModel.w25q128.maxAddressHex, "0xFFFFFF")
        XCTAssertEqual(NORFlashModel.w25q128.jedecID, 0xEF4018)
        XCTAssertEqual(NORFlashModel.w25q128.jedecHex, "EF 40 18")
        XCTAssertEqual(NORFlashModel.w25q128.deviceID, 0x17)

        XCTAssertEqual(NORFlashModel.w25q64.imageFilename, "nor.bin")
        XCTAssertEqual(NORFlashModel.w25q128.imageFilename, "nor-w25q128.bin")
        XCTAssertEqual(NORFlashModel.detect(imageSize: 16 * 1024 * 1024), .w25q128)
        XCTAssertEqual(NORFlashModel.from(jedecCapacityID: 0x18), .w25q128)
        XCTAssertNil(NORFlashModel.detect(imageSize: 1024))
    }

    func testChipInfoParsing() throws {
        let info = try NORChipInfo.parse("16777216 18 17")
        XCTAssertEqual(info.capacityBytes, 16 * 1024 * 1024)
        XCTAssertEqual(info.jedecCapacityID, 0x18)
        XCTAssertEqual(info.deviceID, 0x17)
        XCTAssertEqual(info.model, .w25q128)

        let info64 = try NORChipInfo.parse("8388608 17 16")
        XCTAssertEqual(info64.model, .w25q64)

        XCTAssertThrowsError(try NORChipInfo.parse("bad"))
    }

    func testHighAddressW25Q128Support() throws {
        let cap128 = NORFlashModel.w25q128.capacityBytes
        let cap64 = NORFlashModel.w25q64.capacityBytes

        XCTAssertNil(NORWritePlan(address: 0x800000, count: 256, capacity: cap64))
        let plan = try XCTUnwrap(NORWritePlan(address: 0xFFFF00, count: 256, capacity: cap128))
        XCTAssertEqual(plan.pages, 1)
        XCTAssertEqual(plan.range, 0xFFFF00..<0x1000000)

        XCTAssertNil(NORErase.region(opcode: 0x20, address: 0xF00123, capacity: cap64))
        let eraseSector = try XCTUnwrap(NORErase.region(opcode: 0x20, address: 0xF00123, capacity: cap128))
        XCTAssertEqual(eraseSector, 0xF00000..<0xF01000)
        let eraseChip = try XCTUnwrap(NORErase.region(opcode: 0xC7, address: 0, capacity: cap128))
        XCTAssertEqual(eraseChip, 0..<cap128)

        XCTAssertNil(NORStatus("24 40 READY 040000-FFFFFF", capacity: cap64))
        let status = try XCTUnwrap(NORStatus("24 40 READY 040000-FFFFFF", capacity: cap128))
        XCTAssertEqual(status.protectedRange, 0x040000...0xFFFFFF)

        let change = try XCTUnwrap(NORChange("100000 PROGRAM 16776960 4 4", capacity: cap128))
        XCTAssertEqual(change.address, 0xFFFF00)
        XCTAssertNil(NORChange("100000 PROGRAM 16776960 4 4", capacity: cap64))

        let tx = try XCTUnwrap(NORTransaction("500:02FFFF00AABBCCDD FFFFFFFFFFFFFFFF 8 ACCEPT", norModel: .w25q128))
        XCTAssertEqual(tx.address, 0xFFFF00)
        XCTAssertEqual(tx.destination(3), 0xFFFF03)
    }

    func testImagePatchAndComparisonOn16MiB() throws {
        var image = Data(repeating: 0xFF, count: NORFlashModel.w25q128.capacityBytes)
        image[0xFFFE00] = 0x12
        image[0xFFFE01] = 0x34

        let patch = try ImagePatch(address: 0xFFFE00, input: "12 34", ascii: false, chip: .nor, norModel: .w25q128)
        XCTAssertEqual(patch.address, 0xFFFE00)
        XCTAssertEqual(patch.bytes, Data([0x12, 0x34]))
        XCTAssertThrowsError(try ImagePatch(address: 0xFFFE00, input: "12 34", ascii: false, chip: .nor, norModel: .w25q64))

        let cmp = try FlashComparison(image: image, address: 0xFFFE00, file: Data([0x12, 0x34]))
        XCTAssertEqual(cmp.mismatches, 0)
        XCTAssertEqual(cmp.range, 0xFFFE00..<0xFFFE02)
    }

    func testProjectManifestBackwardCompatibility() throws {
        let legacyJSON = """
        {"version":1,"clock":"168 MHz · 课程固件","boot":"Flash","battery":true,"cardInserted":true,"cardSPI":false,"bridgeTX":true,"bridgeRX":true,"powered":true,"shortcuts":["LED1 ON"]}
        """
        let legacy = try JSONDecoder().decode(ProjectManifest.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.norModel, .w25q64)

        var manifest = ProjectManifest()
        manifest.norModel = .w25q128
        let encoded = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(ProjectManifest.self, from: encoded)
        XCTAssertEqual(decoded.norModel, .w25q128)
    }
}
