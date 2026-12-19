import Foundation

public enum NetworkSessionProtocol: String, CaseIterable, Codable, Sendable, Identifiable {
    case tcpServer = "tcp_server"
    case tcpClient = "tcp_client"
    case udp = "udp"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .tcpServer: return "TCP Server"
        case .tcpClient: return "TCP Client"
        case .udp: return "UDP"
        }
    }

    public var shortLabel: String {
        switch self {
        case .tcpServer: return "TCP-S"
        case .tcpClient: return "TCP-C"
        case .udp: return "UDP"
        }
    }
}

public enum NetworkSessionState: String, CaseIterable, Codable, Sendable {
    case closed = "closed"
    case listen = "listen"
    case established = "established"
    case bound = "bound"

    public var title: String {
        switch self {
        case .closed: return "已关闭"
        case .listen: return "监听中"
        case .established: return "已连接"
        case .bound: return "已绑定"
        }
    }

    public var isActive: Bool { self != .closed }
}

public struct NetworkSessionConfig: Equatable, Codable, Sendable, Identifiable {
    public var sessionId: Int
    public var name: String
    public var proto: NetworkSessionProtocol
    public var localPort: Int
    public var remoteIP: String
    public var remotePort: Int
    public var autoStart: Bool

    public var id: Int { sessionId }

    public init(
        sessionId: Int,
        name: String,
        proto: NetworkSessionProtocol,
        localPort: Int,
        remoteIP: String = "192.168.1.100",
        remotePort: Int = 5000,
        autoStart: Bool = true
    ) {
        self.sessionId = sessionId
        self.name = name
        self.proto = proto
        self.localPort = localPort
        self.remoteIP = remoteIP
        self.remotePort = remotePort
        self.autoStart = autoStart
    }

    public func checked() throws -> NetworkSessionConfig {
        guard (0..<8).contains(sessionId) else {
            throw LabFailure("网络调试助手会话编号须在 0–7 之间。")
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName.count <= 24 else {
            throw LabFailure("会话 #\(sessionId) 名称长度须在 1–24 字符之间。")
        }
        guard (1...65535).contains(localPort), (1...65535).contains(remotePort) else {
            throw LabFailure("会话「\(cleanName)」的本地/对端端口须在 1–65535 之间。")
        }
        guard W5500SPICodec.parseIPv4(remoteIP) != nil else {
            throw LabFailure("会话「\(cleanName)」的对端 IPv4 地址格式无效：\(remoteIP)")
        }
        return NetworkSessionConfig(
            sessionId: sessionId,
            name: cleanName,
            proto: proto,
            localPort: localPort,
            remoteIP: remoteIP.trimmingCharacters(in: .whitespacesAndNewlines),
            remotePort: remotePort,
            autoStart: autoStart
        )
    }
}

public struct NetworkAssistantConfiguration: Equatable, Codable, Sendable {
    public var assistantName: String
    public var localIP: String
    public var autoEcho: Bool
    public var captureLog: Bool
    public var sessions: [NetworkSessionConfig]

    public init(
        assistantName: String = "NetDebug-0",
        localIP: String = "192.168.1.10",
        autoEcho: Bool = true,
        captureLog: Bool = true,
        sessions: [NetworkSessionConfig] = NetworkAssistantConfiguration.defaultSessions
    ) {
        self.assistantName = assistantName
        self.localIP = localIP
        self.autoEcho = autoEcho
        self.captureLog = captureLog
        self.sessions = sessions
    }

    public static var defaultSessions: [NetworkSessionConfig] {
        [
            NetworkSessionConfig(sessionId: 0, name: "TCP-Srv-8080", proto: .tcpServer, localPort: 8080, remoteIP: "192.168.1.100", remotePort: 5000, autoStart: true),
            NetworkSessionConfig(sessionId: 1, name: "TCP-Cli-5000", proto: .tcpClient, localPort: 50100, remoteIP: "192.168.1.100", remotePort: 5000, autoStart: true),
            NetworkSessionConfig(sessionId: 2, name: "UDP-Peer-9000", proto: .udp, localPort: 9000, remoteIP: "192.168.1.100", remotePort: 9000, autoStart: true)
        ]
    }

