import XCTest
@testable import LabCore

final class ExternalSRAMTests: XCTestCase {
    func testModelsAndSubbankGeometry() {
        XCTAssertEqual(ExternalSRAMModel.is62wv25616.sizeBytes, 512 * 1024)
        XCTAssertEqual(ExternalSRAMModel.is62wv51216.sizeBytes, 1024 * 1024)
        XCTAssertEqual(ExternalSRAMModel.is62wv102416.sizeBytes, 2 * 1024 * 1024)
        XCTAssertEqual(ExternalSRAMModel.is62wv51216.addressLines, 19)

        XCTAssertEqual(FSMCBank1Subbank.ne2.baseAddress, 0x6400_0000)
        XCTAssertEqual(FSMCBank1Subbank.ne3.baseAddress, 0x6800_0000)
        XCTAssertEqual(FSMCBank1Subbank.ne4.baseAddress, 0x6C00_0000)
        XCTAssertEqual(FSMCBank1Subbank.ne3.bcrAddress, 0xA000_0010)
        XCTAssertEqual(FSMCBank1Subbank.ne3.btrAddress, 0xA000_0014)

        let cfg = ExternalSRAMConfiguration(model: .is62wv51216, subbank: .ne3)
        XCTAssertEqual(cfg.endAddress, 0x680F_FFFF)
        XCTAssertEqual(cfg.addressRangeText, "0x68000000–0x680FFFFF")
    }

    func testTimingAndSnapshotParsing() throws {
        let ns = ExternalSRAMTiming.accessTimeNS(addset: 2, datast: 8, hclkMHz: 168)
        XCTAssertGreaterThan(ns, 70.0)
        XCTAssertLessThan(ns, 72.0)

        let snap = try ExternalSRAMSnapshot.parse("3 1048576 1 1 1 2 8 16 12 4 10 14 1 256 0 1 write 000040 12345678")
        XCTAssertEqual(snap.bank, 3)
        XCTAssertEqual(snap.sizeBytes, 1_048_576)
        XCTAssertTrue(snap.mbken)
        XCTAssertTrue(snap.wren)
        XCTAssertEqual(snap.dataWidthLabel, "16-bit")
        XCTAssertEqual(snap.readOps, 16)
        XCTAssertEqual(snap.writeOps, 12)
        XCTAssertEqual(snap.byteOps, 4)
        XCTAssertEqual(snap.halfwordOps, 10)
        XCTAssertEqual(snap.wordOps, 14)
        XCTAssertEqual(snap.rejectedOps, 1)
        XCTAssertEqual(snap.nonZeroBytes, 256)
        XCTAssertFalse(snap.writeProtect)
        XCTAssertTrue(snap.strictFSMC)
        XCTAssertEqual(snap.lastOpLabel, "写")
        XCTAssertEqual(snap.lastOffset, 0x000040)
        XCTAssertEqual(snap.lastValue, 0x12345678)

        XCTAssertThrowsError(try ExternalSRAMSnapshot.parse("INVALID"))
    }

    func testSubbankConflictAndMultiBankCoexistence() throws {
        let sramNE3 = ModuleSpec.template(.externalSRAM)
        var sramNE3Dup = ModuleSpec.template(.externalSRAM)
        sramNE3Dup.name = "IS62WV51216 副本"
        XCTAssertThrowsError(try WiringValidator.validate([sramNE3, sramNE3Dup]))

        var sramNE2 = ModuleSpec.template(.externalSRAM)
        sramNE2.name = "IS62WV25616 (NE2)"
        sramNE2.externalSRAM = ExternalSRAMConfiguration(model: .is62wv25616, subbank: .ne2)
        var sramNE4 = ModuleSpec.template(.externalSRAM)
        sramNE4.name = "IS62WV102416 (NE4)"
        sramNE4.externalSRAM = ExternalSRAMConfiguration(model: .is62wv102416, subbank: .ne4)
        let validated = try WiringValidator.validate([sramNE2, sramNE3, sramNE4])
        XCTAssertEqual(validated.count, 3)
    }

    func testModuleSpecRoundTrip() throws {
        var mod = ModuleSpec.template(.externalSRAM)
        mod.externalSRAM = ExternalSRAMConfiguration(model: .is62wv102416, subbank: .ne4, strictFSMC: true, writeProtect: true, initPattern: .aa55)
        let data = try JSONEncoder().encode(mod)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.kind, .externalSRAM)
        XCTAssertEqual(decoded.externalSRAM, mod.externalSRAM)
    }
}
