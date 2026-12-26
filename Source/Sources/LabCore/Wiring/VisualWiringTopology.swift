import Foundation

/// 端口电气方向与驱动能力类别。
public enum WiringDirection: String, Codable, CaseIterable, Sendable {
    case pushPullOutput = "push_pull_output"
    case openDrainBidirectional = "open_drain_bidirectional"
    case input = "input"
    case passiveProbe = "passive_probe"
    case differentialBus = "differential_bus"
    case powerSupply = "power_supply"
    case groundReference = "ground_reference"

    public var title: String {
        switch self {
        case .pushPullOutput: return "推挽输出"
        case .openDrainBidirectional: return "开漏双向"
        case .input: return "高阻输入"
        case .passiveProbe: return "被动探针"
        case .differentialBus: return "差分总线"
        case .powerSupply: return "供电输出"
        case .groundReference: return "参考地"
        }
    }
}

/// 端口电平域类别。
public enum WiringVoltageDomain: String, Codable, CaseIterable, Sendable {
    case logic3V3 = "logic_3v3"
    case logic5V = "logic_5v"
    case rs485Diff = "rs485_diff"
    case canDiff = "can_diff"
    case analog3V3 = "analog_3v3"
    case ground = "ground"

    public var title: String {
        switch self {
        case .logic3V3: return "3.3V CMOS"
        case .logic5V: return "5V TTL"
        case .rs485Diff: return "RS485 差分"
        case .canDiff: return "CAN 差分"
        case .analog3V3: return "0–3.3V 模拟"
        case .ground: return "GND"
        }
    }

    public func isCompatible(with other: WiringVoltageDomain) -> Bool {
        if self == other { return true }
        // 3.3V 逻辑与 0-3.3V 模拟在被动探针观测时兼容，其余跨域一律视为不匹配
        return false
    }
}

/// 端口所属总线或信号类型。
public enum WiringBusType: String, Codable, CaseIterable, Sendable {
    case gpio = "gpio"
    case uartTx = "uart_tx"
    case uartRx = "uart_rx"
    case rs485 = "rs485"
    case can = "can"
    case i2c = "i2c"
    case spi = "spi"
    case probe = "probe"
    case power = "power"
    case ground = "ground"

    public var title: String {
        switch self {
        case .gpio: return "GPIO"
        case .uartTx: return "UART TX"
        case .uartRx: return "UART RX"
        case .rs485: return "RS485"
        case .can: return "CAN"
        case .i2c: return "I²C"
        case .spi: return "SPI"
        case .probe: return "探针"
        case .power: return "电源"
        case .ground: return "地线"
        }
    }
}

/// 拓扑节点类别。
public enum WiringNodeKind: String, Codable, Equatable, Sendable {
    case mcuF407 = "mcu_f407"
    case mcuF103 = "mcu_f103"
    case passiveProbe = "passive_probe"
    case externalBus = "external_bus"

    public var boardProfile: BoardProfile? {
        switch self {
        case .mcuF407: return .xyd407
        case .mcuF103: return .mini103
        case .passiveProbe, .externalBus: return nil
        }
    }

    public var title: String {
        switch self {
        case .mcuF407: return "STM32F407"
        case .mcuF103: return "STM32F103"
        case .passiveProbe: return "被动探针"
        case .externalBus: return "外部总线"
        }
    }
}

/// 节点上的端口定义（portID 稳定，displayName 可独立修改）。
public struct WiringPort: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public let pinName: String?
    public let direction: WiringDirection
    public let voltageDomain: WiringVoltageDomain
    public let busType: WiringBusType
    public let alternateFunction: String?
    public let powerReference: String

    public init(
        id: String,
        displayName: String,
        pinName: String? = nil,
        direction: WiringDirection,
        voltageDomain: WiringVoltageDomain,
        busType: WiringBusType,
        alternateFunction: String? = nil,
        powerReference: String = "GND"
    ) {
        self.id = id
        self.displayName = displayName
        self.pinName = pinName
        self.direction = direction
        self.voltageDomain = voltageDomain
        self.busType = busType
        self.alternateFunction = alternateFunction
        self.powerReference = powerReference
    }
}

/// 拓扑节点（id 稳定且对 MCU 节点绑定 BoardNode.id，displayName 独立可改）。
public struct WiringNode: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let kind: WiringNodeKind
    public var displayName: String
    public var ports: [WiringPort]
    public var positionX: Double
    public var positionY: Double

    public init(
        id: UUID = UUID(),
        kind: WiringNodeKind,
        displayName: String,
        ports: [WiringPort],
        positionX: Double = 0,
        positionY: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.ports = ports
        self.positionX = positionX
        self.positionY = positionY
    }

    public func port(id portID: String) -> WiringPort? {
        ports.first { $0.id == portID }
    }
}

