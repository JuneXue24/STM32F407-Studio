import Foundation

#if canImport(CryptoKit) || canImport(Crypto)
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

public struct MultiMCUBusPhaseStep: Sendable {
    public let label: String
    public let faultBeforeRun: MultiMCUBusFaultAction?
    public let milliseconds: Int

    public init(label: String, faultBeforeRun: MultiMCUBusFaultAction? = nil, milliseconds: Int) {
        self.label = label
        self.faultBeforeRun = faultBeforeRun
        self.milliseconds = milliseconds
    }
}

public struct MultiMCUBusPhaseSnapshot: Sendable {
    public let label: String
    public let nodes: [MultiMCUNodeTelemetry]
    public let bus: MultiMCUBusSnapshot
}

public enum MultiMCURS485Action: Sendable {
    case normalPoll
    case injectBroadcast(sourceNodeIndex: Int, functionCode: UInt8)
    case injectOverlapCollision(nodeA: Int, nodeB: Int)
    case disconnect(nodeIndex: Int)
    case reconnect(nodeIndex: Int)
    case clearFaults
}

public struct MultiMCURS485PhaseStep: Sendable {
    public let label: String
    public let actionBeforeRun: MultiMCURS485Action
    public let milliseconds: Int

    public init(label: String, actionBeforeRun: MultiMCURS485Action = .normalPoll, milliseconds: Int) {
        self.label = label
        self.actionBeforeRun = actionBeforeRun
        self.milliseconds = milliseconds
    }
}

public struct MultiMCURS485PhaseSnapshot: Sendable {
    public let label: String
    public let nodes: [MultiMCUNodeTelemetry]
    public let detailed: MultiMCURS485DetailedSnapshot
}

public enum MultiMCUCANAction: Sendable {
    case normalRun
    case injectArbitrationContest(nodeA: Int, idA: UInt32, extendedA: Bool, remoteA: Bool, nodeB: Int, idB: UInt32, extendedB: Bool, remoteB: Bool)
    case disconnect(nodeIndex: Int)
    case reconnect(nodeIndex: Int)
    case setListenOnly(nodeIndex: Int, enabled: Bool)
    case clearFaults
}

public struct MultiMCUCANPhaseStep: Sendable {
    public let label: String
    public let actionBeforeRun: MultiMCUCANAction
    public let milliseconds: Int

    public init(label: String, actionBeforeRun: MultiMCUCANAction = .normalRun, milliseconds: Int) {
        self.label = label
        self.actionBeforeRun = actionBeforeRun
        self.milliseconds = milliseconds
    }
}

public struct MultiMCUCANPhaseSnapshot: Sendable {
    public let label: String
    public let nodes: [MultiMCUNodeTelemetry]
    public let detailed: MultiMCUCANDetailedSnapshot
    public let legacyBus: MultiMCUBusSnapshot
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

    private static func loadMultiBusExtension(into dir: URL, send: (String) throws -> Void) throws {
        let fm = FileManager.default
        guard let res = Board.asset("XYDMultiBus", "cs") else {
            throw LabFailure("缺少多节点共享总线脚本 XYDMultiBus.cs。")
        }
        let dst = dir.appendingPathComponent("XYDMultiBus.cs")
        if !fm.fileExists(atPath: dst.path) {
            try fm.copyItem(at: res, to: dst)
        }
        try send("include @XYDMultiBus.cs")
    }

