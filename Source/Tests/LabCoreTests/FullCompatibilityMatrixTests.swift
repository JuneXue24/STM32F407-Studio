import XCTest
@testable import LabCore

final class FullCompatibilityMatrixTests: XCTestCase {
    func testMissingEnvironmentNeverAutoDowngradesToPassed() {
        let report = FullCompatibilityMatrixEvaluator.evaluate()
        XCTAssertTrue(report.allTiersRepresented)
        XCTAssertTrue(report.allSpecialAuditsPassed)
        XCTAssertGreaterThan(report.missingEnvCount, 0)
        XCTAssertFalse(report.readyForPublicSupportClaim)
    }

    func testFullEnvironmentClearsAllClaimedCombinations() {
        let entries = FullCompatibilityMatrixEvaluator.defaultMatrix(
            hasLinuxRunner: true,
            hasXcode27: true,
            hasRenode1171: true,
            hasGUISession: true
        )
        let report = FullCompatibilityMatrixEvaluator.evaluate(entries: entries)
        XCTAssertTrue(report.readyForPublicSupportClaim)
        XCTAssertTrue(report.blockingClaimedEntries.isEmpty)
        XCTAssertEqual(report.specialAudits.count, CompatibilitySpecialTopic.allCases.count)
    }
}
