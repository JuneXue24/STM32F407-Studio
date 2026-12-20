import Foundation
import LabCore

/// v0.24.2 互补输出与死区（TIM1 / TIM8）验收：
/// 1. TIM1 零死区（DTG=0x00）互补输出无重叠；
/// 2. TIM1 四段死区编码边界（0x00 / 0x7F / 0x80 / 0xBF / 0xC0 / 0xDF / 0xE0 / 0xFF）配置与实测核对；
/// 3. 运行中触发刹车：立即清 MOE、置位 BIF、取消尚未生效的死区排队边沿、刹车期间拒绝强开 MOE；
/// 4. 撤除刹车后恢复重新使能（软件重开 MOE 与 AOE 自动恢复）；
/// 5. TIM8 互补极性（CC1NP=1 低有效）按有效极性判别无直通重叠，并核对同态有效时重叠检出；
/// 6. 死区模型、波形分析器与数字波形仿真边界声明校验。
func checkTimerDeadTimeBreak(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.dynamicClockTree = true
    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }

    func sendCommand(_ cmd: UInt32, arg: UInt32) throws {
        try session.writeRAMWord(0x2000_0004, value: arg)
        try session.writeRAMWord(0x2000_0000, value: cmd)
        try session.advance(milliseconds: 1)
    }

    // 1. 初始阶段：TIM1 零死区 (DTG=0x00) 互补输出
    try session.advance(milliseconds: 2)
    let tim1Zero = try session.timerBreakDeadTimeSnapshot(1)
    try checkCase(
        "timer.tim1.zero_deadtime",
        source: .firmware,
        tim1Zero.moe && tim1Zero.dtg == 0x00 && tim1Zero.deadTimeNS == 0
            && tim1Zero.overlapCount == 0
            && tim1Zero.channels[0].ccxe && tim1Zero.channels[0].ccxne
            && !(tim1Zero.channels[0].mainActive && tim1Zero.channels[0].compActive),
        "TIM1 零死区（DTG=0x00）：MOE=1，主/互补输出交替切换无有效极性重叠（overlap=\(tim1Zero.overlapCount)）"
    )

    // 2. 四段死区编码边界校验（16 MHz, CKD=0）
    let boundaryDTGs: [(UInt8, UInt64)] = [
        (0x7F, 127),   // 段0 上界: 7937.5 ns
        (0x80, 128),   // 段1 下界: 8000 ns
        (0xBF, 254),   // 段1 上界: 15875 ns
        (0xC0, 256),   // 段2 下界: 16000 ns
        (0xDF, 504),   // 段2 上界: 31500 ns
        (0xE0, 512),   // 段3 下界: 32000 ns
        (0xFF, 1008)   // 段3 上界: 63000 ns -> 超过 50 us 半周期，先测 0xE8 (40*16=640 ticks = 40 us) 做实测
    ]
    var allSegmentsMatched = true
    for (dtg, expectedTicks) in boundaryDTGs {
        try sendCommand(1, arg: 0xB000 | UInt32(dtg))
        let snap = try session.timerBreakDeadTimeSnapshot(1)
        let expectedNS = Int64((TimerDeadTimeModel.deadTimeNS(timerClockHz: 16_000_000, dtg: dtg, ckd: 0)).rounded())
        if snap.dtg != dtg || abs(snap.deadTimeNS - expectedNS) > 2 || TimerDeadTimeModel.coreTicks(dtg: dtg, ckd: 0) != expectedTicks {
            allSegmentsMatched = false
            break
        }
    }
    // 选一个明显小于 50 µs 半周期的段 2 编码 DTG=0xC4 ((32+4)*8=288 ticks = 18000 ns) 核对实测死区
    try sendCommand(1, arg: 0xB0C4)
    try session.advance(milliseconds: 2)
    let tim1Seg2 = try session.timerBreakDeadTimeSnapshot(1)
    let expectedSeg2NS = Int64(TimerDeadTimeModel.deadTimeNS(timerClockHz: 16_000_000, dtg: 0xC4, ckd: 0).rounded())
    let measuredSeg2 = tim1Seg2.lastMeasuredDeadTimeNS ?? -1
    try checkCase(
        "timer.tim1.dtg_segment_boundaries",
        source: .firmware,
        allSegmentsMatched
            && abs(measuredSeg2 - expectedSeg2NS) <= 100
            && tim1Seg2.overlapCount == 0,
        "TIM1 四段 DTG 边界 (0x7F/0x80/0xBF/0xC0/0xDF/0xE0/0xFF) 全匹配；DTG=0xC4 理论 \(expectedSeg2NS) ns，实测 \(measuredSeg2) ns，无重叠"
    )

    // 3. 运行中刹车并取消尚未生效的死区排队边沿
    // 使用较长死区 DTG=0xE8 (40*16=640 ticks = 40 µs < 50 µs 半周期)，在死区窗口内注入刹车
    try sendCommand(1, arg: 0xB0E8)
    var brokeWithPending = false
    for _ in 0..<20 {
        try session.advance(microseconds: 15)
        let probe = try session.timerBreakDeadTimeSnapshot(1)
        if probe.pendingCount > 0 {
            try session.injectTimerBreak(1, active: true)
            brokeWithPending = true
            break
        }
    }
    if !brokeWithPending {
        try session.injectTimerBreak(1, active: true)
    }
    // 刹车有效期间尝试写 MOE=1 应被硬件拒绝
    try sendCommand(1, arg: 0xB0E8)
    let tim1Broken = try session.timerBreakDeadTimeSnapshot(1)
    try checkCase(
        "timer.tim1.break_cancels_pending_edge",
        source: .firmware,
        tim1Broken.breakActive
            && !tim1Broken.moe
            && tim1Broken.bif
            && tim1Broken.breakEvents >= 1
            && tim1Broken.pendingCount == 0
            && tim1Broken.cancelledEdges >= 1
            && !tim1Broken.channels[0].mainActive && !tim1Broken.channels[0].compActive,
        "TIM1 运行中刹车：MOE 立即清零且刹车期间拒绝重开，BIF=1，取消待生效边沿 \(tim1Broken.cancelledEdges) 次"
    )

    // 4. 撤除刹车并重新使能 MOE，确认恢复无重叠输出
    try session.injectTimerBreak(1, active: false)
    try sendCommand(2, arg: 0xB040) // 清除 BIF 并恢复 MOE=1, DTG=0x40 (4000 ns)
    try session.advance(milliseconds: 2)
    let tim1Recovered = try session.timerBreakDeadTimeSnapshot(1)
    try checkCase(
        "timer.tim1.break_recovery_reenable",
        source: .firmware,
        !tim1Recovered.breakActive
            && tim1Recovered.moe
            && !tim1Recovered.bif
            && tim1Recovered.overlapCount == 0
            && abs((tim1Recovered.lastMeasuredDeadTimeNS ?? -1) - 4000) <= 100,
        "TIM1 撤除刹车并重新使能 MOE：恢复正常互补输出，实测死区 \(tim1Recovered.lastMeasuredDeadTimeNS ?? -1) ns，无重叠"
    )

    // 5. TIM8 互补极性（CC1P=0 高有效, CC1NP=1 低有效）有效极性无重叠校验
    let tim8Snap = try session.timerBreakDeadTimeSnapshot(8)
    let tim8Ch1 = tim8Snap.channels[0]
    try checkCase(
        "timer.tim8.complementary_polarity_overlap",
        source: .firmware,
        tim8Snap.moe
            && tim8Ch1.ccxe && !tim8Ch1.ccxp
            && tim8Ch1.ccxne && tim8Ch1.ccxnp
            && tim8Snap.overlapCount == 0
            && abs((tim8Snap.lastMeasuredDeadTimeNS ?? -1) - 4000) <= 100,
        "TIM8 互补极性 (CC1P=0/CC1NP=1) 按有效极性判别无直通重叠，DTG=0x40 实测死区 \(tim8Snap.lastMeasuredDeadTimeNS ?? -1) ns"
    )

    // 6. 死区模型、极性重叠分析器与数字波形仿真边界声明
    let overlapSeriesMain = TraceSeries(start: 0, end: 1000, initial: 1, events: [])
    let overlapSeriesComp = TraceSeries(start: 0, end: 1000, initial: 0, events: [])
    let polarityOverlap = TimerComplementaryAnalyzer.analyze(
        mainSeries: overlapSeriesMain,
        compSeries: overlapSeriesComp,
        mainActiveLow: false,
        compActiveLow: true
    )
    try checkCase(
        "timer.deadtime.digital_scope_and_models",
        source: .derived,
        TimerDeadTimeModel.segmentIndex(dtg: 0x00) == 0
            && TimerDeadTimeModel.segmentIndex(dtg: 0x7F) == 0
            && TimerDeadTimeModel.segmentIndex(dtg: 0x80) == 1
            && TimerDeadTimeModel.segmentIndex(dtg: 0xC0) == 2
            && TimerDeadTimeModel.segmentIndex(dtg: 0xE0) == 3
            && TimerDeadTimeModel.coreTicks(dtg: 0xFF, ckd: 2) == 4032
            && polarityOverlap.overlapCount == 1
            && TimerDeadTimeModel.digitalSimulationScopeNote.contains("数字波形仿真范围"),
        "死区四段编码、CKD 倍频、有效极性重叠检出与数字波形仿真范围声明一致"
    )
}
