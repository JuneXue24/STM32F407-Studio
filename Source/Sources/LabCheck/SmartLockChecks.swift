import Foundation
import LabCore

func checkSmartLock(_ input: [String]) throws {
    // Bundled signal probes have a fixed window and no optional injections.
    let signals: SmartLockSignalProbe?
    if input.contains("--signals") {
        guard input.count == 3, input[1] == "--signals",
              let mode = SmartLockSignalProbe(rawValue: input[2]) else {
            throw LabFailure("--signals continuous|stopped|matched|gpio|mismatch|switching 仅适用于内置双定时器自检，不能与其他参数混用。")
        }
        signals = mode
    } else {
        signals = nil
    }
    let observe = input.contains("--observe-tasks")
    let manual = input.contains("--pc4-high")
    let bars = input.contains("--lcd")
    var args = signals != nil ? Array(input.prefix(1)) : input.filter { $0 != "--pc4-high" && $0 != "--lcd" }
    let eeMedia = try SmartLockMedia(device: "eeprom", arguments: &args)
    let norMedia = try SmartLockMedia(device: "nor", arguments: &args)
    if let path = norMedia.destination, path.standardizedFileURL == eeMedia.destination?.standardizedFileURL {
        throw LabFailure("EEPROM 与 SPI Flash 必须使用不同的输出文件。")
    }
    var cutMS: Int?
    if let index = args.firstIndex(of: "--eeprom-cut-ms") {
        guard index > 0, args.lastIndex(of: "--eeprom-cut-ms") == index,
              args.indices.contains(index+1), let value = Int(args[index+1]), (1...1000).contains(value) else {
            throw LabFailure("--eeprom-cut-ms 仅限指定一次，范围 1–1000 ms。")
        }
        cutMS = value
        args.removeSubrange(index...index+1)
    }
    let observeIO = args.contains("--observe-io")
    if observeIO {
        guard args.firstIndex(of: "--observe-io") == args.lastIndex(of: "--observe-io"), !bars else {
            throw LabFailure("--observe-io 仅限单次指定，且需要外部固件。")
        }
        args.removeAll { $0 == "--observe-io" }
    }
    if observe {
        args.removeAll { $0 == "--observe-tasks" }
        guard input.filter({ $0 == "--observe-tasks" }).count == 1, !bars else {
            throw LabFailure("--observe-tasks 仅限单次指定，且需要课程 AXF / ELF。")
        }
    }
    func scenario<Mode: RawRepresentable & Equatable & CaseIterable>(_ flag: String, off: Mode) throws -> Mode where Mode.RawValue == String {
        guard let i = args.firstIndex(of: flag) else { return off }
        guard args.indices.contains(i+1), let mode = Mode(rawValue: args[i+1]),
              mode != off, !bars, args.lastIndex(of: flag) == i else {
            let choices = Mode.allCases.filter { $0 != off }.map(\.rawValue).joined(separator: "|")
            throw LabFailure("请选择 \(flag) \(choices)，不与 --lcd 混用。")
        }
        args.removeSubrange(i...i+1)
        return mode
    }
    let key1 = args.contains("--key1")
    args.removeAll { $0 == "--key1" }
    let fingerprint = try scenario("--mg200", off: MG200Mode.off)
    let reader = try scenario("--rc522", off: RC522Mode.off)
    let keypad = try scenario("--keypad", off: KeypadMode.off)
    let eeprom = try scenario("--eeprom", off: SmartEEPROMMode.off)
    let voice = try scenario("--voice", off: NV400Mode.off)
    guard !manual || voice == .off else { throw LabFailure("--pc4-high 与 --voice 不能混用。") }
    let nor = try scenario("--nor", off: SmartNORMode.off)
    let voiceProbe = args.count == 1 && voice != .off
    let norProbe = args.count == 1 && nor != .off
    let eeProbe = args.count == 1 && eeprom != .off
    let keyProbe = args.count == 1 && keypad != .off
    let mgProbe = args.count == 1 && fingerprint != .off
    let rfProbe = args.count == 1 && reader != .off
    let probeCount = [mgProbe, rfProbe, keyProbe, eeProbe, norProbe, voiceProbe].filter { $0 }.count
    guard probeCount <= 1, !key1 || (args.count > 1 && reader != .off) else {
        throw LabFailure("内置探针限选一种。--key1 仅用于带 --rc522 场景的用户固件。")
    }
    guard !bars || (args.count == 1 && !manual) else { throw LabFailure("--lcd 仅适用于内置彩条自检。") }
    guard !observeIO || args.count > 1 else { throw LabFailure("--observe-io 需要指定 AXF / ELF / HEX。") }
    guard !observe || args.count > 1 else { throw LabFailure("--observe-tasks 需要课程 AXF / ELF。") }
    guard !manual || args.count > 1 else { throw LabFailure("PC4 诊断需要指定固件。") }
    guard (1...3).contains(args.count) else {
        throw LabFailure("--smartlock <Renode.app> [固件.axf|elf|hex] [等价固件.hex]")
    }
    let muxPath = ProcessInfo.processInfo.environment["SMARTLOCK_MUX_CSV"]
    if let muxPath {
        guard signals != nil || observeIO else {
            throw LabFailure("导出复用记录需要 --signals 或 --observe-io。")
        }
        guard (muxPath as NSString).pathExtension.lowercased() == "csv",
              !FileManager.default.fileExists(atPath: muxPath) else {
            throw LabFailure("请使用未占用的 .csv 文件名导出复用记录。")
        }
    }
    if cutMS != nil {
        guard args.count > 1, eeMedia.destination != nil, eeprom.capacity != nil, !manual, !key1 else {
            throw LabFailure("--eeprom-cut-ms 需要教学固件、已连接 EEPROM、--eeprom-out，不能叠加人工输入。")
        }
    }
    let eeSeed = try eeMedia.seed(capacity: eeprom.capacity, bundled: eeProbe)
    let norSeed = try norMedia.seed(capacity: nor.capacity, bundled: norProbe)
    let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
    let fixture = args.count == 1 && signals == nil && !bars && probeCount == 0
    let url: URL
    let duration: Int
    if args.count == 1 {
        let name: String
        if let signals { (name, duration) = (signals.asset, 1000) }
        else if voiceProbe { (name, duration) = ("SmartLockVoiceProbe", 260) }
        else if norProbe { (name, duration) = ("SmartLockNORProbe", 60) }
        else if eeProbe { (name, duration) = ("SmartLockEEPROMProbe", 40) }
        else if keyProbe { (name, duration) = ("SmartLockKeypadProbe", keypad.probeDurationMS) }
        else if rfProbe { (name, duration) = ("SmartLockRC522Probe", 100) }
        else if mgProbe { (name, duration) = ("SmartLockMG200Probe", 100) }
        else if bars { (name, duration) = ("SmartLockLCDProbe", 1000) }
        else { (name, duration) = ("SmartLockProbe", 35) }
        guard let probe = Board.asset(name, "elf") else { throw LabFailure("缺少 F401 验证固件。") }
        url = probe
    } else {
        url = URL(fileURLWithPath: args[1])
        duration = cutMS ?? 1000
    }
    let image = try SmartLockImage(url: url)
    print("\(image.name) · \(image.format) · \(image.count) B · MSP \(hex(image.initialSP)) · Reset \(hex(image.reset))")
    if args.count == 3 {
        let other = try SmartLockImage(url: URL(fileURLWithPath: args[2]))
        try check(image.bytes == other.bytes, "两份固件的 Flash 镜像一致")
    }
    let run = try SmartLockRun(install: install, image: image, milliseconds: duration, pulsePA0: fixture,
                               raisePC4: manual, fingerprint: fingerprint, reader: reader, key1: key1,
                               keypadMode: keypad, eepromMode: eeprom, norMode: nor, voiceMode: voice,
                               observeTasks: observe, observeIO: signals != nil || observeIO, eepromSeed: eeSeed,
                               norSeed: norSeed, cutEEPROMPower: cutMS != nil)
    print(run.version)
    if let cut = run.eepromCut {
        print("EEPROM 模拟掉电 · \(duration) ms · " + cut.summary)
    }
    for line in run.internalIO?.lines ?? [] { print(line) }
    for item in run.taskObservations { print(item.summary) }
    if key1 { print("人工输入 PC13 高，启动采样后 PA0 高 50 ms，释放 350 ms") }
    if let report = run.voice {
        print(report.summary)
        for event in report.events.prefix(32) { print(event.summary) }
    }
    if let report = run.nor {
        print(report.summary)
        print(report.details)
    }
    if let report = run.eeprom { print(report.summary) }
    if let report = run.keypad { print(report.summary) }
    if let report = run.rfid {
        print(report.summary)
        for line in report.details { print(line) }
    }
    if let path = ProcessInfo.processInfo.environment["SMARTLOCK_RC522_CSV"] {
        guard let report = run.rfid else { throw LabFailure("导出读卡记录需要 --rc522。") }
        try report.csv.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }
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
    if let signals {
        try signals.validate(run)
        try check(true, "双定时器 · \(signals.title) · TIM3 / TIM2 与 USART2 隔离检查通过")
    } else if voiceProbe {
        try run.validateVoice()
        if let row = run.samples.last {
            print("探针结果 \(hex(row.ram0)) · PC4 采样位 \(row.ram4) · 合成任务标记 \(row.ram18)")
        }
        try check(true, "NV400F · \(voice.title) · 合成探针与反馈一致")
    } else if norProbe {
        guard let report = run.nor, let row = run.samples.last else { throw LabFailure("缺少 SPI Flash 记录。") }
        print("固件结果 \(hex(row.ram0)) · 读回 JEDEC \(hex(row.ram4)) · 边界校验 \(hex(row.ram18))")
        try report.validateProbe(row, warnings: run.warnings)
        try check(true, "SPI Flash · \(nor.title) · PA4 片选与固件结果一致")
    } else if eeProbe {
        guard let report = run.eeprom, let row = run.samples.last else { throw LabFailure("缺少 EEPROM 记录。") }
        print("固件结果 \(hex(row.ram0)) · 页首 \(hex(row.ram4)) · 跨界 \(hex(row.ram18))")
        try report.validateProbe(row, warnings: run.warnings)
        try check(true, "EEPROM · \(eeprom.title) · PA8 / PC9 与固件结果一致")
    } else if keyProbe {
        guard let report = run.keypad, let row = run.samples.last else { throw LabFailure("缺少键盘记录。") }
        print("固件结果 \(hex(row.ram0)) · 顺序校验 \(hex(row.ram4)) · 释放 \(row.ram18) 次")
        try report.validateProbe(row, warnings: run.warnings)
        try check(true, "CY8CMBR3116 · \(keypad.title) · I²C1 与固件结果一致")
    } else if rfProbe {
        guard let report = run.rfid, let row = run.samples.last else { throw LabFailure("缺少读卡记录。") }
        print("固件结果 \(hex(row.ram0)) · UID \(hex(row.ram4)) · 轮询 \(row.ram18) 次")
        try report.validateProbe(row, warnings: run.warnings)
        try check(true, "MFRC522 · \(reader.title) · SPI3 事件与固件结果一致")
    } else if mgProbe {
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
    try eeMedia.export(run.eepromImage)
    try norMedia.export(run.norImage)
    if let muxPath {
        guard let io = run.internalIO else { throw LabFailure("未取得复用记录。") }
        try io.muxCSV.write(to: URL(fileURLWithPath: muxPath), options: .withoutOverwriting)
    }
}
