import Foundation
import LabCore

func checkSmartLock(_ input: [String]) throws {
    let manual = input.contains("--pc4-high")
    let bars = input.contains("--lcd")
    var args = input.filter { $0 != "--pc4-high" && $0 != "--lcd" }
    var fingerprint = MG200Mode.off
    if let i = args.firstIndex(of: "--mg200") {
        guard args.indices.contains(i+1), let mode = MG200Mode(rawValue: args[i+1]),
              mode != .off, !bars, args.lastIndex(of: "--mg200") == i else {
            throw LabFailure("请选择 --mg200 normal|absent|stale|checksum|timeout，不与 --lcd 混用。")
        }
        fingerprint = mode
        args.removeSubrange(i...i+1)
    }
    let mgProbe = args.count == 1 && fingerprint != .off
    guard !bars || (args.count == 1 && !manual) else { throw LabFailure("--lcd 仅适用于内置彩条自检。") }
    guard !manual || args.count > 1 else { throw LabFailure("PC4 诊断需要指定固件。") }
    guard (1...3).contains(args.count) else {
        throw LabFailure("--smartlock <Renode.app> [固件.axf|elf|hex] [等价固件.hex]")
    }
    let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
    let fixture = args.count == 1 && !bars && !mgProbe
    let url: URL
    if fixture || bars || mgProbe {
        guard let probe = Board.asset(mgProbe ? "SmartLockMG200Probe" : bars ? "SmartLockLCDProbe" : "SmartLockProbe", "elf") else { throw LabFailure("缺少 F401 验证固件。") }
        url = probe
    } else {
        url = URL(fileURLWithPath: args[1])
    }
    let image = try SmartLockImage(url: url)
    print("\(image.name) · \(image.format) · \(image.count) B · MSP \(hex(image.initialSP)) · Reset \(hex(image.reset))")
    if args.count == 3 {
        let other = try SmartLockImage(url: URL(fileURLWithPath: args[2]))
        try check(image.bytes == other.bytes, "两份固件的 Flash 镜像一致")
    }
    let run = try SmartLockRun(install: install, image: image, milliseconds: fixture ? 35 : (mgProbe ? 100 : 1000), pulsePA0: fixture, raisePC4: manual, fingerprint: fingerprint)
    print(run.version)
    if let report = run.mg200 {
        print(report.summary)
        for line in report.transitions { print(line) }
        if mgProbe, let sample = run.samples.last {
            print("固件结果 \(hex(sample.ram0)) · USART6 中断接收 \(sample.ram4) B · IDLE \(sample.ram18)")
        }
    }
    if let path = ProcessInfo.processInfo.environment["SMARTLOCK_MG200_CSV"] {
        guard let report = run.mg200 else { throw LabFailure("导出指纹记录需要 --mg200 参数。") }
        try report.csv.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }
    if manual { print("人工输入 PC4 高电平 50 ms，未模拟语音应答") }
    for cmd in run.voiceCommands.prefix(32) { print(cmd.summary) }
    if let path = ProcessInfo.processInfo.environment["SMARTLOCK_CAPTURE"] {
        let url = URL(fileURLWithPath: path)
        guard !FileManager.default.fileExists(atPath: path) else { throw LabFailure("请使用未占用的捕获文件名。") }
        try run.saveTrace(to: url)
    }
    for row in run.samples {
        print(row.summary)
        print(row.lcd.summary)
        if fixture { print("ticks=\(row.ram0) EXTI0=\(row.ram4)") }
    }
    for (port,data) in [(1,run.uart1),(6,run.uart6)] {
        print("USART\(port) TX \(data.count) B · " + data.prefix(128).map { String(format: "%02X", $0) }.joined(separator: " "))
    }
    if !run.warnings.isEmpty { print(run.warnings) }
    if let path = ProcessInfo.processInfo.environment["SMARTLOCK_LCD_PNG"] {
        guard let lcd = run.samples.last?.lcd, lcd.writes > 0 else { throw LabFailure("没有可导出的像素。") }
        try lcd.png().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }
    if mgProbe {
        try run.validateMG200()
        try check(true, "MG200 · \(fingerprint.title) · 模拟应答与固件接收结果一致")
    } else if bars {
        guard let row = run.samples.last, row.exception == 0, run.warnings.isEmpty else {
            throw LabFailure("LCD 自检存在异常或告警。")
        }
        try row.lcd.validateBars()
        try check(true, "SPI2 LCD 六色条与 57600 个像素逐点一致")
    } else if fixture {
        try run.validateFixture()
        try check(true, "F401 向量回读、84 MHz、1 ms 节拍、PA0 上升沿唤醒与 PB8/PB9 低有效")
    } else {
        guard let last = run.samples.last, last.exception != 3, last.exception != 4,
              last.exception != 5, last.exception != 6 else { throw LabFailure("采样时 MCU 处于故障异常。") }
        print("冷启动采样结束，未验证整锁业务。")
    }
}
