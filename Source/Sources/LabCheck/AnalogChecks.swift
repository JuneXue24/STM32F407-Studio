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
    try check(try session.inspectPin(Pin("PC0")!).mode == 3, "排针 PC0 模拟模式与后续 ADC 采样")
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
    let index = firmware.url.lastPathComponent == "dma4-demo.elf" ? 4 : 0
    let chosen = DMAStream(2, index)!
    let first = try session.adcDiagnostics()
    try check(first.stream == chosen && first.isADC, "自动定位 ADC1 到 \(chosen.name)")
    for stream in DMAStream.all {
        let snapshot = try session.adcDiagnostics(stream: stream)
        try check(snapshot.stream == stream && (stream == chosen ? snapshot.samples == first.samples : snapshot.samples.isEmpty),
                  "\(stream.name) 寄存器读取与缓冲区隔离")
    }
    let cycles = try session.readRAMWord(0x20000008)
    print("ADC \(first) IRQ count \(cycles)")
    try check(first.sequence == [10,11] && first.scan && first.dma && first.dds, "ADC1 两通道扫描与 DMA 请求配置")
    try check(first.samples == [2048,1229] && cycles > 1, "\(chosen.name) 写入两路 SRAM 数据并由固件中断重装")
    let irq = try session.irqDiagnostics()
    try check(irq.contains { $0.id == chosen.irq && $0.enabled }, "NVIC 使能 \(chosen.name) IRQ\(chosen.irq)")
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
    try session.stopTrace()
    try session.armTrace(TraceConfig(sources: [signal]))
    try session.generatePulseTrain(pin: Pin("PD3")!, idleHigh: false, widthUS: 10, gapUS: 90, count: 4)
    let micro = try requireFrame(session).series(signal).statistics(digital: true)
    print("pulse high \(String(describing: micro.highNS)), period \(String(describing: micro.periodNS))")
    try check(micro.highNS == 10_000 && micro.periodNS == 100_000, "数字输入探针测得 10 µs 脉宽、100 µs 周期")
    try session.stopTrace()
    try session.drive(Pin("PD3")!, high: true)
    let (_, shot, _) = try session.captureBurst(pin: Pin("PD3")!, idleHigh: true, widthUS: 20, gapUS: 80, count: 3)
    let widths = shot.series(signal).pulses().filter { !$0.high }.map { $0.width }
    try check(widths == [20_000,20_000,20_000], "脉宽列表识别三个 20 µs 低脉冲")
    let edges = shot.series(signal).events
    try check(!session.running && shot.state == .complete && edges.count == 6 &&
              edges[1].time - edges[0].time == 20_000 && edges.last?.value == 1, "低有效脉冲自动冻结，恢复高电平并保留暂停状态")
    let source = TraceSource.analog(Pin("PC0")!)
    var wave = WaveSettings()
    wave.shape = .dc
    wave.low = 1650
    try session.configureWave(light.id, settings: wave, restoreLevel: 80)
    try session.advance(milliseconds: 4)
    try check(try session.adcDiagnostics().samples == [2048,2457], "直流 1650 mV 经 ADC 与 DMA 写入 2048，另一路不变")
    wave.low = 330
    for shape in [WaveSettings.Shape.sine, .triangle, .saw, .square] {
        wave.shape = shape
        try session.configureWave(light.id, settings: wave, restoreLevel: 80)
        try session.armTrace(TraceConfig(sources: [source]))
        try session.advance(milliseconds: 45)
        let events = try requireFrame(session).series(source).events
        let peaks = events.filter { $0.value == 2970 }
        print("\(shape) events \(events.count) peaks \(peaks.map(\.time))")
        try check(peaks.count >= 2 && peaks[1].time - peaks[0].time == 20_000_000 &&
                  events.contains { $0.value == 330 }, "\(shape.title) 50 Hz，AO 330–2970 mV")
        try session.stopTrace()
    }
    try check(try session.adcDiagnostics().samples == [3686,2457], "方波高电平经 DMA 写入 SRAM")
    for duty in [1, 25, 99] {
        wave.duty = duty
        wave.hz = 1000
        try session.configureWave(light.id, settings: wave, restoreLevel: 80)
        try session.armTrace(TraceConfig(sources: [source]))
        try session.advance(milliseconds: 5)
        let series = try requireFrame(session).series(source)
        let rises = series.events.filter { $0.value == 2970 }
        let width = rises.first.flatMap { rise in
            series.events.first { $0.value == 330 && $0.time > rise.time }.map { $0.time - rise.time }
        }
        try check(width == Int64(duty * 10_000) && series.analogPeriodNS() == 1_000_000,
                  "实采方波 1 kHz，占空比 \(duty)%")
        try session.stopTrace()
    }
    let y = TraceSource.analog(Pin("PC1")!)
    wave.shape = .sine
    wave.hz = 100
    try session.configureWave(light.id, settings: wave, restoreLevel: 80)
    wave.shape = .triangle
    wave.hz = 50
    try session.configureWave(gas.id, settings: wave, restoreLevel: 60)
    try session.armTrace(TraceConfig(sources: [source, y]))
    try session.advance(milliseconds: 90)
    try session.stopTrace()
    let capture = try requireFrame(session)
    let region = (capture.end - 80_000_000)...capture.end
    let spectrum = try capture.spectrum(source, window: region)
    let paired = try capture.xy(source, y, window: region)
    print("Spectrum", spectrum.peak as Any, spectrum.meanVolts, spectrum.amplitudes[8], "XY", paired.count)
    try check(spectrum.peak == 8 && abs(spectrum.amplitudes[8] - 1.32) < 0.02,
              "FFT 实采 100 Hz 正弦与 1.32 V 峰值")
    try check(paired.count >= 240 && paired.contains { $0.x > 2.9 } && paired.contains { $0.y < 0.4 },
              "X-Y 同步配对 PC0 正弦与 PC1 三角波")
    try session.configureWave(gas.id, settings: nil, restoreLevel: 60)
    try session.configureWave(light.id, settings: nil, restoreLevel: 80)
    try session.advance(milliseconds: 15)
    try check(try session.adcDiagnostics().samples == [819,2457], "停止发生器后恢复传感器输入")
}
