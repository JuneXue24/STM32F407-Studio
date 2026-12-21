import Foundation

#if canImport(CryptoKit)
public struct BoardReading: Sendable {
    public let id: UUID
    public let name: String
    public let pc: UInt32
    public let marker: UInt32
    public let reply: UInt32
    public let led: Bool?
    public let ledPin: String

    public var description: String {
        let state = led.map { $0 ? "亮" : "灭" } ?? "非输出"
        return "\(name) · PC \(hex(pc)) · \(ledPin) \(state)\nSRAM +0 \(hex(marker))   +4 \(hex(reply))"
    }
}

public struct F103PeripheralTrialResult: Sendable {
    public let telemetry: F103PeripheralTelemetry
    public let rcc: F103RCCSnapshot
    public let afio: F103AFIOSnapshot
    public let dma: F103DMASnapshot
    public let adc: F103ADCSnapshot
    public let spi: F103SPISnapshot
    public let i2c: F103I2CSnapshot
    public let timer2: TimerBaseSnapshot
    public let audit: F103PeripheralAuditResult
}

extension BoardNetwork {
    private static func loadF103Extensions(into dir: URL, send: (String) throws -> Void) throws {
        let fm = FileManager.default
        for name in ["XYDTrace", "XYDTimer", "XYDF103"] {
            guard let res = Board.asset(name, "cs") else {
                throw LabFailure("缺少 F103 外设扩展脚本 \(name).cs。")
            }
            let dst = dir.appendingPathComponent("\(name).cs")
            if !fm.fileExists(atPath: dst.path) {
                try fm.copyItem(at: res, to: dst)
            }
            try send("include @\(name).cs")
        }
    }

    /// 一次试验只创建一个 Renode 进程。所有节点就绪后才推进虚拟时间。
    public func run(install: RenodeInstallation, milliseconds: Int) throws -> [BoardReading] {
        try validate()
        guard !nodes.isEmpty, (1...10000).contains(milliseconds) else {
            throw LabFailure("请添加开发板，并选择 1–10000 ms 的实验时长。")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("board-trial-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let monitor = try RenodeMonitor(install: install, directory: dir)
        defer { monitor.stop() }

        func send(_ command: String) throws {
            _ = try monitor.command(command, timeout: 35)
        }
        func read(_ command: String) throws -> UInt32 {
            let response = try monitor.command(command)
            let words = response.components(separatedBy: .newlines).compactMap { line -> UInt32? in
                let text = line.trimmingCharacters(in: .whitespaces)
                return text.hasPrefix("0x") ? UInt32(text.dropFirst(2), radix: 16) : nil
            }
            guard words.count == 1 else { throw LabFailure("未收到板卡寄存器读数。") }
            return words[0]
        }
        func word(_ address: UInt32) throws -> UInt32 {
            try read("sysbus ReadDoubleWord " + hex(address))
        }
        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir, send: send)
        }
        if link != .isolated { try send("emulation CreateUARTHub \"wire\"") }
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try fm.copyItem(at: resource, to: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            try send("mach create \"node\(i)\"")
            try send("machine LoadPlatformDescription @board\(i).repl")
            if link != .isolated {
                let port = link == .uart1 ? "usart1" : "usart2"
                try send("connector Connect sysbus.\(port) wire")
            }
            try send("sysbus LoadELF @node\(i).elf")
            let vector = firmware.vectorAddress
            guard try word(vector) == firmware.stackPointer, try word(vector + 4) == firmware.resetVector else {
                throw LabFailure("\(node.name) 启动向量与固件不一致。")
            }
            try send("sysbus.cpu VectorTableOffset " + hex(vector))
            try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }
        let period = String(format: "%d.%03d", milliseconds / 1000, milliseconds % 1000)
        try send("emulation RunFor \"\(period)\"")
        return try nodes.enumerated().map { i, node in
            try send("mach set \"node\(i)\"")
            let output: Bool, lit: Bool
            switch node.profile {
            case .mini103:
                output = try word(0x40011004) >> 20 & 3 != 0
                lit = try word(0x4001100C) & (1 << 13) == 0
            case .xyd407:
                output = try word(0x40020800) >> 8 & 3 == 1
                lit = try word(0x40020814) & (1 << 4) == 0
            }
            return try BoardReading(id: node.id, name: node.name, pc: read("sysbus.cpu PC"),
                                    marker: word(node.profile.sram.lowerBound), reply: word(node.profile.sram.lowerBound + 4),
                                    led: output ? lit : nil, ledPin: node.profile == .mini103 ? "PC13" : "PC4")
        }
    }

