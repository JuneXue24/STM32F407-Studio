import Foundation
import LabCore

func checkAnalog(install: RenodeInstallation, firmware: Firmware) throws {
    let light = LessonAttachment(id: UUID(), kind: .photoresistor, config: .init(.photoresistor))
    var gasConfig = LessonConfiguration(.mq2)
    gasConfig.digitalPin = "PE1"
    let gas = LessonAttachment(id: UUID(), kind: .mq2, config: gasConfig)
    var options = BoardOptions()
    options.inserted = false
    options.lessons = [light, gas]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000010) >= 8, "SWSTART 重复触发双通道 ADC1 扫描，固件从 ADC_IRQn 每次读取两个值")
    try check(try session.readRAMWord(0x20000000) == 2048, "PC0 / ADC1_IN10 的 1650 mV 读为 2048")
    try check(try session.readRAMWord(0x20000004) == 1229, "PC1 / ADC1_IN11 的 990 mV 读为 1229")
    try check(try session.readRAMWord(0x2000000c) == 1, "MQ-2 低于阈值时，低有效 DO 的空闲电平为高")

    let firstReport = try session.snapshot().uart[0]
    try check(decodeSerialText(firstReport).contains("LDR=2048 MQ2=1229 DO=1"), "USART1 上报固件采样结果")

    try session.setAnalogLevel(light.id, level: 80)
    try session.setAnalogLevel(gas.id, level: 60)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000000) == 819, "光照升至 80% 后，反向 AO 的 ADC 码降至 819")
    try check(try session.readRAMWord(0x20000004) == 2457, "气体相对强度达 60% 时，AO 独立升至 ADC 码 2457")
    try check(try session.readRAMWord(0x2000000c) == 0, "等于阈值时 DO 输出低电平，固件真实采样到 PE1")

    try session.setAnalogLevel(gas.id, level: 0)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000004) == 0 && session.readRAMWord(0x2000000c) == 1,
              "降低气体强度后 AO 和 DO 同时恢复")
}

func checkDMA(install: RenodeInstallation, firmware: Firmware) throws {
    let light = LessonAttachment(id: UUID(), kind: .photoresistor, config: .init(.photoresistor))
    let gas = LessonAttachment(id: UUID(), kind: .mq2, config: .init(.mq2))
    var options = BoardOptions()
    options.inserted = false
    options.lessons = [light, gas]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 12)
    let first = try session.adcDiagnostics()
    let cycles = try session.readRAMWord(0x20000008)
    print("ADC \(first) IRQ count \(cycles)")
    try check(first.sequence == [10,11] && first.scan && first.dma && first.dds, "ADC1 两通道扫描与 DMA 请求配置")
    try check(first.samples == [2048,1229] && cycles > 1, "DMA2 Stream0 写入两路 SRAM 数据并由固件中断重装")
    let irq = try session.irqDiagnostics()
    try check(irq.contains { $0.id == 56 && $0.enabled }, "NVIC 使能 DMA2 Stream0 IRQ56")
    try session.setAnalogLevel(light.id, level: 80)
    try session.setAnalogLevel(gas.id, level: 60)
    try session.advance(milliseconds: 12)
    let second = try session.adcDiagnostics()
    try check(second.samples == [819,2457] && session.readRAMWord(0x20000008) > cycles, "两路 AO 变化后 DMA 内存持续刷新")
    let signal = TraceSource.gpio(Pin("PD3")!)
    try session.drive(Pin("PD3")!, high: false)
    try session.armTrace(TraceConfig(sources: [signal]))
    try session.advance(milliseconds: 2)
    try session.generatePulseTrain(pin: Pin("PD3")!, idleHigh: false, widthMS: 3, gapMS: 7, count: 3)
    let frame = try requireFrame(session)
    let stats = frame.series(signal).statistics(digital: true)
    try check(stats.highNS == 3_000_000 && stats.periodNS == 10_000_000, "逻辑分析仪实采 3 ms 高电平与 10 ms 周期")
}
