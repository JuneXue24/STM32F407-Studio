import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - 1. 候选渠道、功能冻结与 SHA-256 清单

public enum ReleaseChannel: String, Codable, Equatable, Sendable {
    case beta = "Beta"
    case releaseCandidate = "Release Candidate"
    case stable = "正式版"

    public var isTestDistribution: Bool {
        self != .stable
    }
}

public struct CandidateArtifactEntry: Codable, Equatable, Sendable {
    public let fileName: String
    public let byteCount: Int
    public let sha256: String

    public init(fileName: String, byteCount: Int, sha256: String) {
        self.fileName = fileName
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

public struct CandidatePackageManifest: Codable, Equatable, Sendable {
    public let version: String
    public let buildNumber: Int
    public let channel: ReleaseChannel
    public let featureFrozen: Bool
    public let labeledAsOfficialRelease: Bool
    public let publishAuthorized: Bool
    public let artifacts: [CandidateArtifactEntry]

    public init(
        version: String,
        buildNumber: Int,
        channel: ReleaseChannel,
        featureFrozen: Bool,
        labeledAsOfficialRelease: Bool,
        publishAuthorized: Bool,
        artifacts: [CandidateArtifactEntry]
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.channel = channel
        self.featureFrozen = featureFrozen
        self.labeledAsOfficialRelease = labeledAsOfficialRelease
        self.publishAuthorized = publishAuthorized
        self.artifacts = artifacts
    }

    public var sha256ManifestText: String {
        artifacts.map { "\($0.sha256)  \($0.fileName)" }.joined(separator: "\n")
    }

    public static func hashData(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 2. Beta 问题分类与反馈隐私脱敏

public enum BetaIssueCategory: String, CaseIterable, Codable, Sendable {
    case crash = "崩溃"
    case dataCorruption = "数据损坏"
    case simulationError = "仿真错误"
    case uiIssue = "界面问题"
}

public struct BetaFeedbackPrivacyPolicy: Codable, Equatable, Sendable {
    public var includeUserFirmware: Bool = false
    public var includeSourceCode: Bool = false
    public var includeFullMemoryDump: Bool = false
    public var stripAbsolutePaths: Bool = true

    public init(
        includeUserFirmware: Bool = false,
        includeSourceCode: Bool = false,
        includeFullMemoryDump: Bool = false,
        stripAbsolutePaths: Bool = true
    ) {
        self.includeUserFirmware = includeUserFirmware
        self.includeSourceCode = includeSourceCode
        self.includeFullMemoryDump = includeFullMemoryDump
        self.stripAbsolutePaths = stripAbsolutePaths
    }

    public static let strictDefault = BetaFeedbackPrivacyPolicy()
}

public struct BetaFeedbackAttachment: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case diagnosticLog
        case userFirmware
        case sourceCode
        case fullMemoryDump
    }

    public let fileName: String
    public let kind: Kind

    public init(fileName: String, kind: Kind) {
        self.fileName = fileName
        self.kind = kind
    }
}

public struct SanitizedBetaFeedback: Codable, Equatable, Sendable {
    public let category: BetaIssueCategory
    public let sanitizedSummary: String
    public let includedAttachments: [BetaFeedbackAttachment]
    public let excludedAttachments: [BetaFeedbackAttachment]
    public let strippedPathCount: Int
}

public enum BetaFeedbackSanitizer {
    public static func sanitize(
        category: BetaIssueCategory,
        rawSummary: String,
        attachments: [BetaFeedbackAttachment],
        policy: BetaFeedbackPrivacyPolicy = .strictDefault
    ) -> SanitizedBetaFeedback {
        var text = rawSummary
        var strippedCount = 0

        if policy.stripAbsolutePaths {
            let patterns = [
                #"/Users/[^\s,;:"'<>]+"#,
                #"/home/[^\s,;:"'<>]+"#,
                #"/Volumes/[^\s,;:"'<>]+"#,
                #"[A-Za-z]:\\[^\s,;:"'<>]+"#
            ]
            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    let range = NSRange(text.startIndex..<text.endIndex, in: text)
                    let matches = regex.numberOfMatches(in: text, range: range)
                    if matches > 0 {
                        strippedCount += matches
                        text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "<REDACTED_PATH>")
                    }
                }
            }
        }

        var included: [BetaFeedbackAttachment] = []
        var excluded: [BetaFeedbackAttachment] = []
        for item in attachments {
            switch item.kind {
            case .diagnosticLog:
                included.append(item)
            case .userFirmware:
                if policy.includeUserFirmware { included.append(item) } else { excluded.append(item) }
            case .sourceCode:
                if policy.includeSourceCode { included.append(item) } else { excluded.append(item) }
            case .fullMemoryDump:
                if policy.includeFullMemoryDump { included.append(item) } else { excluded.append(item) }
            }
        }

        return SanitizedBetaFeedback(
            category: category,
            sanitizedSummary: text,
            includedAttachments: included,
            excludedAttachments: excluded,
            strippedPathCount: strippedCount
        )
    }
}

