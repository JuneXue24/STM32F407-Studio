import Foundation

public enum LineEnding: String, CaseIterable, Identifiable {
    case none = "无换行", cr = "CR", lf = "LF", crlf = "CRLF"
    public var id: String { rawValue }

    public func encode(_ string: String, hexMode: Bool, codec: SerialCodec = .automatic) throws -> Data {
        var result: Data
        if hexMode {
            result = try decodeHex(string, maximum: 4096)
        } else {
            result = try codec.encode(string)
        }
        switch self {
        case .none: break
        case .cr: result.append(13)
        case .lf: result.append(10)
        case .crlf: result.append(contentsOf: [13, 10])
        }
        guard result.count <= 4096 else { throw LabFailure("每次最多发送 4,096 个字节。") }
        return result
    }

    package func decodeHex(_ string: String, maximum: Int) throws -> Data {
        let digits = string.components(separatedBy: .whitespacesAndNewlines).joined()
        guard digits.count % 2 == 0, digits.count <= maximum * 2, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { throw LabFailure("HEX 请输入偶数个十六进制字符，例如 4C 45 44 31。") }
        var result = Data()
        var cursor = digits.startIndex
        while cursor < digits.endIndex {
            let next = digits.index(cursor, offsetBy: 2)
            result.append(UInt8(digits[cursor..<next], radix: 16)!)
            cursor = next
        }
        return result
    }

}

public struct BoardSnapshot: Sendable {
    public let leds: [Bool?]
    public let buzzer: Bool?
    public let keys: [Bool]
    public let pc: UInt32
    public let uart: [Data]
    public let uartLost: [Int]
}

public final class LabSession {
    let monitor: RenodeMonitor
    let directory: URL
    let settings: BoardOptions
    let rtosSessionID = UUID()
    private let rtosImage: Firmware
    var taskStateHistory = RTOSTaskStateHistory()
    var lastRTOSScan: RTOSScanResult?
    var diagnosisHistory = RTOSHistory()
    var hasTaskWatch = false
    lazy var switchRoutine = DebugWatch.functionRange("vTaskSwitchContext", in: rtosImage)
    var previousRTOSProbe: RTOSProbe?
    var rtosProbe: RTOSProbe?
    lazy var rtosDebug = Result { try RTOSDebugInfo(self.rtosImage) }
    lazy var rtosSymbols = Result { try RTOSSymbols(DebugWatch.ramObjects(self.rtosImage, sizes: RTOSSymbols.sizes)) }
    private var backupReady = false
    var debugWrites: [MemoryWriteEvent] = []
    var debugWritesLost = 0
    var memoryGuardHistory: [String: UInt64] = [:]
    var debugFrames: [DebugFrame] = []
    /// 跨函数单步（over/out）期间使用的临时断点，与用户断点严格隔离并在退出/异常时自动清理。
    public internal(set) var activeTemporaryBreakpoints: Set<UInt32> = []
    private var stepped = false
    public private(set) var running = false
    /// 暂停点单调递增序号：每次进入新的暂停边界时递增，确保不同时间点的快照不混拼。
    public private(set) var pauseSequence: UInt64 = 1
    public var firmwareSHA256: String { rtosImage.sha256 }
    public var version: String { monitor.version }
    public var log: String { monitor.transcript }

    func bumpPauseSequence() {
        pauseSequence &+= 1
    }

