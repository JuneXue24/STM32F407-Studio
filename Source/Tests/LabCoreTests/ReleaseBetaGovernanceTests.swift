import XCTest
@testable import LabCore

final class ReleaseBetaGovernanceTests: XCTestCase {
    func testFeedbackSanitizerExcludesSensitiveItemsAndPathsByDefault() {
        let res = BetaFeedbackSanitizer.sanitize(
            category: .crash,
            rawSummary: "Crash at /Users/alice/work/secret.stm32lab and C:\\Users\\alice\\fw.axf",
            attachments: [
                BetaFeedbackAttachment(fileName: "diag.log", kind: .diagnosticLog),
                BetaFeedbackAttachment(fileName: "fw.axf", kind: .userFirmware),
                BetaFeedbackAttachment(fileName: "main.c", kind: .sourceCode),
                BetaFeedbackAttachment(fileName: "mem.bin", kind: .fullMemoryDump)
            ]
        )
        XCTAssertFalse(res.sanitizedSummary.contains("/Users/alice"))
        XCTAssertFalse(res.sanitizedSummary.contains("C:\\Users\\alice"))
        XCTAssertEqual(res.strippedPathCount, 2)
        XCTAssertEqual(res.includedAttachments.count, 1)
        XCTAssertEqual(res.excludedAttachments.count, 3)
    }

    func testBetaReleaseGateEnforcesAuthorizationAndNoOfficialLabel() {
        let manifest = CandidatePackageManifest(
            version: "0.95.0",
            buildNumber: 185,
            channel: .beta,
            featureFrozen: true,
            labeledAsOfficialRelease: false,
            publishAuthorized: false,
            artifacts: [CandidateArtifactEntry(fileName: "beta.zip", byteCount: 10, sha256: "abc")]
        )
        XCTAssertTrue(BetaReleaseGate.evaluate(manifest: manifest, blockers: [], publiclyReleased: false).canDistributeCandidate)
        XCTAssertFalse(BetaReleaseGate.evaluate(manifest: manifest, blockers: [], publiclyReleased: true).canDistributeCandidate)
    }

    func testUpgradeAndRollbackLifecycle() throws {
        let result = try BetaUpgradeLifecycleVerifier.runEndToEnd()
        XCTAssertTrue(result.allPassed)
    }
}
