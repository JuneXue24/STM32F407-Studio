import Foundation
import LabCore

func checkInstruments(install: RenodeInstallation, fixture: Firmware) throws {
    var options = BoardOptions()
    options.inserted = false
    let gpio = TraceSource.gpio(Pin("PA0")!)
    let led = TraceSource.gpio(Pin("PC4")!)
    let tx = TraceSource.buses[0]
    let rx = TraceSource.buses[1]
    do {
        let lab = try LabSession(install: install, firmware: fixture, options: options)
        try lab.advance(milliseconds: 15)
        var config = TraceConfig(sources: [gpio, led, tx, rx])
        config.mode = .single
        config.trigger = .rising
        config.primary = gpio
        try lab.armTrace(config)
        try lab.advance(milliseconds: 60)
        let before = try requireFrame(lab)
        try check(before.state == .waiting && before.trigger == nil, "Single 在 GPIO 上升沿之前保持等待")
        try lab.key(Board.keys[0], pressed: true)
        try lab.advance(milliseconds: 10)
        try lab.key(Board.keys[0], pressed: false)
        try lab.send(Data([0x55]), uart: 1)
        try lab.advance(milliseconds: 55)
        let frame = try requireFrame(lab)
        guard let trigger = frame.trigger else { throw LabFailure("FAIL 没有 GPIO 触发时间") }
        try check(frame.state == .complete && frame.start == trigger - 50_000_000 && frame.end == trigger + 50_000_000,
                  "Single 在虚拟时间轴保留 50% 前触发与 50% 后触发")
        try check(frame.events.contains { $0.source == led.id && $0.value == 0 }, "GPIO 捕获固件 EXTI 驱动的 PC4 边沿")
        try check(frame.events.contains { $0.source == tx.id && $0.value == 0x55 } &&
                  frame.events.contains { $0.source == rx.id && $0.value == 0x55 }, "USART1 双向字节来自实际虚拟 UART 事件")
        let series = frame.series(gpio)
        try check(series.statistics(digital: true).highNS == 10_000_000, "游标与测量基础按 Renode 虚拟时间记录 10 ms 脉宽")
        try lab.advance(milliseconds: 200)
        let frozen = try requireFrame(lab)
        try check(frozen.events == frame.events && frozen.end == frame.end, "继续运行时 Single 捕获保持冻结")

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let csv = temp.appendingPathComponent("result.csv")
        let vcd = temp.appendingPathComponent("result.vcd")
        try lab.exportTrace(.csv, sources: config.sources, to: csv)
        try lab.exportTrace(.vcd, sources: config.sources, to: vcd)
        let csvText = try String(contentsOf: csv, encoding: .utf8)
        let vcdText = try String(contentsOf: vcd, encoding: .utf8)
        try check(csvText.contains("USART1 TX") && csvText.contains("0x55") && csvText.contains("baseline"), "CSV 保留基线、通道来源和串口事务")
        try check(vcdText.contains("$timescale 1ns $end") && vcdText.contains("PC4") && vcdText.contains("#\(trigger)") &&
                  !vcdText.contains("USART1"), "VCD 使用 1 ns 时间单位并保留数字边沿")

        let input = TraceSource.gpio(Pin("PA4")!)
        config = TraceConfig(sources: [gpio, input])
        config.mode = .normal
        config.trigger = .logic
        config.primary = gpio
        config.secondary = input
        config.level = 3
        try lab.armTrace(config)
        try lab.key(Board.keys[0], pressed: true)
        try lab.advance(milliseconds: 10)
        try check(try requireFrame(lab).state == .waiting, "双通道组合触发等到两路同时为高")
        try lab.drive(Pin("PA4")!, high: true)
        try lab.advance(milliseconds: 60)
        let combined = try requireFrame(lab)
        try check(combined.state == .complete && combined.trigger != nil, "双通道组合触发完成")
        try lab.rearmTrace()
        try check(try requireFrame(lab).state == .waiting, "Normal 可在保留上一帧后重新进入等待")

        config.mode = .single
        config.trigger = .pulse
        config.level = 5_000_000
        try lab.key(Board.keys[0], pressed: false)
        try lab.armTrace(config)
        try lab.pulse(Board.keys[0], milliseconds: 2)
        try check(try requireFrame(lab).trigger == nil, "最小脉宽触发忽略 2 ms 脉冲")
        try lab.pulse(Board.keys[0], milliseconds: 8)
        try lab.advance(milliseconds: 55)
        try check(try requireFrame(lab).state == .complete, "最小脉宽触发接受 8 ms 脉冲")

        config = TraceConfig(sources: [rx])
        config.trigger = .protocolByte
        config.mode = .single
        config.level = 0x42
        try lab.armTrace(config)
        try lab.send(Data([0x41, 0x42]), uart: 1)
        try lab.advance(milliseconds: 55)
        try check(try requireFrame(lab).state == .complete, "串口事务字节匹配在 Renode 端完成")

        try checkDecoders(lab)
    }

    let folder = fixture.url.deletingLastPathComponent()
    do {
        let light = LessonAttachment(id: UUID(), kind: .photoresistor, config: .init(.photoresistor))
        options.lessons = [light]
        let analog = try Firmware(url: folder.appendingPathComponent("analog-demo.elf"))
        let lab = try LabSession(install: install, firmware: analog, options: options)
        let ao = TraceSource.analog(Pin("PC0")!)
        var config = TraceConfig(sources: [ao])
        config.mode = .single
        config.trigger = .voltage
        config.level = 1_000
        try lab.armTrace(config)
        try lab.advance(milliseconds: 10)
        try lab.setAnalogLevel(light.id, level: 80)
        try lab.advance(milliseconds: 60)
        let frame = try requireFrame(lab)
        try check(frame.state == .complete && frame.initial[ao.id] == 1650 && frame.events.contains { $0.value == 660 },
                  "模型电压阈值触发保留 1650 mV 基线和 660 mV AO 更新")
        try check(try lab.readRAMWord(0x20000000) == 819, "示波器探针与 ADC1 固件读取共用同一模型输入")
    }
    do {
        let lesson = try Firmware(url: folder.appendingPathComponent("lesson-demo.elf"))
        let range = LessonAttachment(id: UUID(), kind: .ultrasonic, config: .init(.ultrasonic))
        let servo = LessonAttachment(id: UUID(), kind: .servo, config: .init(.servo))
        options.lessons = [range, servo]
        let lab = try LabSession(install: install, firmware: lesson, options: options)
        let trig = TraceSource.gpio(Pin("PD6")!)
        let echo = TraceSource.gpio(Pin("PD3")!)
        let pwm = TraceSource.gpio(Pin("PB10")!)
        try lab.armTrace(TraceConfig(sources: [trig, echo, pwm]))
        try lab.advance(milliseconds: 95)
        try lab.stopTrace()
        let frame = try requireFrame(lab)
        let echoWidth = frame.series(echo).statistics(digital: true).highNS ?? 0
        let servoStats = frame.series(pwm).statistics(digital: true)
        try check(abs(echoWidth - 5_831_000) <= 5_000 && frame.events.contains { $0.source == trig.id },
                  "超声波 TRIG/ECHO 的实采回波为 5831 µs")
        try check(abs((servoStats.highNS ?? 0) - 1_500_000) <= 5_000 &&
                  abs((servoStats.periodNS ?? 0) - 20_000_000) <= 5_000,
                  "从 PB10 实采 TIM2_CH3 舵机 PWM 1500 µs / 20 ms")
    }
    do {
        options.lessons = []
        options.i2cAddress = 0x48
        options.spiModule = true
        let demo = try Firmware(url: folder.appendingPathComponent("peripheral-demo.elf"))
        let lab = try LabSession(install: install, firmware: demo, options: options)
        let i2c = TraceSource.buses[4]
        let spi = TraceSource.buses[5]
        var config = TraceConfig(sources: [i2c, spi])
        config.windowNS = 500_000_000
        try lab.armTrace(config)
        try lab.advance(milliseconds: 400)
        try lab.stopTrace()
        let frame = try requireFrame(lab)
        try check(frame.events.contains { $0.source == i2c.id && $0.value == 0x1a0 } &&
                  frame.events.contains { $0.source == i2c.id && $0.value == 0x5a }, "AT24C02 硬件事务记录 0x50 地址及 0x5A 写入")
        let records = try lab.storageSnapshot(.nor).events
        let interval = records.first { $0.contains("EF4017") }.flatMap { StorageSnapshot.spiInterval($0, in: frame) }
        if interval == nil {
            print("SPI journal", records, "bus", frame.events.filter { $0.source == spi.id }.prefix(24))
        }
        try check(interval?.text == "SPI1 · 0x9F", "JEDEC 通信记录精确匹配 SPI 片选区间")
        try check(frame.events.contains { $0.source == spi.id && $0.value == 0x9f4ff } &&
                  frame.events.contains { $0.source == spi.id && $0.value == 0x4ef }, "SPI1 NOR 事务记录 MOSI 9F 和 MISO EF")
    }
}

