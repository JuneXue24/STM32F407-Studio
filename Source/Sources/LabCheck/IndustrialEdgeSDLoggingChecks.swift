import Foundation
import LabCore

/// 离线自检第 61 项（Phase 14 · v0.42.4 · IndustrialEdge SD 卡数据记录）：
/// 验证：
/// 1) 跨扇区（512 B）与跨文件分段写入及重挂载逐条对账，零缺失、零损坏；
/// 2) 缓存已满与容量写满分别独立统计 `bufferFull` / `outOfSpace`，不丢失已确认记录且零阻塞控制任务；
/// 3) 拔卡时未提交尾部按设计丢弃并可解释（`uncommittedTailDiscarded`），离线期间写入失败独立计入 `writeFailure` 且控制任务照常运行，重新挂载后已确认记录 100% 完好且新记录递增启动代次继续落盘。
func checkIndustrialEdgeSDLogging() throws {
    let cross = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .crossSectorAndCrossFile)
    let crossOk = cross.isReconciled
        && cross.producedCount == 10
        && cross.committedCount == 10
        && cross.fileCount >= 3
        && cross.totalSectorsSpanned >= 6
        && cross.lossCounters.total == 0
        && cross.lastCommittedPosition?.sequenceNumber == 10

    let full = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .diskFullAndBackpressure)
    let fullOk = full.isReconciled
        && full.committedCount == 4
        && full.lossCounters.bufferFull == 2
        && full.lossCounters.outOfSpace == 2
        && full.controlTaskTicksCompleted == 8
        && full.controlTaskBlockedCount == 0

    let removal = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .cardRemovalAndRemount)
    let removalOk = removal.isReconciled
        && removal.committedCount == 6 // seq 1..4 + 8..9
        && removal.lossCounters.uncommittedTailDiscarded == 1 // seq 5
        && removal.lossCounters.writeFailure == 2 // seq 6..7
        && removal.lastCommittedPosition?.sequenceNumber == 9
        && removal.lastCommittedPosition?.bootGeneration == 2
        && removal.controlTaskTicksCompleted == 9
        && removal.controlTaskBlockedCount == 0

    try check(
        crossOk && fullOk && removalOk,
        "IndustrialEdge SD 卡数据记录：跨扇区/跨文件分段提交、缓存满与写满独立丢失统计、拔卡重挂载逐条对账及控制任务零阻塞均验证通过"
    )
}
