import XCTest
@testable import LabCore

final class IndustrialEdgeRTOSTests: XCTestCase {
    func testNominalLoadMeetsAllDeadlinesAndZeroBacklog() {
        let report = IndustrialEdgeRTOSScenarioRunner.run(scenario: .nominal, durationMS: 200)
        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.criticalTasksHealthy)
        XCTAssertTrue(report.diagnostics.isEmpty)
        XCTAssertEqual(report.taskStatuses.count, 5)
        XCTAssertTrue(report.taskStatuses.allSatisfy { $0.runCount > 0 && !$0.neverRan && !$0.timedOut })
        XCTAssertTrue(report.queueStatuses.allSatisfy { !$0.isBacklogged && $0.droppedCount == 0 })
    }

    func testFrozenConsumerCreatesBacklogWithoutBlockingCriticalTasks() {
        let report = IndustrialEdgeRTOSScenarioRunner.run(
            scenario: .frozenConsumer(taskID: "task-storage", queueID: "q-storage"),
            durationMS: 240
        )
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.diagnostics.contains { $0.kind == .queueBacklog && $0.targetID == "q-storage" })
        XCTAssertTrue(report.diagnostics.contains { $0.kind == .taskNeverRan && $0.targetID == "task-storage" })

        let control = report.taskStatuses.first { $0.id == "task-control" }!
        let acquire = report.taskStatuses.first { $0.id == "task-acquire" }!
        XCTAssertGreaterThan(control.runCount, 0)
        XCTAssertGreaterThan(acquire.runCount, 0)
        XCTAssertEqual(control.deadlineMissCount, 0)
        XCTAssertEqual(acquire.deadlineMissCount, 0)
        XCTAssertFalse(control.timedOut)
        XCTAssertFalse(acquire.timedOut)
    }

    func testTaskTimeoutDetectedWhileOtherTasksRemainHealthy() {
        let report = IndustrialEdgeRTOSScenarioRunner.run(
            scenario: .taskTimeout(taskID: "task-comm", stallAfterMS: 60),
            durationMS: 240
        )
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.criticalTasksHealthy)
        XCTAssertTrue(report.diagnostics.contains { $0.kind == .taskTimeout && $0.targetID == "task-comm" })
    }

    func testTaskExistsButNeverRunsFailsValidation() {
        let spec = IndustrialEdgeTaskSpec(
            id: "idle-ghost",
            name: "Task_Ghost",
            role: .monitor,
            priority: 1,
            stackWords: 256,
            periodMS: 20,
            deadlineMS: 15,
            maxAllowedSilenceMS: 50
        )
        let events = [IndustrialEdgeTaskEvent(timeMS: 0, taskID: "idle-ghost", kind: .created)]
        let report = IndustrialEdgeRTOSMonitor.evaluate(
            scenarioName: "未运行任务拦截",
            tasks: [spec],
            queues: [],
            events: events,
            windowEndMS: 100
        )
        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.diagnostics.contains { $0.kind == .taskNeverRan && $0.targetID == "idle-ghost" })
    }
}