    /// 运行 STM32F103C8T6 全外设深度自检（RCC 72 MHz PLL / AFIO / EXTI / TIM2 / ADC1 / SPI1 / I2C1 / USART1..3 / DMA1）。
    public static func runF103PeripheralAudit(
        install: RenodeInstallation,
        firmwareURL: URL,
        expectedAdcRaw: UInt16 = 2468
    ) throws -> F103PeripheralTrialResult {
        let firmware = try Firmware(url: firmwareURL, profile: .mini103)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("f103-periph-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let monitor = try RenodeMonitor(install: install, directory: dir)
        defer { monitor.stop() }

        func send(_ command: String) throws -> String {
            try monitor.command(command, timeout: 35)
        }
        func readWord(_ address: UInt32) throws -> UInt32 {
            let response = try send("sysbus ReadDoubleWord " + hex(address))
            let words = response.components(separatedBy: .newlines).compactMap { line -> UInt32? in
                let text = line.trimmingCharacters(in: .whitespaces)
                return text.hasPrefix("0x") ? UInt32(text.dropFirst(2), radix: 16) : nil
            }
            guard words.count == 1 else { throw LabFailure("读取 F103 内存 \(hex(address)) 失败。") }
            return words[0]
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期外设快照前缀 \(prefix)。")
        }

        try loadF103Extensions(into: dir) { _ = try send($0) }
        guard let repl = Board.asset("MinimumF103", "repl") else { throw LabFailure("缺少 MinimumF103.repl。") }
        try fm.copyItem(at: repl, to: dir.appendingPathComponent("f103.repl"))
        try firmware.data.write(to: dir.appendingPathComponent("f103.elf"))

        _ = try send("mach create \"f103\"")
        _ = try send("machine LoadPlatformDescription @f103.repl")
        _ = try send("sysbus LoadELF @f103.elf")
        let vector = firmware.vectorAddress
        guard try readWord(vector) == firmware.stackPointer, try readWord(vector + 4) == firmware.resetVector else {
            throw LabFailure("F103 启动向量与固件不一致。")
        }
        _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
        _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
        _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))

        // 预设 ADC1 通道 5 模拟量并推进初始化阶段（RCC 72 MHz + AFIO/EXTI + TIM2 + ADC1 + SPI1 + I2C1 + DMA1）
        _ = try send("sysbus.adc1 SetChannelRaw 5 \(expectedAdcRaw)")
        _ = try send("emulation RunFor \"0.020\"")
        // 注入 PB1 上升沿触发 EXTI1 中断（AFIO_EXTICR1 绑定 PB1 -> EXTI1）
        _ = try send("sysbus.afio InjectPin 1 1 true")
        _ = try send("emulation RunFor \"0.005\"")
        _ = try send("sysbus.afio InjectPin 1 1 false")
        _ = try send("emulation RunFor \"0.015\"")

        var words: [UInt32] = []
        words.reserveCapacity(F103PeripheralTelemetry.wordCount)
        for i in 0..<F103PeripheralTelemetry.wordCount {
            words.append(try readWord(F103PeripheralTelemetry.baseAddress + UInt32(i * 4)))
        }
        let telemetry = try F103PeripheralTelemetry.decode(words: words)
        let rcc = try F103RCCSnapshot.parse(try readLine("sysbus.rcc Snapshot", prefix: "F103RCC_"))
        let afio = try F103AFIOSnapshot.parse(try readLine("sysbus.afio Snapshot", prefix: "F103AFIO_"))
        let dma = try F103DMASnapshot.parse(try readLine("sysbus.dma1 Snapshot", prefix: "F103DMA1_"))
        let adc = try F103ADCSnapshot.parse(try readLine("sysbus.adc1 Snapshot", prefix: "F103ADC1_"))
        let spi = try F103SPISnapshot.parse(try readLine("sysbus.spi1 Snapshot", prefix: "F103SPI1_"))
        let i2c = try F103I2CSnapshot.parse(try readLine("sysbus.i2c1 Snapshot", prefix: "F103I2C1_"))
        let timer2 = try TimerBaseSnapshot.parse(try readLine("sysbus.timer2 Snapshot", prefix: "TIM_"))

        let audit = F103PeripheralAudit.evaluate(
            telemetry: telemetry, rcc: rcc, afio: afio, dma: dma, adc: adc, spi: spi, i2c: i2c,
            expectedAdcRaw: expectedAdcRaw
        )
        return F103PeripheralTrialResult(
            telemetry: telemetry, rcc: rcc, afio: afio, dma: dma, adc: adc, spi: spi, i2c: i2c,
            timer2: timer2, audit: audit
        )
    }
}
#endif
