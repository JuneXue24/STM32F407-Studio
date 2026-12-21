import Foundation

public enum EthernetPHYChip: String, CaseIterable, Codable, Sendable, Identifiable {
    case lan8720a = "LAN8720A"
    case dp83848 = "DP83848"
    case ksz8081 = "KSZ8081"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .lan8720a: return "LAN8720A (RMII)"
        case .dp83848: return "DP83848 (RMII)"
        case .ksz8081: return "KSZ8081 (RMII)"
        }
    }

    public var defaultPhyAddress: Int {
        switch self {
        case .lan8720a, .ksz8081: return 0
        case .dp83848: return 1
        }
    }

    public var phyID1: UInt16 {
        switch self {
        case .lan8720a: return 0x0007
        case .dp83848: return 0x2000
        case .ksz8081: return 0x0022
        }
    }

    public var phyID2: UInt16 {
        switch self {
        case .lan8720a: return 0xC0F1
        case .dp83848: return 0x5C90
        case .ksz8081: return 0x1560
        }
    }

    public var vendorStatusRegister: UInt8 {
        switch self {
        case .lan8720a: return 0x1F // SCSR
        case .dp83848: return 0x10  // PHYSTS
        case .ksz8081: return 0x1E  // PHYCR1
        }
    }

    public var vendorStatusRegisterName: String {
        switch self {
        case .lan8720a: return "SCSR (0x1F)"
        case .dp83848: return "PHYSTS (0x10)"
        case .ksz8081: return "PHYCR1 (0x1E)"
        }
    }
}

public enum EthernetLinkSpeed: Int, CaseIterable, Codable, Sendable, Identifiable {
    case mbps10 = 10
    case mbps100 = 100

    public var id: Self { self }
    public var label: String { "\(rawValue) Mbps" }
}

public struct EthernetPHYConfiguration: Codable, Hashable, Sendable {
    public var chip: EthernetPHYChip = .lan8720a
    public var phyAddress: Int = 0
    public var macAddress: String = "02:00:40:7E:01:01"
    public var ipAddress: String = "192.168.1.101"
    public var speed: EthernetLinkSpeed = .mbps100
    public var fullDuplex: Bool = true
    public var autoNegotiation: Bool = true
    public var linkUp: Bool = true
    public var loopbackEcho: Bool = true
    public var resetPin: String = ""

    public init(
        chip: EthernetPHYChip = .lan8720a,
        phyAddress: Int = 0,
        macAddress: String = "02:00:40:7E:01:01",
        ipAddress: String = "192.168.1.101",
        speed: EthernetLinkSpeed = .mbps100,
        fullDuplex: Bool = true,
        autoNegotiation: Bool = true,
        linkUp: Bool = true,
        loopbackEcho: Bool = true,
        resetPin: String = ""
    ) {
        self.chip = chip
        self.phyAddress = phyAddress
        self.macAddress = macAddress
        self.ipAddress = ipAddress
        self.speed = speed
        self.fullDuplex = fullDuplex
        self.autoNegotiation = autoNegotiation
        self.linkUp = linkUp
        self.loopbackEcho = loopbackEcho
        self.resetPin = resetPin
    }

    public func checked() throws -> EthernetPHYConfiguration {
        guard (0...31).contains(phyAddress) else {
            throw LabFailure("PHY SMI/MDIO 地址须在 0–31 之间。")
        }
        guard W5500SPICodec.parseMAC(macAddress) != nil else {
            throw LabFailure("以太网 MAC 地址格式无效（例如 02:00:40:7E:01:01）。")
        }
        guard W5500SPICodec.parseIPv4(ipAddress) != nil else {
            throw LabFailure("本机 IPv4 地址格式无效（例如 192.168.1.101）。")
        }
        var copy = self
        copy.macAddress = macAddress.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        copy.ipAddress = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReset = resetPin.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedReset.isEmpty {
            copy.resetPin = ""
        } else {
            guard let pin = Pin(trimmedReset) else {
                throw LabFailure("PHY 复位引脚无效（例如 PD3，留空表示硬件 RC 复位）。")
            }
            copy.resetPin = pin.description
        }
        return copy
    }

