import Foundation

public enum W5500SocketProtocol: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case closed = 0x00
    case tcp = 0x01
    case udp = 0x02
    case macraw = 0x04

    public var id: UInt8 { rawValue }
    public var title: String {
        switch self {
        case .closed: return "关闭"
        case .tcp: return "TCP"
        case .udp: return "UDP"
        case .macraw: return "MACRAW"
        }
    }
}

public enum W5500SocketState: UInt8, Codable, Sendable {
    case closed = 0x00
    case initState = 0x13
    case listen = 0x14
    case synSent = 0x15
    case synRecv = 0x16
    case established = 0x17
    case finWait = 0x18
    case closing = 0x1A
    case timeWait = 0x1B
    case closeWait = 0x1C
    case lastAck = 0x1D
    case udp = 0x22
    case macraw = 0x42

    public var title: String {
        switch self {
        case .closed: return "CLOSED"
        case .initState: return "INIT"
        case .listen: return "LISTEN"
        case .synSent: return "SYNSENT"
        case .synRecv: return "SYNRECV"
        case .established: return "ESTABLISHED"
        case .finWait: return "FIN_WAIT"
        case .closing: return "CLOSING"
        case .timeWait: return "TIME_WAIT"
        case .closeWait: return "CLOSE_WAIT"
        case .lastAck: return "LAST_ACK"
        case .udp: return "UDP"
        case .macraw: return "MACRAW"
        }
    }

    public var isActive: Bool { self != .closed }
}

public struct W5500Configuration: Codable, Equatable, Sendable {
    public var spiBus: Int = 2
    public var csPin: String = "PB12"
    public var intPin: String = ""
    public var rstPin: String = ""
    public var ipAddress: String = "192.168.1.100"
    public var subnetMask: String = "255.255.255.0"
    public var gateway: String = "192.168.1.1"
    public var macAddress: String = "00:08:DC:12:34:56"
    public var linkUp: Bool = true
    public var loopbackEcho: Bool = false

    public init(
        spiBus: Int = 2,
        csPin: String = "PB12",
        intPin: String = "",
        rstPin: String = "",
        ipAddress: String = "192.168.1.100",
        subnetMask: String = "255.255.255.0",
        gateway: String = "192.168.1.1",
        macAddress: String = "00:08:DC:12:34:56",
        linkUp: Bool = true,
        loopbackEcho: Bool = false
    ) {
        self.spiBus = spiBus
        self.csPin = csPin
        self.intPin = intPin
        self.rstPin = rstPin
        self.ipAddress = ipAddress
        self.subnetMask = subnetMask
        self.gateway = gateway
        self.macAddress = macAddress
        self.linkUp = linkUp
        self.loopbackEcho = loopbackEcho
    }

    public func checked() throws -> Self {
        var copy = self
        guard copy.spiBus == 2 else {
            throw LabFailure("W5500 当前仅支持挂载至扩展 SPI2（PB13/PC2/PC3）。")
        }
        guard let cs = Pin(copy.csPin.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw LabFailure("W5500 片选引脚 (SCSn) 无效，例如 PB12。")
        }
        copy.csPin = cs.description

        copy.intPin = copy.intPin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !copy.intPin.isEmpty {
            guard let p = Pin(copy.intPin) else {
                throw LabFailure("W5500 中断引脚 (INTn) 无效，例如 PD6（可留空不接）。")
            }
            copy.intPin = p.description
        }

        copy.rstPin = copy.rstPin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !copy.rstPin.isEmpty {
            guard let p = Pin(copy.rstPin) else {
                throw LabFailure("W5500 复位引脚 (RSTn) 无效，例如 PD3（可留空不接）。")
            }
            copy.rstPin = p.description
        }

        let usedPins = [copy.csPin, copy.intPin, copy.rstPin].filter { !$0.isEmpty }
        guard Set(usedPins).count == usedPins.count else {
            throw LabFailure("W5500 的 SCSn / INTn / RSTn 引脚不能重复。")
        }
        let spiDataPins: Set<String> = ["PB13", "PC2", "PC3"]
        if let dup = usedPins.first(where: { spiDataPins.contains($0) }) {
            throw LabFailure("W5500 控制引脚不能与 SPI2 数据引脚（\(dup)）冲突。")
        }

        guard let ip = W5500SPICodec.parseIPv4(copy.ipAddress) else {
            throw LabFailure("本机 IPv4 地址格式无效，例如 192.168.1.100。")
        }
        guard let sub = W5500SPICodec.parseIPv4(copy.subnetMask) else {
            throw LabFailure("子网掩码格式无效，例如 255.255.255.0。")
        }
        guard let gw = W5500SPICodec.parseIPv4(copy.gateway) else {
            throw LabFailure("默认网关 IPv4 地址格式无效，例如 192.168.1.1。")
        }
        guard let mac = W5500SPICodec.parseMAC(copy.macAddress) else {
            throw LabFailure("MAC 地址格式无效，例如 00:08:DC:12:34:56。")
        }
        copy.ipAddress = ip.map(String.init).joined(separator: ".")
        copy.subnetMask = sub.map(String.init).joined(separator: ".")
        copy.gateway = gw.map(String.init).joined(separator: ".")
        copy.macAddress = mac.map { String(format: "%02X", $0) }.joined(separator: ":")
        return copy
    }
}