    public func checked() throws -> NetworkAssistantConfiguration {
        let cleanName = assistantName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName.count <= 24 else {
            throw LabFailure("网络调试助手名称长度须在 1–24 字符之间。")
        }
        guard W5500SPICodec.parseIPv4(localIP) != nil else {
            throw LabFailure("网络调试助手本机 IPv4 地址格式无效：\(localIP)")
        }
        guard (1...8).contains(sessions.count) else {
            throw LabFailure("网络调试助手至少需要配置 1 路、最多 8 路 TCP/UDP 会话。")
        }

        var seenIDs = Set<Int>()
        var seenTCPLocalPorts = Set<Int>()
        var seenUDPLocalPorts = Set<Int>()
        var validated = [NetworkSessionConfig]()
        for session in sessions {
            let checked = try session.checked()
            guard seenIDs.insert(checked.sessionId).inserted else {
                throw LabFailure("网络调试助手会话编号 #\(checked.sessionId) 重复。")
            }
            if checked.proto == .udp {
                guard seenUDPLocalPorts.insert(checked.localPort).inserted else {
                    throw LabFailure("UDP 本地端口 \(checked.localPort) 被多个会话重复绑定。")
                }
            } else {
                guard seenTCPLocalPorts.insert(checked.localPort).inserted else {
                    throw LabFailure("TCP 本地端口 \(checked.localPort) 被多个会话重复绑定。")
                }
            }
            validated.append(checked)
        }
        validated.sort { $0.sessionId < $1.sessionId }
        return NetworkAssistantConfiguration(
            assistantName: cleanName,
            localIP: localIP.trimmingCharacters(in: .whitespacesAndNewlines),
            autoEcho: autoEcho,
            captureLog: captureLog,
            sessions: validated
        )
    }
}

public struct NetworkAssistantAttachment: Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let config: NetworkAssistantConfiguration
    public var device: String { "netdebug_\(id.uuidString.prefix(8).lowercased())" }

    public init(id: UUID, name: String, config: NetworkAssistantConfiguration) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct NetworkSessionSnapshot: Equatable, Sendable, Identifiable {
    public let sessionId: Int
    public let name: String
    public let proto: NetworkSessionProtocol
    public let state: NetworkSessionState
    public let localPort: Int
    public let remoteIP: String
    public let remotePort: Int
    public let connectedPeerIP: String
    public let connectedPeerPort: Int
    public let txFrames: Int
    public let rxFrames: Int
    public let txBytes: Int
    public let rxBytes: Int
    public let connectCount: Int

    public var id: Int { sessionId }

    public var peerSummary: String {
        if connectedPeerPort > 0 && connectedPeerIP != "0.0.0.0" {
            return "\(connectedPeerIP):\(connectedPeerPort)"
        }
        return "\(remoteIP):\(remotePort)"
    }
}

public enum NetworkTrafficDirection: String, CaseIterable, Sendable {
    case tx = "TX"
    case rx = "RX"
    case sys = "SYS"
}

public struct NetworkTrafficRecord: Equatable, Sendable, Identifiable {
    public let sequence: Int
    public let sessionId: Int
    public let direction: NetworkTrafficDirection
    public let proto: NetworkSessionProtocol
    public let endpoint: String
    public let length: Int
    public let payloadHexOrEvent: String

    public var id: Int { sequence }

    public var displayPayload: String {
        if direction == .sys {
            return payloadHexOrEvent
        }
        if let bytes = try? NetworkAssistantCodec.decodePayload(payloadHexOrEvent, hexMode: true),
           let text = NetworkAssistantCodec.previewText(bytes) {
            return text
        }
        return payloadHexOrEvent
    }
}

public struct NetworkAssistantSnapshot: Equatable, Sendable {
    public let assistantName: String
    public let localIP: String
    public let autoEcho: Bool
    public let captureLog: Bool
    public let sessionCount: Int
    public let activeSessionCount: Int
    public let totalTxFrames: Int
    public let totalRxFrames: Int
    public let totalTxBytes: Int
    public let totalRxBytes: Int
    public let sessions: [NetworkSessionSnapshot]
    public let logs: [NetworkTrafficRecord]

