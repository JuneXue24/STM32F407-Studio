import Foundation
import LabCore

/// 离线自检第 71 项（Phase 15 · v0.90.0 · 全功能兼容测试）：
/// 验证：
/// 1) 兼容矩阵完整覆盖 6 维度与 4 类执行层级（Linux 可移植检查、macOS 无界面测试、完整应用打包、有图形会话窗口验收）；
/// 2) 失败或缺环境绝不自动降为通过（`readyForPublicSupportClaim` 严格拦截未验证的对外声明支持项）；
/// 3) 7 项专项复查（旧工程迁移、上下电恢复、断点、副作用寄存器、丢包、跨板重放、长稳数据）全部通过。
func checkFullCompatibilityMatrix() throws {
    // 1. Default local report: headless checks pass, missing Xcode/Renode/GUI are honestly reported as missingEnvironment (NOT passed).
    let localReport = FullCompatibilityMatrixEvaluator.evaluate()
    guard localReport.allTiersRepresented else {
        throw LabFailure("兼容矩阵未完整覆盖四类执行层级")
    }
    guard localReport.allSpecialAuditsPassed else {
        let failed = localReport.specialAudits.filter { !$0.passed }.map { "\($0.topic.rawValue): \($0.detail)" }
        throw LabFailure("专项复查存在未通过项：\(failed.joined(separator: "；"))")
    }
    guard localReport.missingEnvCount > 0 && !localReport.readyForPublicSupportClaim else {
        throw LabFailure("缺环境项被错误自动降为通过，违反严格门禁规则")
    }

    // 2. Full-environment report (when all required CI/Xcode/Renode/GUI runners succeed) passes public support claim.
    let fullEntries = FullCompatibilityMatrixEvaluator.defaultMatrix(
        hasLinuxRunner: true,
        hasXcode27: true,
        hasRenode1171: true,
        hasGUISession: true
    )
    let fullReport = FullCompatibilityMatrixEvaluator.evaluate(entries: fullEntries)
    guard fullReport.readyForPublicSupportClaim && fullReport.blockingClaimedEntries.isEmpty else {
        throw LabFailure("全环境矩阵验收未达成对外发布就绪状态")
    }

    // 3. Explicit failure on any claimed-supported combo must block release.
    var failingEntries = fullEntries
    failingEntries[0] = CompatibilityMatrixEntry(
        id: failingEntries[0].id,
        osVersion: failingEntries[0].osVersion,
        arch: failingEntries[0].arch,
        renode: failingEntries[0].renode,
        toolchain: failingEntries[0].toolchain,
        boardType: failingEntries[0].boardType,
        projectVersion: failingEntries[0].projectVersion,
        tier: failingEntries[0].tier,
        coverage: failingEntries[0].coverage,
        claimedSupported: true,
        outcome: .failed(reason: "injected failure")
    )
    let failReport = FullCompatibilityMatrixEvaluator.evaluate(entries: failingEntries)
    guard !failReport.readyForPublicSupportClaim && failReport.failedCount == 1 else {
        throw LabFailure("声明支持组合失败时未正确阻断发布")
    }

    print("PASS 全功能兼容测试：六维四层兼容矩阵、缺环境/失败防自动降通过门禁及七项专项复查均验证通过")
}
