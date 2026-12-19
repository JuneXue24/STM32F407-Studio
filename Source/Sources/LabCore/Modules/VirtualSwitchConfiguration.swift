import Foundation

public enum VirtualSwitchPortKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case ethMAC = "eth_mac"
    case w5500 = "w5500"
    case virtualNode = "virtual_node"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .ethMAC: return "STM32 原生 ETH"
        case .w5500: return "W5500 SPI"
        case .virtualNode: return "虚拟节点"
        }
    }
}

public struct VirtualSwitchNodeConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { portIndex }
    public var portIndex: Int
    public var name: String
    public var macAddress: String
    public var ipAddress: String
    public var linkUp: Bool
    public var autoReply: Bool

    public init(portIndex: Int,
                name: String,
                macAddress: String,
                ipAddress: String,
                linkUp: Bool = true,
                autoReply: Bool = true) {
        self.portIndex = portIndex
        self.name = name
        self.macAddress = macAddress
        self.ipAddress = ipAddress
        self.linkUp = linkUp
        self.autoReply = autoReply
    }

    public func checked() throws -> Self {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (0...7).contains(portIndex) else { throw LabFailure("虚拟交换机端口编号须在 0–7 之间。") }
        guard (1...24).contains(copy.name.count) else { throw LabFailure("虚拟节点名称长度须在 1–24 个字符之间。") }
        guard let mac = W5500SPICodec.parseMAC(macAddress) else {
            throw LabFailure("端口 \(portIndex) 的 MAC 地址无效，例如 02:00:5E:00:00:01。")
        }
        guard W5500SPICodec.parseIPv4(ipAddress) != nil else {
            throw LabFailure("端口 \(portIndex) 的 IPv4 地址无效，例如 192.168.1.1。")
        }
        copy.macAddress = mac.map { String(format: "%02X", $0) }.joined(separator: ":")
        copy.ipAddress = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}

public struct VirtualSwitchConfiguration: Codable, Equatable, Sendable {
    public var switchName: String
    public var agingSeconds: Int
    public var lossPercent: Int
    public var latencyUS: Int
    public var captureEnabled: Bool
    public var nodes: [VirtualSwitchNodeConfig]

    public static let defaultNodes: [VirtualSwitchNodeConfig] = [
        VirtualSwitchNodeConfig(portIndex: 1, name: "Gateway", macAddress: "02:00:5E:00:00:01", ipAddress: "192.168.1.1", linkUp: true, autoReply: true),
        VirtualSwitchNodeConfig(portIndex: 2, name: "PLC-Node", macAddress: "02:00:5E:00:00:20", ipAddress: "192.168.1.20", linkUp: true, autoReply: true),
        VirtualSwitchNodeConfig(portIndex: 3, name: "HMI-Node", macAddress: "02:00:5E:00:00:30", ipAddress: "192.168.1.30", linkUp: true, autoReply: true)
    ]

    public init(switchName: String = "LAN-SW0",
                agingSeconds: Int = 300,
                lossPercent: Int = 0,
                latencyUS: Int = 0,
                captureEnabled: Bool = true,
                nodes: [VirtualSwitchNodeConfig] = defaultNodes) {
        self.switchName = switchName
        self.agingSeconds = agingSeconds
        self.lossPercent = lossPercent
        self.latencyUS = latencyUS
        self.captureEnabled = captureEnabled
        self.nodes = nodes
    }

    public func checked() throws -> Self {
        var copy = self
        copy.switchName = switchName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(copy.switchName.count) else {
            throw LabFailure("虚拟交换机名称须在 1–24 个字符之间。")
        }
        guard (10...3600).contains(agingSeconds) else {
            throw LabFailure("MAC 转发表老化时间须在 10–3,600 秒之间。")
        }
        guard (0...100).contains(lossPercent) else {
            throw LabFailure("虚拟交换机丢包率须在 0–100% 之间。")
        }
        guard (0...500_000).contains(latencyUS) else {
            throw LabFailure("虚拟交换机转发延迟须在 0–500,000 µs 之间。")
        }
        guard (1...7).contains(nodes.count) else {
            throw LabFailure("虚拟交换机须配置 1–7 个虚拟对端节点。")
        }
        let validated = try nodes.map { try $0.checked() }
        var seenPorts = Set<Int>()
        var seenMACs = Set<String>()
        for n in validated {
            guard n.portIndex != 0 else { throw LabFailure("端口 0 保留给 STM32 主控板卡，虚拟节点请使用端口 1–7。") }
            guard seenPorts.insert(n.portIndex).inserted else { throw LabFailure("虚拟交换机端口 \(n.portIndex) 重复。") }
            guard seenMACs.insert(n.macAddress).inserted else { throw LabFailure("虚拟交换机节点 MAC 地址 \(n.macAddress) 重复。") }
        }
        copy.nodes = validated.sorted { $0.portIndex < $1.portIndex }
        return copy
    }

