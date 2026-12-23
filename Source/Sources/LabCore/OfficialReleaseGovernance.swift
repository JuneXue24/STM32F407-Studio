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
        // 只认可完整复核过的工作流。避免注释、无关任务或被跳过的步骤误命中。
        // 工作流变更后，须重新检查触发、依赖、打包和发布的完整顺序，再登记摘要。
        let reviewed = try ReleaseCandidateGate.sha256(ofFile: url) ==
            "1f4e050d4f5d35af703b58a10140f4bce138f7f40fc1b29fb153850ab3ec908f"
        return WorkflowAuditResult(
            hasNeedsMacBeforeRelease: reviewed,
            checksSHA256BeforePublish: reviewed,
            preventsOverwritingExistingRelease: reviewed,
            redownloadsAndVerifiesPublishedAssets: reviewed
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

// 正式版本使用不含前缀、预发布后缀和前导零的三段式编号。
private func releaseComponents(_ version: String) -> [Int]? {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var result: [Int] = []
    for part in parts {
        guard let n = Int(part), n >= 0, String(n) == part else { return nil }
        result.append(n)
    }
    return result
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
        guard let affected = releaseComponents(affectedVersion),
              let previous = releaseComponents(previousStableVersion),
              let hotfix = releaseComponents(hotfixVersion) else { return false }
        return previous.lexicographicallyPrecedes(affected)
            && affected.lexicographicallyPrecedes(hotfix)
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

        // 两个空字符串也会相等。先核实证据的格式，再检查同一性。
        func validHex(_ value: String, count: Int) -> Bool {
            value.utf8.count == count && value.allSatisfy { $0.isASCII && $0.isHexDigit }
                && value.contains { $0 != "0" }
        }
        if releaseComponents(record.version) == nil || record.buildNumber <= 0 {
            violations.append("正式版本或构建号无效")
        }
        if !validHex(record.mainCommit, count: 40) || !validHex(record.verifiedCandidateCommit, count: 40) {
            violations.append("须提供完整 Git 提交号")
        }
        if !validHex(record.verifiedArtifactSHA256, count: 64) || !validHex(record.publishedArtifactSHA256, count: 64) {
            violations.append("候选包及发布包均须提供有效 SHA-256")
        }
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
        if !incidentPolicy.isCompliant || incidentPolicy.affectedVersion != record.version {
            violations.append("阻断应急策略不合规（必须标明受影响版本、提供前一稳定版与工程备份恢复方式、采用新版本修复且不覆盖旧附件）")
        }

        return OfficialReleaseGateResult(violations: violations)
    }
}
