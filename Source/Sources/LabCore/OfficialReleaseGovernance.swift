import Foundation

// MARK: - 1. 正式发布工作流触发与不可变附件审计

public struct WorkflowAuditResult: Equatable, Sendable {
    public let hasNeedsMacBeforeRelease: Bool
    public let checksSHA256BeforePublish: Bool
    public let preventsOverwritingExistingRelease: Bool
    public let redownloadsAndVerifiesPublishedAssets: Bool

    public var allPassed: Bool {
        hasNeedsMacBeforeRelease
            && checksSHA256BeforePublish
            && preventsOverwritingExistingRelease
            && redownloadsAndVerifiesPublishedAssets
    }
}

public enum WorkflowTriggerAuditor {
    /// 检查 `.github/workflows/instruments.yml`，确认推标签不会发布未经验证的另一份包且不会覆盖已有发布附件。
    public static func auditInstrumentsWorkflow(at url: URL) throws -> WorkflowAuditResult {
        let content = try String(contentsOf: url, encoding: .utf8)
        return WorkflowAuditResult(
            hasNeedsMacBeforeRelease: content.contains("needs: mac"),
            checksSHA256BeforePublish: content.contains("sha256sum --check"),
            preventsOverwritingExistingRelease: content.contains("if ! gh release view"),
            redownloadsAndVerifiesPublishedAssets: content.contains("gh release download") && content.contains("cmp ")
        )
    }
}

// MARK: - 2. 正式发布记录、发布页复测与阻断应急策略

public struct PostDownloadSmokeAudit: Codable, Equatable, Sendable {
    public let downloadedDigestMatches: Bool
    public let signatureVerified: Bool
    public let versionMatches: Bool
    public let appLaunched: Bool
    public let basicBoardSamplePassed: Bool
    public let dualBoardSamplePassed: Bool
    public let integratedBenchSamplePassed: Bool

    public init(
        downloadedDigestMatches: Bool,
        signatureVerified: Bool,
        versionMatches: Bool,
        appLaunched: Bool,
        basicBoardSamplePassed: Bool,
        dualBoardSamplePassed: Bool,
        integratedBenchSamplePassed: Bool
    ) {
        self.downloadedDigestMatches = downloadedDigestMatches
        self.signatureVerified = signatureVerified
        self.versionMatches = versionMatches
        self.appLaunched = appLaunched
        self.basicBoardSamplePassed = basicBoardSamplePassed
        self.dualBoardSamplePassed = dualBoardSamplePassed
        self.integratedBenchSamplePassed = integratedBenchSamplePassed
    }

    public var allPassed: Bool {
        downloadedDigestMatches && signatureVerified && versionMatches && appLaunched
            && basicBoardSamplePassed && dualBoardSamplePassed && integratedBenchSamplePassed
    }
}

public struct OfficialReleaseRecord: Codable, Equatable, Sendable {
    public let version: String
    public let buildNumber: Int
    public let tagName: String
    public let mainCommit: String
    public let verifiedCandidateCommit: String
    public let verifiedArtifactSHA256: String
    public let publishedArtifactSHA256: String
    public let publishAuthorized: Bool
    public let workflowAuditPassed: Bool
    public let releaseNotesAttached: Bool
    public let compatibilityListAttached: Bool
    public let postDownloadAudit: PostDownloadSmokeAudit

    public init(
        version: String,
        buildNumber: Int,
        tagName: String,
        mainCommit: String,
        verifiedCandidateCommit: String,
        verifiedArtifactSHA256: String,
        publishedArtifactSHA256: String,
        publishAuthorized: Bool,
        workflowAuditPassed: Bool,
        releaseNotesAttached: Bool,
        compatibilityListAttached: Bool,
        postDownloadAudit: PostDownloadSmokeAudit
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.tagName = tagName
        self.mainCommit = mainCommit
        self.verifiedCandidateCommit = verifiedCandidateCommit
        self.verifiedArtifactSHA256 = verifiedArtifactSHA256
        self.publishedArtifactSHA256 = publishedArtifactSHA256
        self.publishAuthorized = publishAuthorized
        self.workflowAuditPassed = workflowAuditPassed
        self.releaseNotesAttached = releaseNotesAttached
        self.compatibilityListAttached = compatibilityListAttached
        self.postDownloadAudit = postDownloadAudit
    }
}

public struct BlockingIncidentPolicy: Codable, Equatable, Sendable {
    public let affectedVersion: String
    public let previousStableVersion: String
    public let hotfixVersion: String
    public let backupRecoveryGuideProvided: Bool
    public let overwritesOldReleaseAssets: Bool

    public init(
        affectedVersion: String,
        previousStableVersion: String,
        hotfixVersion: String,
        backupRecoveryGuideProvided: Bool,
        overwritesOldReleaseAssets: Bool
    ) {
        self.affectedVersion = affectedVersion
        self.previousStableVersion = previousStableVersion
        self.hotfixVersion = hotfixVersion
        self.backupRecoveryGuideProvided = backupRecoveryGuideProvided
        self.overwritesOldReleaseAssets = overwritesOldReleaseAssets
    }

    public var isCompliant: Bool {
        !affectedVersion.isEmpty
            && !previousStableVersion.isEmpty
            && previousStableVersion != affectedVersion
            && !hotfixVersion.isEmpty
            && hotfixVersion != affectedVersion
            && backupRecoveryGuideProvided
            && !overwritesOldReleaseAssets
    }
}

public struct OfficialReleaseGateResult: Equatable, Sendable {
    public let violations: [String]
    public var passed: Bool { violations.isEmpty }
}

public enum OfficialReleaseGate {
    public static func evaluate(
        record: OfficialReleaseRecord,
        incidentPolicy: BlockingIncidentPolicy
    ) -> OfficialReleaseGateResult {
        var violations: [String] = []

        if !record.publishAuthorized {
            violations.append("尚未获得正式发布授权")
        }
        if record.tagName != "v\(record.version)" {
            violations.append("正式标签 \(record.tagName) 与版本号 \(record.version) 不一致")
        }
        if record.mainCommit != record.verifiedCandidateCommit {
            violations.append("合并产生新提交（\(record.mainCommit) != \(record.verifiedCandidateCommit)），必须先在最终提交上复测并重新确定候选物")
        }
        if record.publishedArtifactSHA256 != record.verifiedArtifactSHA256 {
            violations.append("发布的压缩包摘要与已验收候选包不一致")
        }
        if !record.workflowAuditPassed {
            violations.append("工作流 instruments.yml 触发与防覆盖检查未通过")
        }
        if !record.releaseNotesAttached || !record.compatibilityListAttached {
            violations.append("缺少版本说明或兼容性清单")
        }
        if !record.postDownloadAudit.allPassed {
            violations.append("发布页重新下载复测（摘要/签名/版本/启动/基本板卡/双板/综合台）未全部通过")
        }
        if !incidentPolicy.isCompliant {
            violations.append("阻断应急策略不合规（必须标明受影响版本、提供前一稳定版与工程备份恢复方式、采用新版本修复且不覆盖旧附件）")
        }

        return OfficialReleaseGateResult(violations: violations)
    }
}
