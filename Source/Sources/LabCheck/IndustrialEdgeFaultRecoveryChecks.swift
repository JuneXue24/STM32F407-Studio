import Foundation
import LabCore

/// 离线自检第 65 项（Phase 14 · v0.43.2 · IndustrialEdge 故障注入与自动恢复）：
/// 验证：
/// 1) 完整复用 `IndustrialTrial.swift` 六类故障（机械偏心、电机堵转、MQTT 异常断线、PLC 忙、PLC 丢包、PLC 响应协议 ID 错误）；
/// 2) 每种故障从独立临时机架开始，经历基线、注入、检测、处置、撤销和恢复六步，并核对告警、重试间隔、控制状态与数据完整性；
/// 3) 需要人工复位的锁存故障（电机堵转）在撤销注入时绝不自动清除，须人工复位后恢复；
/// 4) 支持可保存（JSON Codable）的方案持久化与指定顺序叠加两种故障。
func checkIndustrialEdgeFaultRecovery() throws {
    // 1. 六类单故障逐一在独立临时机架执行六步验证
    var rackIDs = Set<UUID>()
    var allSixPassed = true
    var stallLatchHeld = false
    for fault in IndustrialEdgeFaultKind.allCases {
        let plan = IndustrialEdgeFaultRecoveryPlan.single(fault)
        let report = IndustrialEdgeFaultRecoveryRunner.run(plan: plan)
        rackIDs.insert(report.rackID)
        if !report.allPassed || report.traces.count != 1 || report.traces[0].phases.count != 6 {
            allSixPassed = false
        }
        if fault == .stall {
            let withdrawn = report.traces[0].phases.first { $0.phase == .withdrawn }
            stallLatchHeld = report.traces[0].latchedHeldOnWithdraw
                && withdrawn?.faultLatched == true
                && withdrawn?.controlState == .faultLatched
        }
    }
    let isolatedRacksOk = rackIDs.count == IndustrialEdgeFaultKind.allCases.count

    // 2. 可保存 JSON 往返与按序叠加两种故障（电机堵转 + MQTT 异常断线）
    let pairPlan = IndustrialEdgeFaultRecoveryPlan.orderedPair(first: .stall, second: .mqttOffline)
    let encoded = try JSONEncoder().encode(pairPlan)
    let decoded = try JSONDecoder().decode(IndustrialEdgeFaultRecoveryPlan.self, from: encoded)
    let pairReport = IndustrialEdgeFaultRecoveryRunner.run(plan: decoded)
    let pairOk = (decoded == pairPlan)
        && pairReport.allPassed
        && pairReport.traces.map(\.fault) == [.stall, .mqttOffline]
        && pairReport.traces.allSatisfy { $0.phases.count == 6 }

    try check(
        allSixPassed && isolatedRacksOk && stallLatchHeld && pairOk,
        "IndustrialEdge 故障注入与自动恢复：六类故障独立临时机架六步验收、堵转锁存撤销不自清、可保存方案与双故障按序叠加均验证通过"
    )
}