    public static func parse(_ raw: String) throws -> NetworkAssistantSnapshot {
        let sections = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 3 else {
            throw LabFailure("网络调试助手快照分段数量无效。")
        }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 10,
              let autoEcho = Int(h[2]),
              let captureLog = Int(h[3]),
              let sessionCount = Int(h[4]),
              let activeCount = Int(h[5]),
              let txFrames = Int(h[6]),
              let rxFrames = Int(h[7]),
              let txBytes = Int(h[8]),
              let rxBytes = Int(h[9]) else {
            throw LabFailure("网络调试助手快照头部字段无效。")
        }

        var parsedSessions = [NetworkSessionSnapshot]()
        let sessText = String(sections[1])
        if !sessText.isEmpty && sessText != "-" {
            for item in sessText.split(separator: ";") {
                let f = item.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 14,
                      let sid = Int(f[0]),
                      let proto = NetworkSessionProtocol(rawValue: f[2]),
                      let state = NetworkSessionState(rawValue: f[3]),
                      let lport = Int(f[4]),
                      let rport = Int(f[6]),
                      let cport = Int(f[8]),
                      let stx = Int(f[9]),
                      let srx = Int(f[10]),
                      let stxb = Int(f[11]),
                      let srxb = Int(f[12]),
                      let ccnt = Int(f[13]) else { continue }
                parsedSessions.append(
                    NetworkSessionSnapshot(
                        sessionId: sid,
                        name: f[1],
                        proto: proto,
                        state: state,
                        localPort: lport,
                        remoteIP: f[5],
                        remotePort: rport,
                        connectedPeerIP: f[7],
                        connectedPeerPort: cport,
                        txFrames: stx,
                        rxFrames: srx,
                        txBytes: stxb,
                        rxBytes: srxb,
                        connectCount: ccnt
                    )
                )
            }
        }

        var parsedLogs = [NetworkTrafficRecord]()
        let logText = String(sections[2])
        if !logText.isEmpty && logText != "-" {
            for item in logText.split(separator: ";") {
                let f = item.split(separator: ",", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
                guard f.count == 7,
                      let seq = Int(f[0]),
                      let sid = Int(f[1]),
                      let dir = NetworkTrafficDirection(rawValue: f[2]),
                      let proto = NetworkSessionProtocol(rawValue: f[3]),
                      let len = Int(f[5]) else { continue }
                parsedLogs.append(
                    NetworkTrafficRecord(
                        sequence: seq,
                        sessionId: sid,
                        direction: dir,
                        proto: proto,
                        endpoint: f[4],
                        length: len,
                        payloadHexOrEvent: f[6]
                    )
                )
            }
        }

        return NetworkAssistantSnapshot(
            assistantName: h[0],
            localIP: h[1],
            autoEcho: autoEcho != 0,
            captureLog: captureLog != 0,
            sessionCount: sessionCount,
            activeSessionCount: activeCount,
            totalTxFrames: txFrames,
            totalRxFrames: rxFrames,
            totalTxBytes: txBytes,
            totalRxBytes: rxBytes,
            sessions: parsedSessions,
            logs: parsedLogs
        )
    }
}

public enum NetworkAssistantCodec {
    public static func encodePayload(_ text: String, hexMode: Bool, appendCRLF: Bool = false) throws -> Data {
        if hexMode {
            let clean = text.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "-", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count % 2 == 0 else {
                throw LabFailure("HEX 发送内容不能为空且须为偶数位十六进制字符。")
            }
            var data = Data(capacity: clean.count / 2 + (appendCRLF ? 2 : 0))
            var idx = clean.startIndex
            while idx < clean.endIndex {
                let next = clean.index(idx, offsetBy: 2)
                guard let byte = UInt8(clean[idx..<next], radix: 16) else {
                    throw LabFailure("HEX 发送内容包含非法字符：\(clean[idx..<next])")
                }
                data.append(byte)
                idx = next
            }
            if appendCRLF { data.append(contentsOf: [0x0D, 0x0A]) }
            guard data.count <= 1460 else { throw LabFailure("单包发送长度不得超过 1460 字节 (MTU)。") }
            return data
        } else {
            guard !text.isEmpty else { throw LabFailure("发送内容不能为空。") }
            var data = Data(text.utf8)
            if appendCRLF { data.append(contentsOf: [0x0D, 0x0A]) }
            guard data.count <= 1460 else { throw LabFailure("单包发送长度不得超过 1460 字节 (MTU)。") }
            return data
        }
    }

    public static func decodePayload(_ hex: String, hexMode: Bool) throws -> Data {
        return try encodePayload(hex, hexMode: hexMode, appendCRLF: false)
    }

    public static func formatHex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public static func previewText(_ data: Data) -> String? {
        guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return nil }
        let printable = str.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x20 && scalar.value != 0x7F) || scalar == "\n" || scalar == "\r" || scalar == "\t"
        }
        guard printable else { return nil }
        return str.replacingOccurrences(of: "\r\n", with: "\\r\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    public static func filterLogs(
        _ logs: [NetworkTrafficRecord],
        sessionId: Int? = nil,
        direction: NetworkTrafficDirection? = nil,
        query: String = ""
    ) -> [NetworkTrafficRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return logs.filter { rec in
            if let sid = sessionId, rec.sessionId != sid { return false }
            if let dir = direction, rec.direction != dir { return false }
            if !q.isEmpty {
                let hay = "\(rec.endpoint) \(rec.payloadHexOrEvent) \(rec.displayPayload) \(rec.proto.shortLabel)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }
}
