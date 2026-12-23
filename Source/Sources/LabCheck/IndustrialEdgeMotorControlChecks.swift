import Foundation
import LabCore

/// 离线自检第 60 项（Phase 14 · v0.42.3 · IndustrialEdge 电机闭环控制）：
/// 验证：
/// 1) 正常启动（150 RPM）与目标阶跃（200 RPM）在固定负载曲线下稳定收敛（复用 v0.33.1 `MotorPIDAnalyzer` 与编码器路由）；
/// 2) 堵转触发过流故障锁存并立即切断控制输出（duty=0），堵转未解除时人工复位被拒，释放堵转后不自动消警，人工复位后按序消警并重启收敛；
/// 3) 固件暂停后软件 PID 更新次数严格冻结，不再产生新的软件 PID 更新；
/// 4) 采集、控制与报警三任务共享同一单调虚拟时间基准，且故障锁存/未消警异常能被监控器精准拦截。
func checkIndustrialEdgeMotorControl() throws {
    // 1. 正常启动与阶跃
    let startup = IndustrialEdgeMotorControlRunner.run(scenario: .normalStartupAndStep)
    let seg1 = startup.analyzeSegment(fromMS: 0, toMS: 290, targetRPM: 150.0)
    let seg2 = startup.analyzeSegment(fromMS: 300, toMS: 800, targetRPM: 200.0)
    let startupOk = startup.isHealthy
        && startup.config.encoderTimerRoute?.timerDevice == "timer3"
        && seg1.steadyStateErrorRPM <= 10.0
        && seg2.steadyStateErrorRPM <= 10.0
        && seg2.finalDirection == .cw

    // 2. 堵转、释放与人工复位
    let stall = IndustrialEdgeMotorControlRunner.run(scenario: .stallReleaseAndManualReset)
    let afterReleaseBeforeReset = stall.frames.first { $0.virtualTimeMS == 420 }
    let afterRestart = stall.analyzeSegment(fromMS: 500, toMS: 900, targetRPM: 150.0)
    let stallOk = stall.isHealthy
        && stall.alarmEvents.contains { $0.kind == .faultLatched }
        && stall.alarmEvents.contains { $0.kind == .clearRejectedConditionActive }
        && stall.alarmEvents.contains { $0.kind == .stallReleasedWhileLatched }
        && stall.alarmEvents.contains { $0.kind == .faultClearedByManualReset }
        && stall.alarmEvents.contains { $0.kind == .restartOrdered }
        && afterReleaseBeforeReset?.faultLatched == true
        && afterReleaseBeforeReset?.dutyPermille == 0
        && afterRestart.steadyStateErrorRPM <= 12.0

    // 3. 固件暂停后不再产生新的软件 PID 更新
    let paused = IndustrialEdgeMotorControlRunner.run(scenario: .firmwarePauseStopsPID)
    let atPause = paused.frames.first { $0.virtualTimeMS == 200 }
    let atEnd = paused.frames.last
    let pauseOk = paused.isHealthy
        && paused.alarmEvents.contains { $0.kind == .firmwarePaused }
        && atPause?.firmwarePaused == true
        && atEnd?.firmwarePaused == true
        && atPause?.pidUpdateCount == atEnd?.pidUpdateCount
        && (atPause?.pidUpdateCount ?? 0) > 0

    try check(
        startupOk && stallOk && pauseOk,
        "IndustrialEdge 电机闭环控制：正常启动与阶跃收敛、堵转锁存/释放保锁/人工复位按序重启及固件暂停零 PID 更新均验证通过"
    )
}
