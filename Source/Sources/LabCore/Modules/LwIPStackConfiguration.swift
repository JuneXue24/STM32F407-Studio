import Foundation

/// Static IPv4 netif parameters for the isolated STM32F407 LwIP stack.
public struct LwIPNetifConfig: Codable, Equatable, Sendable {
    public var ipAddress: String
    public var netmask: String
    public var gateway: String
    public var macAddress: String
    public var mtu: Int
    public var usesHostPhysicalNetwork: Bool

    public static let defaultIsolated = LwIPNetifConfig(
        ipAddress: "192.168.1.101",
        netmask: "255.255.255.0",
        gateway: "192.168.1.1",
        macAddress: "02:00:40:7E:01:01",
        mtu: 1500,
        usesHostPhysicalNetwork: false
    )

    public init(ipAddress: String,
                netmask: String,
                gateway: String,
                macAddress: String,
                mtu: Int = 1500,
                usesHostPhysicalNetwork: Bool = false) {
        self.ipAddress = ipAddress
        self.netmask = netmask
        self.gateway = gateway
        self.macAddress = macAddress
        self.mtu = mtu
        self.usesHostPhysicalNetwork = usesHostPhysicalNetwork
    }

    public func checked() throws -> Self {
        guard W5500SPICodec.parseIPv4(ipAddress) != nil,
              W5500SPICodec.parseIPv4(netmask) != nil,
              W5500SPICodec.parseIPv4(gateway) != nil else {
            throw LabFailure("LwIP 静态 IPv4 地址、掩码或网关格式无效。")
        }
        guard W5500SPICodec.parseMAC(macAddress) != nil else {
            throw LabFailure("LwIP netif MAC 地址格式无效。")
        }
        guard (576...1500).contains(mtu) else {
            throw LabFailure("LwIP netif MTU 须在 576–1500 字节之间。")
        }
        guard !usesHostPhysicalNetwork else {
            throw LabFailure("LwIP 仿真协议栈禁止使用宿主物理网络。")
        }
        return self
    }
}

public enum LwIPTCPState: UInt32, Equatable, Sendable {
    case closed = 0
    case synSent = 1
    case established = 2
    case finWait = 3
    case timedOut = 4
    case aborted = 5

    public var title: String {
        switch self {
        case .closed: return "CLOSED"
        case .synSent: return "SYN_SENT"
        case .established: return "ESTABLISHED"
        case .finWait: return "FIN_WAIT"
        case .timedOut: return "TIMED_OUT"
        case .aborted: return "ABORTED"
        }
    }
}

/// Decoded 32-word SRAM telemetry block exported at 0x2000_0000 by `lwip-stack.elf`.
public struct LwIPStackTelemetry: Equatable, Sendable {
    public static let expectedMagic: UInt32 = 0x4C57_4950 // "LWIP"
    public static let wordCount: Int = 32

    public let magic: UInt32
    public let stage: UInt32
    public let cmdMailbox: UInt32
    public let doneSeq: UInt32
    public let sysTickMs: UInt32
    public let netifLinkUp: Bool
    public let linkCallbackCount: UInt32
    public let netifTxCount: UInt32
    public let netifRxCount: UInt32
    public let pbufAllocCount: UInt32
    public let pbufFreeCount: UInt32
    public let pbufInUse: UInt32
    public let tcpipThreadLoops: UInt32
    public let mboxPostCount: UInt32
    public let mboxFetchCount: UInt32
    public let timerTickCount: UInt32
    public let arpTxCount: UInt32
    public let arpRxCount: UInt32
    public let arpResolvedIP: UInt32
    public let icmpTxCount: UInt32
    public let icmpRxCount: UInt32
    public let icmpLastSeq: UInt32
    public let udpTxCount: UInt32
    public let udpRxCount: UInt32
    public let udpEchoMatched: UInt32
    public let tcpState: LwIPTCPState
    public let tcpTxCount: UInt32
    public let tcpRxCount: UInt32
    public let tcpRetransmitCount: UInt32
    public let tcpTimeoutCount: UInt32
    public let tcpEchoMatched: UInt32
    public let tcpClosedClean: UInt32

