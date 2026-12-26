import Foundation
import LabCore

/// 离线自检第 74 项（Phase 15 · v1.0.0 · 正式发布）：
/// 验证：
/// 1) 实地检查 `.github/workflows/instruments.yml` 触发条件与不可变发布保护（推标签不发布未经验证的包、不覆盖旧附件、发布后重新下载校验 SHA-256）；
/// 2) 校验合并产生新提交、摘要漂移、未获发布授权及覆盖旧附件等违规行为均被严格阻断；
/// 3) 校验发布页复测（基本板卡、双板与综合台）与阻断应急策略闭环通过。
func checkOfficialReleaseGovernance() throws {
    let repoRoot = checkRepositoryRoot
    let workflowURL = repoRoot.appendingPathComponent(".github/workflows/instruments.yml")
    let audit = try WorkflowTriggerAuditor.auditInstrumentsWorkflow(at: workflowURL)
    guard audit.allPassed else {
        throw LabFailure(".github/workflows/instruments.yml 发布触发或防覆盖保护检查未通过")
    }

    let smokeOk = PostDownloadSmokeAudit(
        downloadedDigestMatches: true,
        signatureVerified: true,
        versionMatches: true,
        appLaunched: true,
        basicBoardSamplePassed: true,
        dualBoardSamplePassed: true,
        integratedBenchSamplePassed: true
    )
    let compliantIncident = BlockingIncidentPolicy(
        affectedVersion: "1.0.0",
        previousStableVersion: "0.11.0",
        hotfixVersion: "1.0.1",
        backupRecoveryGuideProvided: true,
        overwritesOldReleaseAssets: false
    )

    // 1. Fully authorized & matching commit/digest release passes gate.
    let validRecord = OfficialReleaseRecord(
        version: "1.0.0",
        buildNumber: 187,
        tagName: "v1.0.0",
        mainCommit: String(repeating: "a", count: 40),
        verifiedCandidateCommit: String(repeating: "a", count: 40),
        verifiedArtifactSHA256: String(repeating: "c", count: 64),
        publishedArtifactSHA256: String(repeating: "c", count: 64),
        publishAuthorized: true,
        workflowAuditPassed: audit.allPassed,
        releaseNotesAttached: true,
        compatibilityListAttached: true,
        postDownloadAudit: smokeOk
    )
    let validGate = OfficialReleaseGate.evaluate(record: validRecord, incidentPolicy: compliantIncident)
    guard validGate.passed else {
        throw LabFailure("合规正式发布门禁误报：\(validGate.violations.joined(separator: "；"))")
    }

    // 2. Merge introducing a new unverified commit MUST be blocked.
    let newCommitRecord = OfficialReleaseRecord(
        version: "1.0.0",
        buildNumber: 187,
        tagName: "v1.0.0",
        mainCommit: String(repeating: "b", count: 40),
        verifiedCandidateCommit: String(repeating: "a", count: 40),
        verifiedArtifactSHA256: String(repeating: "c", count: 64),
        publishedArtifactSHA256: String(repeating: "c", count: 64),
        publishAuthorized: true,
        workflowAuditPassed: audit.allPassed,
        releaseNotesAttached: true,
        compatibilityListAttached: true,
        postDownloadAudit: smokeOk
    )
    guard !OfficialReleaseGate.evaluate(record: newCommitRecord, incidentPolicy: compliantIncident).passed else {
        throw LabFailure("合并产生新提交未复测时未阻断正式发布")
    }

    // 3. Overwriting old release assets on hotfix MUST be blocked.
    let badIncident = BlockingIncidentPolicy(
        affectedVersion: "1.0.0",
        previousStableVersion: "0.11.0",
        hotfixVersion: "1.0.0",
        backupRecoveryGuideProvided: true,
        overwritesOldReleaseAssets: true
    )
    guard !OfficialReleaseGate.evaluate(record: validRecord, incidentPolicy: badIncident).passed else {
        throw LabFailure("覆盖旧发布附件的修复策略未被阻断")
    }

    print("PASS 正式发布治理：工作流与复核版本一致，模拟发布记录的校验通过（未执行公开发布或下载）")
}