func requireFrame(_ lab: LabSession) throws -> TraceFrame {
    guard let frame = try lab.traceFrame() else { throw LabFailure("FAIL 未取得仪器采集帧") }
    return frame
}

private func checkDecoders(_ lab: LabSession) throws {
    let txPin = Pin("PD0")!
    let scl = Pin("PD1")!
    let sda = Pin("PD2")!
    let cs = Pin("PD5")!
    let mosi = Pin("PD6")!
    let miso = Pin("PD7")!
    func source(_ pin: Pin) -> TraceSource { .gpio(pin) }
    try lab.drive(txPin, high: true)
    try lab.drive(scl, high: true)
    try lab.drive(sda, high: true)
    try lab.drive(cs, high: true)
    var config = TraceConfig(sources: [txPin, scl, sda, cs, mosi, miso].map(source))
    config.windowNS = 200_000_000
    try lab.armTrace(config)
    let uartBits = [false] + (0..<8).map { (0x55 >> $0) & 1 == 1 } + [true]
    for bit in uartBits {
        try lab.drive(txPin, high: bit)
        try lab.advance(milliseconds: 1)
    }
    try lab.drive(sda, high: false)
    for bit in (0..<9).reversed() {
        try lab.drive(scl, high: false)
        try lab.drive(sda, high: (0x140 >> bit) & 1 == 1)
        try lab.advance(milliseconds: 1)
        try lab.drive(scl, high: true)
        try lab.advance(milliseconds: 1)
    }
    try lab.drive(sda, high: true)
    try lab.drive(scl, high: false)
    try lab.drive(cs, high: false)
    for bit in (0..<8).reversed() {
        try lab.drive(mosi, high: (0x9f >> bit) & 1 == 1)
        try lab.drive(miso, high: (0xef >> bit) & 1 == 1)
        try lab.advance(milliseconds: 1)
        try lab.drive(scl, high: true)
        try lab.advance(milliseconds: 1)
        try lab.drive(scl, high: false)
    }
    try lab.drive(cs, high: true)
    try lab.advance(milliseconds: 1)
    try lab.stopTrace()
    let frame = try requireFrame(lab)
    try check(TraceDecoder.uart(frame.series(source(txPin)), baud: 1000).map(\.text) == ["0x55"], "UART 按位采集解码 0x55")
    let ack = TraceDecoder.i2c(frame, scl: source(scl), sda: source(sda)).first { !$0.samples.isEmpty }
    try check(ack?.samples.count == 9 && ack?.samples.last?.label == "ACK", "I²C 实采第九个时钟应答")
    let spiByte = TraceDecoder.spi(frame, sck: source(scl), mosi: source(mosi), miso: source(miso),
                                   cs: source(cs), mode: 0, msbFirst: true, activeHigh: false).first
    try check(spiByte?.samples.count == 8 && spiByte?.samples.first?.label == "1/1" &&
              spiByte?.samples.last?.time == spiByte?.end, "SPI 实采八个双向采样点")
    try check(TraceDecoder.i2c(frame, scl: source(scl), sda: source(sda)).map(\.text).prefix(3) ==
              ["START", "0x50 W ACK", "STOP"], "I²C 软件边沿解码 START、0x50 W ACK、STOP")
    try check(TraceDecoder.spi(frame, sck: source(scl), mosi: source(mosi), miso: source(miso), cs: source(cs),
                               mode: 0, msbFirst: true, activeHigh: false).map(\.text) == ["MOSI 9F  MISO EF"],
              "SPI 模式 0 软件边沿解码 MOSI 9F、MISO EF")
}

