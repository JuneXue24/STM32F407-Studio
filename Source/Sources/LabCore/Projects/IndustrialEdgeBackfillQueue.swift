import Foundation

// MARK: - Persistent Queue Record & Media

public struct IndustrialEdgePersistentRecord: Codable, Equatable, Sendable {
    public let deviceID: String
    public let businessKey: String
    public let label: String
    public let globalSequence: Int
    public let bootGeneration: Int
    public let payload: String
    public let crc32: UInt32

    public init(
        deviceID: String,
        label: String,
        globalSequence: Int,
        bootGeneration: Int,
        payload: String,
        crc32: UInt32? = nil
    ) {
        self.deviceID = deviceID
        self.businessKey = "\(deviceID)#seq-\(globalSequence)"
        self.label = label
        self.globalSequence = globalSequence
        self.bootGeneration = bootGeneration
        self.payload = payload
        self.crc32 = crc32 ?? Self.computeCRC32(
            deviceID: deviceID,
            businessKey: self.businessKey,
            label: label,
            globalSequence: globalSequence,
            bootGeneration: bootGeneration,
            payload: payload
        )
    }

    public var isIntegrityValid: Bool {
        crc32 == Self.computeCRC32(
            deviceID: deviceID,
            businessKey: businessKey,
            label: label,
            globalSequence: globalSequence,
            bootGeneration: bootGeneration,
            payload: payload
        )
    }

    public static func computeCRC32(
        deviceID: String,
        businessKey: String,
        label: String,
        globalSequence: Int,
        bootGeneration: Int,
        payload: String
    ) -> UInt32 {
        let joined = "\(deviceID)|\(businessKey)|\(label)|\(globalSequence)|\(bootGeneration)|\(payload)"
        var crc: UInt32 = 0xFFFF_FFFF
        for b in joined.utf8 {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }
}

public struct IndustrialEdgeBackfillMedia: Codable, Equatable, Sendable {
    public private(set) var records: [IndustrialEdgePersistentRecord] = []
    /// 已收到规定确认并持久化的提交序号游标
    public private(set) var committedAckSequence: Int = 0
    /// 介质上曾经持久化过的最高序号（重启后绝不复用）
    public private(set) var highestPersistedSequence: Int = 0

    public init() {}

    /// 先追加落盘，成功后再允许纳入待发送范围
    @discardableResult
    public mutating func append(_ record: IndustrialEdgePersistentRecord) -> Bool {
        guard record.isIntegrityValid, record.globalSequence > highestPersistedSequence else {
            return false
        }
        records.append(record)
        highestPersistedSequence = record.globalSequence
        return true
    }

    /// 仅在收到规定确认后推进提交位置
    public mutating func advanceCommitCursor(to sequence: Int) {
        if sequence > committedAckSequence {
            committedAckSequence = sequence
        }
    }

    /// 重启时扫描有效尾部并恢复未确认记录
    public func scanValidTail() -> (validRecords: [IndustrialEdgePersistentRecord], pendingUnacked: [IndustrialEdgePersistentRecord], maxSequence: Int) {
        var valid: [IndustrialEdgePersistentRecord] = []
        var maxSeq = highestPersistedSequence
        for rec in records {
            guard rec.isIntegrityValid else { break }
            valid.append(rec)
            if rec.globalSequence > maxSeq {
                maxSeq = rec.globalSequence
            }
        }
        let pending = valid.filter { $0.globalSequence > committedAckSequence }
        return (valid, pending, maxSeq)
    }
}

// MARK: - Receiver Deduplication Ledger

public struct IndustrialEdgeBackfillDelivery: Codable, Equatable, Sendable {
    public let businessKey: String
    public let label: String
    public let globalSequence: Int
    public let bootGeneration: Int
    public let wasDuplicate: Bool
}

public struct IndustrialEdgeBackfillReceiverLedger: Codable, Equatable, Sendable {
    public private(set) var rawDeliveries: [IndustrialEdgeBackfillDelivery] = []
    public private(set) var acceptedOrder: [String] = []
    public private(set) var acceptedKeys: Set<String> = []

    public init() {}

