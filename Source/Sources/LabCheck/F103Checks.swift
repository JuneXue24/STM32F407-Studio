import Foundation
import LabCore

/// Phase 12 · v0.37.0 STM32F103C8T6 外设深化在线核验（RCC 72 MHz / AFIO / EXTI / TIM2 / ADC1 / SPI1 / I2C1 / USART1–3 / DMA1）。
func checkF103Peripherals(install: RenodeInstallation, firmwareURL: URL) throws {
    let result = try BoardNetwork.runF103PeripheralAudit(
        install: install,
        firmwareURL: firmwareURL,
        expectedAdcRaw: 2468
    )
    let t = result.telemetry
    let r = result.rcc
    let afio = result.afio.config
    let dma = result.dma
    let adc = result.adc
    let spi = result.spi
    let i2c = result.i2c

    try checkCase(
        "f103.rcc.pll72", source: .mixed,
        r.sysclkHz == 72_000_000 && r.pclk1Hz == 36_000_000 && r.pclk2Hz == 72_000_000
            && r.adcClkHz == 12_000_000 && r.clockTree.validationIssues().isEmpty
            && t.rccCFGR == r.cfgr && r.switchCount >= 1,
        "F103 RCC HSE 8 MHz × 9 PLL 锁相至 72 MHz（PCLK1=36 MHz, PCLK2=72 MHz, ADCCLK=12 MHz）"
    )
    try checkCase(
        "f103.afio.exti", source: .mixed,
        afio.extiPortName(forLine: 1) == "PB" && afio.spi1Remapped && t.extiIrqCount >= 1,
        "F103 AFIO_EXTICR1 绑定 PB1→EXTI1、SPI1_REMAP 生效并触发 EXTI1 中断（计数=\(t.extiIrqCount)）"
    )
    try checkCase(
        "f103.tim2.pwm_irq", source: .mixed,
        t.tim2IrqCount >= 1 && t.tim2CCR1 == 500 && result.timer2.instance == 2,
        "F103 TIM2 更新中断（计数=\(t.tim2IrqCount)）与 PWM1 CCR1=\(t.tim2CCR1)"
    )
    try checkCase(
        "f103.adc1.cal_irq", source: .mixed,
        adc.calibrated && adc.conversions >= 1 && adc.dr == 2468 && t.adcSampleRaw == 2468 && t.adcIrqCount >= 1,
        "F103 ADC1 校准完成、CH5 采样 2468 与 EOC 中断（计数=\(t.adcIrqCount)）"
    )
    try checkCase(
        "f103.spi1.loopback", source: .mixed,
        spi.txCount >= 2 && spi.rxCount >= 2 && t.spiTxRxMatch == 1 && t.spiLastRx == 0xC3 && t.spiIrqCount >= 2,
        "F103 SPI1 主机回环收发 0x3C/0xC3 与 RXNE 中断（计数=\(t.spiIrqCount)）"
    )
    try checkCase(
        "f103.i2c1.eeprom_nack", source: .mixed,
        i2c.txBytes >= 3 && i2c.rxBytes >= 2 && i2c.nackCount >= 1
            && t.i2cWriteOk == 1 && t.i2cReadByte0 == 0xA5 && t.i2cReadByte1 == 0x5A && t.i2cNackDetected == 1,
        "F103 I2C1 0x50 虚拟 EEPROM 读写回环（0xA5/0x5A）与 0x52 未挂载地址 NACK 检出"
    )
    try checkCase(
        "f103.usart123.tx", source: .firmware,
        t.usartMask == 0x7,
        "F103 USART1/2/3 三路串口独立初始化与发送（掩码=\(hex(t.usartMask))）"
    )
    try checkCase(
        "f103.dma1.mem2mem", source: .mixed,
        dma.totalTransfers >= 4 && dma.tcEvents >= 1 && dma.teEvents == 0
            && t.dmaCopyMatches == 4 && t.dmaIrqCount >= 1,
        "F103 DMA1 通道 1 MEM2MEM 4 字搬运校对与 TC 中断（计数=\(t.dmaIrqCount)）"
    )
    try checkCase(
        "f103.audit.overall", source: .mixed,
        result.audit.passed && t.pc13LedLit == 1,
        "F103 全外设固件遥测与硬件快照交叉审计通过（PC13 LED 已点亮）"
    )
}