/// 网络中的端点角色。
public enum WiringEndpointRole: String, Codable, Equatable, Sendable {
    case driver = "driver"
    case receiver = "receiver"
    case bidirectional = "bidirectional"
    case passiveProbe = "passive_probe"
    case reference = "reference"
}

/// 网络中的单个端点引用（以稳定 nodeID + portID 定位）。
public struct WiringEndpoint: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let nodeID: UUID
    public let portID: String
    public var role: WiringEndpointRole

    public init(
        id: UUID = UUID(),
        nodeID: UUID,
        portID: String,
        role: WiringEndpointRole
    ) {
        self.id = id
        self.nodeID = nodeID
        self.portID = portID
        self.role = role
    }

    public var portKey: String { "\(nodeID.uuidString)::\(portID)" }
}

/// 电气连接网络（稳定 id，显示名独立，承载两个及以上端点）。
public struct WiringNet: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var displayName: String
    public let busType: WiringBusType
    public let voltageDomain: WiringVoltageDomain
    public let powerReference: String
    public var endpoints: [WiringEndpoint]

    public init(
        id: UUID = UUID(),
        displayName: String,
        busType: WiringBusType,
        voltageDomain: WiringVoltageDomain,
        powerReference: String = "GND",
        endpoints: [WiringEndpoint]
    ) {
        self.id = id
        self.displayName = displayName
        self.busType = busType
        self.voltageDomain = voltageDomain
        self.powerReference = powerReference
        self.endpoints = endpoints
    }
}

/// 接线拓扑校验违规类别。
public enum WiringViolationKind: String, Codable, Equatable, Sendable {
    case selfConnection = "self_connection"
    case missingNode = "missing_node"
    case missingPort = "missing_port"
    case duplicateEndpoint = "duplicate_endpoint"
    case pushPullContention = "push_pull_contention"
    case directionMismatch = "direction_mismatch"
    case voltageDomainMismatch = "voltage_domain_mismatch"
    case busTypeMismatch = "bus_type_mismatch"
    case alternateFunctionMismatch = "alternate_function_mismatch"
    case powerReferenceMismatch = "power_reference_mismatch"
    case insufficientEndpoints = "insufficient_endpoints"
}

/// 单条接线校验问题。
public struct WiringValidationIssue: Equatable, Sendable, LocalizedError {
    public let kind: WiringViolationKind
    public let netID: UUID?
    public let message: String

    public init(kind: WiringViolationKind, netID: UUID? = nil, message: String) {
        self.kind = kind
        self.netID = netID
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// 完整接线拓扑校验结果。
public struct WiringValidationResult: Equatable, Sendable {
    public let issues: [WiringValidationIssue]
    public var isValid: Bool { issues.isEmpty }

    public init(issues: [WiringValidationIssue]) {
        self.issues = issues
    }
}

/// 工程级可视化接线拓扑（节点、端口、网络与端点集合，稳定 ID + 独立显示名）。
public struct WiringTopology: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var nodes: [WiringNode]
    public var nets: [WiringNet]
    public var migrationRuleVersion: String?

    public init(
        schemaVersion: Int = WiringTopology.currentSchemaVersion,
        nodes: [WiringNode] = [],
        nets: [WiringNet] = [],
        migrationRuleVersion: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.nodes = nodes
        self.nets = nets
        self.migrationRuleVersion = migrationRuleVersion
    }

    public func node(id: UUID) -> WiringNode? {
        nodes.first { $0.id == id }
    }

    public func net(id: UUID) -> WiringNet? {
        nets.first { $0.id == id }
    }

    /// 校验整个拓扑：检查丢失节点/端口、非法自连、重复端点、推挽输出硬连、方向、电平域、复用、总线类型与供电参考。
    public func validate() -> WiringValidationResult {
        var issues: [WiringValidationIssue] = []
        let nodeByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })

        // 跨网络主动端口唯一占用追踪（被动探针允许共享，参考地允许共享）
        var activePortOwners: [String: UUID] = [:]

