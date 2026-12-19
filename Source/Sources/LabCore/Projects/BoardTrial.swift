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

extension BoardNetwork {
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
}
#endif
