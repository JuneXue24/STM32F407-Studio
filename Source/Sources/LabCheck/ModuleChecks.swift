import Foundation
import LabCore

func checkModules(install: RenodeInstallation, fixture: Firmware) throws {
    let modules = try WiringValidator.validate([.template(.flameSensor), .template(.infraredSensor), .template(.rotaryEncoder)])
    let pins = modules.flatMap(\.assignments).map(\.pin)
    let sources = pins.map(TraceSource.gpio)
    let archive: TraceArchive
    do {
        let session = try LabSession(install: install, firmware: fixture)
        let initial = try session.initializeInputs(modules)
        try session.advance(milliseconds: 15)
        let idle = try session.pins(pins)
        try check(initial.active[modules[0].id] == false && pins.allSatisfy { idle[$0.description] == true },
                  "未触发时两个 DO 与编码器三线均为高")
        try session.armTrace(TraceConfig(sources: sources))
        try session.obstruct(pins[1], activeHigh: false, milliseconds: 12)
        try session.stopTrace()
        let frame = try requireFrame(session)
        let edges = frame.series(sources[1]).events
        try check(edges.count == 2 && edges[0].value == 0 && edges[1].value == 1 &&
                  edges[1].time - edges[0].time == 12_000_000, "PD2 遮挡双边沿相隔 12 ms 虚拟时间")
        archive = try session.archiveTrace()
        try session.drive(pins[4], high: false)
        try check(try session.pins([pins[4]])["PE12"] == false, "编码器 SW 低有效按下")
        try session.drive(pins[4], high: true)
        try check(try session.pins([pins[4]])["PE12"] == true, "编码器 SW 释放")
        var config = EncoderConfiguration()
        try session.rotate(clockwise: true, config: config, count: 3)
        config.reversed = true
        try session.rotate(clockwise: true, config: config, count: 2)
        try check(try session.readRAMWord(0x20000000) == 1, "编码器多格与反向配置到达固件 ISR")
        let timers = Register.all.filter { $0.name.hasPrefix("TIM") }
        let values = try session.read(timers)
        try check(values.count == timers.count, "安全读取 TIM1–TIM8 调试寄存器")
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    for format in [TraceExportFormat.csv, .vcd] {
        try archive.export(format, sources: sources, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        try check(text.contains("PD2"), "关闭 Renode 后离线导出 \(format.rawValue)")
    }
}