    /// A session is confined to the caller's serial executor.
    public init(install: RenodeInstallation, firmware: Firmware, options: BoardOptions = .init(), log progress: (String) -> Void = { _ in }) throws {
        guard firmware.profile == .xyd407 else { throw LabFailure("主工作台需要信盈达 F407 固件。其他型号请使用多开发板实验。") }
        self.settings = options
        self.rtosImage = firmware
        let fm = FileManager.default
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("xyd-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try install.prepare(directory: directory, boot: options.boot, lessonClock: options.lessons.contains { !$0.kind.isAnalog } ? options.lessonClock : nil,
                                canControllers: Set(options.canTransceivers.map { $0.config.controller }),
                                replaceEthernet: !options.ethernetPHYs.isEmpty,
                                replaceSPI3: options.i2sControllers.contains { $0.config.bus == .i2s3 },
                                dynamicClockTree: options.dynamicClockTree)
            try options.prepare(in: directory)
            try firmware.data.write(to: directory.appendingPathComponent("firmware.axf"), options: .atomic)
            monitor = try RenodeMonitor(install: install, directory: directory)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
        do {
            progress(version)
            var extras: [String] = []
            if options.lessons.contains(where: { !$0.kind.isAnalog }) { extras.append("XYDLesson") }
            if !options.rs485.isEmpty { extras.append("XYDRS485") }
            if !options.canTransceivers.isEmpty || !options.usbCANAdapters.isEmpty || !options.virtualCANNodes.isEmpty {
                extras.append("XYDCAN")
            }
            if !options.tmp102Sensors.isEmpty || !options.ina180Sensors.isEmpty || !options.ina219Sensors.isEmpty
                || !options.adxl345Sensors.isEmpty || !options.mpu6050Sensors.isEmpty
                || !options.voltageDividers.isEmpty || !options.motorBenches.isEmpty
                // XYDMotor.cs 中的实验台类型即使未实例化也要解析传感器类型。
                || !options.tb6612Drivers.isEmpty || !options.dcMotors.isEmpty
                || !options.motorEncoders.isEmpty || !options.dcPowerSupplies.isEmpty {
                extras.append("XYDSensors")
            }
            if !options.tb6612Drivers.isEmpty || !options.dcMotors.isEmpty || !options.motorEncoders.isEmpty
                || !options.dcPowerSupplies.isEmpty || !options.motorBenches.isEmpty {
                extras.append("XYDMotor")
            }
            if !options.externalSRAMs.isEmpty { extras.append("XYDExternalSRAM") }
            if !options.usbFlashDrives.isEmpty { extras.append("XYDUSBMSC") }
            if !options.powerCutControllers.isEmpty { extras.append("XYDPowerCut") }
            if !options.w5500Modules.isEmpty { extras.append("XYDW5500") }
            if !options.ethernetPHYs.isEmpty || !options.virtualSwitches.isEmpty { extras.append("XYDEthernet") }
            if !options.networkAssistants.isEmpty { extras.append("XYDNetDebug") }
            // 交换机的端口声明引用这两个服务类型，即使未配置服务也必须先载入其定义。
            if !options.mqttLabs.isEmpty || !options.virtualSwitches.isEmpty { extras.append("XYDMQTT") }
            if !options.modbusTCPServers.isEmpty || !options.virtualSwitches.isEmpty { extras.append("XYDModbusTCP") }
            if !options.virtualSwitches.isEmpty { extras.append("XYDVirtualSwitch") }
            if !options.i2sControllers.isEmpty || !options.inmp441Mics.isEmpty || !options.wm8978Codecs.isEmpty || !options.spectrumAnalyzers.isEmpty { extras.append("XYDI2S") }
            if !options.inmp441Mics.isEmpty { extras.append("XYDINMP441") }
            if !options.wm8978Codecs.isEmpty { extras.append("XYDWM8978") }
            if !options.spectrumAnalyzers.isEmpty { extras.append("XYDSpectrum") }
            for resource in (["XYDTrace", "XYDSyscfg", "XYDRCC", "XYDTimer", "XYDStorage", "XYDDisplay", "XYDUSB", "XYDWire", "XYDSdio"] + extras) { try command("include @\(resource).cs", timeout: 25) }
            try command("mach create \"XYD-F407\"")
            progress("载入 STM32F407 平台")
            try command("machine LoadPlatformDescription @STM32F407_XYD_V32.repl", timeout: 42)
            try command("sysbus.rx1 Attach")
            try command("sysbus.rx2 Attach")
            try command("sysbus LoadELF @firmware.axf", timeout: 20)
            let vector = try readWords([firmware.vectorAddress, firmware.vectorAddress + 4])
            guard vector == [firmware.stackPointer, firmware.resetVector] else {
                throw LabFailure("Renode 中的启动向量与导入的 AXF 不一致。")
            }
            try mountDevices()
            let bootVector: UInt32
            switch options.boot {
            case .flash, .sram:
                let range = options.boot == .flash ? Board.flash : Board.sram
                guard range.contains(firmware.vectorAddress) else { throw LabFailure("启动跳线与固件的向量表地址不匹配。") }
                bootVector = firmware.vectorAddress
            case .rom:
                try command("sysbus LoadBinary @boot.bin 0x1FFF0000")
                bootVector = 0x1fff0000
            }
            try command("sysbus.cpu VectorTableOffset \(hex(bootVector))")
            if options.boot != .flash {
                let vectors = try readWords([bootVector, bootVector+4])
                try command("sysbus.cpu SP \(hex(vectors[0]))")
                try command("sysbus.cpu PC \(hex(vectors[1]))")
            }
            try drive(Pin("PB2")!, high: options.boot == .sram)
            try restoreBackup()
            backupReady = true
            for key in Board.keys { try drive(key.pin, high: !key.activeHigh) }
        } catch {
            monitor.stop()
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        if backupReady { try? saveBackup() }
        monitor.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    public func start() throws {
        guard !running else { return }
        try setContinuous()
        try command("start")
        running = true
    }

    public func pause() throws {
        guard running else { return }
        try command("pause")
        running = false
        bumpPauseSequence()
    }

    public func step() throws {
        debugFrames.removeAll()
        try stepCPU()
        bumpPauseSequence()
    }

    func stepCPU() throws {
        try pause()
        try command("sysbus.cpu Step")
        stepped = true
        try command("pause")
    }

    public func advance(milliseconds: Int) throws {
        guard !running, (1...10_000).contains(milliseconds) else {
            throw LabFailure("请先暂停仿真，虚拟时间步长可设为 1–10,000 ms。")
        }
        try setContinuous()
        let period = String(format: "%d.%03d", milliseconds / 1000, milliseconds % 1000)
        try command("emulation RunFor \"\(period)\"", timeout: 35)
        bumpPauseSequence()
    }

    public func advance(microseconds: Int) throws {
        try advanceUS(microseconds)
    }

    func advanceUS(_ us: Int) throws {
        guard !running, (1...1_000_000).contains(us) else { throw LabFailure("无效的微秒步长。") }
        if us.isMultiple(of: 1000) { try advance(milliseconds: us / 1000); return }
        try setContinuous()
        let period = String(format: "0.%06d", us)
        try command("emulation RunFor \"\(period)\"", timeout: 35)
    }

    private func setContinuous() throws {
        debugFrames.removeAll()
        if stepped {
            try command("sysbus.cpu ExecutionMode Continuous")
            stepped = false
        }
    }

    public func drive(_ pin: Pin, high: Bool) throws {
        try command("sysbus.gpioPort\(pin.port) OnGPIO \(pin.number) \(high ? "true" : "false")")
    }

    public func key(_ key: Device, pressed: Bool) throws {
        try drive(key.pin, high: pressed == key.activeHigh)
    }

    public func pulse(_ key: Device, milliseconds: Int = 60) throws {
        let resume = running
        try pause()
        try self.key(key, pressed: true)
        do { try advance(milliseconds: milliseconds) }
        catch { try? self.key(key, pressed: false); throw error }
        try self.key(key, pressed: false)
        try advance(milliseconds: 10)
        if resume { try start() }
    }

    public func rotate(clockwise: Bool, dwellMS: Int = 5) throws {
        var config = EncoderConfiguration()
        config.dwellMS = dwellMS
        try rotate(clockwise: clockwise, config: config)
    }

    public func obstruct(_ pin: Pin, activeHigh: Bool, milliseconds: Int) throws {
        guard (1...10_000).contains(milliseconds) else { throw LabFailure("遮挡时间须为 1–10000 ms。") }
        let resume = running
        try pause()
        try drive(pin, high: activeHigh)
        do { try advance(milliseconds: milliseconds) }
        catch { try? drive(pin, high: !activeHigh); throw error }
        try drive(pin, high: !activeHigh)
        try advance(milliseconds: 1)
        if resume { try start() }
    }

    public func rotate(clockwise: Bool, config: EncoderConfiguration, count: Int = 1) throws {
        guard (1...20).contains(count) else { throw LabFailure("请选择 1–20 格。") }
        let transitions = try config.transitions(clockwise: clockwise)
        let resume = running
        try pause()
        for _ in 0..<count {
            for (pin, level) in transitions {
                try drive(pin, high: level)
                try advance(milliseconds: config.dwellMS)
            }
        }
        if resume { try start() }
    }

    public func send(_ bytes: Data, uart: Int) throws {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        for chunk in Array(bytes).chunks(of: 24) {
            let encoded = chunk.map { String(format: "%02X", $0) }.joined()
            try command("sysbus.uart\(uart)Capture Inject \"\(encoded)\"")
        }
    }

    public func snapshot() throws -> BoardSnapshot {
        let values = try readWords([0x40020800, 0x40020814, 0x40021000, 0x40021014, 0x40020010, 0x40021010])
        func output(_ device: Device, modes: UInt32, odr: UInt32) -> Bool? {
            guard (modes >> (device.pin.number * 2)) & 3 == 1 else { return nil }
            return ((odr >> device.pin.number) & 1 == 1) == device.activeHigh
        }
        let pc = try valuesFor("sysbus.cpu PC", count: 1)[0]
        let ports = try (1...2).map(drainUART)
        return BoardSnapshot(leds: Board.leds.map { output($0, modes: values[0], odr: values[1]) },
                             buzzer: output(Board.buzzer, modes: values[2], odr: values[3]),
                             keys: Board.keys.map { (($0.pin.port == "A" ? values[4] : values[5]) >> $0.pin.number) & 1 == 1 },
                             pc: pc, uart: ports.map { $0.0 }, uartLost: ports.map { $0.1 })
    }

    private func drainUART(_ uart: Int) throws -> (Data, Int) {
        let report = try tagged("sysbus.uart\(uart)Capture DrainBuffer", "BUFFER_").split(separator: " ")
        guard report.count == 2, let size = Int(report[0]), (0...SerialBytes.capacity).contains(size),
              let lost = Int(report[1]), lost >= 0 else { throw LabFailure("串口接收计数无效。") }
        if size == 0 { return (Data(), lost) }
        let file = directory.appendingPathComponent("rx\(uart).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try Data(contentsOf: file)
        guard data.count == size else { throw LabFailure("USART\(uart) 接收快照不完整。") }
        return (data, lost)
    }

    public func read(_ registers: [Register]) throws -> [UInt32: UInt32] {
        guard !registers.isEmpty else { return [:] }
        // 统一走分层目录去重批量读：重复地址只采一次，危险项与未映射地址不发起总线访问。
        let request = RegisterRefreshRequest(windowID: "session-read", addresses: registers.map(\.address))
        let result = try readRegisterBatch(requests: [request], chip: .xyd407)
        return result.freshValues
    }

    public func symbol(_ name: String) throws -> UInt32 {
        guard !name.isEmpty, name.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
        }) else { throw LabFailure("符号名称无效。") }
        return try valuesFor("sysbus GetSymbolAddress \"\(name)\"", count: 1)[0]
    }

    public func readRAMWord(_ address: UInt32) throws -> UInt32 {
        guard address.isMultiple(of: 4), Board.sram.contains(address) || Board.ccm.contains(address) else {
            throw LabFailure("请输入 SRAM 或 CCM 中的 4 字节对齐地址。")
        }
        return try readWords([address])[0]
    }

    public func writeRAMWord(_ address: UInt32, value: UInt32) throws {
        guard address.isMultiple(of: 4), Board.sram.contains(address) || Board.ccm.contains(address) else {
            throw LabFailure("请输入 SRAM 或 CCM 中的 4 字节对齐地址。")
        }
        try command("sysbus WriteDoubleWord \(hex(address)) \(hex(value))")
    }

    public func readRAMBytes(_ address: UInt32, count: Int) throws -> Data {
        try pausedRAM(address, count: count)
    }

    /// Reuse the session-private binary capture. Never read registers or cross RAM banks.
    func pausedRAM(_ ram: UInt32, count: Int) throws -> Data {
        guard !running, FlashComparison.validBuffer(ram, count: count) else {
            throw LabFailure("需要暂停仿真并指定完整的 SRAM 或 CCM 区间。")
        }
        let file = directory.appendingPathComponent("trace.ram")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        defer { try? FileManager.default.removeItem(at: file) }
        let size = try tagged("sysbus.trace CaptureRAM \(hex(ram)) \(count)", "RAM_")
        guard Int(size) == count else { throw LabFailure("读取 RAM 失败。") }
        let buffer = try Data(contentsOf: file)
        guard buffer.count == count else { throw LabFailure("RAM 快照不完整。") }
        return buffer
    }

    func readWords(_ addresses: [UInt32]) throws -> [UInt32] {
        // Short lines avoid AntShell wrapping commands and keep diagnostics readable.
        try addresses.chunks(of: 4).flatMap { batch in
            try valuesFor(batch.map { "sysbus ReadDoubleWord \(hex($0))" }.joined(separator: "; "), count: batch.count)
        }
    }

    @discardableResult
    func command(_ source: String, timeout: Double = 10) throws -> String {
        try monitor.command(source, timeout: timeout)
    }

    func valuesFor(_ source: String, count: Int) throws -> [UInt32] {
        let response = try command(source)
        let values = response.components(separatedBy: .newlines).compactMap { line -> UInt32? in
            let word = line.trimmingCharacters(in: .whitespaces)
            guard word.hasPrefix("0x") else { return nil }
            return UInt32(word.dropFirst(2), radix: 16)
        }
        guard values.count == count else { throw LabFailure("Renode 未返回所需数值。\n\(response.suffix(900))") }
        return values
    }
}

private extension Array {
    func chunks(of size: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: count, by: size).map { self[$0..<Swift.min($0 + size, count)] }
    }
}
