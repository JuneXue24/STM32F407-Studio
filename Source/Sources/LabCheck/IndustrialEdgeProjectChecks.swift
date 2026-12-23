import Foundation
import LabCore

/// 离线自检第 57 项（Phase 14 · v0.42.0 · 真实项目固件接入）：
/// 验证：
/// 1) 教学模式与项目固件模式显式分离，板级适配清单包含 IndustrialEdge-F407-Pro 与信盈达 F407 引脚/外设映射差异表及完整构建记录；
/// 2) 真实编译的最小可验证子工程 `industrialedge-project-min.elf` 通过装载前向量、内存布局与 15 模块全检，且明确保留上游完整固件阻塞说明；
/// 3) 缺固件、试图用 `board-fixture.elf` 冒充项目固件、错板型（F103）与缺设备均被精准拦截；
/// 4) 初始化里程碑与 SRAM/串口身份核验能通过合法项目遥测并拒绝示例回显冒充。
func checkIndustrialEdgeProject() throws {
    let manifest = IndustrialEdgeBoardAdaptationManifest.defaultF407Pro
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let templateURL = cwd.appendingPathComponent("Modules/industrialedge-f407-pro.json")
    let minFwURL = cwd.appendingPathComponent("Source/Firmware/industrialedge-project-min.elf")
    let fixtureURL = cwd.appendingPathComponent("Source/Firmware/board-fixture.elf")
    let f103URL = cwd.appendingPathComponent("Source/Firmware/f103-peripherals.elf")

    var fullOptions = BoardOptions()
    fullOptions.attachModules(try ModuleMigration.decode(Data(contentsOf: templateURL)))

    // 1. 合法最小可验证子工程通过装载前检查
    let (fw, preflight) = try IndustrialEdgeProjectPreflight.validate(
        firmwareURL: minFwURL,
        manifest: manifest,
        options: fullOptions,
        selectedProfile: .xyd407
    )
    let preflightOk = fw.vectorAddress == 0x0800_0000
        && preflight.firmwareFilename == "industrialedge-project-min.elf"
        && preflight.targetProfile == .xyd407
        && preflight.isMinimalVerifiedSubproject
        && (preflight.blockerNote?.isEmpty == false)
        && manifest.pinMappingDiffs.count >= 6
        && manifest.renderPinDiffMarkdown().contains("引脚与外设映射差异表")

    // 2. 缺固件拦截
    var missingBlocked = false
    do {
        _ = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: nil, manifest: manifest, options: fullOptions, selectedProfile: .xyd407
        )
    } catch IndustrialEdgePreflightFailure.missingFirmware {
        missingBlocked = true
    }

    // 3. 禁止用 board-fixture.elf 替代项目固件
    var fixtureBlocked = false
    do {
        _ = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: fixtureURL, manifest: manifest, options: fullOptions, selectedProfile: .xyd407
        )
    } catch IndustrialEdgePreflightFailure.forbiddenFixtureFallback {
        fixtureBlocked = true
    }

    // 4. 错板型拦截（F103 选项 & F103 固件）
    var wrongProfileBlocked = false
    do {
        _ = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: minFwURL, manifest: manifest, options: fullOptions, selectedProfile: .mini103
        )
    } catch IndustrialEdgePreflightFailure.wrongBoardProfile {
        wrongProfileBlocked = true
    }

    var f103FirmwareBlocked = true
    if FileManager.default.fileExists(atPath: f103URL.path) {
        f103FirmwareBlocked = false
        do {
            _ = try IndustrialEdgeProjectPreflight.validate(
                firmwareURL: f103URL, manifest: manifest, options: fullOptions, selectedProfile: .xyd407
            )
        } catch IndustrialEdgePreflightFailure.wrongBoardProfile {
            f103FirmwareBlocked = true
        }
    }

    // 5. 缺设备拦截
    var missingDevicesBlocked = false
    do {
        _ = try IndustrialEdgeProjectPreflight.validate(
            firmwareURL: minFwURL, manifest: manifest, options: BoardOptions(), selectedProfile: .xyd407
        )
    } catch let IndustrialEdgePreflightFailure.missingRequiredDevices(missing) {
        missingDevicesBlocked = (missing.count == IndustrialEdgeRequiredDevice.allCases.count)
    }

    // 6. 项目初始化里程碑与身份核验（真项目通过、示例回显拒绝）
    let flags: IndustrialEdgeMilestoneFlags = [
        .clockReady, .gpioReady, .uartReady, .systickReady, .subprojectMin, .initComplete
    ]
    let okWords: [UInt32] = [0x4945_4447, 1, 0, 42, 0, 0x0407, flags.rawValue, 15, 43, 8]
    let okVerify = IndustrialEdgeIdentityVerifier.verify(
        telemetryWords: okWords,
        uartBanner: "IE-F407-PRO:MIN-SUBPROJECT:v0.42.0:INIT_OK\r\n",
        buildRecord: manifest.buildRecord
    )
    let fakeVerify = IndustrialEdgeIdentityVerifier.verify(
        telemetryWords: Array(repeating: 0, count: 10),
        uartBanner: "E",
        buildRecord: manifest.buildRecord
    )
    let identityOk = okVerify.passed && okVerify.isMinimalSubproject && !fakeVerify.passed

    try check(
        preflightOk && missingBlocked && fixtureBlocked && wrongProfileBlocked && f103FirmwareBlocked && missingDevicesBlocked && identityOk,
        "IndustrialEdge 真实项目固件接入：模式分离、引脚差异表、最小子工程全检通过、缺固件/示例回退/错板型/缺设备拦截及里程碑身份核验"
    )
}
