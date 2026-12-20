import Foundation
import LabCore

/// v0.24.0 定时器时基验收：
/// 1. TIM6 基本定时器（16 位向上、ARPE 影子重装、边沿公式预测周期）；
/// 2. TIM6 关闭更新中断（UIE=0）时核对 UIF 标志置位而 ISR 次数不再增加；
/// 3. TIM6 停止冻结与复位恢复默认态；
/// 4. TIM5 32 位通用定时器（ARR=0x0001387F 超出 16 位上限、5 ms 溢出）；
/// 5. TIM1 高级定时器（中心对齐 CMS=3 + RCR=1，单独核对上下边界交替命中与更新周期）；
/// 6. 逐实例能力表与 RCC 实际计数时钟联动校验。
func checkTimerTimebase(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.dynamicClockTree = true
    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }

    // 推进 10 ms（HSI 16 MHz 下：TIM6 4 次 ISR 共约 3 ms，随后 UIE=0 下第 5 次溢出约在 4 ms 并被主循环停表；
    // TIM5 周期 5 ms，约触发 2 次；TIM1 中心对齐周期 400 µs，约触发 25 次）。
    try session.advance(milliseconds: 10)

    let sram = try (0..<6).map { idx in
        try session.readRAMWord(0x2000_0000 + UInt32(idx * 4))
    }
    let tim6IsrCount = sram[0]
    let tim5IsrCount = sram[1]
    let tim5ArrReadback = sram[2]
    let tim1IsrCount = sram[3]
    let tim6UifSeenWhenUieOff = sram[4]
    let tim6StoppedCnt = sram[5]

    let clockSnap = try session.clockTreeSnapshot()
    let tim6Snap = try session.timerSnapshot(6)
    let tim1Snap = try session.timerSnapshot(1)

    let tim6Clk = clockSnap.tree.timerClockHz(forTimer: 6) ?? 0
    let tim5Clk = clockSnap.tree.timerClockHz(forTimer: 5) ?? 0
    let tim1Clk = clockSnap.tree.timerClockHz(forTimer: 1) ?? 0

    let pred6Initial = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: tim6Clk, psc: 15, arr: 499, counterBits: 16) ?? 0
    let pred6Reload = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: tim6Clk, psc: 15, arr: 999, counterBits: 16) ?? 0
    try checkCase(
        "timer.tim6.basic_edge_and_reload",
        source: .firmware,
        tim6Clk == 16_000_000
            && abs(pred6Initial - 500.0) < 0.01
            && abs(pred6Reload - 1000.0) < 0.01
            && tim6Snap.clockHz == tim6Clk
            && tim6Snap.arpe
            && tim6Snap.arr == 999
            && tim6Snap.arrShadow == 999
            && tim6IsrCount == 4,
        "TIM6 基本定时器边沿向上计数与 ARPE 影子重装：fTIM=\(tim6Clk) Hz，周期 500 µs→1000 µs，ARR 影子=\(tim6Snap.arrShadow)，ISR=\(tim6IsrCount)"
    )

    try checkCase(
        "timer.tim6.uie_gate_flag_vs_isr",
        source: .firmware,
        tim6UifSeenWhenUieOff == 1
            && !tim6Snap.uie
            && tim6Snap.uif
            && tim6IsrCount == 4
            && tim6Snap.updateEvents >= 5
            && tim6Snap.irqRaised == 4,
        "TIM6 关闭更新中断 (UIE=0) 时 UIF 仍置位且 ISR 停止增长：UIF=\(tim6Snap.uif)，UEV=\(tim6Snap.updateEvents)，IRQ=\(tim6Snap.irqRaised)，ISR=\(tim6IsrCount)"
    )

    // 停表冻结与复位检查
    try session.advance(milliseconds: 5)
    let tim6Frozen = try session.timerSnapshot(6)
    let tim6IsrAfterPause = try session.readRAMWord(0x2000_0000)
    try session.resetTimer(6)
    let tim6AfterReset = try session.timerSnapshot(6)
    try checkCase(
        "timer.tim6.stop_and_reset",
        source: .mixed,
        !tim6Frozen.enabled
            && tim6Frozen.cnt == tim6StoppedCnt
            && tim6IsrAfterPause == 4
            && !tim6AfterReset.enabled
            && tim6AfterReset.cnt == 0
            && tim6AfterReset.psc == 0
            && tim6AfterReset.arr == 0xFFFF
            && !tim6AfterReset.uif
            && !tim6AfterReset.uie
            && tim6AfterReset.updateEvents == 0,
        "TIM6 停止后 CNT 保持冻结 (\(tim6Frozen.cnt))，复位后恢复默认态 (CNT=0, ARR=0xFFFF, UIF=0)"
    )

    // 此时总仿真时间为 15 ms，TIM5 周期 5 ms，预期 2–3 次溢出
    let tim5After15 = try session.timerSnapshot(5)
    let tim5IsrAfter15 = try session.readRAMWord(0x2000_0004)
    let pred5 = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: tim5Clk, psc: 0, arr: 0x0001_387F, counterBits: 32) ?? 0
    try checkCase(
        "timer.tim5.general32_overflow",
        source: .firmware,
        tim5Clk == 16_000_000
            && abs(pred5 - 5000.0) < 0.01
            && tim5After15.counterBits == 32
            && tim5ArrReadback == 0x0001_387F
            && tim5After15.arr == 0x0001_387F
            && tim5After15.arrShadow == 0x0001_387F
            && tim5IsrCount >= 1
            && (2...4).contains(tim5IsrAfter15),
        "TIM5 32 位通用定时器大 ARR (0x0001387F) 溢出：理论周期 5000 µs，10 ms ISR=\(tim5IsrCount)，15 ms ISR=\(tim5IsrAfter15)"
    )

    // TIM1 高级定时器中心对齐 + RCR=1
    let pred1 = TimerTimebaseModel.centerAlignedPrediction(timerClockHz: tim1Clk, psc: 15, arr: 200, rcr: 1, counterBits: 16)
    try checkCase(
        "timer.tim1.advanced_center_and_rcr",
        source: .firmware,
        pred1 != nil
            && abs((pred1?.halfPeriodUS ?? 0) - 200.0) < 0.01
            && abs((pred1?.updateEventPeriodUS ?? 0) - 400.0) < 0.01
            && abs((pred1?.fullCycleUS ?? 0) - 400.0) < 0.01
            && tim1Snap.isCenterAligned
            && tim1Snap.cms == 3
            && tim1Snap.rcrShadow == 1
            && tim1Snap.centerTopHits > 0
            && tim1Snap.centerBottomHits > 0
            && abs(tim1Snap.centerTopHits - tim1Snap.centerBottomHits) <= 1
            && tim1IsrCount >= 20
            && tim1Snap.updateEvents >= 20,
        "TIM1 高级定时器中心对齐 (CMS=3, RCR=1) 上下边界交替命中：top=\(tim1Snap.centerTopHits), bottom=\(tim1Snap.centerBottomHits), ISR=\(tim1IsrCount), 理论周期 400 µs"
    )

    // 逐实例能力表与实际时钟联动
    let cap1 = TimerRegisters.capability(forTimer: 1)
    let cap5 = TimerRegisters.capability(forTimer: 5)
    let cap6 = TimerRegisters.capability(forTimer: 6)
    try checkCase(
        "timer.capabilities.per_instance_matrix",
        source: .derived,
        TimerRegisters.capabilities.count == 14
            && cap1?.category == .advanced && cap1?.supportsRepetitionCounter == true && cap1?.supportsCenterAligned == true
            && cap5?.category == .general32 && cap5?.counterBits == 32 && cap5?.supportsRepetitionCounter == false
            && cap6?.category == .basic && cap6?.counterBits == 16 && cap6?.supportsDownCount == false && cap6?.supportsCenterAligned == false,
        "TimerRegisters 14 实例能力表完整区分基本(TIM6/7)、通用(TIM2/5 32位)与高级(TIM1/8 含 RCR)特性"
    )
}
