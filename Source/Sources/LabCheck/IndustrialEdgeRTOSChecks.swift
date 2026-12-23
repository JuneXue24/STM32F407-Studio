import Foundation
import LabCore

/// 离线自检第 58 项（Phase 14 · v0.42.1 · IndustrialEdge FreeRTOS 多任务）：
/// 验证：
/// 1) 稳定负载下采集、控制、存储、通信、监控 5 类任务全部运行、满足周期/截止时间且三队列无积压；
/// 2) 冻结存储消费端后检出 `Q_Storage` 积压与诊断，同时关键任务（`Task_Control`、`Task_Acquire`）未被阻塞链拖住；
/// 3) 通信任务停摆超时后精准上报 `taskTimeout`，关键任务保持健康；
/// 4) 任务已创建但从未运行明确判为失败（`taskNeverRan`）。
func checkIndustrialEdgeRTOS() throws {
    let nominal = IndustrialEdgeRTOSScenarioRunner.run(scenario: .nominal, durationMS: 200)
    let nominalOk = nominal.passed
        && nominal.criticalTasksHealthy
        && nominal.taskStatuses.count == 5
        && nominal.taskStatuses.allSatisfy { $0.runCount > 0 && !$0.neverRan && !$0.timedOut }
        && nominal.queueStatuses.allSatisfy { !$0.isBacklogged && $0.droppedCount == 0 }

    let frozen = IndustrialEdgeRTOSScenarioRunner.run(
        scenario: .frozenConsumer(taskID: "task-storage", queueID: "q-storage"),
        durationMS: 240
    )
    let control = frozen.taskStatuses.first { $0.id == "task-control" }
    let acquire = frozen.taskStatuses.first { $0.id == "task-acquire" }
    let frozenOk = !frozen.passed
        && frozen.diagnostics.contains { $0.kind == .queueBacklog && $0.targetID == "q-storage" }
        && frozen.diagnostics.contains { $0.kind == .taskNeverRan && $0.targetID == "task-storage" }
        && (control?.runCount ?? 0) > 0 && (control?.deadlineMissCount ?? 1) == 0 && control?.timedOut == false
        && (acquire?.runCount ?? 0) > 0 && (acquire?.deadlineMissCount ?? 1) == 0 && acquire?.timedOut == false

    let timedOut = IndustrialEdgeRTOSScenarioRunner.run(
        scenario: .taskTimeout(taskID: "task-comm", stallAfterMS: 60),
        durationMS: 240
    )
    let timeoutOk = !timedOut.passed
        && timedOut.criticalTasksHealthy
        && timedOut.diagnostics.contains { $0.kind == .taskTimeout && $0.targetID == "task-comm" }

    let ghostSpec = IndustrialEdgeTaskSpec(
        id: "ghost",
        name: "Task_Ghost",
        role: .monitor,
        priority: 1,
        stackWords: 256,
        periodMS: 20,
        deadlineMS: 15,
        maxAllowedSilenceMS: 50
    )
    let ghostReport = IndustrialEdgeRTOSMonitor.evaluate(
        scenarioName: "未运行任务拦截",
        tasks: [ghostSpec],
        queues: [],
        events: [IndustrialEdgeTaskEvent(timeMS: 0, taskID: "ghost", kind: .created)],
        windowEndMS: 100
    )
    let neverRanOk = !ghostReport.passed
        && ghostReport.diagnostics.contains { $0.kind == .taskNeverRan && $0.targetID == "ghost" }

    try check(
        nominalOk && frozenOk && timeoutOk && neverRanOk,
        "IndustrialEdge FreeRTOS 多任务：稳定负载全达标、冻结慢消费者积压诊断且关键任务无阻塞、任务超时检出及未运行任务拒收"
    )
}