    public static func decode(words: [UInt32]) throws -> Self {
        guard words.count >= Self.wordCount else {
            throw LabFailure("LwIP 遥测字数不足（需要 \(Self.wordCount) 个 32 位字）。")
        }
        return LwIPStackTelemetry(
            magic: words[0],
            stage: words[1],
            cmdMailbox: words[2],
            doneSeq: words[3],
            sysTickMs: words[4],
            netifLinkUp: words[5] != 0,
            linkCallbackCount: words[6],
            netifTxCount: words[7],
            netifRxCount: words[8],
            pbufAllocCount: words[9],
            pbufFreeCount: words[10],
            pbufInUse: words[11],
            tcpipThreadLoops: words[12],
            mboxPostCount: words[13],
            mboxFetchCount: words[14],
            timerTickCount: words[15],
            arpTxCount: words[16],
            arpRxCount: words[17],
            arpResolvedIP: words[18],
            icmpTxCount: words[19],
            icmpRxCount: words[20],
            icmpLastSeq: words[21],
            udpTxCount: words[22],
            udpRxCount: words[23],
            udpEchoMatched: words[24],
            tcpState: LwIPTCPState(rawValue: words[25]) ?? .aborted,
            tcpTxCount: words[26],
            tcpRxCount: words[27],
            tcpRetransmitCount: words[28],
            tcpTimeoutCount: words[29],
            tcpEchoMatched: words[30],
            tcpClosedClean: words[31]
        )
    }

    public var isPbufBalanced: Bool {
        pbufInUse == 0 && pbufAllocCount > 0 && pbufAllocCount == pbufFreeCount
    }

    public var formattedResolvedIP: String {
        let b0 = (arpResolvedIP >> 24) & 0xFF
        let b1 = (arpResolvedIP >> 16) & 0xFF
        let b2 = (arpResolvedIP >> 8) & 0xFF
        let b3 = arpResolvedIP & 0xFF
        return "\(b0).\(b1).\(b2).\(b3)"
    }
}

/// Cross-verifies firmware-side LwIP counters against isolated virtual switch packet captures.
public struct LwIPSessionAudit: Equatable, Sendable {
    public let arpPackets: Int
    public let icmpPackets: Int
    public let udpPackets: Int
    public let tcpPackets: Int
    public let droppedPackets: Int
    public let mcuSourceMACMatched: Bool
    public let countsConsistent: Bool

    public static func verify(telemetry: LwIPStackTelemetry,
                              switchSnapshot: VirtualSwitchSnapshot,
                              mcuMAC: String = "02:00:40:7E:01:01") -> Self {
        let normMAC = mcuMAC.uppercased().replacingOccurrences(of: "-", with: ":")
        let pkts = switchSnapshot.packets
        let arp = pkts.filter { $0.protocolName == "ARP" }.count
        let icmp = pkts.filter { $0.protocolName == "ICMP" }.count
        let udp = pkts.filter { $0.protocolName == "UDP" }.count
        let tcp = pkts.filter { $0.protocolName == "TCP" }.count
        let drops = pkts.filter { $0.action == .drop }.count
        let macMatch = pkts.contains { $0.ingressPort == 0 && $0.srcMAC.uppercased() == normMAC }
        let consistent = macMatch
            && arp >= Int(telemetry.arpTxCount + telemetry.arpRxCount)
            && icmp >= Int(telemetry.icmpTxCount + telemetry.icmpRxCount)
            && udp >= Int(telemetry.udpTxCount + telemetry.udpRxCount)
            && tcp >= Int(telemetry.tcpTxCount)
            && telemetry.isPbufBalanced
        return LwIPSessionAudit(
            arpPackets: arp,
            icmpPackets: icmp,
            udpPackets: udp,
            tcpPackets: tcp,
            droppedPackets: drops,
            mcuSourceMACMatched: macMatch,
            countsConsistent: consistent
        )
    }
}