    @discardableResult
    public mutating func receive(_ record: IndustrialEdgePersistentRecord) -> Bool {
        let isDup = acceptedKeys.contains(record.businessKey)
        if !isDup {
            acceptedKeys.insert(record.businessKey)
            acceptedOrder.append(record.label)
        }
        rawDeliveries.append(
            IndustrialEdgeBackfillDelivery(
                businessKey: record.businessKey,
                label: record.label,
                globalSequence: record.globalSequence,
                bootGeneration: record.bootGeneration,
                wasDuplicate: isDup
            )
        )
        return !isDup
    }

    public func rawDeliveryCount(forLabel label: String) -> Int {
        rawDeliveries.filter { $0.label == label }.count
    }
}

// MARK: - Firmware Persistent Queue Session

public struct IndustrialEdgeBackfillSession: Sendable {
    public let deviceID: String
    public let bootGeneration: Int
    public private(set) var online: Bool
    public private(set) var media: IndustrialEdgeBackfillMedia
    public private(set) var pendingQueue: [IndustrialEdgePersistentRecord]
    public private(set) var nextSequence: Int
    public private(set) var firmwareLog: [String]

    public init(
        deviceID: String = "IndustrialEdge-F407-Pro",
        media: IndustrialEdgeBackfillMedia,
        bootGeneration: Int,
        online: Bool,
        priorLog: [String] = []
    ) {
        self.deviceID = deviceID
        self.bootGeneration = bootGeneration
        self.online = online
        self.media = media
        let scan = media.scanValidTail()
        self.pendingQueue = scan.pendingUnacked
        self.nextSequence = scan.maxSequence + 1
        var log = priorLog
        log.append("boot#\(bootGeneration): 扫描有效尾部=\(scan.validRecords.count) 恢复未确认=\(scan.pendingUnacked.map(\.label)) nextSeq=\(scan.maxSequence + 1)")
        self.firmwareLog = log
    }

    public mutating func setOnline(_ isOnline: Bool) {
        online = isOnline
        firmwareLog.append("boot#\(bootGeneration): network=\(isOnline ? "online" : "offline")")
    }

    @discardableResult
    public mutating func produce(
        label: String,
        payload: String,
        receiver: inout IndustrialEdgeBackfillReceiverLedger,
        dropAck: Bool = false
    ) -> IndustrialEdgePersistentRecord? {
        let seq = nextSequence
        let record = IndustrialEdgePersistentRecord(
            deviceID: deviceID,
            label: label,
            globalSequence: seq,
            bootGeneration: bootGeneration,
            payload: payload
        )
        // 先追加落盘成功，再纳入待发送范围
        guard media.append(record) else {
            firmwareLog.append("boot#\(bootGeneration): append failed label=\(label) seq=\(seq)")
            return nil
        }
        nextSequence += 1
        pendingQueue.append(record)
        firmwareLog.append("boot#\(bootGeneration): persisted label=\(label) key=\(record.businessKey)")

        if online {
            flushPending(receiver: &receiver, dropAckForLabel: dropAck ? label : nil)
        }
        return record
    }

    /// 按顺序发送待发队列；若某条确认丢失则停止推进提交游标并保留在待发队列
    public mutating func flushPending(
        receiver: inout IndustrialEdgeBackfillReceiverLedger,
        dropAckForLabel: String? = nil,
        maxToSend: Int? = nil
    ) {
        guard online else { return }
        var sentCount = 0
        while let head = pendingQueue.first {
            if let limit = maxToSend, sentCount >= limit {
                break
            }
            sentCount += 1
            let acceptedFirstTime = receiver.receive(head)
            if dropAckForLabel == head.label {
                firmwareLog.append("boot#\(bootGeneration): tx label=\(head.label) peerFirst=\(acceptedFirstTime) ACK_LOST")
                // 确认丢失：绝不推进提交游标，保留在待发队列以便重传
                break
            } else {
                media.advanceCommitCursor(to: head.globalSequence)
                pendingQueue.removeFirst()
                firmwareLog.append("boot#\(bootGeneration): tx label=\(head.label) peerFirst=\(acceptedFirstTime) ACK_OK commitSeq=\(head.globalSequence)")
            }
        }
    }
}

// MARK: - Step Snapshots & Canonical T0-T4 Verification Harness

public struct IndustrialEdgeBackfillStepSnapshot: Codable, Equatable, Sendable {
    public let stepID: String
    public let bootGeneration: Int
    public let nextSequence: Int
    public let pendingLabels: [String]
    public let mediaSnapshot: IndustrialEdgeBackfillMedia
    public let firmwareLog: [String]
    public let receiverLedgerSnapshot: IndustrialEdgeBackfillReceiverLedger
}

public struct IndustrialEdgeBackfillReport: Equatable, Sendable {
    public let steps: [IndustrialEdgeBackfillStepSnapshot]
    public let producedKeys: [String]
    public let unexplainedMissingKeys: [String]
    public let repeatedRestartIdempotent: Bool