        for net in nets {
            if net.endpoints.count < 2 {
                issues.append(WiringValidationIssue(
                    kind: .insufficientEndpoints,
                    netID: net.id,
                    message: "网络「\(net.displayName)」至少需要 2 个端点。"
                ))
                continue
            }

            // 1. 解析所有端点，检出丢失节点、丢失端口、同网络重复端点
            var resolved: [(endpoint: WiringEndpoint, node: WiringNode, port: WiringPort)] = []
            var seenInNet = Set<String>()
            for ep in net.endpoints {
                if !seenInNet.insert(ep.portKey).inserted {
                    issues.append(WiringValidationIssue(
                        kind: .duplicateEndpoint,
                        netID: net.id,
                        message: "网络「\(net.displayName)」包含重复端点 \(ep.portID)。"
                    ))
                    continue
                }
                guard let node = nodeByID[ep.nodeID] else {
                    issues.append(WiringValidationIssue(
                        kind: .missingNode,
                        netID: net.id,
                        message: "网络「\(net.displayName)」引用了丢失的节点 \(ep.nodeID.uuidString.prefix(8))。"
                    ))
                    continue
                }
                guard let port = node.port(id: ep.portID) else {
                    issues.append(WiringValidationIssue(
                        kind: .missingPort,
                        netID: net.id,
                        message: "网络「\(net.displayName)」引用了节点「\(node.displayName)」上不存在的端口 \(ep.portID)。"
                    ))
                    continue
                }
                resolved.append((ep, node, port))
            }

            guard resolved.count >= 2 else { continue }

            // 2. 拒绝非法自连（所有端点落在同一节点上）
            let distinctNodes = Set(resolved.map(\.node.id))
            if distinctNodes.count == 1 {
                issues.append(WiringValidationIssue(
                    kind: .selfConnection,
                    netID: net.id,
                    message: "拒绝非法自连：网络「\(net.displayName)」的端点全部位于同一节点「\(resolved[0].node.displayName)」。"
                ))
            }

            // 3. 跨网络重复端点检查（非被动探针、非参考地端口不能重复挂入多个不同网络）
            for item in resolved where item.port.direction != .passiveProbe && item.port.direction != .groundReference {
                if let prevNet = activePortOwners[item.endpoint.portKey], prevNet != net.id {
                    issues.append(WiringValidationIssue(
                        kind: .duplicateEndpoint,
                        netID: net.id,
                        message: "端口「\(item.node.displayName).\(item.port.displayName)」已被另一网络占用，不能重复接入。"
                    ))
                } else {
                    activePortOwners[item.endpoint.portKey] = net.id
                }
            }

            // 4. 供电参考一致性检查
            let distinctRefs = Set(resolved.map(\.port.powerReference))
            if distinctRefs.count > 1 {
                issues.append(WiringValidationIssue(
                    kind: .powerReferenceMismatch,
                    netID: net.id,
                    message: "网络「\(net.displayName)」供电参考不一致（\(distinctRefs.sorted().joined(separator: " / "))）。"
                ))
            }

            // 5. 电平类别检查（被动探针允许观测 3.3V CMOS / 模拟 / 差分，但 3.3V 与 5V 等不兼容电平拒绝）
            let nonProbeItems = resolved.filter { $0.port.direction != .passiveProbe }
            if let firstDomain = nonProbeItems.first?.port.voltageDomain {
                for item in nonProbeItems.dropFirst() {
                    if !firstDomain.isCompatible(with: item.port.voltageDomain) {
                        issues.append(WiringValidationIssue(
                            kind: .voltageDomainMismatch,
                            netID: net.id,
                            message: "网络「\(net.displayName)」电平类别不匹配：\(firstDomain.title) 与 \(item.port.voltageDomain.title)。"
                        ))
                    }
                }
            }

            // 6. 总线类型与引脚复用检查
            for item in nonProbeItems {
                if !Self.isPortBusCompatible(port: item.port, netBus: net.busType) {
                    issues.append(WiringValidationIssue(
                        kind: .busTypeMismatch,
                        netID: net.id,
                        message: "端口「\(item.node.displayName).\(item.port.displayName)」总线类型（\(item.port.busType.title)）与网络类型（\(net.busType.title)）不兼容。"
                    ))
                }
                if let afIssue = Self.validateAlternateFunction(node: item.node, port: item.port, netBus: net.busType) {
                    issues.append(WiringValidationIssue(
                        kind: .alternateFunctionMismatch,
                        netID: net.id,
                        message: afIssue
                    ))
                }
            }

            // 7. 推挽输出硬连检查（两个及以上推挽输出连接在同一网络一律拒绝；被动探针不计入驱动）
            let pushPullDrivers = nonProbeItems.filter { $0.port.direction == .pushPullOutput }
            if pushPullDrivers.count >= 2 {
                let names = pushPullDrivers.map { "\($0.node.displayName).\($0.port.displayName)" }.joined(separator: " 与 ")
                issues.append(WiringValidationIssue(
                    kind: .pushPullContention,
                    netID: net.id,
                    message: "拒绝两个推挽输出硬连：\(names) 不能同时驱动同一网络「\(net.displayName)」。"
                ))
            }

            // 8. 方向匹配检查（UART 网络必须由 TX 驱动 RX；禁止两个纯输入无驱动连接，纯探针观测除外）
            if net.busType == .uartTx || net.busType == .uartRx {
                let txCount = nonProbeItems.filter { $0.port.busType == .uartTx }.count
                let rxCount = nonProbeItems.filter { $0.port.busType == .uartRx }.count
                if nonProbeItems.count >= 2 && (txCount != 1 || rxCount < 1) {
                    issues.append(WiringValidationIssue(
                        kind: .directionMismatch,
                        netID: net.id,
                        message: "UART 网络「\(net.displayName)」方向错误：需要 1 路 TX 连接至 RX（当前 TX=\(txCount), RX=\(rxCount)）。"
                    ))
                }
            } else if nonProbeItems.count >= 2 {
                let allPureInputs = nonProbeItems.allSatisfy { $0.port.direction == .input }
                if allPureInputs {
                    issues.append(WiringValidationIssue(
                        kind: .directionMismatch,
                        netID: net.id,
                        message: "网络「\(net.displayName)」仅包含输入端口，缺少驱动端。"
                    ))
                }
            }
        }

