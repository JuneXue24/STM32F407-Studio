import Foundation

public enum MQTTQoS: Int, Codable, CaseIterable, Identifiable, Sendable {
    case qos0 = 0
    case qos1 = 1
    case qos2 = 2

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .qos0: return "QoS 0 (最多一次)"
        case .qos1: return "QoS 1 (至少一次)"
        case .qos2: return "QoS 2 (恰好一次)"
        }
    }
    public var shortTitle: String { "QoS \(rawValue)" }
}

public enum MQTTConnectionState: String, Codable, CaseIterable, Sendable {
    case disconnected
    case connecting
    case connected
    case reconnecting

    public var title: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "已连接"
        case .reconnecting: return "断线重连中"
        }
    }
}

public struct MQTTSubscriptionConfig: Codable, Equatable, Identifiable, Sendable {
    public var topicFilter: String
    public var qos: MQTTQoS

    public var id: String { topicFilter }

    public init(topicFilter: String = "stm32/cmd/#", qos: MQTTQoS = .qos1) {
        self.topicFilter = topicFilter
        self.qos = qos
    }

    public func checked() throws -> Self {
        let trimmed = topicFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MQTTTopicMatcher.isValidFilter(trimmed) else {
            throw LabFailure("MQTT 订阅主题过滤器「\(topicFilter)」无效（通配符 # 只能出现在末级，+ 需占满单级）。")
        }
        return Self(topicFilter: trimmed, qos: qos)
    }
}

public struct MQTTConfiguration: Codable, Equatable, Sendable {
    public var brokerName: String
    public var brokerIP: String
    public var brokerPort: Int
    public var clientId: String
    public var cleanSession: Bool
    public var keepAliveSeconds: Int
    public var autoReconnect: Bool
    public var reconnectIntervalMS: Int
    public var autoConnect: Bool
    public var lwtTopic: String
    public var lwtPayload: String
    public var lwtQos: MQTTQoS
    public var lwtRetain: Bool
    public var subscriptions: [MQTTSubscriptionConfig]

    public init(
        brokerName: String = "MQTT-Lab-0",
        brokerIP: String = "192.168.1.50",
        brokerPort: Int = 1883,
        clientId: String = "stm32f407-node-01",
        cleanSession: Bool = false,
        keepAliveSeconds: Int = 60,
        autoReconnect: Bool = true,
        reconnectIntervalMS: Int = 3000,
        autoConnect: Bool = true,
        lwtTopic: String = "stm32/status",
        lwtPayload: String = "offline",
        lwtQos: MQTTQoS = .qos1,
        lwtRetain: Bool = true,
        subscriptions: [MQTTSubscriptionConfig] = [
            MQTTSubscriptionConfig(topicFilter: "stm32/cmd/#", qos: .qos1),
            MQTTSubscriptionConfig(topicFilter: "stm32/telemetry/+", qos: .qos0)
        ]
    ) {
        self.brokerName = brokerName
        self.brokerIP = brokerIP
        self.brokerPort = brokerPort
        self.clientId = clientId
        self.cleanSession = cleanSession
        self.keepAliveSeconds = keepAliveSeconds
        self.autoReconnect = autoReconnect
        self.reconnectIntervalMS = reconnectIntervalMS
        self.autoConnect = autoConnect
        self.lwtTopic = lwtTopic
        self.lwtPayload = lwtPayload
        self.lwtQos = lwtQos
        self.lwtRetain = lwtRetain
        self.subscriptions = subscriptions
    }

