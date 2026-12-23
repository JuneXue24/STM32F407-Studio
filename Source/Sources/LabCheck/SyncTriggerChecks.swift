import Foundation
import LabCore

/// 离线自检第 54 项（v0.41.1 · 多仪器同步触发）：
/// 验证基于 v0.39 统一时间的同步触发协调器、电机堵转（电流变化→控制动作→CAN报警）多视图相对顺序、
/// 主触发事件 ID 与各路采样偏移持久化、未触发超时/重复触发/手动取消恢复，以及跨采样源对齐误差预算守卫。
func checkSyncTrigger() throws {
    // 1. 电机堵转端到端验收：电流变化 < 控制动作 < CAN 报警，全视图共享同一冻结时间窗
    let stall = try SyncMotorStallScenario.run()
    let cap = stall.capture
    let stallOrderOk = cap.masterTriggerEventID == stall.stallCurrentEventID
        && (cap.windowEndNS - cap.windowStartNS) == 10_000_000
        && cap.channels.count == 5
        && cap.channels.allSatisfy { $0.windowStartNS == cap.windowStartNS && $0.windowEndNS == cap.windowEndNS }
        && cap.channelOffsets[SyncMotorStallScenario.scopeCurrentSourceID] == 12_000
        && cap.channelOffsets[SyncMotorStallScenario.logicControlSourceID] == -4_000
        && cap.channelOffsets[SyncMotorStallScenario.canAlarmSourceID] == 18_000
        && stall.relativeOrderValid
        && stall.decodedCANAlarm.identifier == 0x180
        && stall.decodedCANAlarm.verification.crc.isVerified
        && stall.allAlignmentWithinBudget

    // 2. 未触发超时 -> 恢复重新武装 -> 成功触发
    let timeoutCfg = SyncTriggerConfiguration(
        source: .analogThreshold(sourceID: "scope.i", instrument: .oscilloscope),
        condition: .risingThreshold(1_500),
        windowDurationNS: 2_000_000,
        preTriggerNS: 500_000,
        endPolicy: .freezeSingle,
        timeoutNS: 4_000_000
    )
    let timeoutCoord = SyncCaptureCoordinator(configuration: timeoutCfg)
    timeoutCoord.registerSource(sourceID: "scope.i", instrument: .oscilloscope, label: "I", resolutionNS: 1_000)
    try timeoutCoord.arm(atVirtualTimeNS: 0)
    timeoutCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 1_000_000, value: 300, unit: "mA")
    _ = timeoutCoord.advanceTime(toVirtualTimeNS: 4_100_000)
    let timedOutOk = timeoutCoord.state == .timedOut && timeoutCoord.timeoutCount == 1
    try timeoutCoord.arm(atVirtualTimeNS: 5_000_000)
    timeoutCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 5_200_000, value: 400, unit: "mA")
    let recoveredTrig = timeoutCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 5_500_000, value: 1_700, unit: "mA")
    let recoveredCap = timeoutCoord.advanceTime(toVirtualTimeNS: 7_100_000)
    let timeoutRecoverOk = timedOutOk && recoveredCap?.masterTriggerEventID == recoveredTrig.id && timeoutCoord.state == .frozen

    // 3. 自动重装重复触发（含 holdoff 抑止）与手动取消恢复
    let repeatCfg = SyncTriggerConfiguration(
        source: .analogThreshold(sourceID: "scope.i", instrument: .oscilloscope),
        condition: .risingThreshold(1_000),
        windowDurationNS: 1_000_000,
        preTriggerNS: 200_000,
        endPolicy: .rearmAuto,
        holdoffNS: 1_500_000
    )
    let repeatCoord = SyncCaptureCoordinator(configuration: repeatCfg)
    repeatCoord.registerSource(sourceID: "scope.i", instrument: .oscilloscope, label: "I", resolutionNS: 1_000)
    try repeatCoord.arm(atVirtualTimeNS: 0)
    repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 400_000, value: 200, unit: "mA")
    let r1 = repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 1_000_000, value: 1_300, unit: "mA")
    let c1 = repeatCoord.advanceTime(toVirtualTimeNS: 1_900_000)
    let firstRearmOk = c1?.masterTriggerEventID == r1.id && repeatCoord.state == .armed

    // holdoff 内触发应被抑止
    repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_000_000, value: 250, unit: "mA")
    repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_200_000, value: 1_500, unit: "mA")
    let holdoffOk = repeatCoord.state == .armed

    // 超过 holdoff 后第二次触发成功
    repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_600_000, value: 250, unit: "mA")
    let r2 = repeatCoord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 3_000_000, value: 1_550, unit: "mA")
    let c2 = repeatCoord.advanceTime(toVirtualTimeNS: 3_900_000)
    let secondRearmOk = c2?.masterTriggerEventID == r2.id && repeatCoord.frozenHistory.count == 2

    // 手动取消并恢复
    repeatCoord.cancel()
    let cancelOk = repeatCoord.state == .cancelled && repeatCoord.cancelledCount == 1
    try repeatCoord.arm(atVirtualTimeNS: 4_500_000)
    let cancelRecoverOk = cancelOk && repeatCoord.state == .armed && repeatCoord.frozenHistory.count == 2

    // 4. TraceFrame 同窗裁剪一致性（锚定冻结窗起止时刻）
    let beforeWin = Int64(cap.windowStartNS) - 1_000_000
    let insideWin = Int64(cap.masterTriggerTimeNS)
    let afterWin = Int64(cap.windowEndNS) + 1_000_000
    let dummyFrame = TraceFrame(
        state: .complete, start: max(0, beforeWin - 1_000_000), end: afterWin + 1_000_000, trigger: nil,
        overwritten: 0, availableFrom: 0, omitted: 0,
        initial: Array(repeating: 0, count: 262),
        events: [
            TraceEvent(time: beforeWin, source: 0, value: 1),
            TraceEvent(time: insideWin, source: 0, value: 0),
            TraceEvent(time: afterWin, source: 0, value: 1)
        ]
    )
    let sliced = cap.sliceTraceFrame(dummyFrame)
    let sliceOk = sliced.start == Int64(cap.windowStartNS)
        && sliced.end == Int64(cap.windowEndNS)
        && sliced.trigger == Int64(cap.masterTriggerTimeNS)
        && sliced.initial[0] == 1
        && sliced.events.count == 1
        && sliced.events[0].time == insideWin

    try check(
        stallOrderOk && timeoutRecoverOk && firstRearmOk && holdoffOk && secondRearmOk && cancelRecoverOk && sliceOk,
        "多仪器同步触发：电机堵转电流/控制/CAN 相对顺序、主触发 ID 与各路偏移、超时/重复/取消恢复、同窗裁剪及分辨率预算守卫"
    )
}
