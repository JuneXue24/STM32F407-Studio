import Foundation

// MARK: - Configuration & Correlation Types

public struct IndustrialEdgeMQTTReportConfig: Codable, Equatable, Sendable {
    public let deviceID: String
    /// 项目配置的实际遥测主题
    public let projectTopic: String
    /// 兼容示例主题
    public let legacyCompatibleTopic: String
    public let qos: Int
    public let ackTimeoutMS: Int
    public let maxRetries: Int

    public init(
        deviceID: String = "IndustrialEdge-F407-Pro",
        projectTopic: String = "industrialedge/f407/telemetry",
        legacyCompatibleTopic: String = "stm32/telemetry/motor",
        qos: Int = 1,
        ackTimeoutMS: Int = 100,
        maxRetries: Int = 3
    ) {
        self.deviceID = deviceID
        self.projectTopic = projectTopic
        self.legacyCompatibleTopic = legacyCompatibleTopic
        self.qos = qos
        self.ackTimeoutMS = ackTimeoutMS
        self.maxRetries = maxRetries
    }
}

public enum IndustrialEdgeMQTTDeliveryStage: String, Codable, Equatable, Sendable {
    case locallyEnqueued = "locally_enqueued"
    case transportAcknowledged = "transport_acknowledged"
    case peerBusinessProcessed = "peer_business_processed"
}

public struct IndustrialEdgeMQTTMessageCorrelation: Codable, Equatable, Sendable {
    public let deviceID: String
    public let businessSequence: Int
    public var sessionID: Int
    public var packetID: UInt16
    public let topic: String
    public let payload: String
    public let enqueuedAtMS: Int
    public var attemptCount: Int
    public var lastSentAtMS: Int?
    public var panelShowsSent: Bool
    public var transportAckedAtMS: Int?
    public var peerProcessedAtMS: Int?

    public var highestConfirmedStage: IndustrialEdgeMQTTDeliveryStage {
        if peerProcessedAtMS != nil {
            return .peerBusinessProcessed
        }
        if transportAckedAtMS != nil {
            return .transportAcknowledged
        }
        return .locallyEnqueued
    }

    /// 面板显示“已发送”但缺少对端到达与业务处理证据
    public var isPanelSentWithoutPeerEvidence: Bool {
        panelShowsSent && peerProcessedAtMS == nil
    }
}

// MARK: - Independent Peer Arrival Ledger

public struct IndustrialEdgeMQTTPeerArrival: Codable, Equatable, Sendable {
    public let arrivedAtMS: Int
    public let topic: String
    public let deviceID: String
    public let businessSequence: Int
    public let sessionID: Int
    public let packetID: UInt16
    public let dupFlag: Bool
    public let wasDuplicateBusinessKey: Bool
}

public struct IndustrialEdgeMQTTPeerLedger: Codable, Equatable, Sendable {
    public private(set) var arrivals: [IndustrialEdgeMQTTPeerArrival] = []
    public private(set) var processedBusinessKeys: Set<String> = []

    public init() {}

    public static func businessKey(deviceID: String, businessSequence: Int) -> String {
        "\(deviceID)#\(businessSequence)"
    }

    @discardableResult
    public mutating func recordArrival(
        atMS: Int,
        topic: String,
        deviceID: String,
        businessSequence: Int,
        sessionID: Int,
        packetID: UInt16,
        dupFlag: Bool
    ) -> Bool {
        let key = Self.businessKey(deviceID: deviceID, businessSequence: businessSequence)
        let isDuplicate = processedBusinessKeys.contains(key)
        if !isDuplicate {
            processedBusinessKeys.insert(key)
        }
        arrivals.append(
            IndustrialEdgeMQTTPeerArrival(
                arrivedAtMS: atMS,
                topic: topic,
                deviceID: deviceID,
                businessSequence: businessSequence,
                sessionID: sessionID,
                packetID: packetID,
                dupFlag: dupFlag,
                wasDuplicateBusinessKey: isDuplicate
            )
        )
        return !isDuplicate
    }