        return WiringValidationResult(issues: issues)
    }

    private static func isPortBusCompatible(port: WiringPort, netBus: WiringBusType) -> Bool {
        if port.busType == .probe { return true }
        switch netBus {
        case .uartTx, .uartRx:
            return port.busType == .uartTx || port.busType == .uartRx
        default:
            return port.busType == netBus
        }
    }

    private static func validateAlternateFunction(node: WiringNode, port: WiringPort, netBus: WiringBusType) -> String? {
        guard let profile = node.kind.boardProfile,
              let pinName = port.pinName,
              let pin = Pin(pinName) else {
            return nil
        }
        switch netBus {
        case .uartTx, .uartRx:
            let opts = PinAlternateFunctions.options(for: pin, profile: profile)
            if !opts.contains(where: { $0.peripheral.hasPrefix("USART") || $0.peripheral.hasPrefix("UART") }) {
                return "引脚「\(node.displayName).\(pinName)」在 \(profile.name) 上不支持 UART 复用。"
            }
        case .i2c:
            let opts = PinAlternateFunctions.options(for: pin, profile: profile)
            if !opts.contains(where: { $0.peripheral.hasPrefix("I2C") }) {
                return "引脚「\(node.displayName).\(pinName)」在 \(profile.name) 上不支持 I²C 复用。"
            }
        default:
            break
        }
        return nil
    }

    /// 根据当前网络推导兼容旧版 `BoardTrial.run` 的 `BoardLink`。
    public func inferredLegacyLink() -> BoardLink {
        if nets.contains(where: { $0.busType == .rs485 }) { return .rs485 }
        if nets.contains(where: { $0.busType == .can }) { return .can1 }
        if nets.contains(where: { $0.busType == .i2c }) { return .i2c1 }
        if nets.contains(where: { $0.busType == .spi }) { return .spi1 }
        let uartNets = nets.filter { $0.busType == .uartTx || $0.busType == .uartRx }
        if !uartNets.isEmpty {
            let usesUart2 = uartNets.contains { net in
                net.endpoints.contains { $0.portID == "PA2" || $0.portID == "PA3" }
            }
            return usesUart2 ? .uart2 : .uart1
        }
        return .isolated
    }
}

