import Foundation
import LabCore

/// 离线自检第 72 项（Phase 15 · v0.95.0 · Beta）：
/// 验证：
/// 1) 独立候选包 SHA-256 清单生成、功能冻结、测试分发防误标正式版与未授权防公开发布门禁；
/// 2) 反馈按崩溃/数据损坏/仿真错误/界面问题四类脱敏，默认排除用户固件、源码、完整内存与绝对路径；
/// 3) 阻断问题必须具备复现用例与复测证据；
/// 4) 全新安装、升级、撤回升级与再次打开旧工程全流程通过。
func checkReleaseBetaGovernance() throws {
    // 1. Candidate manifest & SHA-256 + anti-mislabeling & authorization gates.
    let samplePayload = Data("STM32F407-Studio-v0.95.0-Build185-Beta".utf8)
    let entry = CandidateArtifactEntry(
        fileName: "STM32F407-Studio-0.95.0-beta-arm64.zip",
        byteCount: samplePayload.count,
        sha256: CandidatePackageManifest.hashData(samplePayload)
    )
    let betaManifest = CandidatePackageManifest(
        version: "0.95.0",
        buildNumber: 185,
        channel: .beta,
        featureFrozen: true,
        labeledAsOfficialRelease: false,
        publishAuthorized: false,
        artifacts: [entry]
    )
    guard betaManifest.sha256ManifestText.contains(entry.sha256) else {
        throw LabFailure("SHA-256 清单生成异常")
    }

    let closedBlocker = BetaBlockerIssue(
        id: "BETA-001",
        category: .dataCorruption,
        summary: "迁移中止残留临时目录",
        reproCaseID: "TC-MIG-CANCEL-01",
        retestEvidence: "stm32-lab-check #69 PASS",
        isClosed: true
    )
    // Internal candidate check passes when not publicly released.
    let internalGate = BetaReleaseGate.evaluate(manifest: betaManifest, blockers: [closedBlocker], publiclyReleased: false)
    guard internalGate.canDistributeCandidate else {
        throw LabFailure("合法 Beta 内部候选门禁误报：\(internalGate.violations.joined(separator: "；"))")
    }
    // Public release without explicit authorization MUST be blocked.
    let unauthorizedPublic = BetaReleaseGate.evaluate(manifest: betaManifest, blockers: [closedBlocker], publiclyReleased: true)
    guard !unauthorizedPublic.canDistributeCandidate else {
        throw LabFailure("未经确认的公开发布未被门禁拦截")
    }
    // Mislabeled Beta as Official Release MUST be blocked.
    let mislabeled = CandidatePackageManifest(
        version: "0.95.0",
        buildNumber: 185,
        channel: .beta,
        featureFrozen: true,
        labeledAsOfficialRelease: true,
        publishAuthorized: true,
        artifacts: [entry]
    )
    guard !BetaReleaseGate.evaluate(manifest: mislabeled, blockers: [closedBlocker], publiclyReleased: false).canDistributeCandidate else {
        throw LabFailure("将 Beta 测试分发标为正式版未被拦截")
    }
    // Blocker missing repro/retest evidence MUST be blocked.
    let incompleteBlocker = BetaBlockerIssue(
        id: "BETA-002",
        category: .crash,
        summary: "未提供复测证据",
        reproCaseID: nil,
        retestEvidence: nil,
        isClosed: true
    )
    guard !BetaReleaseGate.evaluate(manifest: betaManifest, blockers: [incompleteBlocker], publiclyReleased: false).canDistributeCandidate else {
        throw LabFailure("缺少复现用例或复测证据的阻断问题未被拦截")
    }

    // 2. Feedback privacy sanitizer defaults.
    let sanitized = BetaFeedbackSanitizer.sanitize(
        category: .simulationError,
        rawSummary: "打开 /Users/junexue/SecretProject/demo.stm32lab 时触发仿真告警",
        attachments: [
            BetaFeedbackAttachment(fileName: "studio.log", kind: .diagnosticLog),
            BetaFeedbackAttachment(fileName: "app.elf", kind: .userFirmware),
            BetaFeedbackAttachment(fileName: "main.c", kind: .sourceCode),
            BetaFeedbackAttachment(fileName: "sram.dmp", kind: .fullMemoryDump)
        ]
    )
    guard !sanitized.sanitizedSummary.contains("/Users/junexue"),
          sanitized.sanitizedSummary.contains("<REDACTED_PATH>"),
          sanitized.strippedPathCount == 1,
          sanitized.includedAttachments.map(\.fileName) == ["studio.log"],
          sanitized.excludedAttachments.count == 3 else {
        throw LabFailure("Beta 反馈默认隐私排除策略校验失败")
    }

    // 3. Fresh install / upgrade / rollback / reopen legacy project.
    let lifecycle = try BetaUpgradeLifecycleVerifier.runEndToEnd()
    guard lifecycle.allPassed else {
        throw LabFailure("Beta 全新安装/升级/撤回升级/重开旧工程闭环验收失败")
    }

    // 4. Verify feedback template doc exists.
    let templateDoc = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("docs/releases/beta-feedback-template.md")
    guard FileManager.default.fileExists(atPath: templateDoc.path) else {
        throw LabFailure("缺少 Beta 反馈模板 docs/releases/beta-feedback-template.md")
    }

    print("PASS Beta 发布治理：SHA-256 候选清单、防误标正式版与未授权拦截、四类反馈隐私脱敏及安装/升级/回退/重开旧工程均验证通过")
}
