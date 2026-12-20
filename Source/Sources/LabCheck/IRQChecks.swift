import Foundation
import LabCore

func checkIRQ(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.recordIRQ(true)
    try session.advance(milliseconds: 2)
    let trace = try session.irqTimeline()
    let first = Array(trace.executionEvents.prefix(4))
    print("IRQ trace", first)
    try check(trace.recording && first.map(\.vector) == [22,23,23,22], "EXTI1 抢占 EXTI0 后依次退出")
    try check(first.map(\.depth) == [1,2,2,1] && first.map { $0.duration == nil } == [true,true,false,false],
              "中断进入与返回层级配对")
    try check(first[3].duration == first[3].time - first[0].time && first[3].time > first[0].time,
              "外层中断的虚拟耗时包含抢占时间")
    try session.recordIRQ(false)
    try session.advance(milliseconds: 2)
    let stopped = try session.irqTimeline()
    try check(!stopped.recording && stopped.events.count == trace.events.count, "停止后保留中断事件")
    try session.recordIRQ(true)
    try check(try session.irqTimeline().events.isEmpty, "重新记录清空时间轴")
}

/// v0.23.2 NVIC 优先级分组、嵌套抢占、同级不抢占、屏蔽解除与丢事件防误判验收。
func checkNVICNesting(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.recordIRQ(true)
    try session.advance(milliseconds: 5)

    let trace = try session.irqTimeline()
    let fwLog = try session.readIRQFirmwareRingLog()
    let nvic = try session.nvicContext()
    let cross = IRQNestingAnalyzer.crossCheck(firmwareLog: fwLog, timeline: trace)

    // 场景 1: 低优先级 IRQ6 (vec 22, preempt=2) 执行期间到达高优先级 IRQ7 (vec 23, preempt=1) -> 完整嵌套
    let s1Firmware = fwLog.entries.filter { $0.scenario == 1 }.map { ($0.vector, $0.kind) }
    let s1MatchesFirmware = s1Firmware.count == 4
        && s1Firmware[0] == (22, .enter)
        && s1Firmware[1] == (23, .enter)
        && s1Firmware[2] == (23, .exit)
        && s1Firmware[3] == (22, .exit)
    let s1Observer = IRQNestingAnalyzer.verifyPreemption(in: trace, outerVector: 22, innerVector: 23)
    try checkCase(
        "nvic.nesting.preemption_order",
        source: .firmware,
        (fwLog.statusFlags & 0x01) != 0 && s1MatchesFirmware && s1Observer,
        "场景1：低优先级 IRQ6 中到达高优先级 IRQ7，SRAM 环形表与观察器均确认 [22进,23进,23出,22出] 完整嵌套"
    )

    // 场景 2: 相同抢占级 IRQ8 (vec 24, preempt=2, sub=1) 中到达 IRQ9 (vec 25, preempt=2, sub=0) -> 同级不抢占
    let s2Firmware = fwLog.entries.filter { $0.scenario == 2 }.map { ($0.vector, $0.kind) }
    let s2MatchesFirmware = s2Firmware.count == 4
        && s2Firmware[0] == (24, .enter)
        && s2Firmware[1] == (24, .exit)
        && s2Firmware[2] == (25, .enter)
        && s2Firmware[3] == (25, .exit)
    let s2Observer = IRQNestingAnalyzer.verifySameGroupNonPreemption(in: trace, firstVector: 24, secondVector: 25)
    try checkCase(
        "nvic.nesting.same_group_no_preempt",
        source: .firmware,
        (fwLog.statusFlags & 0x02) != 0 && s2MatchesFirmware && s2Observer,
        "场景2：同抢占级 IRQ8/IRQ9 先后到达且后者子优先级更高，SRAM 与观察器均确认顺序执行无抢占"
    )

    // 场景 3: PRIMASK=1 屏蔽期挂起 IRQ10 (vec 26)，屏蔽期不进入，解除后立即进入并退出
    let s3Firmware = fwLog.entries.filter { $0.scenario == 3 }.map { ($0.vector, $0.kind) }
    let s3MatchesFirmware = s3Firmware.count == 3
        && s3Firmware[0] == (26, .pending)
        && s3Firmware[1] == (26, .enter)
        && s3Firmware[2] == (26, .exit)
    let s3Observer = IRQNestingAnalyzer.verifyMaskedPendingThenHandled(in: trace, vector: 26)
    try checkCase(
        "nvic.nesting.mask_pending_unmask",
        source: .firmware,
        (fwLog.statusFlags & 0x0001_0004) == 0x0001_0004
            && s3MatchesFirmware && s3Observer
            && nvic.grouping.prigroup == 5 && trace.priorityGrouping?.prigroup == 5,
        "场景3：PRIMASK 屏蔽期间挂起 IRQ10 不响应，解除屏蔽后立即处理，PRIGROUP=5 分组与上下文状态一致"
    )

    // 固件 SRAM 带序号环形表与观察器 IRQTimeline 逐条对照
    try checkCase(
        "nvic.nesting.sram_timeline_crosscheck",
        source: .mixed,
        cross.canInferCompleteNesting && cross.matchedExecutionEvents == 10 && !trace.hasDroppedEvents,
        "对照校验：SRAM 环形表 (\(fwLog.writeCount) 条，零跳号) 与观察器时间轴 (10 条进/出边界，零丢事件) 完全一致"
    )

    // 丢事件防误判：模拟 dropped > 0 时必须拒绝推断完整嵌套
    let droppedTimeline = IRQTimeline(
        recording: true,
        dropped: 3,
        events: trace.events,
        priorityGrouping: trace.priorityGrouping,
        masks: trace.masks,
        activeVector: trace.activeVector,
        pendingVector: trace.pendingVector
    )
    let droppedReport = IRQNestingAnalyzer.analyze(timeline: droppedTimeline)
    let droppedCross = IRQNestingAnalyzer.crossCheck(firmwareLog: fwLog, timeline: droppedTimeline)
    try checkCase(
        "nvic.nesting.dropped_refuses_inference",
        source: .derived,
        droppedReport.evidenceStatus == .incompleteDueToDrops(dropped: 3)
            && !droppedReport.canInferCompleteNesting
            && droppedReport.nestedPairs.isEmpty
            && !droppedCross.canInferCompleteNesting
            && !IRQNestingAnalyzer.verifyPreemption(in: droppedTimeline, outerVector: 22, innerVector: 23),
        "防误判守卫：观察器丢事件 (dropped=3) 时明确拒绝推断完整嵌套"
    )
}
