import Foundation
import XCTest
@testable import LabCore

final class IndustrialEdgeProjectTests: XCTestCase {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LabCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Source 或隔离测试包 lab
    }

    private var repoRoot: URL {
        packageRoot
            .deletingLastPathComponent() // repo root
    }

    private func fullRackOptions() throws -> BoardOptions {
        let templateURL = repoRoot.appendingPathComponent("Modules/industrialedge-f407-pro.json")
        var options = BoardOptions()
        options.attachModules(try ModuleMigration.decode(Data(contentsOf: templateURL)))
        return options
    }

    func testMinimalSubprojectPreflightPassesWithFullRack() throws {
        let options = try fullRackOptions()
        let fwURL = packageRoot.appendingPathComponent("Firmware/industrialedge-project-min.elf")
        let manifest = IndustrialEdgeBoardAdaptationManifest.defaultF407Pro

        let (fw, result) = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: fwURL,
            manifest: manifest,
            options: options,
            selectedProfile: .xyd407
        )
        XCTAssertEqual(fw.vectorAddress, 0x0800_0000)
        XCTAssertEqual(result.firmwareFilename, "industrialedge-project-min.elf")
        XCTAssertEqual(result.targetProfile, .xyd407)
        XCTAssertTrue(result.isMinimalVerifiedSubproject)
        XCTAssertNotNil(result.blockerNote)
        XCTAssertFalse(manifest.pinMappingDiffs.isEmpty)
        XCTAssertTrue(manifest.renderPinDiffMarkdown().contains("IndustrialEdge-F407-Pro"))
    }

    func testPreflightRejectsMissingFixtureWrongBoardAndMissingDevices() throws {
        let options = try fullRackOptions()
        let manifest = IndustrialEdgeBoardAdaptationManifest.defaultF407Pro

        // 1. 缺固件
        XCTAssertThrowsError(try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: nil, manifest: manifest, options: options
        )) { error in
            guard case IndustrialEdgePreflightFailure.missingFirmware = error else {
                return XCTFail("Expected missingFirmware, got \(error)")
            }
        }

        // 2. 禁止用 board-fixture.elf 冒充项目固件
        let fixtureURL = packageRoot.appendingPathComponent("Firmware/board-fixture.elf")
        XCTAssertThrowsError(try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: fixtureURL, manifest: manifest, options: options
        )) { error in
            guard case IndustrialEdgePreflightFailure.forbiddenFixtureFallback = error else {
                return XCTFail("Expected forbiddenFixtureFallback, got \(error)")
            }
        }

        // 3. 错板型（选中 F103 或传入 F103 固件）
        let minURL = packageRoot.appendingPathComponent("Firmware/industrialedge-project-min.elf")
        XCTAssertThrowsError(try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: minURL, manifest: manifest, options: options, selectedProfile: .mini103
        )) { error in
            guard case IndustrialEdgePreflightFailure.wrongBoardProfile = error else {
                return XCTFail("Expected wrongBoardProfile, got \(error)")
            }
        }

        let f103URL = packageRoot.appendingPathComponent("Firmware/f103-peripherals.elf")
        if FileManager.default.fileExists(atPath: f103URL.path) {
            XCTAssertThrowsError(try IndustrialEdgeProjectPreflight.validate(
                firmwareURL: f103URL, manifest: manifest, options: options, selectedProfile: .xyd407
            )) { error in
                guard case IndustrialEdgePreflightFailure.wrongBoardProfile = error else {
                    return XCTFail("Expected wrongBoardProfile for f103 firmware, got \(error)")
                }
            }
        }

        // 4. 缺设备（空 BoardOptions）
        XCTAssertThrowsError(try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: minURL, manifest: manifest, options: BoardOptions(), selectedProfile: .xyd407
        )) { error in
            guard case let IndustrialEdgePreflightFailure.missingRequiredDevices(missing) = error else {
                return XCTFail("Expected missingRequiredDevices, got \(error)")
            }
            XCTAssertEqual(missing.count, IndustrialEdgeRequiredDevice.allCases.count)
        }
    }

    func testIdentityMilestoneVerificationDistinguishesRealProjectFromFake() {
        let record = IndustrialEdgeBuildRecord.minimalVerifiedSubproject
        let validFlags: IndustrialEdgeMilestoneFlags = [
            .clockReady, .gpioReady, .uartReady, .systickReady, .subprojectMin, .initComplete
        ]
        let validWords: [UInt32] = [
            0x4945_4447, 1, 0, 42, 0, 0x0407, validFlags.rawValue, 12, 43, 5
        ]
        let passRes = IndustrialEdgeIdentityVerifier.verify(
            telemetryWords: validWords,
            uartBanner: "IE-F407-PRO:MIN-SUBPROJECT:v0.42.0:INIT_OK\r\n",
            buildRecord: record
        )
        XCTAssertTrue(passRes.passed)
        XCTAssertTrue(passRes.isMinimalSubproject)
        XCTAssertEqual(passRes.firmwareVersion, "0.42.0")

        // 伪造/示例回显（无 Magic 且无项目横幅）必须被拒绝
        let fakeWords = Array(repeating: UInt32(0), count: 10)
        let failRes = IndustrialEdgeIdentityVerifier.verify(
            telemetryWords: fakeWords,
            uartBanner: "E",
            buildRecord: record
        )
        XCTAssertFalse(failRes.passed)
        XCTAssertGreaterThanOrEqual(failRes.diagnostics.count, 3)
    }
}