    public func checked() throws -> Self {
        let name = brokerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(name.count), !name.contains(","), !name.contains(";"), !name.contains("|") else {
            throw LabFailure("MQTT Broker 名称须为 1–40 个字符且不含 , ; |。")
        }
        guard W5500SPICodec.parseIPv4(brokerIP) != nil else {
            throw LabFailure("MQTT Broker IP 地址无效（例如 192.168.1.50）。")
        }
        guard (1...65535).contains(brokerPort) else {
            throw LabFailure("MQTT Broker 端口号须在 1–65535 之间（默认 1883）。")
        }
        let cid = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(cid.count), !cid.contains(","), !cid.contains(";"), !cid.contains("|"), !cid.contains(" ") else {
            throw LabFailure("MQTT Client ID 须为 1–64 个无空格字符。")
        }
        guard (5...3600).contains(keepAliveSeconds) else {
            throw LabFailure("MQTT KeepAlive 心跳周期须在 5–3600 秒之间。")
        }
        guard (100...60_000).contains(reconnectIntervalMS) else {
            throw LabFailure("MQTT 断线重连间隔须在 100–60,000 ms 之间。")
        }
        let cleanLwtTopic = lwtTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanLwtTopic.isEmpty {
            guard MQTTTopicMatcher.isValidPublishTopic(cleanLwtTopic) else {
                throw LabFailure("遗嘱主题（LWT Topic）不能包含通配符 + 或 #。")
            }
        }
        guard subscriptions.count <= 16 else {
            throw LabFailure("MQTT 初始订阅列表最多支持 16 条。")
        }
        var seen = Set<String>()
        var checkedSubs = [MQTTSubscriptionConfig]()
        for sub in subscriptions {
            let valid = try sub.checked()
            guard seen.insert(valid.topicFilter).inserted else {
                throw LabFailure("MQTT 订阅主题重复：\(valid.topicFilter)。")
            }
            checkedSubs.append(valid)
        }
        return Self(
            brokerName: name,
            brokerIP: brokerIP.trimmingCharacters(in: .whitespacesAndNewlines),
            brokerPort: brokerPort,
            clientId: cid,
            cleanSession: cleanSession,
            keepAliveSeconds: keepAliveSeconds,
            autoReconnect: autoReconnect,
            reconnectIntervalMS: reconnectIntervalMS,
            autoConnect: autoConnect,
            lwtTopic: cleanLwtTopic,
            lwtPayload: lwtPayload,
            lwtQos: lwtQos,
            lwtRetain: lwtRetain,
            subscriptions: checkedSubs
        )
    }
}

public struct MQTTAttachment: Sendable {
    public let id: UUID
    public let name: String
    public let config: MQTTConfiguration
    public var device: String { "mqtt" + id.uuidString.prefix(8).lowercased() }

    public init(id: UUID = UUID(), name: String = "MQTT 实验环境", config: MQTTConfiguration = .init()) {
        self.id = id
        self.name = name
        self.config = config
    }
}

public struct MQTTSubscriptionSnapshot: Equatable, Identifiable, Sendable {
    public let topicFilter: String
    public let qos: MQTTQoS
    public let deliveredCount: Int

    public var id: String { topicFilter }
}

public struct MQTTRetainedMessage: Equatable, Identifiable, Sendable {
    public let topic: String
    public let qos: MQTTQoS
    public let payloadLength: Int
    public let payloadHex: String

    public var id: String { topic }

    public var displayPayload: String {
        guard payloadHex != "-", let data = try? NetworkAssistantCodec.encodePayload(payloadHex, hexMode: true) else {
            return payloadHex == "-" ? "(空)" : payloadHex
        }
        return NetworkAssistantCodec.previewText(data) ?? NetworkAssistantCodec.formatHex(data)
    }
}

public enum MQTTEventType: String, CaseIterable, Sendable {
    case pubTx = "PUB_TX"
    case pubRx = "PUB_RX"
    case sub = "SUB"
    case unsub = "UNSUB"
    case conn = "CONN"
    case disc = "DISC"
    case reconn = "RECONN"
    case ping = "PING"
    case lwt = "LWT"

    public var label: String {
        switch self {
        case .pubTx: return "发布 TX"
        case .pubRx: return "收到 RX"
        case .sub: return "订阅"
        case .unsub: return "退订"
        case .conn: return "连接"
        case .disc: return "断连"
        case .reconn: return "重连"
        case .ping: return "心跳"
        case .lwt: return "遗嘱 LWT"
        }
    }
}

public struct MQTTEventRecord: Equatable, Identifiable, Sendable {
    public let sequence: Int
    public let eventType: MQTTEventType
    public let topic: String
    public let qos: MQTTQoS
    public let retain: Bool
    public let payloadLength: Int
    public let payloadHexOrTag: String

    public var id: Int { sequence }

    public var displayPayload: String {
        if eventType == .pubTx || eventType == .pubRx || eventType == .lwt {
            if payloadHexOrTag == "-" { return "(空载荷)" }
            if let data = try? NetworkAssistantCodec.encodePayload(payloadHexOrTag, hexMode: true) {
                return NetworkAssistantCodec.previewText(data) ?? NetworkAssistantCodec.formatHex(data)
            }
        }
        return payloadHexOrTag
    }
}

