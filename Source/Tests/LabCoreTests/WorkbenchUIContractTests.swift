import XCTest
@testable import LabCore

final class WorkbenchUIContractTests: XCTestCase {
    func testMaterialPolicySeparatesGlassControlsFromOpaqueDataSurfaces() {
        let normalLight = WorkbenchDisplayEnvironment(colorScheme: .light)
        let normalDark = WorkbenchDisplayEnvironment(colorScheme: .dark)
        for env in [normalLight, normalDark] {
            XCTAssertEqual(WorkbenchMaterialPolicy.resolve(role: .sidebar, in: env).material, .liquidGlass)
            XCTAssertEqual(WorkbenchMaterialPolicy.resolve(role: .toolbar, in: env).material, .liquidGlass)
            XCTAssertEqual(WorkbenchMaterialPolicy.resolve(role: .waveformCanvas, in: env).material, .opaqueHighContrast)
            XCTAssertEqual(WorkbenchMaterialPolicy.resolve(role: .registerTable, in: env).material, .opaqueHighContrast)
            XCTAssertEqual(WorkbenchMaterialPolicy.resolve(role: .serialLog, in: env).material, .opaqueHighContrast)
        }

        let reduced = WorkbenchDisplayEnvironment(colorScheme: .dark, reduceTransparency: true, reduceMotion: true)
        let sidebarRes = WorkbenchMaterialPolicy.resolve(role: .sidebar, in: reduced)
        XCTAssertEqual(sidebarRes.material, .opaqueFallbackWithBorder)
        XCTAssertTrue(sidebarRes.usesOpaqueBacking)
        XCTAssertFalse(sidebarRes.animationsEnabled)
    }

    func testMultiWindowLifecycleSharesSessionWithoutInterruptingCapture() {
        let coord = WorkbenchWindowCoordinator()
        coord.startSimulation()
        coord.startCapture()
        coord.recordCapturedSamples(100)
        coord.openWindow(.instrumentWindow)
        coord.openWindow(.boardWindow)
        coord.closeWindow(.instrumentWindow)
        coord.recordCapturedSamples(40)
        coord.reconnectWindow(.instrumentWindow)
        coord.recordCapturedSamples(60)

        XCTAssertEqual(coord.simulationLaunchCount, 1)
        XCTAssertTrue(coord.captureActive)
        XCTAssertEqual(coord.captureInterruptedCount, 0)
        XCTAssertEqual(coord.capturedSampleCount, 200)
        XCTAssertTrue(coord.allOpenWindowsShareSameSession)
    }

    func testPreferenceGuardPreventsTestScriptsMutatingThemeOrShortcuts() {
        let prefs = WorkbenchUserPreferences(appearance: "深色")
        let guardObj = WorkbenchPreferenceGuard(userPreferences: prefs, testOverrideAppearance: "浅色")
        XCTAssertEqual(guardObj.effectiveAppearance, "浅色")
        XCTAssertEqual(guardObj.persistedAfter, prefs)
        XCTAssertTrue(guardObj.validateUnchanged().isEmpty)
    }

    func testFullAcceptanceMatrixPassesAllNineChecks() {
        let report = WorkbenchAcceptanceEvaluator.runFullMatrix()
        XCTAssertEqual(report.items.count, 9)
        XCTAssertTrue(report.allPassed)
    }
}
