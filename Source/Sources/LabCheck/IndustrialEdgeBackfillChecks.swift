import Foundation
import LabCore

/// 离线自检第 64 项（Phase 14 · v0.43.1 · IndustrialEdge 断网、重连和掉电补传）：
/// 严格按 `next.md` T0–T4 固定输入与每步介质快照、固件日志、接收端账本验收：
/// - T0：在线产生 A 并确认 -> A 已处理，待发为空；
/// - T1：断网依次产生 B、C、D -> 三条落盘，接收端仍仅含 A；
/// - T2：关闭会话重装同一介质（含重复重启验证）-> 待发恢复为 B、C、D，序号未复用（nextSeq=5）；
/// - T3：重连发 B 丢失确认后再次重启 -> 接收端已有 B，待发仍保留 B、C、D；
/// - T4：重连补传并产生 E -> B 重发去重仅接受一次，A–E 全部对账，待发归零。
func checkIndustrialEdgeBackfill() throws {
    let report = IndustrialEdgeBackfillScenarioRunner.runCanonicalT0ToT4()

    let t0 = report.step("T0")
    let t0Ok = t0?.receiverLedgerSnapshot.acceptedOrder == ["A"]
        && t0?.pendingLabels.isEmpty == true
        && t0?.mediaSnapshot.committedAckSequence == 1

    let t1 = report.step("T1")
    let t1Ok = t1?.mediaSnapshot.records.count == 4
        && t1?.pendingLabels == ["B", "C", "D"]
        && t1?.receiverLedgerSnapshot.acceptedOrder == ["A"]

    let t2 = report.step("T2")
    let t2Ok = t2?.bootGeneration == 2
        && t2?.pendingLabels == ["B", "C", "D"]
        && t2?.nextSequence == 5
        && report.repeatedRestartIdempotent

    let t3 = report.step("T3")
    let t3Ok = t3?.bootGeneration == 3
        && t3?.receiverLedgerSnapshot.acceptedOrder == ["A", "B"]
        && t3?.pendingLabels == ["B", "C", "D"]
        && t3?.mediaSnapshot.committedAckSequence == 1

    let t4 = report.step("T4")
    let t4Ok = t4?.receiverLedgerSnapshot.acceptedOrder == ["A", "B", "C", "D", "E"]
        && t4?.receiverLedgerSnapshot.rawDeliveryCount(forLabel: "B") == 2
        && t4?.pendingLabels.isEmpty == true
        && t4?.mediaSnapshot.committedAckSequence == 5
        && report.isFullyVerified

    try check(
        t0Ok && t1Ok && t2Ok && t3Ok && t4Ok,
        "IndustrialEdge 断网重连与掉电补传：持久队列 T0–T4 固定用例、重复重启恢复不复用序号、丢失确认重传去重及 A–E 全量对账均验证通过"
    )
}