public struct MQTTSnapshot: Equatable, Sendable {
    public let brokerName: String
    public let brokerIP: String
    public let brokerPort: Int
    public let clientId: String
    public let state: MQTTConnectionState
    public let cleanSession: Bool
    public let keepAliveSeconds: Int
    public let autoReconnect: Bool
    public let reconnectIntervalMS: Int
    public let connectCount: Int
    public let disconnectCount: Int
    public let reconnectAttempts: Int
    public let pubTxCount: Int
    public let pubRxCount: Int
    public let pingCount: Int
    public let subscriptions: [MQTTSubscriptionSnapshot]
    public let retainedMessages: [MQTTRetainedMessage]
    public let events: [MQTTEventRecord]

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard sections.count == 4 else { throw LabFailure("MQTT 状态快照分段数量无效。") }
        let h = sections[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard h.count == 15,
              let port = Int(h[2]),
              let connState = MQTTConnectionState(rawValue: h[4]),
              let clean = Int(h[5]),
              let keepAlive = Int(h[6]),
              let autoReconn = Int(h[7]),
              let reconnMs = Int(h[8]),
              let connCnt = Int(h[9]),
              let discCnt = Int(h[10]),
              let reconnAtt = Int(h[11]),
              let pubTx = Int(h[12]),
              let pubRx = Int(h[13]),
              let pingCnt = Int(h[14]) else {
            throw LabFailure("MQTT 状态快照头部格式无效。")
        }

        var subs = [MQTTSubscriptionSnapshot]()
        if sections[1] != "-" && !sections[1].isEmpty {
            for item in sections[1].split(separator: ";") {
                let p = item.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard p.count == 3,
                      let qRaw = Int(p[1]), let qos = MQTTQoS(rawValue: qRaw),
                      let delivered = Int(p[2]) else { continue }
                subs.append(MQTTSubscriptionSnapshot(topicFilter: p[0], qos: qos, deliveredCount: delivered))
            }
        }

        var retained = [MQTTRetainedMessage]()
        if sections[2] != "-" && !sections[2].isEmpty {
            for item in sections[2].split(separator: ";") {
                let p = item.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard p.count == 4,
                      let qRaw = Int(p[1]), let qos = MQTTQoS(rawValue: qRaw),
                      let len = Int(p[2]) else { continue }
                retained.append(MQTTRetainedMessage(topic: p[0], qos: qos, payloadLength: len, payloadHex: p[3]))
            }
        }

        var logs = [MQTTEventRecord]()
        if sections[3] != "-" && !sections[3].isEmpty {
            for item in sections[3].split(separator: ";") {
                let p = item.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard p.count == 7,
                      let seq = Int(p[0]),
                      let evType = MQTTEventType(rawValue: p[1]),
                      let qRaw = Int(p[3]), let qos = MQTTQoS(rawValue: qRaw),
                      let ret = Int(p[4]),
                      let len = Int(p[5]) else { continue }
                logs.append(MQTTEventRecord(
                    sequence: seq,
                    eventType: evType,
                    topic: p[2],
                    qos: qos,
                    retain: ret != 0,
                    payloadLength: len,
                    payloadHexOrTag: p[6]
                ))
            }
        }

        return Self(
            brokerName: h[0],
            brokerIP: h[1],
            brokerPort: port,
            clientId: h[3],
            state: connState,
            cleanSession: clean != 0,
            keepAliveSeconds: keepAlive,
            autoReconnect: autoReconn != 0,
            reconnectIntervalMS: reconnMs,
            connectCount: connCnt,
            disconnectCount: discCnt,
            reconnectAttempts: reconnAtt,
            pubTxCount: pubTx,
            pubRxCount: pubRx,
            pingCount: pingCnt,
            subscriptions: subs,
            retainedMessages: retained,
            events: logs
        )
    }
}

/// Pure Swift MQTT 3.1.1 topic wildcard matcher, variable-length codec, packet builder & log filter.
public enum MQTTTopicMatcher {
    public static func isValidPublishTopic(_ topic: String) -> Bool {
        let t = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 128 else { return false }
        return !t.contains("+") && !t.contains("#") && !t.contains(",") && !t.contains(";") && !t.contains("|")
    }