func benchmarkInstruments(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.inserted = false
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    try lab.advance(milliseconds: 100)
    func timedAdvance() throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        try lab.advance(milliseconds: 1_000)
        return ProcessInfo.processInfo.systemUptime - start
    }
    let baseline = try (0..<3).map { _ in try timedAdvance() }.sorted()[1]
    let pin = TraceSource.gpio(Pin("PD12")!)
    var config = TraceConfig(sources: [pin])
    config.windowNS = 1_000_000_000
    try lab.armTrace(config)
    let captured = try (0..<3).map { _ in try timedAdvance() }.sorted()[1]
    let begin = ProcessInfo.processInfo.systemUptime
    let frame = try requireFrame(lab)
    let duration = ProcessInfo.processInfo.systemUptime - begin
    let count = frame.events.count + frame.omitted
    let overhead = (captured / baseline - 1) * 100
    print("BENCH events \(count), oldest \(frame.events.first?.time ?? -1), newest \(frame.events.last?.time ?? -1)")
    print(String(format: "BENCH wall baseline %.3f s · trace %.3f s · overhead %.1f%% · preview %.1f ms",
                 baseline, captured, overhead, duration * 1000))
    try check(abs(count - 100_000) <= 1_000, "50 kHz PWM 在一虚拟秒内采集约 100,000 个 GPIO 边沿")
    try check(frame.omitted > 0 && frame.overwritten == 0, "预览明确报告省略的边沿，原始缓冲保留完整窗口")

    // 示波器 2.0：核对同批次全量原始帧重算、预览省略拦截与 320/960/1920 px 极值包络降采样
    if let fullFrame = try lab.fullTraceFrame() {
        let previewMeas = frame.measureScope(pin)
        let recomputedMeas = frame.measureScope(pin, fullFrameProvider: { fullFrame })
        let directFullMeas = fullFrame.measureScope(pin)
        let freqDelta = abs((recomputedMeas.frequencyHz ?? 0) - (directFullMeas.frequencyHz ?? 0))
        let rmsDelta = abs((recomputedMeas.totalRMSVolts ?? 0) - (directFullMeas.totalRMSVolts ?? 0))
        print(String(format: "BENCH scope2.0 raw=%d omitted=%d freq=%.2fHz delta=%.6fHz rmsDelta=%.6fV",
                     fullFrame.events.count, frame.omitted, recomputedMeas.frequencyHz ?? 0, freqDelta, rmsDelta))
        try check(previewMeas.integrity.reason == .previewOmitted && previewMeas.frequencyHz == nil,
                  "示波器 2.0：预览省略帧未重算前拒绝输出假频率")
        try check(recomputedMeas.usedFullRawRecord && recomputedMeas.integrity.isComplete
                  && fullFrame.events.count == count && freqDelta < 1e-6 && rmsDelta < 1e-9,
                  "示波器 2.0：同批次完整原始记录重算与直接全量测量完全一致")
        for width in [320, 960, 1920] {
            let dec = ScopeDisplayDecimator.decimate(
                series: fullFrame.series(pin), source: pin,
                window: fullFrame.start...fullFrame.end, pixelWidth: width
            )
            try check(!dec.segments.isEmpty && !dec.transitionMarkers.isEmpty,
                      "示波器 2.0：50 kHz 高密度边沿在 \(width) px 宽度下保留极值包络与跳变标记")
        }
    }

    for _ in 0..<4 { try lab.advance(milliseconds: 5_000) }
    try lab.stopTrace()
    let saturated = try requireFrame(lab)
    try check(saturated.overwritten > 0 && saturated.omitted > 0 && saturated.state == .complete,
              "持续采集超过 32 MiB 时报告覆盖数量，停止后保留最新窗口")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("trace-\(UUID()).csv")
    defer { try? FileManager.default.removeItem(at: file) }
    try lab.exportTrace(.csv, sources: [pin], to: file)
    let lines = try Data(contentsOf: file).reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
    try check(lines == saturated.events.count + saturated.omitted + 2, "CSV 导出完整原始窗口及基线，不受预览数量限制")
}