    public func hasProcessed(deviceID: String, businessSequence: Int) -> Bool {
        processedBusinessKeys.contains(Self.businessKey(deviceID: deviceID, businessSequence: businessSequence))
    }

    public func arrivalCount(deviceID: String, businessSequence: Int) -> Int {
        arrivals.filter { $0.deviceID == deviceID && $0.businessSequence == businessSequence }.count
    }
}

// MARK: - Firmware MQTT Reporting Engine

private struct PendingPubAck: Sendable {
    let deliverAtMS: Int
    let businessSequence: Int
    let sessionID: Int
    let packetID: UInt16
}

public struct IndustrialEdgeMQTTReportEngine: Sendable {
    public let config: IndustrialEdgeMQTTReportConfig
    public private(set) var connected: Bool = false
    public private(set) var sessionID: Int = 0
    public private(set) var nextPacketID: UInt16 = 1
    public private(set) var correlations: [IndustrialEdgeMQTTMessageCorrelation] = []
    public private(set) var peerLedger: IndustrialEdgeMQTTPeerLedger = IndustrialEdgeMQTTPeerLedger()
    public private(set) var connectCount: Int = 0
    public private(set) var reconnectCount: Int = 0
    private var pendingAcks: [PendingPubAck] = []

    /// 测试故障钩子：延后下一次 PUBACK（毫秒）
    public var nextAckDelayMS: Int = 0
    /// 测试故障钩子：丢弃下一次线上 PUBLISH（面板仍显示已发送，但对端收不到）
    public var dropNextWirePublish: Bool = false

    public init(config: IndustrialEdgeMQTTReportConfig = IndustrialEdgeMQTTReportConfig()) {
        self.config = config
    }

    public mutating func connect(atMS: Int) {
        if sessionID > 0 {
            reconnectCount += 1
        }
        sessionID += 1
        connectCount += 1
        connected = true

        // 重连后自动续传本地队列中尚未传输确认的消息
        for idx in correlations.indices where correlations[idx].transportAckedAtMS == nil {
            transmit(index: idx, atMS: atMS, dupFlag: correlations[idx].attemptCount > 0)
        }
    }

    public mutating func disconnect() {
        connected = false
        pendingAcks.removeAll()
    }

    public mutating func enqueuePublish(
        businessSequence: Int,
        topic: String? = nil,
        payload: String,
        atMS: Int
    ) {
        let resolvedTopic = topic ?? config.projectTopic
        let packetID = allocatePacketID()
        let entry = IndustrialEdgeMQTTMessageCorrelation(
            deviceID: config.deviceID,
            businessSequence: businessSequence,
            sessionID: sessionID,
            packetID: packetID,
            topic: resolvedTopic,
            payload: payload,
            enqueuedAtMS: atMS,
            attemptCount: 0,
            lastSentAtMS: nil,
            panelShowsSent: false,
            transportAckedAtMS: nil,
            peerProcessedAtMS: nil
        )
        correlations.append(entry)
        if connected {
            transmit(index: correlations.count - 1, atMS: atMS, dupFlag: false)
        }
    }

    public mutating func advance(toMS: Int) {
        // 1. 先投递已到期的延迟 PUBACK
        var remainingAcks: [PendingPubAck] = []
        for ack in pendingAcks {
            if ack.deliverAtMS <= toMS {
                if connected && ack.sessionID == sessionID,
                   let idx = correlations.firstIndex(where: { $0.businessSequence == ack.businessSequence && $0.packetID == ack.packetID }) {
                    if correlations[idx].transportAckedAtMS == nil {
                        correlations[idx].transportAckedAtMS = ack.deliverAtMS
                    }
                }
            } else {
                remainingAcks.append(ack)
            }
        }
        pendingAcks = remainingAcks

        // 2. 检查超时的未确认消息并由固件执行重试（DUP=1）
        guard connected else { return }
        for idx in correlations.indices where correlations[idx].transportAckedAtMS == nil {
            if let lastSent = correlations[idx].lastSentAtMS,
               (toMS - lastSent) >= config.ackTimeoutMS,
               correlations[idx].attemptCount <= config.maxRetries {
                transmit(index: idx, atMS: toMS, dupFlag: true)
            }
        }
    }

