import Foundation
import LabCore
import Testing

struct ReleaseGateRegressionTests {
    private func evaluate(commit: String = String(repeating: "a", count: 40),
                          digest: String = String(repeating: "b", count: 64),
                          published: String? = nil, build: Int = 187, authorized: Bool = true,
                          affected: String = "1.0.0", hotfix: String = "1.0.1",
                          launched: Bool = true) -> Bool {
        let smoke = PostDownloadSmokeAudit(downloadedDigestMatches: true, signatureVerified: true,
            versionMatches: true, appLaunched: launched, basicBoardSamplePassed: true,
            dualBoardSamplePassed: true, integratedBenchSamplePassed: true)
        let record = OfficialReleaseRecord(version: "1.0.0", buildNumber: build, tagName: "v1.0.0",
            mainCommit: commit, verifiedCandidateCommit: commit, verifiedArtifactSHA256: digest,
            publishedArtifactSHA256: published ?? digest, publishAuthorized: authorized,
            workflowAuditPassed: true, releaseNotesAttached: true, compatibilityListAttached: true,
            postDownloadAudit: smoke)
        let policy = BlockingIncidentPolicy(affectedVersion: affected, previousStableVersion: "0.11.0",
            hotfixVersion: hotfix, backupRecoveryGuideProvided: true, overwritesOldReleaseAssets: false)
        return OfficialReleaseGate.evaluate(record: record, incidentPolicy: policy).passed
    }

    @Test func missingEvidenceCannotMatchItself() {
        #expect(evaluate())
        #expect(!evaluate(commit: ""))
        #expect(!evaluate(digest: ""))
        #expect(!evaluate(digest: String(repeating: "z", count: 64)))
        #expect(!evaluate(published: String(repeating: "c", count: 64)))
        #expect(!evaluate(build: 0))
        #expect(!evaluate(authorized: false))
        #expect(!evaluate(launched: false))
    }

    @Test func recoveryTargetsCorrectVersion() {
        #expect(!evaluate(affected: "0.99.0"))
        #expect(!evaluate(hotfix: "0.11.0"))
        #expect(!evaluate(hotfix: "1.0.01"))
        #expect(evaluate(hotfix: "1.0.10"))
    }

    @Test func commentsDoNotProveWorkflowApproval() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = "# needs: mac sha256sum --check if ! gh release view gh release download cmp file"
        try Data(fake.utf8).write(to: url)
        let audit = try WorkflowTriggerAuditor.auditInstrumentsWorkflow(at: url)
        #expect(!audit.allPassed)
    }

    @Test func modeledCurrentUsesConfiguredGain() {
        let sample = INA180Snapshot.modeled(from: INA180Configuration(currentMA: 500))
        #expect(sample.outputMV == 1000)
        #expect(sample.updates == 0)
    }
}