    public var summary: String {
        let duplexText = fullDuplex ? "全双工" : "半双工"
        let rst = resetPin.isEmpty ? "硬件复位" : "nRST=\(resetPin)"
        return "\(chip.rawValue) · RMII · PHY#\(phyAddress) · \(speed.label)\(duplexText) · \(rst)"
    }
}

public struct EthernetPHYAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: EthernetPHYConfiguration
    public var device: String { "eth" }

    public init(id: UUID, name: String, config: EthernetPHYConfiguration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct EthernetFrameRecord: Hashable, Sendable, Identifiable {
    public let id: Int
    public let direction: String
    public let protocolName: String
    public let length: Int
    public let srcMAC: String
    public let dstMAC: String

    public init(id: Int, direction: String, protocolName: String, length: Int, srcMAC: String, dstMAC: String) {
        self.id = id
        self.direction = direction
        self.protocolName = protocolName
        self.length = length
        self.srcMAC = srcMAC
        self.dstMAC = dstMAC
    }
}

public struct EthernetPHYSnapshot: Equatable, Sendable {
    public let chip: EthernetPHYChip
    public let phyAddress: Int
    public let macAddress: String
    public let ipAddress: String
    public let linkUp: Bool
    public let speedMbps: Int
    public let fullDuplex: Bool
    public let autoNegEnabled: Bool
    public let autoNegComplete: Bool
    public let loopbackEcho: Bool
    public let macTxEnabled: Bool
    public let macRxEnabled: Bool
    public let dmaTxRunning: Bool
    public let dmaRxRunning: Bool
    public let bmcr: UInt16
    public let bmsr: UInt16
    public let vendorStatus: UInt16
    public let dmasr: UInt32
    public let txFrames: Int
    public let rxFrames: Int
    public let txBytes: Int
    public let rxBytes: Int
    public let mdioReads: Int
    public let mdioWrites: Int
    public let rxQueueCount: Int
    public let droppedFrames: Int
    public let irqCount: Int
    public let frames: [EthernetFrameRecord]

    public var linkSummary: String {
        guard linkUp else { return "链路断开" }
        return "\(speedMbps)M \(fullDuplex ? "全双工" : "半双工")"
    }

    public static func parse(_ raw: String) throws -> EthernetPHYSnapshot {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard sections.count == 2 else { throw LabFailure("原生 ETH / PHY 状态快照格式无效。") }
        let fields = sections[0].split(separator: ",").map(String.init)
        guard fields.count == 27,
              let chip = EthernetPHYChip(rawValue: fields[0]),
              let phyAddr = Int(fields[1]),
              let speed = Int(fields[5]),
              let bmcr = UInt16(fields[14], radix: 16),
              let bmsr = UInt16(fields[15], radix: 16),
              let vendorStatus = UInt16(fields[16], radix: 16),
              let dmasr = UInt32(fields[17], radix: 16),
              let txFrames = Int(fields[18]),
              let rxFrames = Int(fields[19]),
              let txBytes = Int(fields[20]),
              let rxBytes = Int(fields[21]),
              let mdioReads = Int(fields[22]),
              let mdioWrites = Int(fields[23]),
              let rxQueueCount = Int(fields[24]),
              let droppedFrames = Int(fields[25]),
              let irqCount = Int(fields[26]) else {
            throw LabFailure("原生 ETH / PHY 快照字段解析失败。")
        }

        var frames: [EthernetFrameRecord] = []
        if sections[1] != "-" && !sections[1].isEmpty {
            for (idx, item) in sections[1].split(separator: ";").enumerated() {
                let parts = item.split(separator: ":").map(String.init)
                if parts.count == 5, let len = Int(parts[2]) {
                    frames.append(EthernetFrameRecord(
                        id: idx,
                        direction: parts[0],
                        protocolName: parts[1],
                        length: len,
                        srcMAC: parts[3].replacingOccurrences(of: "-", with: ":"),
                        dstMAC: parts[4].replacingOccurrences(of: "-", with: ":")
                    ))
                }
            }
        }

        return EthernetPHYSnapshot(
            chip: chip,
            phyAddress: phyAddr,
            macAddress: fields[2].replacingOccurrences(of: "-", with: ":"),
            ipAddress: fields[3],
            linkUp: fields[4] == "1",
            speedMbps: speed,
            fullDuplex: fields[6] == "1",
            autoNegEnabled: fields[7] == "1",
            autoNegComplete: fields[8] == "1",
            loopbackEcho: fields[9] == "1",
            macTxEnabled: fields[10] == "1",
            macRxEnabled: fields[11] == "1",
            dmaTxRunning: fields[12] == "1",
            dmaRxRunning: fields[13] == "1",
            bmcr: bmcr,
            bmsr: bmsr,
            vendorStatus: vendorStatus,
            dmasr: dmasr,
            txFrames: txFrames,
            rxFrames: rxFrames,
            txBytes: txBytes,
            rxBytes: rxBytes,
            mdioReads: mdioReads,
            mdioWrites: mdioWrites,
            rxQueueCount: rxQueueCount,
            droppedFrames: droppedFrames,
            irqCount: irqCount,
            frames: frames
        )
    }
}

public enum EthernetFrameCodec {
    public struct Header: Equatable, Sendable {
        public let dstMAC: String
        public let srcMAC: String
        public let etherType: UInt16
        public let payloadLength: Int
    }

    public static func internetChecksum(_ data: Data) -> UInt16 {
        var sum: UInt32 = 0
        var idx = 0
        let bytes = [UInt8](data)
        while idx + 1 < bytes.count {
            sum += (UInt32(bytes[idx]) << 8) | UInt32(bytes[idx + 1])
            idx += 2
        }
        if idx < bytes.count {
            sum += UInt32(bytes[idx]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return UInt16(~sum & 0xFFFF)
    }

    public static func buildARPRequest(srcMAC: String, srcIP: String, targetIP: String) -> Data? {
        guard let mac = W5500SPICodec.parseMAC(srcMAC),
              let sIP = W5500SPICodec.parseIPv4(srcIP),
              let tIP = W5500SPICodec.parseIPv4(targetIP) else { return nil }
        var frame = Data(repeating: 0, count: 42)
        for i in 0..<6 { frame[i] = 0xFF }
        frame.replaceSubrange(6..<12, with: mac)
        frame[12] = 0x08; frame[13] = 0x06 // EtherType ARP
        frame[14] = 0x00; frame[15] = 0x01 // HTYPE Ethernet
        frame[16] = 0x08; frame[17] = 0x00 // PTYPE IPv4
        frame[18] = 6;    frame[19] = 4    // HLEN/PLEN
        frame[20] = 0x00; frame[21] = 0x01 // Request
        frame.replaceSubrange(22..<28, with: mac)
        frame.replaceSubrange(28..<32, with: sIP)
        frame.replaceSubrange(38..<42, with: tIP)
        return frame
    }

    public static func buildICMPPing(
        srcMAC: String,
        dstMAC: String,
        srcIP: String,
        dstIP: String,
        identifier: UInt16 = 0x4007,
        sequence: UInt16 = 1,
        payload: Data = Data("STM32F407-PING".utf8)
    ) -> Data? {
        guard let sMac = W5500SPICodec.parseMAC(srcMAC),
              let dMac = W5500SPICodec.parseMAC(dstMAC),
              let sIP = W5500SPICodec.parseIPv4(srcIP),
              let dIP = W5500SPICodec.parseIPv4(dstIP) else { return nil }
        let ipLen = 20 + 8 + payload.count
        var frame = Data(repeating: 0, count: 14 + ipLen)
        frame.replaceSubrange(0..<6, with: dMac)
        frame.replaceSubrange(6..<12, with: sMac)
        frame[12] = 0x08; frame[13] = 0x00 // IPv4

        let ipOff = 14
        frame[ipOff + 0] = 0x45
        frame[ipOff + 2] = UInt8((ipLen >> 8) & 0xFF)
        frame[ipOff + 3] = UInt8(ipLen & 0xFF)
        frame[ipOff + 4] = 0x12; frame[ipOff + 5] = 0x34
        frame[ipOff + 6] = 0x40
        frame[ipOff + 8] = 64
        frame[ipOff + 9] = 1 // ICMP
        frame.replaceSubrange((ipOff + 12)..<(ipOff + 16), with: sIP)
        frame.replaceSubrange((ipOff + 16)..<(ipOff + 20), with: dIP)
        let ipSum = internetChecksum(frame.subdata(in: ipOff..<(ipOff + 20)))
        frame[ipOff + 10] = UInt8((ipSum >> 8) & 0xFF)
        frame[ipOff + 11] = UInt8(ipSum & 0xFF)

        let icmpOff = ipOff + 20
        frame[icmpOff + 0] = 8 // Echo Request
        frame[icmpOff + 4] = UInt8((identifier >> 8) & 0xFF)
        frame[icmpOff + 5] = UInt8(identifier & 0xFF)
        frame[icmpOff + 6] = UInt8((sequence >> 8) & 0xFF)
        frame[icmpOff + 7] = UInt8(sequence & 0xFF)
        frame.replaceSubrange((icmpOff + 8)..<(icmpOff + 8 + payload.count), with: payload)
        let icmpSum = internetChecksum(frame.subdata(in: icmpOff..<(icmpOff + 8 + payload.count)))
        frame[icmpOff + 2] = UInt8((icmpSum >> 8) & 0xFF)
        frame[icmpOff + 3] = UInt8(icmpSum & 0xFF)
        return frame
    }

    public static func parseHeader(_ frame: Data) -> Header? {
        guard frame.count >= 14 else { return nil }
        let b = [UInt8](frame)
        let dst = b[0..<6].map { String(format: "%02X", $0) }.joined(separator: ":")
        let src = b[6..<12].map { String(format: "%02X", $0) }.joined(separator: ":")
        let et = (UInt16(b[12]) << 8) | UInt16(b[13])
        return Header(dstMAC: dst, srcMAC: src, etherType: et, payloadLength: frame.count - 14)
    }

    public static func expectedStatusRegisters(
        chip: EthernetPHYChip,
        linkUp: Bool,
        speed: EthernetLinkSpeed,
        fullDuplex: Bool,
        autoNegComplete: Bool
    ) -> (bmsr: UInt16, vendor: UInt16) {
        var bmsr: UInt16 = 0x7808
        if linkUp { bmsr |= 0x0004 }
        if linkUp && autoNegComplete { bmsr |= 0x0020 }

        let modeBits: UInt16 = (speed == .mbps100 ? 0x02 : 0x01) | (fullDuplex ? 0x04 : 0x00)
        let vendor: UInt16
        switch chip {
        case .lan8720a:
            vendor = 0x0040 | ((linkUp && autoNegComplete) ? 0x1000 : 0) | (modeBits << 2)
        case .dp83848:
            vendor = (linkUp ? 0x0001 : 0) | (speed == .mbps10 ? 0x0002 : 0) | (fullDuplex ? 0x0004 : 0) | ((linkUp && autoNegComplete) ? 0x0010 : 0)
        case .ksz8081:
            vendor = modeBits
        }
        return (bmsr, vendor)
    }
}

public enum EthernetMACBackend: String, CaseIterable, Codable, Sendable {
    case xydSTM32EthMAC = "xyd_stm32_eth_mac"
    case renodeSynopsysMAC = "renode_synopsys_mac"

    public var displayName: String {
        switch self {
        case .xydSTM32EthMAC: return "XYDSTM32EthMAC (XYDEthernet.cs)"
        case .renodeSynopsysMAC: return "Renode Network.SynopsysEthernetMAC"
        }
    }

    public var supportsIsolatedVirtualSwitch: Bool { self == .xydSTM32EthMAC }
    public var supportsRMIIPHYVendorRegs: Bool { self == .xydSTM32EthMAC }
    public var supportsDescriptorDiagnostics: Bool { self == .xydSTM32EthMAC }
    public var usesHostPhysicalNetwork: Bool { false }
}

public struct EthernetMACBackendComparison: Equatable, Sendable {
    public let selected: EthernetMACBackend
    public let candidates: [EthernetMACBackend]
    public let rationale: String

    public static let active = EthernetMACBackendComparison(
        selected: .xydSTM32EthMAC,
        candidates: [.xydSTM32EthMAC, .renodeSynopsysMAC],
        rationale: "选定 XYDSTM32EthMAC 作为唯一数据搬运主体（加载时卸载原生 SynopsysEthernetMAC），直接映射 0x40028000、NVIC IRQ 61、LAN8720A/DP83848/KSZ8081 MDIO 及 SRAM 收发描述符环，并将帧桥接至 XYDVirtualSwitch，完全隔离宿主物理网络。"
    )
}

public struct EthernetDMADiagnostics: Equatable, Sendable {
    public let dmatdlar: UInt32
    public let dmardlar: UInt32
    public let dmachtdr: UInt32
    public let dmachrdr: UInt32
    public let dmachtbar: UInt32
    public let dmachrbar: UInt32
    public let txRingWraps: Int
    public let rxRingWraps: Int
    public let tbuEvents: Int
    public let rbuEvents: Int
    public let txLinkDrops: Int
    public let lastTxDescStatus: UInt32
    public let lastRxDescStatus: UInt32
    public let irqCount: Int

    public static func parse(_ raw: String) throws -> EthernetDMADiagnostics {
        let trimmed = raw.hasPrefix("ETHDIAG_") ? String(raw.dropFirst("ETHDIAG_".count)) : raw
        let f = trimmed.split(separator: ",").map(String.init)
        guard f.count == 14,
              let dmatdlar = UInt32(f[0], radix: 16),
              let dmardlar = UInt32(f[1], radix: 16),
              let dmachtdr = UInt32(f[2], radix: 16),
              let dmachrdr = UInt32(f[3], radix: 16),
              let dmachtbar = UInt32(f[4], radix: 16),
              let dmachrbar = UInt32(f[5], radix: 16),
              let txRingWraps = Int(f[6]),
              let rxRingWraps = Int(f[7]),
              let tbuEvents = Int(f[8]),
              let rbuEvents = Int(f[9]),
              let txLinkDrops = Int(f[10]),
              let lastTxDescStatus = UInt32(f[11], radix: 16),
              let lastRxDescStatus = UInt32(f[12], radix: 16),
              let irqCount = Int(f[13]) else {
            throw LabFailure("ETH DMA 描述符诊断快照格式无效。")
        }
        return EthernetDMADiagnostics(
            dmatdlar: dmatdlar,
            dmardlar: dmardlar,
            dmachtdr: dmachtdr,
            dmachrdr: dmachrdr,
            dmachtbar: dmachtbar,
            dmachrbar: dmachrbar,
            txRingWraps: txRingWraps,
            rxRingWraps: rxRingWraps,
            tbuEvents: tbuEvents,
            rbuEvents: rbuEvents,
            txLinkDrops: txLinkDrops,
            lastTxDescStatus: lastTxDescStatus,
            lastRxDescStatus: lastRxDescStatus,
            irqCount: irqCount
        )
    }
}

public enum EthernetDescriptorWord {
    public struct TXStatus: Equatable, Sendable {
        public let ownedByDMA: Bool
        public let interruptOnCompletion: Bool
        public let lastSegment: Bool
        public let firstSegment: Bool
        public let endOfRing: Bool
        public let secondAddressChained: Bool
        public let errorSummary: Bool
        public let noCarrier: Bool
    }

    public struct RXStatus: Equatable, Sendable {
        public let ownedByDMA: Bool
        public let frameLength: Int
        public let errorSummary: Bool
        public let firstDescriptor: Bool
        public let lastDescriptor: Bool
    }

    public static func decodeTX(_ tdes0: UInt32) -> TXStatus {
        TXStatus(
            ownedByDMA: (tdes0 & 0x8000_0000) != 0,
            interruptOnCompletion: (tdes0 & (1 << 30)) != 0,
            lastSegment: (tdes0 & (1 << 29)) != 0,
            firstSegment: (tdes0 & (1 << 28)) != 0,
            endOfRing: (tdes0 & (1 << 21)) != 0,
            secondAddressChained: (tdes0 & (1 << 20)) != 0,
            errorSummary: (tdes0 & (1 << 15)) != 0,
            noCarrier: (tdes0 & (1 << 10)) != 0
        )
    }

    public static func decodeRX(_ rdes0: UInt32) -> RXStatus {
        RXStatus(
            ownedByDMA: (rdes0 & 0x8000_0000) != 0,
            frameLength: Int((rdes0 >> 16) & 0x3FFF),
            errorSummary: (rdes0 & (1 << 15)) != 0,
            firstDescriptor: (rdes0 & (1 << 9)) != 0,
            lastDescriptor: (rdes0 & (1 << 8)) != 0
        )
    }
}