    private mutating func allocatePacketID() -> UInt16 {
        let id = nextPacketID
        nextPacketID = (nextPacketID == UInt16.max) ? 1 : (nextPacketID &+ 1)
        return id
    }

    private mutating func transmit(index: Int, atMS: Int, dupFlag: Bool) {
        correlations[index].sessionID = sessionID
        correlations[index].attemptCount += 1
        correlations[index].lastSentAtMS = atMS
        correlations[index].panelShowsSent = true

        if dropNextWirePublish {
            dropNextWirePublish = false
            return
        }

        let item = correlations[index]
        peerLedger.recordArrival(
            atMS: atMS,
            topic: item.topic,
            deviceID: item.deviceID,
            businessSequence: item.businessSequence,
            sessionID: item.sessionID,
            packetID: item.packetID,
            dupFlag: dupFlag
        )
        if correlations[index].peerProcessedAtMS == nil {
            correlations[index].peerProcessedAtMS = atMS
        }

        let delay = nextAckDelayMS
        nextAckDelayMS = 0
        if delay <= 0 {
            correlations[index].transportAckedAtMS = atMS
        } else {
            pendingAcks.append(
                PendingPubAck(
                    deliverAtMS: atMS + delay,
                    businessSequence: item.businessSequence,
                    sessionID: item.sessionID,
                    packetID: item.packetID
                )
            )
        }
    }
}

// MARK: - Audit & Scenario Runner

public enum IndustrialEdgeMQTTDiagnosticKind: String, Codable, Sendable {
    case panelSentWithoutPeerEvidence = "panel_sent_without_peer_evidence"
    case missingTransportAck = "missing_transport_ack"
    case peerLedgerMismatch = "peer_ledger_mismatch"
}

public struct IndustrialEdgeMQTTDiagnostic: Codable, Equatable, Sendable {
    public let kind: IndustrialEdgeMQTTDiagnosticKind
    public let businessSequence: Int
    public let detail: String
}

public struct IndustrialEdgeMQTTReportResult: Equatable, Sendable {
    public let scenarioName: String
    public let connectCount: Int
    public let reconnectCount: Int
    public let correlations: [IndustrialEdgeMQTTMessageCorrelation]
    public let peerLedger: IndustrialEdgeMQTTPeerLedger
    public let diagnostics: [IndustrialEdgeMQTTDiagnostic]

    /// 只有当全部消息都通过独立对端账本验证且获得传输确认时才算全部到达
    public var allVerifiedReceived: Bool {
        diagnostics.isEmpty
            && !correlations.isEmpty
            && correlations.allSatisfy {
                $0.transportAckedAtMS != nil
                    && $0.peerProcessedAtMS != nil
                    && peerLedger.hasProcessed(deviceID: $0.deviceID, businessSequence: $0.businessSequence)
            }
    }
}

public enum IndustrialEdgeMQTTReportAuditor {
    public static func audit(
        scenarioName: String,
        engine: IndustrialEdgeMQTTReportEngine
    ) -> IndustrialEdgeMQTTReportResult {
        var diagnostics: [IndustrialEdgeMQTTDiagnostic] = []
        for item in engine.correlations {
            let peerHas = engine.peerLedger.hasProcessed(deviceID: item.deviceID, businessSequence: item.businessSequence)
            if item.isPanelSentWithoutPeerEvidence || !peerHas {
                diagnostics.append(
                    IndustrialEdgeMQTTDiagnostic(
                        kind: .panelSentWithoutPeerEvidence,
                        businessSequence: item.businessSequence,
                        detail: "业务序号 \(item.businessSequence) 缺少对端独立到达与业务处理证据（panelShowsSent=\(item.panelShowsSent) 不能代替接收证据）"
                    )
                )
            }
            if item.transportAckedAtMS == nil {
                diagnostics.append(
                    IndustrialEdgeMQTTDiagnostic(
                        kind: .missingTransportAck,
                        businessSequence: item.businessSequence,
                        detail: "业务序号 \(item.businessSequence) 尚未收到传输层 PUBACK"
                    )
                )
            }
            if (item.peerProcessedAtMS != nil) != peerHas {
                diagnostics.append(
                    IndustrialEdgeMQTTDiagnostic(
                        kind: .peerLedgerMismatch,
                        businessSequence: item.businessSequence,
                        detail: "业务序号 \(item.businessSequence) 与对端账本状态不一致"
                    )
                )
            }
        }
        return IndustrialEdgeMQTTReportResult(
            scenarioName: scenarioName,
            connectCount: engine.connectCount,
            reconnectCount: engine.reconnectCount,
            correlations: engine.correlations,
            peerLedger: engine.peerLedger,
            diagnostics: diagnostics
        )
    }
}

