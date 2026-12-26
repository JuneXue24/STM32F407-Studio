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

#if canImport(CryptoKit) || canImport(Crypto)
public struct BoardNode: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let profile: BoardProfile
    public var name: String
    public let filename: String
    public let digest: String
    public var rs485StationAddress: UInt8?
    public var canListenOnly: Bool?
    public var i2cRole: MultiMCUI2CRole?
    public var i2cAddress: UInt8?
    public var i2cSlaveModes: [MultiMCUI2CSlaveMode]?
    public var i2cClockStretchUS: UInt64?
    public var spiRole: MultiMCUSPIRole?
    public var spiMode: MultiMCUSPIMode?
    public var spiCSChannel: Int?
    public var spiSlaveModes: [MultiMCUSPISlaveMode]?
    private let image: Data

    private enum CodingKeys: String, CodingKey {
        case id, profile, name, filename, digest, rs485StationAddress, canListenOnly
        case i2cRole, i2cAddress, i2cSlaveModes, i2cClockStretchUS
        case spiRole, spiMode, spiCSChannel, spiSlaveModes
        case image
    }

    public init(
        profile: BoardProfile,
        name: String,
        url: URL,
        id: UUID = UUID(),
        rs485StationAddress: UInt8? = nil,
        canListenOnly: Bool? = nil,
        i2cRole: MultiMCUI2CRole? = nil,
        i2cAddress: UInt8? = nil,
        i2cSlaveModes: [MultiMCUI2CSlaveMode]? = nil,
        i2cClockStretchUS: UInt64? = nil,
        spiRole: MultiMCUSPIRole? = nil,
        spiMode: MultiMCUSPIMode? = nil,
        spiCSChannel: Int? = nil,
        spiSlaveModes: [MultiMCUSPISlaveMode]? = nil
    ) throws {
        let firmware = try Firmware(url: url, profile: profile)
        self.id = id
        self.profile = profile
        self.name = name
        filename = url.lastPathComponent
        digest = firmware.sha256
        self.rs485StationAddress = rs485StationAddress
        self.canListenOnly = canListenOnly
        self.i2cRole = i2cRole
        self.i2cAddress = i2cAddress
        self.i2cSlaveModes = i2cSlaveModes
        self.i2cClockStretchUS = i2cClockStretchUS
        self.spiRole = spiRole
        self.spiMode = spiMode
        self.spiCSChannel = spiCSChannel
        self.spiSlaveModes = spiSlaveModes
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
        i2cRole = try c.decodeIfPresent(MultiMCUI2CRole.self, forKey: .i2cRole)
        i2cAddress = try c.decodeIfPresent(UInt8.self, forKey: .i2cAddress)
        i2cSlaveModes = try c.decodeIfPresent([MultiMCUI2CSlaveMode].self, forKey: .i2cSlaveModes)
        i2cClockStretchUS = try c.decodeIfPresent(UInt64.self, forKey: .i2cClockStretchUS)
        spiRole = try c.decodeIfPresent(MultiMCUSPIRole.self, forKey: .spiRole)
        spiMode = try c.decodeIfPresent(MultiMCUSPIMode.self, forKey: .spiMode)
        spiCSChannel = try c.decodeIfPresent(Int.self, forKey: .spiCSChannel)
        spiSlaveModes = try c.decodeIfPresent([MultiMCUSPISlaveMode].self, forKey: .spiSlaveModes)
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
    case i2c1 = "i2c1"
    case spi1 = "spi1"

    public var title: String {
        switch self {
        case .isolated: return "各板独立"
        case .uart1: return "USART1 · PA9 / PA10（双板直连）"
        case .uart2: return "USART2 · PA2 / PA3（双板直连）"
        case .rs485: return "RS485 共享差分总线 · USART1（2–4 节点）"
        case .can1: return "CAN1 共享总线 · 500 kbps（2–4 节点）"
        case .i2c1: return "I²C1 开漏共享网络 · PB6 / PB7（单主多从 2–4 节点）"
        case .spi1: return "SPI1 主从网络 · PA5–PA7 + 独立 CS（Mode 0–3 · 2–4 节点）"
        }
    }

    public var isSharedMultiNodeBus: Bool {
        self == .rs485 || self == .can1 || self == .i2c1 || self == .spi1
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
        case .rs485, .can1, .i2c1, .spi1:
            guard (2...4).contains(nodes.count) else {
                throw LabFailure("共享总线联调需要 2–4 块开发板。")
            }
        }
        if link == .i2c1 {
            for (idx, node) in nodes.enumerated() {
                let role = node.i2cRole ?? (idx == 0 ? .master : .slave)
                if role == .slave {
                    for mode in node.i2cSlaveModes ?? [.sevenBitAddress] {
                        if case .unsupported(let reason, let gap) = MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: node.profile, mode: mode) {
                            throw MultiMCUSlaveCapabilityError(
                                busKind: "I²C1",
                                nodeName: node.name,
                                profile: node.profile,
                                requestedMode: mode.title,
                                reason: reason,
                                protocolGap: gap
                            )
                        }
                    }
                }
            }
        } else if link == .spi1 {
            for (idx, node) in nodes.enumerated() {
                let role = node.spiRole ?? (idx == 0 ? .master : .slave)
                if role == .slave {
                    for mode in node.spiSlaveModes ?? [.standardFullDuplex8Bit] {
                        if case .unsupported(let reason, let gap) = MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: node.profile, mode: mode) {
                            throw MultiMCUSlaveCapabilityError(
                                busKind: "SPI1",
                                nodeName: node.name,
                                profile: node.profile,
                                requestedMode: mode.title,
                                reason: reason,
                                protocolGap: gap
                            )
                        }
                    }
                }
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