public struct W5500Attachment: Sendable, Equatable {
    public let id: UUID
    public let device: String
    public let config: W5500Configuration

    public init(id: UUID, config: W5500Configuration) {
        self.id = id
        self.device = "w5500_" + id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        self.config = config
    }
}

public struct W5500SocketSnapshot: Equatable, Identifiable, Sendable {
    public let index: Int
    public let proto: W5500SocketProtocol
    public let state: W5500SocketState
    public let localPort: UInt16
    public let destIP: String
    public let destPort: UInt16
    public let txFreeSize: UInt16
    public let rxReceivedSize: UInt16
    public let interruptFlags: UInt8

    public var id: Int { index }
}

public struct W5500EventRecord: Equatable, Identifiable, Sendable {
    public let sequence: Int
    public let scope: String
    public let action: String
    public let detail: String

    public var id: Int { sequence }
}

public struct W5500Snapshot: Equatable, Sendable {
    public let linkUp: Bool
    public let phycfgr: UInt8
    public let version: UInt8
    public let ipAddress: String
    public let subnetMask: String
    public let gateway: String
    public let macAddress: String
    public let commonIR: UInt8
    public let socketIR: UInt8
    public let intAsserted: Bool
    public let spiFrames: Int
    public let txPackets: Int
    public let rxPackets: Int
    public let txBytes: Int
    public let rxBytes: Int
    public let loopbackEcho: Bool
    public let sockets: [W5500SocketSnapshot]
    public let events: [W5500EventRecord]

    public var activeSocketCount: Int { sockets.filter { $0.state.isActive }.count }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 3 else {
            throw LabFailure("W5500 状态快照格式无效。")
        }
        let parts = sections[0].split(separator: " ")
        guard parts.count == 16,
              let linkInt = Int(parts[0]),
              let phy = UInt8(parts[1], radix: 16),
              let ver = UInt8(parts[2], radix: 16),
              let cir = UInt8(parts[7], radix: 16),
              let sir = UInt8(parts[8], radix: 16),
              let intLow = Int(parts[9]),
              let spiF = Int(parts[10]),
              let txP = Int(parts[11]),
              let rxP = Int(parts[12]),
              let txB = Int(parts[13]),
              let rxB = Int(parts[14]),
              let lb = Int(parts[15]) else {
            throw LabFailure("W5500 基础网络状态字段无效。")
        }

        var sockets: [W5500SocketSnapshot] = []
        for entry in sections[1].split(separator: ";") {
            let f = entry.split(separator: ",")
            guard f.count == 9,
                  let idx = Int(f[0]),
                  let pRaw = UInt8(f[1]),
                  let srRaw = UInt8(f[2], radix: 16),
                  let lp = UInt16(f[3]),
                  let dp = UInt16(f[5]),
                  let txFsr = UInt16(f[6]),
                  let rxRsr = UInt16(f[7]),
                  let ir = UInt8(f[8], radix: 16) else {
                throw LabFailure("W5500 Socket 快照字段无效。")
            }
            sockets.append(W5500SocketSnapshot(
                index: idx,
                proto: W5500SocketProtocol(rawValue: pRaw) ?? .closed,
                state: W5500SocketState(rawValue: srRaw) ?? .closed,
                localPort: lp,
                destIP: String(f[4]),
                destPort: dp,
                txFreeSize: txFsr,
                rxReceivedSize: rxRsr,
                interruptFlags: ir
            ))
        }
        guard sockets.count == 8 else {
            throw LabFailure("W5500 Socket 数量无效（应为 8 个）。")
        }

