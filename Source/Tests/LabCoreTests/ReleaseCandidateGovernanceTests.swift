import XCTest
@testable import LabCore

final class ReleaseCandidateGovernanceTests: XCTestCase {
    func testCannotClaimLocalSignatureAsNotarized() {
        let lock = ReleaseCandidateLockfile(
            candidateID: "rc1",
            version: "0.99.0",
            buildNumber: 186,
            gitCommit: "abc1234",
            packageSwiftSHA256: "p1",
            packagingScriptPath: "Source/Scripts/package-app.sh",
            packagingScriptSHA256: "s1",
            signingMode: .developerIDLocal,
            distributionChannel: .publicDirectDownload,
            claimedNotarized: true,
            artifactSHA256: "hash1"
        )
        let report = ReleaseCandidateReport(
            candidateID: "rc1",
            verifiedArtifactSHA256: "hash1",
            openCrashCount: 0,
            openDataCorruptionCount: 0,
            openCriticalFalsePassCount: 0,
            cleanUnpackAudit: CleanUnpackAudit(
                unpackedIntoCleanDirectory: true,
                signatureVerified: true,
                resourcesPresent: true,
                sampleFirmwaresPresent: true,
                helpDocsPresent: true,
                launchVerified: true
            )
        )
        let res = ReleaseCandidateGate.evaluate(lockfile: lock, report: report)
        XCTAssertFalse(res.passed)
        XCTAssertTrue(res.violations.contains { $0.contains("已公证") })
    }

    func testByteChangeInvalidatesOldReport() {
        let lock = ReleaseCandidateLockfile(
            candidateID: "rc2",
            version: "0.99.0",
            buildNumber: 186,
            gitCommit: "abc1234",
            packageSwiftSHA256: "p1",
            packagingScriptPath: "Source/Scripts/package-app.sh",
            packagingScriptSHA256: "s1",
            signingMode: .developerIDNotarized,
            distributionChannel: .publicDirectDownload,
            claimedNotarized: true,
            artifactSHA256: "hash2"
        )
        let oldReport = ReleaseCandidateReport(
            candidateID: "rc1",
            verifiedArtifactSHA256: "hash1",
            openCrashCount: 0,
            openDataCorruptionCount: 0,
            openCriticalFalsePassCount: 0,
            cleanUnpackAudit: CleanUnpackAudit(
                unpackedIntoCleanDirectory: true,
                signatureVerified: true,
                resourcesPresent: true,
                sampleFirmwaresPresent: true,
                helpDocsPresent: true,
                launchVerified: true
            )
        )
        XCTAssertFalse(ReleaseCandidateGate.evaluate(lockfile: lock, report: oldReport).passed)
    }
}
