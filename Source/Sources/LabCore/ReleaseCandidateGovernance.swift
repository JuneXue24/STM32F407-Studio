import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: - 1. 签名、公证与分发渠道约束

public enum ReleaseSigningMode: String, Codable, Equatable, Sendable {
    case unsigned = "未签名"
    case adHocLocal = "本地 Ad-Hoc 签名"
    case developerIDLocal = "Developer ID 本地签名（未公证）"
    case developerIDNotarized = "Developer ID 签名并已公证"

    public var isActuallyNotarized: Bool {
        self == .developerIDNotarized
    }
}

public enum ReleaseDistributionChannel: String, Codable, Equatable, Sendable {
    case internalLocalTest = "内部测试分发"
    case publicAdHocDownload = "公开 Ad-Hoc 下载（未公证）"
    case publicDirectDownload = "公开直接下载分发"
}

// MARK: - 2. RC 锁定清单与解压验证记录

public struct ReleaseCandidateLockfile: Codable, Equatable, Sendable {
    public let candidateID: String
    public let version: String
    public let buildNumber: Int
    public let gitCommit: String
    public let packageSwiftSHA256: String
    public let packagingScriptPath: String
    public let packagingScriptSHA256: String
    public let signingMode: ReleaseSigningMode
    public let distributionChannel: ReleaseDistributionChannel
    public let claimedNotarized: Bool
    public let artifactSHA256: String

    public init(
        candidateID: String,
        version: String,
        buildNumber: Int,
        gitCommit: String,
        packageSwiftSHA256: String,
        packagingScriptPath: String,
        packagingScriptSHA256: String,
        signingMode: ReleaseSigningMode,
        distributionChannel: ReleaseDistributionChannel,
        claimedNotarized: Bool,
        artifactSHA256: String
    ) {
        self.candidateID = candidateID
        self.version = version
        self.buildNumber = buildNumber
        self.gitCommit = gitCommit
        self.packageSwiftSHA256 = packageSwiftSHA256
        self.packagingScriptPath = packagingScriptPath
        self.packagingScriptSHA256 = packagingScriptSHA256
        self.signingMode = signingMode
        self.distributionChannel = distributionChannel
        self.claimedNotarized = claimedNotarized
        self.artifactSHA256 = artifactSHA256
    }
}

public struct CleanUnpackAudit: Codable, Equatable, Sendable {
    public let unpackedIntoCleanDirectory: Bool
    public let signatureVerified: Bool
    public let resourcesPresent: Bool
    public let sampleFirmwaresPresent: Bool
    public let helpDocsPresent: Bool
    public let launchVerified: Bool

    public init(
        unpackedIntoCleanDirectory: Bool,
        signatureVerified: Bool,
        resourcesPresent: Bool,
        sampleFirmwaresPresent: Bool,
        helpDocsPresent: Bool,
        launchVerified: Bool
    ) {
        self.unpackedIntoCleanDirectory = unpackedIntoCleanDirectory
        self.signatureVerified = signatureVerified
        self.resourcesPresent = resourcesPresent
        self.sampleFirmwaresPresent = sampleFirmwaresPresent
        self.helpDocsPresent = helpDocsPresent
        self.launchVerified = launchVerified
    }

    public var allPassed: Bool {
        unpackedIntoCleanDirectory && signatureVerified && resourcesPresent
            && sampleFirmwaresPresent && helpDocsPresent && launchVerified
    }
}

public struct ReleaseCandidateReport: Codable, Equatable, Sendable {
    public let candidateID: String
    public let verifiedArtifactSHA256: String
    public let openCrashCount: Int
    public let openDataCorruptionCount: Int
    public let openCriticalFalsePassCount: Int
    public let cleanUnpackAudit: CleanUnpackAudit

    public init(
        candidateID: String,
        verifiedArtifactSHA256: String,
        openCrashCount: Int,
        openDataCorruptionCount: Int,
        openCriticalFalsePassCount: Int,
        cleanUnpackAudit: CleanUnpackAudit
    ) {
        self.candidateID = candidateID
        self.verifiedArtifactSHA256 = verifiedArtifactSHA256
        self.openCrashCount = openCrashCount
        self.openDataCorruptionCount = openDataCorruptionCount
        self.openCriticalFalsePassCount = openCriticalFalsePassCount
        self.cleanUnpackAudit = cleanUnpackAudit
    }
}

public struct ReleaseCandidateGateResult: Equatable, Sendable {
    public let violations: [String]
    public var passed: Bool { violations.isEmpty }
}

// MARK: - 3. RC 严格门禁评估器

public enum ReleaseCandidateGate {
    public static func sha256(ofFile url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func evaluate(
        lockfile: ReleaseCandidateLockfile,
        report: ReleaseCandidateReport
    ) -> ReleaseCandidateGateResult {
        var violations: [String] = []

        if lockfile.gitCommit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            violations.append("未锁定源码 Git 提交")
        }
        if lockfile.packageSwiftSHA256.isEmpty || lockfile.packagingScriptSHA256.isEmpty {
            violations.append("未锁定依赖清单或打包脚本摘要")
        }

        // Never claim local signing as notarized.
        if lockfile.claimedNotarized && !lockfile.signingMode.isActuallyNotarized {
            violations.append("严禁将本地签名（\(lockfile.signingMode.rawValue)）写成已公证")
        }

        // Check signing & notarization prerequisites for chosen distribution channel.
        switch lockfile.distributionChannel {
        case .internalLocalTest:
            if lockfile.signingMode == .unsigned {
                violations.append("内部测试分发至少需要本地 Ad-Hoc 或 Developer ID 签名")
            }
        case .publicAdHocDownload:
            if lockfile.signingMode != .adHocLocal {
                violations.append("未公证下载渠道要求 Ad-Hoc 签名")
            }
        case .publicDirectDownload:
            if !lockfile.signingMode.isActuallyNotarized {
                violations.append("公开直接下载分发必须具备 Developer ID 签名与 Apple 公证")
            }
        }

        // Zero open crashes, data corruption, or critical simulation false-passes.
        if report.openCrashCount > 0 {
            violations.append("存在 \(report.openCrashCount) 个未关闭的崩溃问题")
        }
        if report.openDataCorruptionCount > 0 {
            violations.append("存在 \(report.openDataCorruptionCount) 个未关闭的数据损坏问题")
        }
        if report.openCriticalFalsePassCount > 0 {
            violations.append("存在 \(report.openCriticalFalsePassCount) 个未关闭的关键仿真假通过")
        }

        // Byte-change invalidation: any re-sign or content change requires a new candidate & re-verification.
        if lockfile.candidateID != report.candidateID || lockfile.artifactSHA256 != report.verifiedArtifactSHA256 {
            violations.append("候选包字节摘要已变化，旧验收报告已失效，必须生成新候选并重新验证")
        }

        if !report.cleanUnpackAudit.allPassed {
            violations.append("全新目录解压验证未全部通过（签名/资源/样例固件/帮助文档/实际启动）")
        }

        return ReleaseCandidateGateResult(violations: violations)
    }
}