/// 标准板型端口目录生成器。
public enum WiringPortCatalog {
    public static func standardPorts(for profile: BoardProfile) -> [WiringPort] {
        var ports: [WiringPort] = [
            WiringPort(id: "PA9", displayName: "PA9 (USART1_TX)", pinName: "PA9", direction: .pushPullOutput, voltageDomain: .logic3V3, busType: .uartTx, alternateFunction: "USART1_TX"),
            WiringPort(id: "PA10", displayName: "PA10 (USART1_RX)", pinName: "PA10", direction: .input, voltageDomain: .logic3V3, busType: .uartRx, alternateFunction: "USART1_RX"),
            WiringPort(id: "PA2", displayName: "PA2 (USART2_TX)", pinName: "PA2", direction: .pushPullOutput, voltageDomain: .logic3V3, busType: .uartTx, alternateFunction: "USART2_TX"),
            WiringPort(id: "PA3", displayName: "PA3 (USART2_RX)", pinName: "PA3", direction: .input, voltageDomain: .logic3V3, busType: .uartRx, alternateFunction: "USART2_RX"),
            WiringPort(id: "PB6", displayName: "PB6 (I2C1_SCL)", pinName: "PB6", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .i2c, alternateFunction: "I2C1_SCL"),
            WiringPort(id: "PB7", displayName: "PB7 (I2C1_SDA)", pinName: "PB7", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .i2c, alternateFunction: "I2C1_SDA"),
            WiringPort(id: "PA5", displayName: "PA5 (SPI1_SCK)", pinName: "PA5", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .spi, alternateFunction: "SPI1_SCK"),
            WiringPort(id: "PA7", displayName: "PA7 (SPI1_MOSI)", pinName: "PA7", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .spi, alternateFunction: "SPI1_MOSI"),
            WiringPort(id: "PA6", displayName: "PA6 (SPI1_MISO)", pinName: "PA6", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .spi, alternateFunction: "SPI1_MISO"),
            WiringPort(id: "PA4", displayName: "PA4 (SPI1_CS)", pinName: "PA4", direction: .openDrainBidirectional, voltageDomain: .logic3V3, busType: .spi, alternateFunction: "SPI1_NSS"),
            WiringPort(id: "RS485_AB", displayName: "RS485 A/B", pinName: nil, direction: .differentialBus, voltageDomain: .rs485Diff, busType: .rs485, alternateFunction: "USART1_RS485"),
            WiringPort(id: "CAN1_BUS", displayName: "CAN1 H/L", pinName: nil, direction: .differentialBus, voltageDomain: .canDiff, busType: .can, alternateFunction: "CAN1"),
            WiringPort(id: "GND", displayName: "GND", pinName: nil, direction: .groundReference, voltageDomain: .ground, busType: .ground, alternateFunction: nil)
        ]
        switch profile {
        case .xyd407:
            ports.append(WiringPort(id: "PC4", displayName: "PC4 (LED1)", pinName: "PC4", direction: .pushPullOutput, voltageDomain: .logic3V3, busType: .gpio, alternateFunction: "GPIO_OUT"))
            ports.append(WiringPort(id: "PA0", displayName: "PA0 (K1)", pinName: "PA0", direction: .input, voltageDomain: .logic3V3, busType: .gpio, alternateFunction: "GPIO_IN"))
        case .mini103:
            ports.append(WiringPort(id: "PC13", displayName: "PC13 (LED)", pinName: "PC13", direction: .pushPullOutput, voltageDomain: .logic3V3, busType: .gpio, alternateFunction: "GPIO_OUT"))
            ports.append(WiringPort(id: "PB1", displayName: "PB1 (EXTI1)", pinName: "PB1", direction: .input, voltageDomain: .logic3V3, busType: .gpio, alternateFunction: "GPIO_IN"))
        }
        return ports
    }

    public static func passiveProbeNode(name: String, id: UUID = UUID(), x: Double = 260, y: Double = 220) -> WiringNode {
        WiringNode(
            id: id,
            kind: .passiveProbe,
            displayName: name,
            ports: [
                WiringPort(
                    id: "PROBE_IN",
                    displayName: "探针输入",
                    pinName: nil,
                    direction: .passiveProbe,
                    voltageDomain: .logic3V3,
                    busType: .probe,
                    alternateFunction: nil,
                    powerReference: "GND"
                )
            ],
            positionX: x,
            positionY: y
        )
    }
}

/// 旧点对点 `BoardLink` 到 `WiringTopology` 的显式迁移报告。
public struct WiringMigrationReport: Equatable, Sendable {
    public let ruleVersion: String
    public let sourceLink: BoardLink
    public let appliedRules: [String]
    public let topology: WiringTopology
}

#if canImport(CryptoKit) || canImport(Crypto)
/// 将旧版 `BoardNetwork`（点对点 `BoardLink`）按显式规则转换为节点/端口/网络/端点拓扑。
public enum WiringTopologyMigrator {
    public static let ruleVersion = "legacy-link-v1-to-topology-v1"

