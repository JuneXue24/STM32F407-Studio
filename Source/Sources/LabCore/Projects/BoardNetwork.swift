import Foundation

/// 型号决定内存映射。实例名仅供显示，不能拼接成 Renode 命令。
public enum BoardProfile: String, CaseIterable, Codable, Sendable, Identifiable {
    case xyd407 = "xyd-f407-v321"
    case mini103 = "stm32f103c8t6-minimum"
    public var id: String { rawValue }
    public var name: String { self == .xyd407 ? Board.name : "STM32F103C8T6 最小系统板" }
    public var core: String { self == .xyd407 ? "Cortex-M4" : "Cortex-M3" }
    public var flash: Range<UInt32> { self == .xyd407 ? Board.flash : 0x08000000..<0x08010000 }
    public var sram: Range<UInt32> { self == .xyd407 ? Board.sram : 0x20000000..<0x20005000 }
    public var ramBanks: [Range<UInt32>] { self == .xyd407 ? [sram, Board.ccm] : [sram] }
    public var summary: String {
        "\(core) · Flash \(flash.count / 1024) KiB · SRAM \(sram.count / 1024) KiB" + (self == .xyd407 ? " + 64 KiB CCM" : "")
    }
}

#if canImport(CryptoKit)
public struct BoardNode: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let profile: BoardProfile
    public var name: String
    public let filename: String
    public let digest: String
    private let image: Data

    public init(profile: BoardProfile, name: String, url: URL, id: UUID = UUID()) throws {
        let firmware = try Firmware(url: url, profile: profile)
        self.id = id
        self.profile = profile
        self.name = name
        filename = url.lastPathComponent
        digest = firmware.sha256
        image = firmware.data
    }

    // 仅使用工程内保存的字节。原始路径既不参与加载，也不会暴露在工程里。
    public func firmware() throws -> Firmware {
        guard (52...32_000_000).contains(image.count) else { throw LabFailure("节点固件大小无效。") }
        let url = URL(fileURLWithPath: "/").appendingPathComponent(id.uuidString + ".elf")
        let fw = try Firmware(data: image, url: url, profile: profile)
        guard fw.sha256 == digest, profile.flash.contains(fw.vectorAddress) else {
            throw LabFailure("节点固件校验失败或启动向量不在 Flash。")
        }
        return fw
    }
}

public enum BoardLink: String, Codable, CaseIterable, Sendable {
    case isolated = "isolated", uart1 = "uart1", uart2 = "uart2"
    public var title: String {
        switch self {
        case .isolated: return "各板独立"
        case .uart1: return "USART1 · PA9 / PA10"
        case .uart2: return "USART2 · PA2 / PA3"
        }
    }
}

public struct BoardNetwork: Codable, Equatable, Sendable {
    public var nodes: [BoardNode]
    public var link: BoardLink
    public init(nodes: [BoardNode] = [], link: BoardLink = .isolated) {
        self.nodes = nodes
        self.link = link
    }

    public func validate() throws {
        guard nodes.count <= 4, Set(nodes.map(\.id)).count == nodes.count else {
            throw LabFailure("一次最多配置四块板，每块板需要独立标识。")
        }
        guard link == .isolated || nodes.count == 2 else {
            throw LabFailure("串口直连需要恰好两块板。")
        }
        let names = nodes.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard names.allSatisfy({ !$0.isEmpty && $0.count <= 48 }), Set(names).count == names.count else {
            throw LabFailure("请使用不重复的节点名称，每个名称为 1–48 个字符。")
        }
        for node in nodes { _ = try node.firmware() }
    }
}
#endif
