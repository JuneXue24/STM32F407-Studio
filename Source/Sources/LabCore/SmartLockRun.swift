import Foundation

public struct SmartLockSample: Sendable {
    public let milliseconds: Int
    public let pc, paIDR, pbMode, pbODR, reload, ram0, ram4, exception: UInt32
    public let hclk: UInt32?

    public let lcd: SmartLockLCD
    public let pc4: Bool
    public let ram18: UInt32
    public var pa0: Bool { paIDR & 1 != 0 }
    public var red: Bool? { led(8) }
    public var green: Bool? { led(9) }

    private func led(_ pin: Int) -> Bool? {
        guard (pbMode >> (pin * 2)) & 3 == 1 else { return nil }
        return pbODR & (1 << pin) == 0
    }

    public var summary: String {
        func state(_ on: Bool?) -> String { on.map { $0 ? "亮" : "灭" } ?? "非输出" }
        let clock = hclk.map { String($0 / 1000) + " kHz" } ?? "待核"
        return "\(milliseconds) ms · PC \(hex(pc)) · HCLK \(clock) · PA0 \(pa0 ? 1 : 0) · PC4 \(pc4 ? 1 : 0) · PB8 红\(state(red)) · PB9 绿\(state(green)) · SysTick LOAD \(reload) · 异常号 \(exception)"
    }
}

public struct SmartLockRun: Sendable {
    public let samples: [SmartLockSample]
    public let uart1, uart6: Data
    public let voice: NV400Report?
    public let voiceSteps: [VoiceCheckpoint]
    public let internalIO: SmartLockIO?
    public let taskObservations: [SmartLockEntry]
    public let nor: SmartNORReport?
    public let eeprom: SmartEEPROMReport?
    public let eepromCut: SmartEEPROMCut?
    /// Available only when an explicit teaching image was supplied.
    public let eepromImage, norImage: Data?
    public let keypad: KeypadReport?
    public static let cardTimes = [1, 6, 11]
    public let rfid: RC522Report?
    public let key1Injected: Bool
    public static let touchTimes = [1, 5, 7, 11, 13, 17]
    public let manualTouches: Bool
    public let mg200: MG200Report?
    public let warnings: String
    public let version: String
    public let trace: TraceFrame
    public let pc4Injected, pa0Injected: Bool

    private static func lessonImage(_ original: SmartLockImage, guided: Bool) throws -> SmartLockImage {
        guard guided else { return original }
        guard let url = Board.asset("SmartLockCardLesson", "elf") else { throw LabFailure("未找到合成读卡练习。") }
        return try SmartLockImage(url: url)
    }

