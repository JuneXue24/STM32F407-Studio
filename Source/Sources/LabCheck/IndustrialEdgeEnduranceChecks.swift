import Foundation
import LabCore

/// 离线自检第 66 项（Phase 14 · v0.43.3 · IndustrialEdge 长稳测试 · Phase 14 收官）：
/// 验证：
/// 1) 30 分钟短测基线运行并冻结内存、句柄、队列深度与控制时延阈值；
/// 2) 8 小时与 24 小时虚拟耐久测试以及宿主窗口稳定性测试在固定随机种子下分段轮转日志，满足无崩溃、无无法解释缺口、无非预期复位，并记录虚拟时长、墙钟耗时与加速比；
/// 3) 同种子两次运行产生逐项一致的确定性采样结果；
/// 4) 注入异常失败时生成完整复现包（保留输入种子、首个差异、前后事件与固件 SHA-256 摘要）。
func checkIndustrialEdgeEndurance() throws {
    let smoke = IndustrialEdgeEnduranceRunner.run(tier: .smoke30Min)
    let frozen = IndustrialEdgeEnduranceThresholds.freeze(from: smoke)

    let h8 = IndustrialEdgeEnduranceRunner.run(tier: .endurance8Hour, thresholds: frozen)
    let h24 = IndustrialEdgeEnduranceRunner.run(tier: .endurance24Hour, thresholds: frozen)
    let h24Repeat = IndustrialEdgeEnduranceRunner.run(tier: .endurance24Hour, thresholds: frozen)
    let hostWindow = IndustrialEdgeEnduranceRunner.run(tier: .hostWindowStability)

    let nominalOk = smoke.passed
        && h8.passed
        && h24.passed
        && hostWindow.passed
        && h8.virtualDurationSeconds == 28_800
        && h24.virtualDurationSeconds == 86_400
        && h24.speedupRatio > 1.0
        && h24.logSegments.count == 9 // 144 / 16
        && h24.totalDisconnectRecoveries == 7
        && h24.checkpoints == h24Repeat.checkpoints

    let leakFail = IndustrialEdgeEnduranceRunner.run(
        tier: .endurance8Hour,
        thresholds: frozen,
        injectedAnomaly: .memoryLeak(atCheckpoint: 10)
    )
    let bundle = leakFail.failureBundle
    let failureBundleOk = !leakFail.passed
        && bundle?.seed == IndustrialEdgeEnduranceRunner.defaultSeed
        && bundle?.firmwareSHA256 == IndustrialEdgeEnduranceRunner.defaultFirmwareSHA256
        && bundle?.firstDivergenceCheckpoint == 10
        && !(bundle?.precedingEvents.isEmpty ?? true)
        && !(bundle?.followingEvents.isEmpty ?? true)

    try check(
        nominalOk && failureBundleOk,
        "IndustrialEdge 长稳测试：30m 基线冻结阈值、8h/24h 虚拟耐久与宿主窗口稳定性、日志分段轮转、加速比统计及失败复现包均验证通过"
    )
}
