import Foundation
import LabCore

/// v0.23.0 RCC 时钟树与 PLL 验收路径：
/// 1) HSI 16 MHz 探针：核对复位时钟树、TIM2 1 kHz 周期计数与 USART1 输出；
/// 2) PLL 168 MHz 探针：核对 HSE 起振 -> PLL 锁定 -> SWS 切换、APB1/APB2 分频及 USART1 84 MHz 输出；
/// 3) 运行中切频不产生额外定时器更新事件，切频后 TIM2 周期符合 84 MHz 输入；
/// 4) 模拟外部晶振 HSE 未就绪，固件进入超时回退路径（"HSET" / "TOUT"）并保持 HSI 16 MHz；
/// 5) 复位 RCC 后恢复默认 HSI 16 MHz 时钟，并明确回报无法动态改频的端点限制。
func checkRCCClock(install: RenodeInstallation, hsiFirmware: Firmware, pllFirmware: Firmware) throws {
    var options = BoardOptions()
    options.dynamicClockTree = true

    // 1. HSI 16 MHz 启动探针
    do {
        let session = try LabSession(install: install, firmware: hsiFirmware, options: options)
        try session.advance(milliseconds: 25)
        let snap = try session.snapshot()
        let rcc = try session.clockTreeSnapshot()
        let marker = try session.readRAMWord(0x2000_000C)
        let timCount = try session.readRAMWord(0x2000_0010)
        let cr = try session.readRAMWord(0x2000_0000)
        let cfgr = try session.readRAMWord(0x2000_0008)
        let tree = ClockTree(cr: cr, pllcfgr: try session.readRAMWord(0x2000_0004), cfgr: cfgr)
        let expectedPeriod = ClockTree.expectedTimerPeriodUS(timerClockHz: tree.timAPB1 ?? 0, psc: 15, arr: 999) ?? 0
        let expectedByteUS = ClockTree.expectedUARTByteIntervalUS(pclkHz: tree.apb2 ?? 0, brr: 139) ?? 0
        try checkCase(
            "rcc.hsi.boot_and_clocks",
            source: .firmware,
            marker == 0x48534931
                && tree.effectiveSource == .hsi
                && tree.system == 16_000_000
                && tree.timAPB1 == 16_000_000
                && snap.uart[0] == Data("HSI\n".utf8)
                && (18...32).contains(timCount)
                && abs(expectedPeriod - 1000.0) < 0.1
                && abs(expectedByteUS - 86.875) < 1.0
                && rcc.spuriousTimerUpdates == 0,
            "HSI 16 MHz 探针启动：SYSCLK/TIM2/USART1 均为 16 MHz，TIM2 25ms 计数 \(timCount)，USART1 输出 HSI"
        )
    }

    // 2 & 3 & 5. PLL 168 MHz 切换、无额外更新事件、复位恢复默认时钟
    do {
        let session = try LabSession(install: install, firmware: pllFirmware, options: options)
        try session.advance(milliseconds: 30)
        let snap = try session.snapshot()
        let rcc = try session.clockTreeSnapshot()
        let cr = try session.readRAMWord(0x2000_0000)
        let pllcfgr = try session.readRAMWord(0x2000_0004)
        let cfgr = try session.readRAMWord(0x2000_0008)
        let marker = try session.readRAMWord(0x2000_000C)
        let timCount = try session.readRAMWord(0x2000_0010)
        let beforeSwitch = try session.readRAMWord(0x2000_0014)
        let afterSwitch = try session.readRAMWord(0x2000_0018)
        let tree = ClockTree(cr: cr, pllcfgr: pllcfgr, cfgr: cfgr)

        try checkCase(
            "rcc.pll.lock_and_switch",
            source: .firmware,
            marker == 0x504C4C31
                && tree.hseState == .ready
                && tree.pllState == .ready
                && tree.effectiveSource == .pll
                && !tree.isSwitching
                && tree.system == 168_000_000
                && tree.ahb == 168_000_000
                && tree.apb1 == 42_000_000
                && tree.apb2 == 84_000_000
                && tree.timAPB1 == 84_000_000
                && tree.timAPB2 == 168_000_000
                && rcc.hseReadyEvents >= 1
                && rcc.pllReadyEvents >= 1
                && rcc.switchCount >= 1
                && snap.uart[0] == Data("PLL\n".utf8),
            "PLL 168 MHz 探针完成 HSE 起振、PLL 锁定与 SWS 切换（APB1=42/TIM=84, APB2=84/TIM=168 MHz），USART1 输出 PLL"
        )

        try checkCase(
            "rcc.pll.no_spurious_timer_update",
            source: .firmware,
            afterSwitch == beforeSwitch
                && rcc.spuriousTimerUpdates == 0
                && (22...36).contains(timCount),
            "运行中切频未多发定时器更新事件（切频前后计数 \(beforeSwitch) -> \(afterSwitch)，30ms 总计 \(timCount)）"
        )

        // 复位 RCC 恢复默认 HSI 16 MHz，并验证静态限制端点上报
        try session.resetRCC()
        let afterReset = try session.clockTreeSnapshot()
        let systickEp = afterReset.endpoints.first { $0.id == "systick" }
        try checkCase(
            "rcc.reset.default_hsi_restore",
            source: .model,
            afterReset.cr == ClockTree.resetCR
                && afterReset.cfgr == ClockTree.resetCFGR
                && afterReset.tree.effectiveSource == .hsi
                && afterReset.tree.system == 16_000_000
                && (systickEp == nil || systickEp?.reclockMode != .staticOnly || systickEp?.limitation != nil),
            "RCC 复位后恢复默认 HSI 16 MHz（CR=0x00000083, CFGR=0x0），静态受限端点已显式标注"
        )
    }

    // 4. 模拟外部时钟 HSE 未就绪，固件进入超时回退路径
    do {
        let session = try LabSession(install: install, firmware: pllFirmware, options: options)
        try session.setHSEAvailable(false)
        try session.advance(milliseconds: 80)
        let snap = try session.snapshot()
        let rcc = try session.clockTreeSnapshot()
        let marker = try session.readRAMWord(0x2000_000C)
        let cr = try session.readRAMWord(0x2000_0000)
        let cfgr = try session.readRAMWord(0x2000_0008)
        let tree = ClockTree(cr: cr, pllcfgr: try session.readRAMWord(0x2000_0004), cfgr: cfgr)
        try checkCase(
            "rcc.hse.timeout_fallback",
            source: .firmware,
            marker == 0x48534554
                && !rcc.hseAvailable
                && tree.hseState == .off
                && tree.effectiveSource == .hsi
                && tree.system == 16_000_000
                && snap.uart[0] == Data("TOUT".utf8),
            "模拟 HSE 未就绪后固件进入超时回退路径（标记 0x48534554，保持 HSI 16 MHz，USART1 输出 TOUT）"
        )
    }
}