    /// A bounded, isolated cold boot. Input changes occur only at stopped virtual-time boundaries.
    public init(install: RenodeInstallation, image: SmartLockImage, milliseconds: Int,
                pulsePA0: Bool, raisePC4: Bool = false, fingerprint: MG200Mode = .off,
                reader: RC522Mode = .off, key1: Bool = false, keypadMode: KeypadMode = .off,
                eepromMode: SmartEEPROMMode = .off, norMode: SmartNORMode = .off,
                voiceMode: NV400Mode = .off, observeTasks: Bool = false, observeIO: Bool = false,
                eepromSeed: Data? = nil, norSeed: Data? = nil,
                cutEEPROMPower: Bool = false, touchInput: (@Sendable (Int) throws -> Void)? = nil,
                cardInput: (@Sendable (Int) throws -> Void)? = nil,
                practice: KeypadPractice? = nil, keyInput: (@Sendable (Int) throws -> Void)? = nil,
                voiceInput: (@Sendable (Int, VoiceCheckpoint) throws -> Void)? = nil,
                practiceWrite: PracticeOutcome? = nil) throws {
        if practiceWrite != nil {
            guard let url = Board.asset("SmartLockPracticeEEPROM", "elf"),
                  try SmartLockImage(url: url).bytes == image.bytes, cardInput == nil,
                  let seed = eepromSeed, seed.allSatisfy({ $0 == 0xff }),
                  eepromMode == .c02 || eepromMode == .c04 else { throw LabFailure("仅允许向空白练习副本写入。") }
        }
        guard voiceInput == nil || (voiceMode != .off && milliseconds == 260 && !pulsePA0 &&
                !raisePC4 && !key1 && !cutEEPROMPower && touchInput == nil && cardInput == nil && keyInput == nil)
        else { throw LabFailure("分步反馈仅支持独立 NV400F 语音自检。") }
        guard (practice == nil) == (keyInput == nil),
              practice == nil || (keypadMode == .sweep && milliseconds == 160 && !pulsePA0 && !key1
                && !raisePC4 && !cutEEPROMPower && cardInput == nil && touchInput == nil) else {
            throw LabFailure("分步按键需要独立的键盘自检配置。")
        }
        let image = try Self.lessonImage(image, guided: cardInput != nil)
        guard cardInput == nil || (reader == .card && milliseconds == 100 && !key1 && !pulsePA0
            && !raisePC4 && !cutEEPROMPower && touchInput == nil && fingerprint == .off) else {
            throw LabFailure("分步读卡需要独立教学配置。")
        }
        manualTouches = touchInput != nil
        guard !manualTouches || (fingerprint == .normal && milliseconds == 100 && !pulsePA0 && !key1
            && !raisePC4 && !cutEEPROMPower) else { throw LabFailure("手动按放需要 MG200 正常自检配置。") }
        guard !cutEEPROMPower || (eepromSeed != nil && !pulsePA0 && !raisePC4 && !key1) else {
            throw LabFailure("EEPROM 掉电实验要求单次推进并提供教学镜像。")
        }
        if let seed = norSeed, seed.count != norMode.capacity {
            throw LabFailure("SPI Flash 镜像容量与所选型号不符，或设备未连接。")
        }
        if let seed = eepromSeed, seed.count != eepromMode.capacity {
            throw LabFailure("EEPROM 镜像容量与所选型号不符，或设备未连接。")
        }
        let entries = observeTasks ? image.taskEntries : [:]
        guard !observeTasks || !entries.isEmpty else {
            throw LabFailure("任务入口观测需要带有可识别函数符号的 F401 AXF / ELF。")
        }
        guard !raisePC4 || voiceMode == .off else { throw LabFailure("手动 PC4 与 NV400F 模型不能同时接入。") }
        guard !key1 || (reader != .off && !pulsePA0) else { throw LabFailure("读卡按键需要 MFRC522，不能叠加 PA0 脉冲。") }
        key1Injected = key1
        pc4Injected = raisePC4
        pa0Injected = pulsePA0
        guard (1...1000).contains(milliseconds) else { throw LabFailure("启动时长限 1–1000 ms。") }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("smartlock-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        var models = ["XYDTrace", "XYDSyscfg", "XYDTimer", "XYDRCC", "XYDSmartLCD"]
        if observeIO { models += ["XYDTransmitCount", "XYDSmartActivity"] }
        if observeTasks { models.append("XYDStartup") }
        if fingerprint != .off { models.append("XYDMG200") }
        if reader != .off { models.append("XYDMFRC522") }
        if keypadMode != .off { models.append("XYDKeypad") }
        if eepromMode != .off { models.append("XYDSmartEEPROM") }
        if voiceMode != .off { models.append("XYDNV400F") }
        if norMode != .off { models.append("XYDStorage") }
        for name in models + ["SmartLockF401"] {
            let ext = name == "SmartLockF401" ? "repl" : "cs"
            guard let resource = Board.asset(name, ext) else { throw LabFailure("缺少资源 " + name) }
            try fm.copyItem(at: resource, to: root.appendingPathComponent(name + "." + ext))
        }
        let platformURL = root.appendingPathComponent("SmartLockF401.repl")
        var platform = try String(contentsOf: platformURL, encoding: .utf8)
        if fingerprint != .off {
            platform += """

            mg200: Lab.XYDMG200 @ sysbus
                uart: usart6
                scenario: "\(fingerprint.rawValue)"
                Detect -> gpioPortC@0
            gpioPortC:
                1 -> mg200@0

            """
        }
        if reader != .off {
            platform += """

            rfid: Lab.XYDMFRC522 @ spi3
                scenario: "\(cardInput == nil ? reader.rawValue : "lesson")"
            gpioPortA:
                15 -> rfid@0
            gpioPortD:
                2 -> rfid@1

            """
        }
        if keypadMode != .off {
            platform += """

            keypad: Lab.XYDKeypad @ sysbus 0x40005400
                scenario: "\(practice == nil ? keypadMode.rawValue : "guided")"
            gpioPortA:
                1 -> keypad@0

            """
        }
        if eepromMode != .off {
            platform += """

            eeprom: Lab.XYDSmartEEPROM @ sysbus
                port: gpioPortC
                scenario: "\(eepromMode.rawValue)"
            gpioPortA:
                8 -> eeprom@0
            gpioPortC:
                9 -> eeprom@1

            """
        }
        platform += norMode.platform
        platform += voiceMode.platform
        if observeIO {
            platform = platform.replacingOccurrences(
                of: "gpioPortB: GPIOPort.STM32_GPIOPort @ sysbus <0x40020400, +0x400>",
                with: "gpioPortB: Lab.XYDSmartPortB @ sysbus <0x40020400, +0x400>\n    observer: activity")
            platform += SmartLockIO.platform
        }
        if observeTasks { platform += "\nstartup: Lab.XYDStartup @ sysbus\n" }
        try platform.write(to: platformURL, atomically: true, encoding: .utf8)
        try image.bytes.write(to: root.appendingPathComponent("flash.bin"))
        if let seed = eepromSeed {
            try seed.write(to: root.appendingPathComponent("eeprom-seed.bin"), options: .withoutOverwriting)
        }
        let norFile = root.appendingPathComponent("smart-nor.bin")
        if let seed = norSeed {
            try seed.write(to: norFile, options: .withoutOverwriting)
        }
        let monitor = try RenodeMonitor(install: install, directory: root)
        defer { monitor.stop() }
        version = monitor.version
        func send(_ command: String) throws {
            _ = try monitor.command(command, timeout: 35)
        }
        func read(_ commands: [String]) throws -> [UInt32] {
            let result = try monitor.command(commands.joined(separator: "; "))
            let words = result.components(separatedBy: .newlines).compactMap { line -> UInt32? in
                let value = line.trimmingCharacters(in: .whitespaces)
                return value.hasPrefix("0x") ? UInt32(value.dropFirst(2), radix: 16) : nil
            }
            guard words.count == commands.count else { throw LabFailure("F401 寄存器采样不完整。") }
            return words
        }
        for name in models { try send("include @\(name).cs") }
        try send("mach create \"smartlock\"")
        try send("machine LoadPlatformDescription @SmartLockF401.repl")
        if eepromMode != .off { try send("sysbus.eeprom Attach") }
        if eepromSeed != nil { try send("sysbus.eeprom RestoreImage") }
        if norSeed != nil { try send("sysbus.spi1.nor UseFile @smart-nor.bin") }
        try send("sysbus LoadBinary @flash.bin 0x08000000")
        guard try read(["sysbus ReadDoubleWord 0x08000000","sysbus ReadDoubleWord 0x08000004"]) ==
                [image.initialSP,image.reset] else { throw LabFailure("Renode 回读启动向量不一致。") }
        if let practiceWrite {
            try send("sysbus WriteDoubleWord 0x20000020 " + String(practiceWrite.rawValue))
        }
        try send("sysbus.cpu VectorTableOffset 0x08000000")
        try send("sysbus.cpu SP " + hex(image.initialSP))
        try send("sysbus.cpu PC " + hex(image.reset))
        for address in entries.values.sorted() { try send("sysbus.startup Watch " + hex(address)) }
        let addresses: [UInt32] = [0x40020010,0x40020400,0x40020414,0xe000e014,
                                   0x20000000,0x20000004,0xe000ed04,0x40023800,0x40023804,0x40023808,0x40020810,0x20000018]
        // Capture only the three output lines routed by SmartLockF401.repl.
        try send("sysbus.trace Arm \"24,25,37:8192:0:0:37:0:0:2000000000:50\"")
        var rows = [SmartLockSample]()
        var lcd = SmartLockLCD()
        var elapsed = 0
        func advance(_ ms: Int, high: Bool) throws {
            try Task.checkCancellation()
            try send("sysbus.gpioPortA OnGPIO 0 " + (high ? "true" : "false"))
            try send(String(format: "emulation RunFor \"%d.%03d\"", ms/1000, ms%1000))
            elapsed += ms
            let w = try read(["sysbus.cpu PC"] + addresses.map { "sysbus ReadDoubleWord " + hex($0) })
            let clock = ClockTree(cr: w[8], pllcfgr: w[9], cfgr: w[10], hseHz: 25_000_000)
            let file = root.appendingPathComponent("lcd.bin")
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            try send("sysbus.spi2.lcd Snapshot")
            try lcd.consume(Data(contentsOf: file))
            rows.append(SmartLockSample(milliseconds: elapsed, pc: w[0], paIDR: w[1], pbMode: w[2],
                pbODR: w[3], reload: w[4], ram0: w[5], ram4: w[6], exception: w[7] & 511, hclk: clock.ahb, lcd: lcd, pc4: w[11] & 16 != 0, ram18: w[12]))
        }
        if key1 { try send("sysbus.gpioPortC OnGPIO 13 true") }
        if let touchInput {
            try send("sysbus.mg200 BeginLesson")
            for (step, time) in Self.touchTimes.enumerated() {
                try advance(time - elapsed, high: false)
                try touchInput(step)
                try send("sysbus.mg200 LessonTouch " + (step.isMultiple(of: 2) ? "true" : "false"))
            }
            try send("sysbus.mg200 EndLesson")
        }
        if let cardInput {
            try advance(1, high: false)
            for step in Self.cardTimes.indices {
                try cardInput(step)
                try send("sysbus.spi3.rfid GuidedCard " + (step == 1 ? "false" : "true"))
                try send("sysbus WriteDoubleWord 0x20000020 " + String(step + 1))
                try advance(5, high: false)
                guard try read(["sysbus ReadDoubleWord 0x20000024"]) == [UInt32(step + 1)],
                      let row = rows.last, row.exception == 0,
                      row.ram0 == (step == 1 ? 1 : 0x522), row.ram4 == (step == 1 ? 0 : 0x12345678),
                      row.ram18 == (step == 1 ? 1 : 4) else {
                    throw LabFailure("读卡练习第 \(step + 1) 次扫描未收到预期固件确认。")
                }
            }
        }
        if let practice, let keyInput {
            for (step, time) in KeypadPractice.times.enumerated() {
                try advance(time - elapsed, high: false)
                guard let row = rows.last, row.ram4 == (step == 0 ? 0 : practice.mask),
                      row.ram18 == 0, row.ram0 == 0 else { throw LabFailure("按键保持期间出现额外变化。") }
                try keyInput(step)
                if step == 0 { try send("sysbus.keypad SetPracticeMask " + String(practice.mask)) }
                if step == 2 { try send("sysbus.keypad SetPracticeMask 0") }
            }
        }
        func snapshotVoice() throws -> NV400Report {
            let file = root.appendingPathComponent("voice.bin")
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            try send("sysbus.voice Snapshot")
            return try NV400Report(mode: voiceMode, snapshot: Data(contentsOf: file))
        }
        var checkpoints = [VoiceCheckpoint]()
        if let voiceInput {
            for (index, time) in VoiceCheckpoint.times(voiceMode).enumerated() {
                try advance(time - elapsed, high: false)
                guard let row = rows.last else { throw LabFailure("缺少语音检查点。") }
                let point = try VoiceCheckpoint(sample: row, feedback: snapshotVoice())
                checkpoints.append(point)
                try voiceInput(index, point)
            }
        }
        voiceSteps = checkpoints
        try advance(milliseconds - elapsed, high: false)
        if pulsePA0 {
            try advance(10, high: true)
            try advance(10, high: false)
        }
        if raisePC4 {
            try send("sysbus.gpioPortC OnGPIO 4 true")
            try advance(50, high: false)
        }
        if key1 {
            try advance(50, high: true)
            try advance(350, high: false)
        }
        if reader != .off {
            try send("sysbus.spi3.rfid Snapshot")
            rfid = try RC522Report(mode: reader, snapshot: Data(contentsOf: root.appendingPathComponent("rfid.bin")), guided: cardInput != nil)
        } else {
            rfid = nil
        }
        if fingerprint != .off {
            try send("sysbus.mg200 Snapshot")
            mg200 = try MG200Report(mode: fingerprint, snapshot: Data(contentsOf: root.appendingPathComponent("mg200.bin")), manual: manualTouches)
        } else {
            mg200 = nil
        }
        if keypadMode != .off {
            try send("sysbus.keypad Snapshot")
            keypad = try KeypadReport(mode: keypadMode, snapshot: Data(contentsOf: root.appendingPathComponent("keypad.bin")), practice: practice)
        } else {
            keypad = nil
        }
        if cutEEPROMPower {
            eepromCut = try SmartEEPROMCut(response: monitor.command("sysbus.eeprom PowerCut"))
        } else { eepromCut = nil }
        if eepromMode != .off {
            try send("sysbus.eeprom Snapshot")
            eeprom = try SmartEEPROMReport(mode: eepromMode, snapshot: Data(contentsOf: root.appendingPathComponent("eeprom.bin")))
        } else {
            eeprom = nil
        }
        if let seed = eepromSeed {
            try send("sysbus.eeprom SaveImage")
            let output = try Data(contentsOf: root.appendingPathComponent("eeprom-result.bin"))
            guard output.count == seed.count, !eepromMode.writeProtected || seed == output else {
                throw LabFailure("EEPROM 镜像长度或写保护检查失败。")
            }
            eepromImage = output
        } else { eepromImage = nil }
        if norMode != .off {
            let reply = try monitor.command("sysbus.spi1.nor Counters")
            nor = try SmartNORReport(mode: norMode, reply: reply)
        } else {
            nor = nil
        }
        // XYDNor commits only completed program/erase operations to the session copy.
        if let seed = norSeed {
            let output = try Data(contentsOf: norFile)
            guard output.count == seed.count else { throw LabFailure("SPI Flash 镜像长度不符。") }
            norImage = output
        } else { norImage = nil }
        if voiceMode != .off {
            voice = try snapshotVoice()
        } else {
            voice = nil
        }
        samples = rows
        if observeIO {
            // Reuse GPIOB_MODER from the same stopped instant. AFRL is read
            // only on request, without reading an input or consuming data.
            guard let last = rows.last, last.milliseconds == elapsed else {
                throw LabFailure("F401 缺少同一时刻的 GPIOB 采样。")
            }
            let afrl = try read(["sysbus ReadDoubleWord 0x40020420"])[0]
            internalIO = try SmartLockIO(response: monitor.command(SmartLockIO.command), milliseconds: elapsed,
                                         pbMode: last.pbMode, pbAFRL: afrl)
        } else { internalIO = nil }
        if observeTasks {
            let response = try monitor.command("sysbus.startup Snapshot")
            taskObservations = try SmartLockEntry.parse(response, entries: entries, milliseconds: elapsed)
        } else { taskObservations = [] }
        try send("sysbus.trace Stop")
        try send("sysbus.trace Snapshot 0")
        trace = try TraceRecording(url: root.appendingPathComponent("trace.bin")).frame
        func drain(_ port: Int, file: String) throws -> Data {
            let reply = try monitor.command("sysbus.uart\(port)Capture DrainBuffer")
            guard let line = reply.components(separatedBy: .newlines).first(where: { $0.hasPrefix("BUFFER_") })
            else { throw LabFailure("USART\(port) 采集响应缺失。") }
            let values = line.dropFirst(7).split(separator: " ").compactMap { Int($0) }
            guard values.count == 2, values[1] == 0 else { throw LabFailure("USART\(port) 缓冲区溢出或格式错误。") }
            if values[0] == 0 { return Data() }
            let data = try Data(contentsOf: root.appendingPathComponent(file))
            guard data.count == values[0] else { throw LabFailure("串口采集长度不匹配。") }
            return data
        }
        uart1 = try drain(1, file: "rx1.bin")
        // The shared UARTCapture uses rx2.bin for its second endpoint.
        uart6 = try drain(6, file: "rx2.bin")
        warnings = monitor.transcript.components(separatedBy: .newlines).filter {
            $0.contains("[WARNING]") && !$0.contains("Translation cache size")
        }.joined(separator: "\n")
    }

    public func validateFixture() throws {
        guard samples.count == 3, samples.map(\.milliseconds) == [35,45,55],
              samples.allSatisfy({ $0.hclk == 84_000_000 && $0.reload == 83_999 && $0.exception == 0 }),
              samples.map(\.pa0) == [false,true,false],
              samples.map(\.red) == [true,false,false], samples.map(\.green) == [false,true,true],
              samples.map(\.ram4) == [0,1,1], (33...35).contains(samples[0].ram0),
              samples[1].ram0 == samples[0].ram0 + 10, samples[2].ram0 == samples[1].ram0 + 10,
              warnings.isEmpty else { throw LabFailure("F401 自检未通过，请核对时钟、GPIO、EXTI、节拍和告警。") }
    }
}