    public static func migrate(from network: BoardNetwork) -> WiringMigrationReport {
        if let existing = network.topology {
            return WiringMigrationReport(
                ruleVersion: existing.migrationRuleVersion ?? ruleVersion,
                sourceLink: network.link,
                appliedRules: ["保留工程已保存的节点/端口/网络拓扑（schema v\(existing.schemaVersion)）"],
                topology: existing
            )
        }

        let nodes: [WiringNode] = network.nodes.enumerated().map { idx, node in
            let kind: WiringNodeKind = node.profile == .xyd407 ? .mcuF407 : .mcuF103
            let col = idx % 2
            let row = idx / 2
            return WiringNode(
                id: node.id,
                kind: kind,
                displayName: node.name,
                ports: WiringPortCatalog.standardPorts(for: node.profile),
                positionX: Double(40 + col * 280),
                positionY: Double(40 + row * 190)
            )
        }

        var nets: [WiringNet] = []
        var rules: [String] = ["为 \(nodes.count) 个 MCU 节点生成稳定 ID（继承 BoardNode.id）与标准板型端口表"]

        switch network.link {
        case .isolated:
            rules.append("旧连接 .isolated -> 不建立板间信号网络")
        case .uart1:
            if nodes.count == 2 {
                let a = nodes[0], b = nodes[1]
                nets.append(WiringNet(
                    displayName: "USART1 \(a.displayName)→\(b.displayName)",
                    busType: .uartTx,
                    voltageDomain: .logic3V3,
                    endpoints: [
                        WiringEndpoint(nodeID: a.id, portID: "PA9", role: .driver),
                        WiringEndpoint(nodeID: b.id, portID: "PA10", role: .receiver)
                    ]
                ))
                nets.append(WiringNet(
                    displayName: "USART1 \(b.displayName)→\(a.displayName)",
                    busType: .uartTx,
                    voltageDomain: .logic3V3,
                    endpoints: [
                        WiringEndpoint(nodeID: b.id, portID: "PA9", role: .driver),
                        WiringEndpoint(nodeID: a.id, portID: "PA10", role: .receiver)
                    ]
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: [
                        WiringEndpoint(nodeID: a.id, portID: "GND", role: .reference),
                        WiringEndpoint(nodeID: b.id, portID: "GND", role: .reference)
                    ]
                ))
                rules.append("旧点对点 .uart1 -> 迁移为 PA9(TX)↔PA10(RX) 双向交叉网络与共地 GND")
            }
        case .uart2:
            if nodes.count == 2 {
                let a = nodes[0], b = nodes[1]
                nets.append(WiringNet(
                    displayName: "USART2 \(a.displayName)→\(b.displayName)",
                    busType: .uartTx,
                    voltageDomain: .logic3V3,
                    endpoints: [
                        WiringEndpoint(nodeID: a.id, portID: "PA2", role: .driver),
                        WiringEndpoint(nodeID: b.id, portID: "PA3", role: .receiver)
                    ]
                ))
                nets.append(WiringNet(
                    displayName: "USART2 \(b.displayName)→\(a.displayName)",
                    busType: .uartTx,
                    voltageDomain: .logic3V3,
                    endpoints: [
                        WiringEndpoint(nodeID: b.id, portID: "PA2", role: .driver),
                        WiringEndpoint(nodeID: a.id, portID: "PA3", role: .receiver)
                    ]
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: [
                        WiringEndpoint(nodeID: a.id, portID: "GND", role: .reference),
                        WiringEndpoint(nodeID: b.id, portID: "GND", role: .reference)
                    ]
                ))
                rules.append("旧点对点 .uart2 -> 迁移为 PA2(TX)↔PA3(RX) 双向交叉网络与共地 GND")
            }
        case .rs485:
            if nodes.count >= 2 {
                nets.append(WiringNet(
                    displayName: "RS485 共享差分总线",
                    busType: .rs485,
                    voltageDomain: .rs485Diff,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "RS485_AB", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "GND", role: .reference) }
                ))
                rules.append("旧共享总线 .rs485 -> 迁移为多端点 RS485 差分网络与共地 GND")
            }
        case .can1:
            if nodes.count >= 2 {
                nets.append(WiringNet(
                    displayName: "CAN1 共享总线",
                    busType: .can,
                    voltageDomain: .canDiff,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "CAN1_BUS", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "GND", role: .reference) }
                ))
                rules.append("旧共享总线 .can1 -> 迁移为多端点 CAN1 差分网络与共地 GND")
            }
        case .i2c1:
            if nodes.count >= 2 {
                nets.append(WiringNet(
                    displayName: "I2C1_SCL（开漏上拉）",
                    busType: .i2c,
                    voltageDomain: .logic3V3,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "PB6", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "I2C1_SDA（开漏上拉）",
                    busType: .i2c,
                    voltageDomain: .logic3V3,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "PB7", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "GND", role: .reference) }
                ))
                rules.append("旧共享总线 .i2c1 -> 迁移为开漏 PB6(SCL)/PB7(SDA) 多端点网络与共地 GND")
            }
        case .spi1:
            if nodes.count >= 2 {
                nets.append(WiringNet(
                    displayName: "SPI1_SCK",
                    busType: .spi,
                    voltageDomain: .logic3V3,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "PA5", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "SPI1_MOSI",
                    busType: .spi,
                    voltageDomain: .logic3V3,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "PA7", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "SPI1_MISO",
                    busType: .spi,
                    voltageDomain: .logic3V3,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "PA6", role: .bidirectional) }
                ))
                nets.append(WiringNet(
                    displayName: "共地 GND",
                    busType: .ground,
                    voltageDomain: .ground,
                    endpoints: nodes.map { WiringEndpoint(nodeID: $0.id, portID: "GND", role: .reference) }
                ))
                rules.append("旧共享总线 .spi1 -> 迁移为 SPI1 SCK/MOSI/MISO 共享线与共地 GND（各从机独立 CS）")
            }
        }

        let topology = WiringTopology(
            schemaVersion: WiringTopology.currentSchemaVersion,
            nodes: nodes,
            nets: nets,
            migrationRuleVersion: ruleVersion
        )
        return WiringMigrationReport(
            ruleVersion: ruleVersion,
            sourceLink: network.link,
            appliedRules: rules,
            topology: topology
        )
    }
}
#endif