// MARK: - 3. 阻断问题闭环与发布门禁

public struct BetaBlockerIssue: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let category: BetaIssueCategory
    public let summary: String
    public let reproCaseID: String?
    public let retestEvidence: String?
    public let isClosed: Bool

    public init(
        id: String,
        category: BetaIssueCategory,
        summary: String,
        reproCaseID: String?,
        retestEvidence: String?,
        isClosed: Bool
    ) {
        self.id = id
        self.category = category
        self.summary = summary
        self.reproCaseID = reproCaseID
        self.retestEvidence = retestEvidence
        self.isClosed = isClosed
    }

    public var hasCompleteEvidence: Bool {
        guard let repro = reproCaseID, !repro.isEmpty,
              let evidence = retestEvidence, !evidence.isEmpty else {
            return false
        }
        return true
    }
}

public struct BetaGateEvaluation: Equatable, Sendable {
    public let violations: [String]
    public var canDistributeCandidate: Bool { violations.isEmpty }
}

public enum BetaReleaseGate {
    public static func evaluate(
        manifest: CandidatePackageManifest,
        blockers: [BetaBlockerIssue],
        publiclyReleased: Bool
    ) -> BetaGateEvaluation {
        var violations: [String] = []
        if !manifest.featureFrozen {
            violations.append("Beta 阶段必须先冻结新增功能")
        }
        if manifest.artifacts.isEmpty {
            violations.append("缺少独立候选包与 SHA-256 清单")
        }
        if manifest.channel.isTestDistribution && manifest.labeledAsOfficialRelease {
            violations.append("测试分发渠道（\(manifest.channel.rawValue)）不得标为正式版")
        }
        if publiclyReleased && !manifest.publishAuthorized {
            violations.append("未经明确发布确认，不得公开发布候选包")
        }
        for issue in blockers {
            if !issue.isClosed {
                violations.append("存在未关闭的阻断问题：\(issue.id)")
            }
            if !issue.hasCompleteEvidence {
                violations.append("阻断问题 \(issue.id) 缺少复现用例或复测证据")
            }
        }
        return BetaGateEvaluation(violations: violations)
    }
}

// MARK: - 4. 全新安装 / 升级 / 撤回升级 / 重开旧工程闭环验证

public struct BetaLifecycleResult: Equatable, Sendable {
    public let freshInstallPassed: Bool
    public let upgradePassed: Bool
    public let rollbackPassed: Bool
    public let reopenLegacyPassed: Bool

    public var allPassed: Bool {
        freshInstallPassed && upgradePassed && rollbackPassed && reopenLegacyPassed
    }
}

public enum BetaUpgradeLifecycleVerifier {
    public static func runEndToEnd() throws -> BetaLifecycleResult {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("stm32-beta-lifecycle-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Fresh install: instantiate built-in read-only template in clean workspace.
        let freshURL = root.appendingPathComponent("fresh-install.stm32lab")
        guard let tpl = ExperimentTemplateCenter.template(id: "tpl-gpio-basic") else {
            return BetaLifecycleResult(freshInstallPassed: false, upgradePassed: false, rollbackPassed: false, reopenLegacyPassed: false)
        }
        _ = try ExperimentTemplateCenter.instantiate(template: tpl, to: freshURL)
        let freshOk = (try? ProjectDocument.read(freshURL)) != nil

        // 2. Legacy v1 project + pre-upgrade backup + upgrade to v3.
        let legacyURL = root.appendingPathComponent("legacy-user.stm32lab")
        var legacyDoc = ProjectDocument()
        legacyDoc.notes = "Beta 升级前旧工程"
        try legacyDoc.write(to: legacyURL, embed: false)
        let manifestBeforeUpgrade = try Data(contentsOf: legacyURL.appendingPathComponent("manifest.json"))

        let backupURL = root.appendingPathComponent("legacy-user.backup.stm32lab")
        try fm.copyItem(at: legacyURL, to: backupURL)

        let mig = try ProjectMigrationEngine.migrate(at: legacyURL)
        let upgradedDoc = try ProjectDocument.read(legacyURL)
        let upgradeOk = mig.sourceVersion == 1 && mig.targetVersion == 3 && upgradedDoc.notes == "Beta 升级前旧工程"

        // 3. Rollback upgrade: atomically restore pre-upgrade backup.
        try fm.replaceStagedItem(at: legacyURL, with: backupURL)
        let manifestAfterRollback = try Data(contentsOf: legacyURL.appendingPathComponent("manifest.json"))
        let rollbackOk = manifestAfterRollback == manifestBeforeUpgrade

        // 4. Reopen legacy v1 project after rollback.
        let reopenedLegacy = try ProjectDocument.read(legacyURL)
        let reopenOk = reopenedLegacy.manifest.version == 1 && reopenedLegacy.notes == "Beta 升级前旧工程"

        return BetaLifecycleResult(
            freshInstallPassed: freshOk,
            upgradePassed: upgradeOk,
            rollbackPassed: rollbackOk,
            reopenLegacyPassed: reopenOk
        )
    }
}