    public var summary: String {
        let fault = lossPercent > 0 ? " · 丢包 \(lossPercent)%" : ""
        return "\(switchName) · \(nodes.count + 1) 端口 · 老化 \(agingSeconds)s\(fault)"
    }
}

public struct VirtualSwitchAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: VirtualSwitchConfiguration
    public let device: String

    public init(id: UUID, name: String = "虚拟以太网交换机", config: VirtualSwitchConfiguration, index: Int = 0) {
        self.id = id
        self.name = name
        self.config = config
        self.device = "vswitch\(index)"
    }
}

public struct VirtualSwitchPortSnapshot: Equatable, Identifiable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let name: String
    public let kind: VirtualSwitchPortKind
    public let macAddress: String
    public let ipAddress: String
    public let linkUp: Bool
    public let autoReply: Bool
    public let rxFrames: Int
    public let txFrames: Int
    public let droppedFrames: Int
}

public struct VirtualSwitchMacEntry: Equatable, Identifiable, Sendable {
    public var id: String { macAddress }
    public let macAddress: String
    public let portIndex: Int
    public let hits: Int
}

public enum VirtualSwitchForwardAction: String, Equatable, Sendable {
    case forward = "FWD"
    case flood = "FLOOD"
    case drop = "DROP"
    case filter = "FILTER"
}

public struct VirtualSwitchPacketRecord: Equatable, Identifiable, Sendable {
    public var id: Int { sequence }
    public let sequence: Int
    public let ingressPort: Int
    public let egressMask: Int
    public let action: VirtualSwitchForwardAction
    public let protocolName: String
    public let length: Int
    public let srcMAC: String
    public let dstMAC: String
    public let summary: String

    public var egressPorts: [Int] {
        (0..<8).filter { (egressMask & (1 << $0)) != 0 }
    }

    public var egressDescription: String {
        let list = egressPorts.map { "P\($0)" }
        return list.isEmpty ? "—" : list.joined(separator: ",")
    }
}

public struct VirtualSwitchSnapshot: Equatable, Sendable {
    public let switchName: String
    public let portCount: Int
    public let agingSeconds: Int
    public let lossPercent: Int
    public let latencyUS: Int
    public let captureEnabled: Bool
    public let totalFrames: Int
    public let totalBytes: Int
    public let unicastFrames: Int
    public let broadcastFrames: Int
    public let floodedFrames: Int
    public let filteredFrames: Int
    public let droppedFrames: Int
    public let autoReplies: Int
    public let macEntryCount: Int
    public let ports: [VirtualSwitchPortSnapshot]
    public let macTable: [VirtualSwitchMacEntry]
    public let packets: [VirtualSwitchPacketRecord]