/// 带撤销/重做与拖线实时校验的拓扑编辑器（非法操作原子回滚，不污染撤销栈）。
public struct WiringTopologyEditor: Equatable, Sendable {
    public struct HistoryEntry: Equatable, Sendable {
        public let actionName: String
        public let topology: WiringTopology
    }

    public private(set) var current: WiringTopology
    public private(set) var undoStack: [HistoryEntry] = []
    public private(set) var redoStack: [HistoryEntry] = []
    public let maxHistory: Int

    public init(topology: WiringTopology, maxHistory: Int = 64) {
        self.current = topology
        self.maxHistory = max(1, maxHistory)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    private mutating func commit(action: String, candidate: WiringTopology) throws {
        let validation = candidate.validate()
        if let first = validation.issues.first {
            throw first
        }
        undoStack.append(HistoryEntry(actionName: action, topology: current))
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
        current = candidate
    }

    /// 拖线连接两个端口：若其中一端已处于兼容网络，则合并加入该网络；否则新建网络。
    @discardableResult
    public mutating func connect(
        fromNodeID: UUID,
        fromPortID: String,
        toNodeID: UUID,
        toPortID: String,
        netDisplayName: String? = nil
    ) throws -> UUID {
        guard let fromNode = current.node(id: fromNodeID) else {
            throw WiringValidationIssue(kind: .missingNode, message: "起始节点 \(fromNodeID.uuidString.prefix(8)) 不存在。")
        }
        guard let toNode = current.node(id: toNodeID) else {
            throw WiringValidationIssue(kind: .missingNode, message: "目标节点 \(toNodeID.uuidString.prefix(8)) 不存在。")
        }
        guard let fromPort = fromNode.port(id: fromPortID) else {
            throw WiringValidationIssue(kind: .missingPort, message: "节点「\(fromNode.displayName)」不存在端口 \(fromPortID)。")
        }
        guard let toPort = toNode.port(id: toPortID) else {
            throw WiringValidationIssue(kind: .missingPort, message: "节点「\(toNode.displayName)」不存在端口 \(toPortID)。")
        }

        let fromRole = Self.endpointRole(for: fromPort.direction)
        let toRole = Self.endpointRole(for: toPort.direction)
        let epFrom = WiringEndpoint(nodeID: fromNodeID, portID: fromPortID, role: fromRole)
        let epTo = WiringEndpoint(nodeID: toNodeID, portID: toPortID, role: toRole)

        var candidate = current

        // 若任一端为被动探针，优先挂载到另一端所在的现有网络，允许合法探针共享不误报
        if fromPort.direction == .passiveProbe, let idx = candidate.nets.firstIndex(where: { $0.endpoints.contains { $0.portKey == epTo.portKey } }) {
            candidate.nets[idx].endpoints.append(epFrom)
            try commit(action: "挂载探针 \(fromNode.displayName)", candidate: candidate)
            return candidate.nets[idx].id
        }
        if toPort.direction == .passiveProbe, let idx = candidate.nets.firstIndex(where: { $0.endpoints.contains { $0.portKey == epFrom.portKey } }) {
            candidate.nets[idx].endpoints.append(epTo)
            try commit(action: "挂载探针 \(toNode.displayName)", candidate: candidate)
            return candidate.nets[idx].id
        }

        // 决定新网络的总线类型与电平域（若一端是探针，沿用非探针端）
        let anchorPort = fromPort.direction == .passiveProbe ? toPort : fromPort
        let netName = netDisplayName ?? "\(fromNode.displayName).\(fromPort.id) ↔ \(toNode.displayName).\(toPort.id)"
        let newNet = WiringNet(
            displayName: netName,
            busType: anchorPort.busType,
            voltageDomain: anchorPort.voltageDomain,
            powerReference: anchorPort.powerReference,
            endpoints: [epFrom, epTo]
        )
        candidate.nets.append(newNet)
        try commit(action: "连线 \(netName)", candidate: candidate)
        return newNet.id
    }

    /// 向既有网络追加一个端点（例如共享总线新增节点或挂载被动探针）。
    public mutating func attachEndpoint(nodeID: UUID, portID: String, toNetID netID: UUID) throws {
        guard let node = current.node(id: nodeID) else {
            throw WiringValidationIssue(kind: .missingNode, message: "节点 \(nodeID.uuidString.prefix(8)) 不存在。")
        }
        guard let port = node.port(id: portID) else {
            throw WiringValidationIssue(kind: .missingPort, message: "节点「\(node.displayName)」不存在端口 \(portID)。")
        }
        guard let idx = current.nets.firstIndex(where: { $0.id == netID }) else {
            throw WiringValidationIssue(kind: .insufficientEndpoints, message: "目标网络不存在。")
        }
        var candidate = current
        candidate.nets[idx].endpoints.append(
            WiringEndpoint(nodeID: nodeID, portID: portID, role: Self.endpointRole(for: port.direction))
        )
        try commit(action: "接入 \(node.displayName).\(port.id)", candidate: candidate)
    }

    /// 删除整条网络。
    public mutating func removeNet(id netID: UUID) throws {
        guard let idx = current.nets.firstIndex(where: { $0.id == netID }) else { return }
        var candidate = current
        let name = candidate.nets[idx].displayName
        candidate.nets.remove(at: idx)
        try commit(action: "移除网络 \(name)", candidate: candidate)
    }

    /// 独立修改节点显示名，不改变其稳定 `node.id` 与任何端点引用。
    public mutating func renameNode(id nodeID: UUID, displayName: String) throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 48 else {
            throw LabFailure("节点显示名需为 1–48 个字符。")
        }
        guard let idx = current.nodes.firstIndex(where: { $0.id == nodeID }) else {
            throw WiringValidationIssue(kind: .missingNode, message: "节点不存在。")
        }
        var candidate = current
        candidate.nodes[idx].displayName = trimmed
        try commit(action: "重命名节点 \(trimmed)", candidate: candidate)
    }

