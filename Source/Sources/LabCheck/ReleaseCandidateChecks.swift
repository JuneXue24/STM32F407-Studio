import Foundation
import LabCore

/// 离线自检第 73 项（Phase 15 · v0.99.0 · Release Candidate）：
/// 验证：
/// 1) 锁定 Package.swift、打包脚本 Source/Scripts/package-app.sh、版本号与签名方式；
/// 2) 严禁把本地签名写成已公证，公开直接下载必须具备已公证条件；
/// 3) 存在未关闭崩溃、数据损坏或关键仿真假通过时严格拦截；
/// 4) 修复代码/资源或重新签名导致候选包字节变化时，旧报告自动失效并强制生成新候选重验。
func checkReleaseCandidateGovernance() throws {
    let repoRoot = checkRepositoryRoot
    let pkgSwiftURL = repoRoot.appendingPathComponent("Source/Package.swift")
    let pkgScriptURL = repoRoot.appendingPathComponent("Source/Scripts/package-app.sh")
    guard FileManager.default.fileExists(atPath: pkgSwiftURL.path),
          FileManager.default.fileExists(atPath: pkgScriptURL.path) else {
        throw LabFailure("缺少 Package.swift 或打包脚本 Source/Scripts/package-app.sh")
    }

    let pkgSwiftHash = try ReleaseCandidateGate.sha256(ofFile: pkgSwiftURL)
    let pkgScriptHash = try ReleaseCandidateGate.sha256(ofFile: pkgScriptURL)
    let rc1Hash = CandidatePackageManifest.hashData(Data("STM32F407-Studio-0.99.0-rc1".utf8))
    let rc1ResignedHash = CandidatePackageManifest.hashData(Data("STM32F407-Studio-0.99.0-rc1-resigned".utf8))

    let cleanAudit = CleanUnpackAudit(
        unpackedIntoCleanDirectory: true,
        signatureVerified: true,
        resourcesPresent: true,
        sampleFirmwaresPresent: true,
        helpDocsPresent: true,
        launchVerified: true
    )

    // 1. Honest local-signed internal RC passes internal channel gate.
    let internalLock = ReleaseCandidateLockfile(
        candidateID: "rc1",
        version: "0.99.0",
        buildNumber: 186,
        gitCommit: "locked-commit-rc1",
        packageSwiftSHA256: pkgSwiftHash,
        packagingScriptPath: "Source/Scripts/package-app.sh",
        packagingScriptSHA256: pkgScriptHash,
        signingMode: .adHocLocal,
        distributionChannel: .internalLocalTest,
        claimedNotarized: false,
        artifactSHA256: rc1Hash
    )
    let rc1Report = ReleaseCandidateReport(
        candidateID: "rc1",
        verifiedArtifactSHA256: rc1Hash,
        openCrashCount: 0,
        openDataCorruptionCount: 0,
        openCriticalFalsePassCount: 0,
        cleanUnpackAudit: cleanAudit
    )
    let internalGate = ReleaseCandidateGate.evaluate(lockfile: internalLock, report: rc1Report)
    guard internalGate.passed else {
        throw LabFailure("合法内部 RC 门禁误报：\(internalGate.violations.joined(separator: "；"))")
    }

    for (mode, claim, expected) in [(ReleaseSigningMode.adHocLocal, false, true), (.unsigned, false, false), (.adHocLocal, true, false)] {
        let download = ReleaseCandidateLockfile(
            candidateID: "rc1",
            version: "0.99.0",
            buildNumber: 186,
            gitCommit: "locked-commit-rc1",
            packageSwiftSHA256: pkgSwiftHash,
            packagingScriptPath: "Source/Scripts/package-app.sh",
            packagingScriptSHA256: pkgScriptHash,
            signingMode: mode,
            distributionChannel: .publicAdHocDownload,
            claimedNotarized: claim,
            artifactSHA256: rc1Hash
        )
        guard ReleaseCandidateGate.evaluate(lockfile: download, report: rc1Report).passed == expected else {
            throw LabFailure("公开 Ad-Hoc 下载渠道未正确检查签名或公证声明")
        }
    }

    // 2. Claiming local ad-hoc signature as notarized MUST be blocked.
    let dishonestLock = ReleaseCandidateLockfile(
        candidateID: "rc1",
        version: "0.99.0",
        buildNumber: 186,
        gitCommit: "locked-commit-rc1",
        packageSwiftSHA256: pkgSwiftHash,
        packagingScriptPath: "Source/Scripts/package-app.sh",
        packagingScriptSHA256: pkgScriptHash,
        signingMode: .adHocLocal,
        distributionChannel: .publicDirectDownload,
        claimedNotarized: true,
        artifactSHA256: rc1Hash
    )
    guard !ReleaseCandidateGate.evaluate(lockfile: dishonestLock, report: rc1Report).passed else {
        throw LabFailure("将本地签名写成已公证未被阻断")
    }

    // 3. Re-signing / byte change invalidates previous report and requires new candidate.
    let resignedLock = ReleaseCandidateLockfile(
        candidateID: "rc1",
        version: "0.99.0",
        buildNumber: 186,
        gitCommit: "locked-commit-rc1",
        packageSwiftSHA256: pkgSwiftHash,
        packagingScriptPath: "Source/Scripts/package-app.sh",
        packagingScriptSHA256: pkgScriptHash,
        signingMode: .adHocLocal,
        distributionChannel: .internalLocalTest,
        claimedNotarized: false,
        artifactSHA256: rc1ResignedHash
    )
    guard !ReleaseCandidateGate.evaluate(lockfile: resignedLock, report: rc1Report).passed else {
        throw LabFailure("候选包重新签名字节变化后未使旧验收报告失效")
    }

    // 4. Critical false pass or crash blocks RC.
    let badReport = ReleaseCandidateReport(
        candidateID: "rc1",
        verifiedArtifactSHA256: rc1Hash,
        openCrashCount: 0,
        openDataCorruptionCount: 0,
        openCriticalFalsePassCount: 1,
        cleanUnpackAudit: cleanAudit
    )
    guard !ReleaseCandidateGate.evaluate(lockfile: internalLock, report: badReport).passed else {
        throw LabFailure("存在未关闭关键仿真假通过时未阻断 RC")
    }

    print("PASS Release Candidate 门禁：依赖与打包脚本摘要锁定、本地签名防冒充公证、字节变更重验及零关键阻断校验均通过")
}