public enum IndustrialEdgeMQTTReportScenario: Equatable, Sendable {
    case initialConnectAndContinuousReporting
    case reconnectRecovery
    case delayedAckAndDuplicateDelivery
    case panelSentNotProofOfReceipt

    public var name: String {
        switch self {
        case .initialConnectAndContinuousReporting: return "initial_connect_and_continuous_reporting"
        case .reconnectRecovery: return "reconnect_recovery"
        case .delayedAckAndDuplicateDelivery: return "delayed_ack_and_duplicate_delivery"
        case .panelSentNotProofOfReceipt: return "panel_sent_not_proof_of_receipt"
        }
    }
}

public enum IndustrialEdgeMQTTReportScenarioRunner {
    public static func run(
        scenario: IndustrialEdgeMQTTReportScenario,
        config: IndustrialEdgeMQTTReportConfig = IndustrialEdgeMQTTReportConfig()
    ) -> IndustrialEdgeMQTTReportResult {
        var engine = IndustrialEdgeMQTTReportEngine(config: config)
        switch scenario {
        case .initialConnectAndContinuousReporting:
            engine.connect(atMS: 0)
            engine.enqueuePublish(businessSequence: 1, topic: config.projectTopic, payload: "rpm=150", atMS: 20)
            engine.enqueuePublish(businessSequence: 2, topic: config.projectTopic, payload: "rpm=165", atMS: 40)
            engine.enqueuePublish(businessSequence: 3, topic: config.projectTopic, payload: "rpm=180", atMS: 60)
            // 示例兼容主题 stm32/telemetry/motor
            engine.enqueuePublish(businessSequence: 4, topic: config.legacyCompatibleTopic, payload: "rpm=200", atMS: 80)

        case .reconnectRecovery:
            engine.connect(atMS: 0)
            engine.enqueuePublish(businessSequence: 1, payload: "s=1", atMS: 20)
            engine.enqueuePublish(businessSequence: 2, payload: "s=2", atMS: 40)
            engine.disconnect()
            // 断线期间仅本地入队，未发送、无确认、对端未处理
            engine.enqueuePublish(businessSequence: 3, payload: "s=3", atMS: 80)
            // 重连后建立新会话 sessionID=2，自动续传 seq=3 并继续上报 seq=4
            engine.connect(atMS: 120)
            engine.enqueuePublish(businessSequence: 4, payload: "s=4", atMS: 140)

        case .delayedAckAndDuplicateDelivery:
            engine.connect(atMS: 0)
            engine.enqueuePublish(businessSequence: 1, payload: "s=1", atMS: 20)
            // seq=2 首次发送后延后 PUBACK 160 ms（超过 ackTimeoutMS=100），触发固件 DUP=1 重试
            engine.nextAckDelayMS = 160
            engine.enqueuePublish(businessSequence: 2, payload: "s=2", atMS: 40)
            // t=150 ms 触发重试，对端收到重复投递但业务账本只处理一次，重试立即确认
            engine.advance(toMS: 150)
            engine.advance(toMS: 220)

        case .panelSentNotProofOfReceipt:
            engine.connect(atMS: 0)
            engine.dropNextWirePublish = true
            engine.enqueuePublish(businessSequence: 1, payload: "lost-on-wire", atMS: 20)
        }

        return IndustrialEdgeMQTTReportAuditor.audit(scenarioName: scenario.name, engine: engine)
    }
}
