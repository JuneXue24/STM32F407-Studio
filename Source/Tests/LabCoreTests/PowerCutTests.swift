import Foundation
import XCTest
@testable import LabCore

final class PowerCutTests: XCTestCase {
    func testConfigurationValidation() throws {
        let ok = try PowerCutConfiguration(
            target: .microSD,
            triggerMode: .midWrite,
            corruptionMode: .tornWrite,
            cutAtPercent: 35,
            triggerAfterWrites: 3,
            delayMS: 500,
            nominalVoltageMV: 3300,
            brownoutThresholdMV: 2700,
            pvdPin: " pc5 ",
            autoResetMCU: true
        ).checked()
        XCTAssertEqual(ok.pvdPin, "PC5")
        XCTAssertEqual(ok.cutAtPercent, 35)

        let noPin = try PowerCutConfiguration(pvdPin: "  ").checked()
        XCTAssertEqual(noPin.pvdPin, "")

        XCTAssertThrowsError(try PowerCutConfiguration(cutAtPercent: 0).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(cutAtPercent: 100).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(triggerAfterWrites: 0).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(delayMS: 0).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(nominalVoltageMV: 1500).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(nominalVoltageMV: 3300, brownoutThresholdMV: 3250).checked())
        XCTAssertThrowsError(try PowerCutConfiguration(pvdPin: "PZ9").checked())
    }

    func testSnapshotAndTestResultParsing() throws {
        let snap = try PowerCutSnapshot.parse(
            "0 1 0 2700 nor_flash mid_write torn_write 50 2 1 1 0 0 128 256 A1B2C3D4 11223344 torn_write"
        )
        XCTAssertFalse(snap.powerOn)
        XCTAssertTrue(snap.armed)
        XCTAssertEqual(snap.railVoltageMV, 0)
        XCTAssertEqual(snap.brownoutThresholdMV, 2700)
        XCTAssertEqual(snap.target, .norFlash)
        XCTAssertEqual(snap.triggerMode, .midWrite)
        XCTAssertEqual(snap.corruptionMode, .tornWrite)
        XCTAssertEqual(snap.cutEvents, 2)
        XCTAssertEqual(snap.tornWrites, 1)
        XCTAssertEqual(snap.recoveriesSucceeded, 1)
        XCTAssertEqual(snap.lastCutWritten, 128)
        XCTAssertEqual(snap.lastCutExpected, 256)
        XCTAssertEqual(snap.baselineCRC, 0xA1B2C3D4)
        XCTAssertEqual(snap.currentCRC, 0x11223344)
        XCTAssertEqual(snap.integrityState, .tornWrite)
        XCTAssertTrue(snap.integrityState.isDamaged)

        let res = try PowerCutTestResult.parse("64 128 256 50 A1B2C3D4 55667788 11223344 erased_tail")
        XCTAssertEqual(res.offset, 64)
        XCTAssertEqual(res.bytesWritten, 128)
        XCTAssertEqual(res.bytesExpected, 256)
        XCTAssertEqual(res.integrityState, .erasedTail)

        XCTAssertThrowsError(try PowerCutSnapshot.parse("INVALID"))
        XCTAssertThrowsError(try PowerCutTestResult.parse("ERR out_of_range"))
    }

    func testBufferCutSimulationAcrossCorruptionModes() {
        let baseline = Data(repeating: 0xAA, count: 256)
        let payload = Data(repeating: 0x55, count: 256)

        let torn = PowerCutRecoveryAnalyzer.simulateBufferCut(
            baseline: baseline,
            newPayload: payload,
            cutAtPercent: 50,
            mode: .tornWrite
        )
        XCTAssertEqual(torn.writtenBytes, 128)
        XCTAssertEqual(torn.damaged[0], 0x55)
        XCTAssertEqual(torn.damaged[127], 0x55)
        XCTAssertEqual(torn.damaged[128], 0xAA)
        XCTAssertNotEqual(torn.actualCRC, torn.baselineCRC)
        XCTAssertNotEqual(torn.actualCRC, torn.expectedCRC)

        let erased = PowerCutRecoveryAnalyzer.simulateBufferCut(
            baseline: baseline,
            newPayload: payload,
            cutAtPercent: 25,
            mode: .erasedTail
        )
        XCTAssertEqual(erased.writtenBytes, 64)
        XCTAssertEqual(erased.damaged[63], 0x55)
        XCTAssertEqual(erased.damaged[64], 0xFF)
        XCTAssertEqual(erased.damaged[255], 0xFF)

        let flipped = PowerCutRecoveryAnalyzer.simulateBufferCut(
            baseline: baseline,
            newPayload: payload,
            cutAtPercent: 50,
            mode: .bitFlip
        )
        XCTAssertEqual(flipped.damaged[127], 0x55 ^ 0x5A)
    }

    func testFatFsSyncCutAndRepair() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stm32-pwrcut-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("sd-pwrcut.img")
        try FatFsImageBuilder.createImage(at: img, capacity: .mb32, volumeLabel: "PWRCUT")

        let report = try PowerCutRecoveryAnalyzer.runFatFsSyncCutAndRepair(imageURL: img)
        XCTAssertTrue(report.beforeValid)
        XCTAssertFalse(report.afterCutValid)
        XCTAssertFalse(report.afterCutIssues.isEmpty)
        XCTAssertTrue(report.afterRecoveryValid)
        XCTAssertEqual(report.repairedBytes, 512)
        XCTAssertGreaterThan(report.fat2Offset, report.fat1Offset)
    }

    func testWiringValidationAndJSONRoundTrip() throws {
        let mod1 = ModuleSpec.template(.powerCutController)
        var mod2 = ModuleSpec.template(.powerCutController)
        mod2.name = "可控断电装置副本"

        XCTAssertEqual(try WiringValidator.validate([mod1]).count, 1)
        XCTAssertThrowsError(try WiringValidator.validate([mod1, mod2]))

        var withPVD = ModuleSpec.template(.powerCutController)
        withPVD.powerCut?.pvdPin = "PC5"
        XCTAssertThrowsError(try WiringValidator.validate([withPVD])) // PC5 is onboard LED2

        withPVD.powerCut?.pvdPin = "PE1"
        XCTAssertEqual(try WiringValidator.validate([withPVD]).count, 1)

        let data = try JSONEncoder().encode(withPVD)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.powerCut, withPVD.powerCut)
    }
}
