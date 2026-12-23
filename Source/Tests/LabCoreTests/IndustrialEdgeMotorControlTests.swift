import XCTest
@testable import LabCore

final class IndustrialEdgeMotorControlTests: XCTestCase {
    func testNormalStartupAndStepUnderFixedLoadCurve() {
        let report = IndustrialEdgeMotorControlRunner.run(scenario: .normalStartupAndStep)
        XCTAssertTrue(report.isHealthy, "标称启动与阶跃不应出现诊断异常: \(report.diagnostics)")
        XCTAssertEqual(report.config.encoderTimerRoute?.timerDevice, "timer3")

        let seg1 = report.analyzeSegment(fromMS: 0, toMS: 290, targetRPM: 150.0)
        let seg2 = report.analyzeSegment(fromMS: 300, toMS: 800, targetRPM: 200.0)
        XCTAssertLessThanOrEqual(seg1.steadyStateErrorRPM, 10.0)
        XCTAssertLessThanOrEqual(seg2.steadyStateErrorRPM, 10.0)
        XCTAssertEqual(seg2.finalDirection, .cw)
    }

    func testStallLatchReleaseAndManualResetRestartOrder() {
        let report = IndustrialEdgeMotorControlRunner.run(scenario: .stallReleaseAndManualReset)
        XCTAssertTrue(report.isHealthy, "堵转与人工复位流程不应违规: \(report.diagnostics)")

        let kinds = report.alarmEvents.map(\.kind)
        XCTAssertTrue(kinds.contains(.faultLatched))
        XCTAssertTrue(kinds.contains(.clearRejectedConditionActive))
        XCTAssertTrue(kinds.contains(.stallReleasedWhileLatched))
        XCTAssertTrue(kinds.contains(.faultClearedByManualReset))
        XCTAssertTrue(kinds.contains(.restartOrdered))

        // 释放堵转后未人工复位前仍处于锁存且输出为 0
        let holding = report.frames.first { $0.virtualTimeMS == 420 }
        XCTAssertEqual(holding?.faultLatched, true)
        XCTAssertEqual(holding?.dutyPermille, 0)

        // 人工复位重启后恢复跟踪 150 RPM
        let recovery = report.analyzeSegment(fromMS: 500, toMS: 900, targetRPM: 150.0)
        XCTAssertLessThanOrEqual(recovery.steadyStateErrorRPM, 12.0)
    }

    func testFirmwarePauseStopsSoftwarePIDUpdates() {
        let report = IndustrialEdgeMotorControlRunner.run(scenario: .firmwarePauseStopsPID)
        XCTAssertTrue(report.isHealthy)

        guard let atPause = report.frames.first(where: { $0.virtualTimeMS == 200 }),
              let atEnd = report.frames.last else {
            return XCTFail("缺少暂停帧或尾帧")
        }
        XCTAssertTrue(atPause.firmwarePaused)
        XCTAssertTrue(atEnd.firmwarePaused)
        XCTAssertGreaterThan(atPause.pidUpdateCount, 0)
        XCTAssertEqual(atPause.pidUpdateCount, atEnd.pidUpdateCount)
    }
}
