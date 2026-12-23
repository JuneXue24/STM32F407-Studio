import XCTest
@testable import LabCore

final class OfficialReleaseGovernanceTests: XCTestCase {
    func testMergeCommitMismatchBlocksOfficialRelease() {
        let smoke = PostDownloadSmokeAudit(
            downloadedDigestMatches: true,
            signatureVerified: true,
            versionMatches: true,
            appLaunched: true,
            basicBoardSamplePassed: true,
            dualBoardSamplePassed: true,
            integratedBenchSamplePassed: true
        )
        let record = OfficialReleaseRecord(
            version: "1.0.0",
            buildNumber: 187,
            tagName: "v1.0.0",
            mainCommit: "new-merge-sha",
            verifiedCandidateCommit: "rc-sha",
            verifiedArtifactSHA256: "digest",
            publishedArtifactSHA256: "digest",
            publishAuthorized: true,
            workflowAuditPassed: true,
            releaseNotesAttached: true,
            compatibilityListAttached: true,
            postDownloadAudit: smoke
        )
        let policy = BlockingIncidentPolicy(
            affectedVersion: "1.0.0",
            previousStableVersion: "0.11.0",
            hotfixVersion: "1.0.1",
            backupRecoveryGuideProvided: true,
            overwritesOldReleaseAssets: false
        )
        let res = OfficialReleaseGate.evaluate(record: record, incidentPolicy: policy)
        XCTAssertFalse(res.passed)
        XCTAssertTrue(res.violations.contains { $0.contains("新提交") })
    }

    func testIncidentPolicyRejectsOverwritingOldAssets() {
        let bad = BlockingIncidentPolicy(
            affectedVersion: "1.0.0",
            previousStableVersion: "0.11.0",
            hotfixVersion: "1.0.1",
            backupRecoveryGuideProvided: true,
            overwritesOldReleaseAssets: true
        )
        XCTAssertFalse(bad.isCompliant)
    }
}