    /// 独立修改网络显示名，不改变其稳定 `net.id`。
    public mutating func renameNet(id netID: UUID, displayName: String) throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else {
            throw LabFailure("网络显示名需为 1–64 个字符。")
        }
        guard let idx = current.nets.firstIndex(where: { $0.id == netID }) else {
            throw WiringValidationIssue(kind: .insufficientEndpoints, message: "网络不存在。")
        }
        var candidate = current
        candidate.nets[idx].displayName = trimmed
        try commit(action: "重命名网络 \(trimmed)", candidate: candidate)
    }

    /// 添加被动探针节点（允许与任意兼容信号网络共享，不报冲突）。
    @discardableResult
    public mutating func addPassiveProbe(name: String, x: Double = 260, y: Double = 220) throws -> UUID {
        let probe = WiringPortCatalog.passiveProbeNode(name: name, x: x, y: y)
        var candidate = current
        candidate.nodes.append(probe)
        try commit(action: "添加探针 \(name)", candidate: candidate)
        return probe.id
    }

    /// 撤销上一步操作。
    @discardableResult
    public mutating func undo() -> String? {
        guard let last = undoStack.popLast() else { return nil }
        redoStack.append(HistoryEntry(actionName: last.actionName, topology: current))
        current = last.topology
        return last.actionName
    }

    /// 重做已撤销的操作。
    @discardableResult
    public mutating func redo() -> String? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(HistoryEntry(actionName: next.actionName, topology: current))
        current = next.topology
        return next.actionName
    }

    private static func endpointRole(for direction: WiringDirection) -> WiringEndpointRole {
        switch direction {
        case .pushPullOutput, .powerSupply: return .driver
        case .input: return .receiver
        case .openDrainBidirectional, .differentialBus: return .bidirectional
        case .passiveProbe: return .passiveProbe
        case .groundReference: return .reference
        }
    }
}