    public func step(_ id: String) -> IndustrialEdgeBackfillStepSnapshot? {
        steps.first { $0.stepID == id }
    }

    public var isFullyVerified: Bool {
        unexplainedMissingKeys.isEmpty
            && repeatedRestartIdempotent
            && steps.count == 5
    }
}

public enum IndustrialEdgeBackfillScenarioRunner {
    /// 执行 next.md 规定的固定输入 T0–T4 验收用例（含重复重启幂等验证）
    public static func runCanonicalT0ToT4() -> IndustrialEdgeBackfillReport {
        var media = IndustrialEdgeBackfillMedia()
        var receiver = IndustrialEdgeBackfillReceiverLedger()
        var producedKeys: [String] = []
        var steps: [IndustrialEdgeBackfillStepSnapshot] = []

        func capture(_ stepID: String, session: IndustrialEdgeBackfillSession) {
            steps.append(
                IndustrialEdgeBackfillStepSnapshot(
                    stepID: stepID,
                    bootGeneration: session.bootGeneration,
                    nextSequence: session.nextSequence,
                    pendingLabels: session.pendingQueue.map(\.label),
                    mediaSnapshot: session.media,
                    firmwareLog: session.firmwareLog,
                    receiverLedgerSnapshot: receiver
                )
            )
        }

        // T0: 在线产生样本 A 并确认 -> A 已处理，待发为空
        var session = IndustrialEdgeBackfillSession(media: media, bootGeneration: 1, online: true)
        if let recA = session.produce(label: "A", payload: "sample-A", receiver: &receiver) {
            producedKeys.append(recA.businessKey)
        }
        media = session.media
        capture("T0", session: session)

        // T1: 断开网络，依次产生 B、C、D -> 三条落盘，接收端没有收到新样本
        session.setOnline(false)
        for lbl in ["B", "C", "D"] {
            if let rec = session.produce(label: lbl, payload: "sample-\(lbl)", receiver: &receiver) {
                producedKeys.append(rec.businessKey)
            }
        }
        media = session.media
        capture("T1", session: session)

        // T2: 关闭会话后重新装载同一介质 -> 未确认队列恢复为 B、C、D，序号未复用
        let priorLogT2 = session.firmwareLog
        session = IndustrialEdgeBackfillSession(media: media, bootGeneration: 2, online: false, priorLog: priorLogT2)
        // 验证同一套用例下的重复重启（连续两次冷重载结果完全一致、序号不复用）
        let probeReload = IndustrialEdgeBackfillSession(media: media, bootGeneration: 2, online: false)
        let repeatedRestartIdempotent = (probeReload.pendingQueue.map(\.label) == ["B", "C", "D"])
            && (probeReload.nextSequence == session.nextSequence)
            && (probeReload.nextSequence == 5)
        capture("T2", session: session)

        // T3: 重新联网，接收 B 后丢失确认，再次重启 -> B 可能重发，业务账本只接受一次，C、D 仍在
        session.setOnline(true)
        session.flushPending(receiver: &receiver, dropAckForLabel: "B", maxToSend: 1)
        media = session.media
        let priorLogT3 = session.firmwareLog
        session = IndustrialEdgeBackfillSession(media: media, bootGeneration: 3, online: false, priorLog: priorLogT3)
        capture("T3", session: session)

        // T4: 正常确认后产生 E -> A 到 E 均可对账，无未解释缺失，待发归零
        session.setOnline(true)
        session.flushPending(receiver: &receiver)
        if let recE = session.produce(label: "E", payload: "sample-E", receiver: &receiver) {
            producedKeys.append(recE.businessKey)
        }
        media = session.media
        capture("T4", session: session)

        let missing = producedKeys.filter { !receiver.acceptedKeys.contains($0) }
        return IndustrialEdgeBackfillReport(
            steps: steps,
            producedKeys: producedKeys,
            unexplainedMissingKeys: missing,
            repeatedRestartIdempotent: repeatedRestartIdempotent
        )
    }
}