    private static func sanitizedNodeLabel(_ name: String, fallback index: Int) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "NODE\(index)" : cleaned
    }

    /// 为避免单地址双挂载冲突（单主 MMIO 归属），在 F103 使用多 MCU I²C1/SPI1 时移除基础平台里的同名独立外设块。
    public static func preparePlatformRepl(resource: URL, profile: BoardProfile, link: BoardLink, destination: URL) throws {
        var text = try String(contentsOf: resource, encoding: .utf8)
        if profile == .mini103 && (link == .i2c1 || link == .spi1) {
            let blockPrefix = link == .i2c1 ? "i2c1:" : "spi1:"
            let lines = text.components(separatedBy: .newlines)
            var filtered: [String] = []
            var skipping = false
            for line in lines {
                if !skipping {
                    if line.hasPrefix(blockPrefix) {
                        skipping = true
                        continue
                    }
                    filtered.append(line)
                } else {
                    if line.trimmingCharacters(in: .whitespaces).isEmpty {
                        skipping = false
                        continue
                    }
                    if !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                        skipping = false
                        filtered.append(line)
                    }
                }
            }
            text = filtered.joined(separator: "\n")
        }
        try text.write(to: destination, atomically: true, encoding: .utf8)
    }

    private static func busOverlayRepl(link: BoardLink, busName: String, nodeIndex: Int, nodeName: String) -> String? {
        let label = sanitizedNodeLabel(nodeName, fallback: nodeIndex)
        switch link {
        case .rs485:
            return """
            multibus: Lab.XYDMultiRS485Endpoint @ sysbus
                uart: usart1
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
            """
        case .can1:
            return """
            multibus: Lab.XYDMultiCANEndpoint @ sysbus 0x40006400
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                TxIRQ -> nvic@19
                Rx0IRQ -> nvic@20
                Rx1IRQ -> nvic@21
                SceIRQ -> nvic@22
            """
        case .i2c1:
            return """
            multibus: Lab.XYDMultiI2CEndpoint @ sysbus 0x40005400
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                EventIRQ -> nvic@31
                ErrorIRQ -> nvic@32
            """
        case .spi1:
            return """
            multibus: Lab.XYDMultiSPIEndpoint @ sysbus 0x40013000
                busName: "\(busName)"
                nodeIndex: \(nodeIndex)
                nodeName: "\(label)"
                IRQ -> nvic@35
            """
        default:
            return nil
        }
    }

    private static func uartTimingOverlayRepl(
        link: BoardLink,
        profile: BoardProfile,
        busName: String,
        nodeIndex: Int,
        nodeName: String
    ) -> String? {
        guard link == .uart1 || link == .uart2 else { return nil }
        let label = sanitizedNodeLabel(nodeName, fallback: nodeIndex)
        let port = link == .uart1 ? "usart1" : "usart2"
        let baseAddr: UInt32
        let clockHz: UInt32
        let isF407: Bool
        switch profile {
        case .xyd407:
            baseAddr = (link == .uart1) ? 0x4001_1000 : 0x4000_4400
            clockHz = 16_000_000
            isF407 = true
        case .mini103:
            baseAddr = (link == .uart1) ? 0x4001_3800 : 0x4000_4400
            clockHz = 8_000_000
            isF407 = false
        }
        return """
        uarttiming: Lab.XYDMultiUARTTimingEndpoint @ sysbus
            uart: \(port)
            busName: "\(busName)"
            nodeIndex: \(nodeIndex)
            nodeName: "\(label)"
            uartBaseAddress: \(hex(baseAddr))
            clockHz: \(clockHz)
            isF407: \(isF407 ? "true" : "false")
            portName: "\(port)"
        """
    }

    /// 一次试验只创建一个 Renode 进程。所有节点就绪后才推进虚拟时间。
    public func run(install: RenodeInstallation, milliseconds: Int) throws -> [BoardReading] {
        if (link == .uart1 || link == .uart2) && uartTimingMode == .timedFrame {
            return try runMultiUartTimingTrial(install: install, milliseconds: milliseconds, miswired: false).readings
        }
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
        if link.isSharedMultiNodeBus {
            try Self.loadMultiBusExtension(into: dir, send: send)
        }
        if link == .uart1 || link == .uart2 { try send("emulation CreateUARTHub \"wire\"") }
        let busName = "bus_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try Self.preparePlatformRepl(resource: resource, profile: node.profile, link: link, destination: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            try send("mach create \"node\(i)\"")
            try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: link, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            if link == .uart1 || link == .uart2 {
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

    /// 运行可选帧时序模式（`.timedFrame`）的多 MCU UART 试验，返回板卡读数与 `MULTIUART_TIMED` 帧时序快照。
    public func runMultiUartTimingTrial(
        install: RenodeInstallation,
        milliseconds: Int,
        miswired: Bool = false
    ) throws -> (readings: [BoardReading], snapshot: MultiMCUUartTimingSnapshot) {
        try validate()
        guard (link == .uart1 || link == .uart2), nodes.count == 2 else {
            throw LabFailure("多 MCU UART 帧时序试验需要恰好两块板并选择 USART1 或 USART2。")
        }
        guard (1...10000).contains(milliseconds) else {
            throw LabFailure("请选择 1–10000 ms 的实验时长。")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("uart-timing-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let monitor = try RenodeMonitor(install: install, directory: dir)
        defer { monitor.stop() }

        func send(_ command: String) throws -> String {
            try monitor.command(command, timeout: 35)
        }
        func read(_ command: String) throws -> UInt32 {
            let response = try send(command)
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
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期 UART 时序快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "uart_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try fm.copyItem(at: resource, to: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.uartTimingOverlayRepl(link: link, profile: node.profile, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "uarttiming\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            let vector = firmware.vectorAddress
            guard try word(vector) == firmware.stackPointer, try word(vector + 4) == firmware.resetVector else {
                throw LabFailure("\(node.name) 启动向量与固件不一致。")
            }
            _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }
        if miswired {
            _ = try send("mach set \"node0\"")
            _ = try send("sysbus.uarttiming SetMiswired true")
        }
        let period = String(format: "%d.%03d", milliseconds / 1000, milliseconds % 1000)
        _ = try send("emulation RunFor \"\(period)\"")

        let readings: [BoardReading] = try nodes.enumerated().map { i, node in
            _ = try send("mach set \"node\(i)\"")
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
        _ = try send("mach set \"node0\"")
        let snap = try MultiMCUUartTimingSnapshot.parse(try readLine("sysbus.uarttiming Snapshot", prefix: "MULTIUART_TIMED "))
        return (readings, snap)
    }

    /// 运行多 MCU 共享总线分阶段联调（支持正常通信、故障注入与恢复阶段），返回每阶段全部节点遥测与总线抓包快照。
    public func runMultiBusTrial(
        install: RenodeInstallation,
        phases: [MultiMCUBusPhaseStep]
    ) throws -> [MultiMCUBusPhaseSnapshot] {
        try validate()
        guard link.isSharedMultiNodeBus else {
            throw LabFailure("runMultiBusTrial 仅适用于 RS485 或 CAN1 共享总线。")
        }
        guard !phases.isEmpty else {
            throw LabFailure("请至少提供一个执行阶段。")
        }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("multibus-trial-" + UUID().uuidString)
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
            guard words.count == 1 else { throw LabFailure("读取节点内存 \(hex(address)) 失败。") }
            return words[0]
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期总线快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "mbus_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try fm.copyItem(at: resource, to: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: link, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            let vector = firmware.vectorAddress
            guard try readWord(vector) == firmware.stackPointer, try readWord(vector + 4) == firmware.resetVector else {
                throw LabFailure("\(node.name) 启动向量与固件不一致。")
            }
            _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }

        var results: [MultiMCUBusPhaseSnapshot] = []
        for phase in phases {
            if let fault = phase.faultBeforeRun {
                _ = try send("mach set \"node0\"")
                switch fault {
                case .disconnect(let idx):
                    _ = try send("sysbus.multibus SetNodeConnected \(idx) false")
                case .reconnect(let idx):
                    _ = try send("sysbus.multibus SetNodeConnected \(idx) true")
                case .dropNextFrames(let count):
                    _ = try send("sysbus.multibus SetDropNextFrames \(count)")
                case .corruptNextCrc(let count):
                    _ = try send("sysbus.multibus SetCorruptNextCrc \(count)")
                case .clearAll:
                    _ = try send("sysbus.multibus ClearFaults")
                }
            }
            let ms = max(1, min(10000, phase.milliseconds))
            let period = String(format: "%d.%03d", ms / 1000, ms % 1000)
            _ = try send("emulation RunFor \"\(period)\"")

            var telemetries: [MultiMCUNodeTelemetry] = []
            for i in 0..<nodes.count {
                _ = try send("mach set \"node\(i)\"")
                var words: [UInt32] = []
                words.reserveCapacity(MultiMCUNodeTelemetry.wordCount)
                for w in 0..<MultiMCUNodeTelemetry.wordCount {
                    words.append(try readWord(MultiMCUNodeTelemetry.baseAddress + UInt32(w * 4)))
                }
                telemetries.append(try MultiMCUNodeTelemetry.decode(words: words))
            }
            _ = try send("mach set \"node0\"")
            let busSnap = try MultiMCUBusSnapshot.parse(try readLine("sysbus.multibus Snapshot", prefix: "MULTIBUS_"))
            results.append(MultiMCUBusPhaseSnapshot(label: phase.label, nodes: telemetries, bus: busSnap))
        }
        return results
    }

    /// 运行多 MCU RS485 共享半双工详细分阶段联调（支持站号配置、广播、重叠冲突注入、单节点断连隔离与重连恢复），
    /// 返回每阶段各节点遥测与 `MULTIRS485_` 详细总线指标快照（含占用/空闲/响应时间/冲突/收发掩码）。
    public func runMultiRS485DetailedTrial(
        install: RenodeInstallation,
        steps: [MultiMCURS485PhaseStep]
    ) throws -> [MultiMCURS485PhaseSnapshot] {
        try validate()
        guard link == .rs485 else {
            throw LabFailure("runMultiRS485DetailedTrial 仅适用于 RS485 共享总线。")
        }
        guard !steps.isEmpty else {
            throw LabFailure("请至少提供一个 RS485 执行阶段。")
        }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("multirs485-trial-" + UUID().uuidString)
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
            guard words.count == 1 else { throw LabFailure("读取节点内存 \(hex(address)) 失败。") }
            return words[0]
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期 RS485 详细快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "rs485_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try fm.copyItem(at: resource, to: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: .rs485, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            if let addr = node.rs485StationAddress {
                _ = try send("sysbus.multibus SetStationAddress \(addr)")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            let vector = firmware.vectorAddress
            guard try readWord(vector) == firmware.stackPointer, try readWord(vector + 4) == firmware.resetVector else {
                throw LabFailure("\(node.name) 启动向量与固件不一致。")
            }
            _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }

        var results: [MultiMCURS485PhaseSnapshot] = []
        for step in steps {
            _ = try send("mach set \"node0\"")
            switch step.actionBeforeRun {
            case .normalPoll:
                break
            case .injectBroadcast(let sourceNodeIndex, let functionCode):
                _ = try send("sysbus.multibus InjectBroadcast \(sourceNodeIndex) \(functionCode)")
            case .injectOverlapCollision(let nodeA, let nodeB):
                _ = try send("sysbus.multibus InjectOverlapCollision \(nodeA) \(nodeB)")
            case .disconnect(let idx):
                _ = try send("sysbus.multibus SetNodeConnected \(idx) false")
            case .reconnect(let idx):
                _ = try send("sysbus.multibus SetNodeConnected \(idx) true")
            case .clearFaults:
                _ = try send("sysbus.multibus ClearFaults")
            }

            let ms = max(1, min(10000, step.milliseconds))
            let period = String(format: "%d.%03d", ms / 1000, ms % 1000)
            _ = try send("emulation RunFor \"\(period)\"")

            var telemetries: [MultiMCUNodeTelemetry] = []
            for i in 0..<nodes.count {
                _ = try send("mach set \"node\(i)\"")
                var words: [UInt32] = []
                words.reserveCapacity(MultiMCUNodeTelemetry.wordCount)
                for w in 0..<MultiMCUNodeTelemetry.wordCount {
                    words.append(try readWord(MultiMCUNodeTelemetry.baseAddress + UInt32(w * 4)))
                }
                telemetries.append(try MultiMCUNodeTelemetry.decode(words: words))
            }
            _ = try send("mach set \"node0\"")
            let detailedSnap = try MultiMCURS485DetailedSnapshot.parse(
                try readLine("sysbus.multibus DetailedSnapshot", prefix: "MULTIRS485_")
            )
            results.append(MultiMCURS485PhaseSnapshot(label: step.label, nodes: telemetries, detailed: detailedSnap))
        }
        return results
    }

    /// 运行多 MCU CAN1 共享总线详细分阶段联调（支持普通收发节点与被动监听器分离建模、严格 ACK 错误路径、仲裁竞争注入与恢复），
    /// 同时返回 `MULTICAN_` 详细快照与兼容的 `MULTIBUS_CAN1` 快照。
    public func runMultiCANDetailedTrial(
        install: RenodeInstallation,
        steps: [MultiMCUCANPhaseStep]
    ) throws -> [MultiMCUCANPhaseSnapshot] {
        try validate()
        guard link == .can1 else {
            throw LabFailure("runMultiCANDetailedTrial 仅适用于 CAN1 共享总线。")
        }
        guard !steps.isEmpty else {
            throw LabFailure("请至少提供一个 CAN 执行阶段。")
        }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("multican-trial-" + UUID().uuidString)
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
            guard words.count == 1 else { throw LabFailure("读取节点内存 \(hex(address)) 失败。") }
            return words[0]
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期 CAN 总线快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "can_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try fm.copyItem(at: resource, to: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: .can1, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            if node.canListenOnly == true {
                _ = try send("sysbus.multibus SetListenOnly true")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            let vector = firmware.vectorAddress
            guard try readWord(vector) == firmware.stackPointer, try readWord(vector + 4) == firmware.resetVector else {
                throw LabFailure("\(node.name) 启动向量与固件不一致。")
            }
            _ = try send("sysbus.cpu VectorTableOffset " + hex(vector))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }

        // 启用严格 ACK 校验：仅在线普通节点提供 ACK，被动监听器不提供 ACK。
        _ = try send("mach set \"node0\"")
        _ = try send("sysbus.multibus SetStrictAckCheck true")

        var results: [MultiMCUCANPhaseSnapshot] = []
        for step in steps {
            switch step.actionBeforeRun {
            case .normalRun:
                break
            case .injectArbitrationContest(let nodeA, let idA, let extA, let rtrA, let nodeB, let idB, let extB, let rtrB):
                _ = try send("mach set \"node0\"")
                _ = try send("sysbus.multibus InjectArbitrationContest \(nodeA) \(idA) \(extA ? "true" : "false") \(rtrA ? "true" : "false") \(nodeB) \(idB) \(extB ? "true" : "false") \(rtrB ? "true" : "false")")
            case .disconnect(let idx):
                _ = try send("mach set \"node0\"")
                _ = try send("sysbus.multibus SetNodeConnected \(idx) false")
            case .reconnect(let idx):
                _ = try send("mach set \"node0\"")
                _ = try send("sysbus.multibus SetNodeConnected \(idx) true")
            case .setListenOnly(let idx, let enabled):
                _ = try send("mach set \"node\(idx)\"")
                _ = try send("sysbus.multibus SetListenOnly \(enabled ? "true" : "false")")
            case .clearFaults:
                _ = try send("mach set \"node0\"")
                _ = try send("sysbus.multibus ClearFaults")
            }

            let ms = max(1, min(10000, step.milliseconds))
            let period = String(format: "%d.%03d", ms / 1000, ms % 1000)
            _ = try send("emulation RunFor \"\(period)\"")

            var telemetries: [MultiMCUNodeTelemetry] = []
            for i in 0..<nodes.count {
                _ = try send("mach set \"node\(i)\"")
                var words: [UInt32] = []
                words.reserveCapacity(MultiMCUNodeTelemetry.wordCount)
                for w in 0..<MultiMCUNodeTelemetry.wordCount {
                    words.append(try readWord(MultiMCUNodeTelemetry.baseAddress + UInt32(w * 4)))
                }
                telemetries.append(try MultiMCUNodeTelemetry.decode(words: words))
            }
            _ = try send("mach set \"node0\"")
            let detailedSnap = try MultiMCUCANDetailedSnapshot.parse(
                try readLine("sysbus.multibus DetailedSnapshot", prefix: "MULTICAN_")
            )
            let legacySnap = try MultiMCUBusSnapshot.parse(
                try readLine("sysbus.multibus Snapshot", prefix: "MULTIBUS_")
            )
            results.append(MultiMCUCANPhaseSnapshot(label: step.label, nodes: telemetries, detailed: detailedSnap, legacyBus: legacySnap))
        }
        return results
    }

    /// 运行多 MCU I²C1 跨机联调试验：在启动前校验从机能力，核对主机读取从机递增数据（Repeated START + 时钟拉伸）、
    /// NACK 无应答、重复地址冲突与开漏上拉异常，返回 `MULTII2C_` 详细抓包快照与收发缓冲。
    public func runMultiI2CTrial(
        install: RenodeInstallation,
        readCount: Int = 4
    ) throws -> (masterRxHex: String, slave1TxHex: String, snapshot: MultiMCUI2CDetailedSnapshot) {
        try validate()
        guard link == .i2c1, nodes.count >= 2 else {
            throw LabFailure("runMultiI2CTrial 仅适用于配置了 2–4 块板的 I²C1 网络。")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("multii2c-trial-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let monitor = try RenodeMonitor(install: install, directory: dir)
        defer { monitor.stop() }

        func send(_ command: String) throws -> String {
            try monitor.command(command, timeout: 35)
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期 I²C 快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "i2c_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try Self.preparePlatformRepl(resource: resource, profile: node.profile, link: .i2c1, destination: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: .i2c1, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            let role = node.i2cRole ?? (i == 0 ? .master : .slave)
            _ = try send("sysbus.multibus SetRole \(role == .master ? "true" : "false")")
            if role == .slave {
                let addr = node.i2cAddress ?? UInt8(0x20 + i)
                _ = try send("sysbus.multibus SetAddress7Bit \(addr)")
                _ = try send("sysbus.multibus SetClockStretchUS \(node.i2cClockStretchUS ?? 40)")
                _ = try send("sysbus.multibus SetInitialSeed \(0x10 + i * 0x10)")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            _ = try send("sysbus.cpu VectorTableOffset " + hex(firmware.vectorAddress))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }

        _ = try send("emulation RunFor \"0.010\"")
        let primarySlaveAddr = nodes.count > 1 ? (nodes[1].i2cAddress ?? 0x21) : 0x21
        _ = try send("mach set \"node0\"")
        _ = try send("sysbus.multibus MasterRepeatedStartRead \(primarySlaveAddr) 0 \(readCount)")
        // 无应答（未映射地址 0x5A）
        _ = try send("sysbus.multibus MasterRepeatedStartRead 90 0 2")
        // 若有 >=3 节点，注入重复地址冲突再恢复
        if nodes.count >= 3 {
            _ = try send("mach set \"node2\"")
            _ = try send("sysbus.multibus SetAddress7Bit \(primarySlaveAddr)")
            _ = try send("mach set \"node0\"")
            _ = try send("sysbus.multibus MasterRepeatedStartRead \(primarySlaveAddr) 0 2")
            let restoreAddr = nodes[2].i2cAddress ?? 0x22
            _ = try send("mach set \"node2\"")
            _ = try send("sysbus.multibus SetAddress7Bit \(restoreAddr)")
        }

        _ = try send("mach set \"node0\"")
        let masterRx = try readLine("sysbus.multibus GetMasterRxHex", prefix: "I2CMRX_ ")
            .replacingOccurrences(of: "I2CMRX_ ", with: "")
        let snap = try MultiMCUI2CDetailedSnapshot.parse(try readLine("sysbus.multibus Snapshot", prefix: "MULTII2C_"))
        _ = try send("mach set \"node1\"")
        let slaveTx = try readLine("sysbus.multibus GetSlaveTxHex", prefix: "I2CSTX_ ")
            .replacingOccurrences(of: "I2CSTX_ ", with: "")
        return (masterRx, slaveTx, snap)
    }

    /// 运行多 MCU SPI1 跨机联调试验：在启动前校验从机能力，核对主机读取从机递增数据、
    /// 错误片选、CPOL/CPHA 模式不匹配与双从机同时选中（MISO 竞争），返回 `MULTISPI_` 详细抓包快照。
    public func runMultiSPITrial(
        install: RenodeInstallation,
        byteCount: Int = 4
    ) throws -> (cleanRxHex: String, slave1TxHex: String, snapshot: MultiMCUSPIDetailedSnapshot) {
        try validate()
        guard link == .spi1, nodes.count >= 2 else {
            throw LabFailure("runMultiSPITrial 仅适用于配置了 2–4 块板的 SPI1 网络。")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("multispi-trial-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let monitor = try RenodeMonitor(install: install, directory: dir)
        defer { monitor.stop() }

        func send(_ command: String) throws -> String {
            try monitor.command(command, timeout: 35)
        }
        func readLine(_ command: String, prefix: String) throws -> String {
            let response = try send(command)
            for line in response.components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix(prefix) { return text }
            }
            throw LabFailure("未收到预期 SPI 快照前缀 \(prefix)。")
        }

        if nodes.contains(where: { $0.profile == .mini103 }) {
            try Self.loadF103Extensions(into: dir) { _ = try send($0) }
        }
        try Self.loadMultiBusExtension(into: dir) { _ = try send($0) }

        let busName = "spi_" + UUID().uuidString.prefix(8)
        for (i, node) in nodes.enumerated() {
            let platform = node.profile == .mini103 ? "MinimumF103" : "LinkedF407"
            guard let resource = Board.asset(platform, "repl") else { throw LabFailure("缺少板卡模型。") }
            let firmware = try node.firmware()
            try Self.preparePlatformRepl(resource: resource, profile: node.profile, link: .spi1, destination: dir.appendingPathComponent("board\(i).repl"))
            try firmware.data.write(to: dir.appendingPathComponent("node\(i).elf"))
            _ = try send("mach create \"node\(i)\"")
            _ = try send("machine LoadPlatformDescription @board\(i).repl")
            if let overlay = Self.busOverlayRepl(link: .spi1, busName: busName, nodeIndex: i, nodeName: node.name) {
                let overlayFile = "bus\(i).repl"
                try overlay.write(to: dir.appendingPathComponent(overlayFile), atomically: true, encoding: .utf8)
                _ = try send("machine LoadPlatformDescription @\(overlayFile)")
            }
            let role = node.spiRole ?? (i == 0 ? .master : .slave)
            _ = try send("sysbus.multibus SetRole \(role == .master ? "true" : "false")")
            _ = try send("sysbus.multibus SetMode \((node.spiMode ?? .mode0).rawValue)")
            if role == .slave {
                _ = try send("sysbus.multibus SetCSChannel \(node.spiCSChannel ?? (i - 1))")
                _ = try send("sysbus.multibus SetInitialSeed \(0x40 + (i - 1) * 0x20)")
            }
            _ = try send("sysbus LoadELF @node\(i).elf")
            _ = try send("sysbus.cpu VectorTableOffset " + hex(firmware.vectorAddress))
            _ = try send("sysbus.cpu SP " + hex(firmware.stackPointer))
            _ = try send("sysbus.cpu PC " + hex(firmware.resetVector))
        }

        _ = try send("emulation RunFor \"0.010\"")
        _ = try send("mach set \"node0\"")
        // 1. 正常片选 CS0 读取从机 1 递增数据
        let cleanRx = try readLine("sysbus.multibus MasterTransfer 1 \(byteCount)", prefix: "SPIRX_ ")
            .replacingOccurrences(of: "SPIRX_ ", with: "")
        _ = try send("mach set \"node1\"")
        let slave1Tx = try readLine("sysbus.multibus GetSlaveTxHex", prefix: "SPISTX_ ")
            .replacingOccurrences(of: "SPISTX_ ", with: "")
        // 2. 错误片选（CS 通道 3 未绑定任何从机）
        _ = try send("mach set \"node0\"")
        _ = try send("sysbus.multibus MasterTransfer 8 2")
        // 3. 模式不匹配（将从机 1 切到 Mode 3，主机仍为 Mode 0）
        _ = try send("mach set \"node1\"")
        _ = try send("sysbus.multibus SetMode 3")
        _ = try send("mach set \"node0\"")
        _ = try send("sysbus.multibus MasterTransfer 1 2")
        _ = try send("mach set \"node1\"")
        _ = try send("sysbus.multibus SetMode 0")
        // 4. 若有 >=3 节点，同时选中 CS0 + CS1（mask=3）触发双从机 MISO 竞争
        if nodes.count >= 3 {
            _ = try send("mach set \"node0\"")
            _ = try send("sysbus.multibus MasterTransfer 3 2")
        }

        _ = try send("mach set \"node0\"")
        let snap = try MultiMCUSPIDetailedSnapshot.parse(try readLine("sysbus.multibus Snapshot", prefix: "MULTISPI_"))
        return (cleanRx, slave1Tx, snap)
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