    public static func isValidFilter(_ filter: String) -> Bool {
        let f = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty, f.count <= 128 else { return false }
        guard !f.contains(","), !f.contains(";"), !f.contains("|") else { return false }
        let levels = f.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for (idx, lv) in levels.enumerated() {
            if lv.contains("#") && (lv != "#" || idx != levels.count - 1) { return false }
            if lv.contains("+") && lv != "+" { return false }
        }
        return true
    }

    /// MQTT 3.1.1 Section 4.7 topic matching supporting '+' (single-level) and '#' (multi-level).
    public static func matches(filter: String, topic: String) -> Bool {
        guard isValidFilter(filter), isValidPublishTopic(topic) else { return false }
        let fLevels = filter.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let tLevels = topic.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for i in 0..<fLevels.count {
            let fl = fLevels[i]
            if fl == "#" { return true }
            if i >= tLevels.count { return false }
            if fl != "+" && fl != tLevels[i] { return false }
        }
        return fLevels.count == tLevels.count
    }

    /// Encodes MQTT 3.1.1 Remaining Length (1–4 bytes, max 268,435,455).
    public static func encodeRemainingLength(_ length: Int) -> Data? {
        guard length >= 0 && length <= 268_435_455 else { return nil }
        var x = length
        var out = Data()
        repeat {
            var byte = UInt8(x % 128)
            x /= 128
            if x > 0 { byte |= 0x80 }
            out.append(byte)
        } while x > 0
        return out
    }

    /// Decodes MQTT 3.1.1 Remaining Length, returning (value, bytesConsumed).
    public static func decodeRemainingLength(_ data: Data, offset: Int = 0) -> (value: Int, consumed: Int)? {
        var multiplier = 1
        var value = 0
        var idx = offset
        for _ in 0..<4 {
            guard idx < data.count else { return nil }
            let encoded = Int(data[idx])
            value += (encoded & 0x7F) * multiplier
            idx += 1
            if (encoded & 0x80) == 0 {
                return (value, idx - offset)
            }
            multiplier *= 128
        }
        return nil
    }

    /// Builds a standard MQTT 3.1.1 CONNECT packet (Fixed Header 0x10 + "MQTT" v4).
    public static func buildConnectPacket(clientId: String, cleanSession: Bool = true, keepAlive: UInt16 = 60) -> Data {
        let cidBytes = Data(clientId.utf8)
        var body = Data([0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04]) // "MQTT", Protocol Level 4 (3.1.1)
        body.append(cleanSession ? 0x02 : 0x00)
        body.append(UInt8((keepAlive >> 8) & 0xFF))
        body.append(UInt8(keepAlive & 0xFF))
        body.append(UInt8((cidBytes.count >> 8) & 0xFF))
        body.append(UInt8(cidBytes.count & 0xFF))
        body.append(cidBytes)
        var packet = Data([0x10])
        packet.append(encodeRemainingLength(body.count) ?? Data([0]))
        packet.append(body)
        return packet
    }

    /// Builds a standard MQTT 3.1.1 PUBLISH packet (Fixed Header 0x30 | QoS<<1 | Retain).
    public static func buildPublishPacket(topic: String, payload: Data, qos: MQTTQoS = .qos0, retain: Bool = false, packetId: UInt16 = 1) -> Data {
        let topicBytes = Data(topic.utf8)
        var body = Data([UInt8((topicBytes.count >> 8) & 0xFF), UInt8(topicBytes.count & 0xFF)])
        body.append(topicBytes)
        if qos != .qos0 {
            body.append(UInt8((packetId >> 8) & 0xFF))
            body.append(UInt8(packetId & 0xFF))
        }
        body.append(payload)
        let flags: UInt8 = 0x30 | UInt8((qos.rawValue & 0x03) << 1) | (retain ? 0x01 : 0x00)
        var packet = Data([flags])
        packet.append(encodeRemainingLength(body.count) ?? Data([0]))
        packet.append(body)
        return packet
    }

    public static func filterEvents(_ events: [MQTTEventRecord], eventType: MQTTEventType? = nil, query: String = "") -> [MQTTEventRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { rec in
            if let eventType, rec.eventType != eventType { return false }
            if !q.isEmpty {
                let hay = "\(rec.topic) \(rec.eventType.rawValue) \(rec.displayPayload) \(rec.payloadHexOrTag)"
                if !hay.localizedCaseInsensitiveContains(q) { return false }
            }
            return true
        }
    }
}