    public static func parse(_ raw: String) throws -> Self {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let sections = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 4 else { throw LabFailure("虚拟交换机状态快照格式无效。") }

        let hdr = sections[0].split(separator: ",")
        guard hdr.count == 15,
              let portCount = Int(hdr[1]),
              let agingSeconds = Int(hdr[2]),
              let lossPercent = Int(hdr[3]),
              let latencyUS = Int(hdr[4]),
              let captureInt = Int(hdr[5]),
              let totalFrames = Int(hdr[6]),
              let totalBytes = Int(hdr[7]),
              let unicastFrames = Int(hdr[8]),
              let broadcastFrames = Int(hdr[9]),
              let floodedFrames = Int(hdr[10]),
              let filteredFrames = Int(hdr[11]),
              let droppedFrames = Int(hdr[12]),
              let autoReplies = Int(hdr[13]),
              let macEntryCount = Int(hdr[14]) else {
            throw LabFailure("虚拟交换机头信息字段解析失败。")
        }

        var ports: [VirtualSwitchPortSnapshot] = []
        if sections[1] != "-" && !sections[1].isEmpty {
            for item in sections[1].split(separator: ";") {
                let f = item.split(separator: ",")
                guard f.count == 10,
                      let idx = Int(f[0]),
                      let linkInt = Int(f[5]),
                      let replyInt = Int(f[6]),
                      let rx = Int(f[7]),
                      let tx = Int(f[8]),
                      let drop = Int(f[9]) else { continue }
                ports.append(VirtualSwitchPortSnapshot(
                    index: idx,
                    name: String(f[1]),
                    kind: VirtualSwitchPortKind(rawValue: String(f[2])) ?? .virtualNode,
                    macAddress: String(f[3]).replacingOccurrences(of: "-", with: ":"),
                    ipAddress: String(f[4]),
                    linkUp: linkInt != 0,
                    autoReply: replyInt != 0,
                    rxFrames: rx,
                    txFrames: tx,
                    droppedFrames: drop
                ))
            }
        }

        var macTable: [VirtualSwitchMacEntry] = []
        if sections[2] != "-" && !sections[2].isEmpty {
            for item in sections[2].split(separator: ";") {
                let f = item.split(separator: ",")
                guard f.count == 3, let portIdx = Int(f[1]), let hits = Int(f[2]) else { continue }
                macTable.append(VirtualSwitchMacEntry(
                    macAddress: String(f[0]).replacingOccurrences(of: "-", with: ":"),
                    portIndex: portIdx,
                    hits: hits
                ))
            }
        }

        var packets: [VirtualSwitchPacketRecord] = []
        if sections[3] != "-" && !sections[3].isEmpty {
            for item in sections[3].split(separator: ";") {
                let f = item.split(separator: ",")
                guard f.count >= 9,
                      let seq = Int(f[0]),
                      let inPort = Int(f[1]),
                      let outMask = Int(f[2]),
                      let action = VirtualSwitchForwardAction(rawValue: String(f[3])),
                      let len = Int(f[5]) else { continue }
                packets.append(VirtualSwitchPacketRecord(
                    sequence: seq,
                    ingressPort: inPort,
                    egressMask: outMask,
                    action: action,
                    protocolName: String(f[4]),
                    length: len,
                    srcMAC: String(f[6]).replacingOccurrences(of: "-", with: ":"),
                    dstMAC: String(f[7]).replacingOccurrences(of: "-", with: ":"),
                    summary: f[8...].joined(separator: ",")
                ))
            }
        }

        return VirtualSwitchSnapshot(
            switchName: String(hdr[0]),
            portCount: portCount,
            agingSeconds: agingSeconds,
            lossPercent: lossPercent,
            latencyUS: latencyUS,
            captureEnabled: captureInt != 0,
            totalFrames: totalFrames,
            totalBytes: totalBytes,
            unicastFrames: unicastFrames,
            broadcastFrames: broadcastFrames,
            floodedFrames: floodedFrames,
            filteredFrames: filteredFrames,
            droppedFrames: droppedFrames,
            autoReplies: autoReplies,
            macEntryCount: macEntryCount,
            ports: ports,
            macTable: macTable,
            packets: packets
        )
    }
}

/// Pure-Swift L2 switching model and packet monitor filter used for offline verification & UI filtering.
public struct VirtualSwitchEngine: Sendable {
    public private(set) var macTable: [String: Int] = [:]
    public private(set) var linkUpPorts: Set<Int>

    public init(linkUpPorts: Set<Int> = [0, 1, 2, 3]) {
        self.linkUpPorts = linkUpPorts
    }

    public mutating func setPortLink(_ port: Int, up: Bool) {
        if up {
            linkUpPorts.insert(port)
        } else {
            linkUpPorts.remove(port)
            macTable = macTable.filter { $0.value != port }
        }
    }

    public mutating func forward(ingressPort: Int, srcMAC: String, dstMAC: String) -> (action: VirtualSwitchForwardAction, egressPorts: [Int]) {
        guard linkUpPorts.contains(ingressPort) else { return (.drop, []) }
        let normSrc = srcMAC.uppercased().replacingOccurrences(of: "-", with: ":")
        let normDst = dstMAC.uppercased().replacingOccurrences(of: "-", with: ":")
        if let firstByte = UInt8(normSrc.prefix(2), radix: 16), (firstByte & 1) == 0 {
            macTable[normSrc] = ingressPort
        }
        let isBroadcast = normDst == "FF:FF:FF:FF:FF:FF"
        let isMulticast = (UInt8(normDst.prefix(2), radix: 16) ?? 0) & 1 != 0
        if isBroadcast || isMulticast {
            return (.flood, linkUpPorts.filter { $0 != ingressPort }.sorted())
        }
        if let knownPort = macTable[normDst] {
            if knownPort == ingressPort { return (.filter, []) }
            return linkUpPorts.contains(knownPort) ? (.forward, [knownPort]) : (.drop, [])
        }
        return (.flood, linkUpPorts.filter { $0 != ingressPort }.sorted())
    }

    public static func filterPackets(_ packets: [VirtualSwitchPacketRecord],
                                     protocolFilter: String = "ALL",
                                     portFilter: Int? = nil,
                                     query: String = "") -> [VirtualSwitchPacketRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return packets.filter { pkt in
            if protocolFilter != "ALL" && pkt.protocolName.uppercased() != protocolFilter.uppercased() {
                return false
            }
            if let port = portFilter, pkt.ingressPort != port && !pkt.egressPorts.contains(port) {
                return false
            }
            if !q.isEmpty {
                let hay = "\(pkt.protocolName) \(pkt.action.rawValue) \(pkt.srcMAC) \(pkt.dstMAC) \(pkt.summary)".uppercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }
}
