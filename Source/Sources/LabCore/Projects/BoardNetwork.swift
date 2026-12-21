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
    public var rs485StationAddress: UInt8?
    public var canListenOnly: Bool?
    private let image: Data

    private enum CodingKeys: String, CodingKey {
        case id, profile, name, filename, digest, rs485StationAddress, canListenOnly, image
    }

    public init(
        profile: BoardProfile,
        name: String,
        url: URL,
        id: UUID = UUID(),
        rs485StationAddress: UInt8? = nil,
        canListenOnly: Bool? = nil
    ) throws {
        let firmware = try Firmware(url: url, profile: profile)
        self.id = id
        self.profile = profile
        self.name = name
        filename = url.lastPathComponent
        digest = firmware.sha256
        self.rs485StationAddress = rs485StationAddress
        self.canListenOnly = canListenOnly
        image = firmware.data
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        profile = try c.decode(BoardProfile.self, forKey: .profile)
        name = try c.decode(String.self, forKey: .name)
        filename = try c.decode(String.self, forKey: .filename)
        digest = try c.decode(String.self, forKey: .digest)
        rs485StationAddress = try c.decodeIfPresent(UInt8.self, forKey: .rs485StationAddress)
        canListenOnly = try c.decodeIfPresent(Bool.self, forKey: .canListenOnly)
        image = try c.decode(Data.self, forKey: .image)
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
    case isolated = "isolated"
    case uart1 = "uart1"
    case uart2 = "uart2"
    case rs485 = "rs485"
    case can1 = "can1"

    public var title: String {
        switch self {
        case .isolated: return "各板独立"
        case .uart1: return "USART1 · PA9 / PA10（双板直连）"
        case .uart2: return "USART2 · PA2 / PA3（双板直连）"
        case .rs485: return "RS485 共享差分总线 · USART1（2–4 节点）"
        case .can1: return "CAN1 共享总线 · 500 kbps（2–4 节点）"
        }
    }

    public var isSharedMultiNodeBus: Bool {
        self == .rs485 || self == .can1
    }
}

public struct BoardNetwork: Codable, Equatable, Sendable {
    public var nodes: [BoardNode]
    public var link: BoardLink
    public var topology: WiringTopology?
    public var uartTimingMode: UARTTimingMode

    private enum CodingKeys: String, CodingKey {
        case nodes, link, topology, uartTimingMode
    }

    public init(
        nodes: [BoardNode] = [],
        link: BoardLink = .isolated,
        topology: WiringTopology? = nil,
        uartTimingMode: UARTTimingMode = .byteStream
    ) {
        self.nodes = nodes
        self.link = link
        self.topology = topology
        self.uartTimingMode = uartTimingMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decode([BoardNode].self, forKey: .nodes)
        link = try c.decode(BoardLink.self, forKey: .link)
        topology = try c.decodeIfPresent(WiringTopology.self, forKey: .topology)
        uartTimingMode = try c.decodeIfPresent(UARTTimingMode.self, forKey: .uartTimingMode) ?? .byteStream
    }

    public func resolvedTopology() -> WiringMigrationReport {
        WiringTopologyMigrator.migrate(from: self)
    }

    public func validate() throws {
        guard nodes.count <= 4, Set(nodes.map(\.id)).count == nodes.count else {
            throw LabFailure("一次最多配置四块板，每块板需要独立标识。")
        }
        switch link {
        case .isolated:
            break
        case .uart1, .uart2:
            guard nodes.count == 2 else {
                throw LabFailure("串口直连需要恰好两块板。")
            }
        case .rs485, .can1:
            guard (2...4).contains(nodes.count) else {
                throw LabFailure("共享总线联调需要 2–4 块开发板。")
            }
        }
        let names = nodes.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard names.allSatisfy({ !$0.isEmpty && $0.count <= 48 }), Set(names).count == names.count else {
            throw LabFailure("请使用不重复的节点名称，每个名称为 1–48 个字符。")
        }
        for node in nodes { _ = try node.firmware() }
        if let topology {
            let validation = topology.validate()
            if let first = validation.issues.first {
                throw LabFailure(first.message)
            }
            let boardIDs = Set(nodes.map(\.id))
            for topoNode in topology.nodes where topoNode.kind.boardProfile != nil {
                guard boardIDs.contains(topoNode.id) else {
                    throw LabFailure("接线拓扑引用了不在当前工程中的 MCU 节点「\(topoNode.displayName)」。")
                }
            }
        }
    }
}
#endif