        var events: [W5500EventRecord] = []
        if !sections[2].isEmpty {
            for item in sections[2].split(separator: ";") {
                let f = item.split(separator: ":", maxSplits: 3)
                if f.count == 4, let seq = Int(f[0]) {
                    events.append(W5500EventRecord(
                        sequence: seq,
                        scope: String(f[1]),
                        action: String(f[2]),
                        detail: String(f[3])
                    ))
                }
            }
        }

        return Self(
            linkUp: linkInt != 0,
            phycfgr: phy,
            version: ver,
            ipAddress: String(parts[3]),
            subnetMask: String(parts[4]),
            gateway: String(parts[5]),
            macAddress: String(parts[6]),
            commonIR: cir,
            socketIR: sir,
            intAsserted: intLow != 0,
            spiFrames: spiF,
            txPackets: txP,
            rxPackets: rxP,
            txBytes: txB,
            rxBytes: rxB,
            loopbackEcho: lb != 0,
            sockets: sockets,
            events: events
        )
    }
}

public enum W5500SPICodec {
    public static let commonBSB: UInt8 = 0x00

    public static func socketRegisterBSB(_ socket: Int) -> UInt8 { UInt8((socket & 7) * 4 + 1) }
    public static func socketTxBSB(_ socket: Int) -> UInt8 { UInt8((socket & 7) * 4 + 2) }
    public static func socketRxBSB(_ socket: Int) -> UInt8 { UInt8((socket & 7) * 4 + 3) }

    public static func controlByte(bsb: UInt8, write: Bool, opMode: UInt8 = 0) -> UInt8 {
        ((bsb & 0x1F) << 3) | (write ? 0x04 : 0x00) | (opMode & 0x03)
    }

    public static func decodeControlByte(_ byte: UInt8) -> (bsb: UInt8, write: Bool, opMode: UInt8) {
        ((byte >> 3) & 0x1F, (byte & 0x04) != 0, byte & 0x03)
    }

    public static func buildReadFrame(address: UInt16, bsb: UInt8, length: Int, opMode: UInt8 = 0) -> Data {
        var frame = Data([
            UInt8(address >> 8),
            UInt8(address & 0xFF),
            controlByte(bsb: bsb, write: false, opMode: opMode)
        ])
        if length > 0 {
            frame.append(Data(repeating: 0x00, count: length))
        }
        return frame
    }

    public static func buildWriteFrame(address: UInt16, bsb: UInt8, data: Data, opMode: UInt8 = 0) -> Data {
        var frame = Data([
            UInt8(address >> 8),
            UInt8(address & 0xFF),
            controlByte(bsb: bsb, write: true, opMode: opMode)
        ])
        frame.append(data)
        return frame
    }

    public static func parseIPv4(_ text: String) -> [UInt8]? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [UInt8] = []
        for p in parts {
            guard let v = UInt8(p) else { return nil }
            out.append(v)
        }
        return out
    }

    public static func parseMAC(_ text: String) -> [UInt8]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sep: Character = trimmed.contains(":") ? ":" : "-"
        let parts = trimmed.split(separator: sep, omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }
        var out: [UInt8] = []
        for p in parts {
            guard p.count == 2, let v = UInt8(p, radix: 16) else { return nil }
            out.append(v)
        }
        return out
    }

    public static func udpHeader(ip: String, port: UInt16, payloadLength: UInt16) -> Data? {
        guard let ipBytes = parseIPv4(ip) else { return nil }
        return Data(ipBytes + [
            UInt8(port >> 8), UInt8(port & 0xFF),
            UInt8(payloadLength >> 8), UInt8(payloadLength & 0xFF)
        ])
    }
}
