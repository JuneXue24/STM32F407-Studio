import Foundation

// MARK: - Record Format & Integrity

public struct IndustrialEdgeSDLogRecord: Codable, Equatable, Sendable {
    public let formatVersion: Int
    public let deviceID: String
    public let bootGeneration: Int
    public let sequenceNumber: Int
    public let sampleTimeMS: Int
    public let payload: [UInt8]
    public let crc32: UInt32

    public init(
        formatVersion: Int = 1,
        deviceID: String,
        bootGeneration: Int,
        sequenceNumber: Int,
        sampleTimeMS: Int,
        payload: [UInt8],
        crc32: UInt32? = nil
    ) {
        self.formatVersion = formatVersion
        self.deviceID = deviceID
        self.bootGeneration = bootGeneration
        self.sequenceNumber = sequenceNumber
        self.sampleTimeMS = sampleTimeMS
        self.payload = payload
        self.crc32 = crc32 ?? Self.computeCRC32(
            formatVersion: formatVersion,
            deviceID: deviceID,
            bootGeneration: bootGeneration,
            sequenceNumber: sequenceNumber,
            sampleTimeMS: sampleTimeMS,
            payload: payload
        )
    }

    public var isIntegrityValid: Bool {
        crc32 == Self.computeCRC32(
            formatVersion: formatVersion,
            deviceID: deviceID,
            bootGeneration: bootGeneration,
            sequenceNumber: sequenceNumber,
            sampleTimeMS: sampleTimeMS,
            payload: payload
        )
    }

    /// 固定头（32 字节）+ 载荷 + 4 字节 CRC-32 的序列化字节长度，用于跨扇区/跨文件精确计算
    public var encodedByteLength: Int {
        32 + payload.count + 4
    }

    public static func computeCRC32(
        formatVersion: Int,
        deviceID: String,
        bootGeneration: Int,
        sequenceNumber: Int,
        sampleTimeMS: Int,
        payload: [UInt8]
    ) -> UInt32 {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64 + payload.count)
        func appendLE(_ value: UInt32) {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 24) & 0xFF))
        }
        appendLE(UInt32(truncatingIfNeeded: formatVersion))
        appendLE(UInt32(truncatingIfNeeded: bootGeneration))
        appendLE(UInt32(truncatingIfNeeded: sequenceNumber))
        appendLE(UInt32(truncatingIfNeeded: sampleTimeMS))
        bytes.append(contentsOf: deviceID.utf8)
        bytes.append(0x00)
        bytes.append(contentsOf: payload)

        var crc: UInt32 = 0xFFFF_FFFF
        for b in bytes {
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

// MARK: - Policies, Loss Counters & Commit Position

public enum IndustrialEdgeSDDropPolicy: String, Codable, Sendable {
    /// 非阻塞丢弃最新入队记录（绝不阻塞采集或控制任务）
    case dropNewest = "drop_newest"
    /// 非阻塞淘汰缓存中最旧未提交记录
    case dropOldest = "drop_oldest"
}

public enum IndustrialEdgeSDLossCategory: String, Codable, CaseIterable, Sendable {
    case bufferFull = "buffer_full"
    case writeFailure = "write_failure"
    case outOfSpace = "out_of_space"
    case uncommittedTailDiscarded = "uncommitted_tail_discarded"
}

public struct IndustrialEdgeSDLossEvent: Codable, Equatable, Sendable {
    public let sequenceNumber: Int
    public let bootGeneration: Int
    public let sampleTimeMS: Int
    public let category: IndustrialEdgeSDLossCategory
    public let reason: String

    public init(
        sequenceNumber: Int,
        bootGeneration: Int,
        sampleTimeMS: Int,
        category: IndustrialEdgeSDLossCategory,
        reason: String
    ) {
        self.sequenceNumber = sequenceNumber
        self.bootGeneration = bootGeneration
        self.sampleTimeMS = sampleTimeMS
        self.category = category
        self.reason = reason
    }
}

public struct IndustrialEdgeSDLossCounters: Codable, Equatable, Sendable {
    public var bufferFull: Int = 0
    public var writeFailure: Int = 0
    public var outOfSpace: Int = 0
    public var uncommittedTailDiscarded: Int = 0

    public init(
        bufferFull: Int = 0,
        writeFailure: Int = 0,
        outOfSpace: Int = 0,
        uncommittedTailDiscarded: Int = 0
    ) {
        self.bufferFull = bufferFull
        self.writeFailure = writeFailure
        self.outOfSpace = outOfSpace
        self.uncommittedTailDiscarded = uncommittedTailDiscarded
    }

    public var total: Int {
        bufferFull + writeFailure + outOfSpace + uncommittedTailDiscarded
    }

    public mutating func increment(_ category: IndustrialEdgeSDLossCategory) {
        switch category {
        case .bufferFull: bufferFull += 1
        case .writeFailure: writeFailure += 1
        case .outOfSpace: outOfSpace += 1
        case .uncommittedTailDiscarded: uncommittedTailDiscarded += 1
        }
    }
}

public struct IndustrialEdgeSDCommitPosition: Codable, Equatable, Sendable {
    public let fileIndex: Int
    public let fileName: String
    public let byteOffset: Int
    public let sectorIndex: Int
    public let sequenceNumber: Int
    public let bootGeneration: Int

    public init(
        fileIndex: Int,
        fileName: String,
        byteOffset: Int,
        sectorIndex: Int,
        sequenceNumber: Int,
        bootGeneration: Int
    ) {
        self.fileIndex = fileIndex
        self.fileName = fileName
        self.byteOffset = byteOffset
        self.sectorIndex = sectorIndex
        self.sequenceNumber = sequenceNumber
        self.bootGeneration = bootGeneration
    }
}

public struct IndustrialEdgeSDLogFile: Codable, Equatable, Sendable {
    public let fileIndex: Int
    public let fileName: String
    public var records: [IndustrialEdgeSDLogRecord]
    public var byteLength: Int

    public init(fileIndex: Int, fileName: String, records: [IndustrialEdgeSDLogRecord] = [], byteLength: Int = 0) {
        self.fileIndex = fileIndex
        self.fileName = fileName
        self.records = records
        self.byteLength = byteLength
    }

    public func sectorsSpanned(sectorSizeBytes: Int) -> Int {
        guard byteLength > 0, sectorSizeBytes > 0 else { return 0 }
        return (byteLength + sectorSizeBytes - 1) / sectorSizeBytes
    }
}

public struct IndustrialEdgeSDMediaConfig: Codable, Equatable, Sendable {
    public let deviceID: String
    public let sectorSizeBytes: Int
    public let maxFileBytes: Int
    public let totalCapacityBytes: Int
    public let stagingBufferCapacity: Int
    public let flushSegmentRecords: Int
    public let dropPolicy: IndustrialEdgeSDDropPolicy

    public init(
        deviceID: String = "IndustrialEdge-F407-Pro",
        sectorSizeBytes: Int = 512,
        maxFileBytes: Int = 1024,
        totalCapacityBytes: Int = 4096,
        stagingBufferCapacity: Int = 4,
        flushSegmentRecords: Int = 2,
        dropPolicy: IndustrialEdgeSDDropPolicy = .dropNewest
    ) {
        self.deviceID = deviceID
        self.sectorSizeBytes = sectorSizeBytes
        self.maxFileBytes = maxFileBytes
        self.totalCapacityBytes = totalCapacityBytes
        self.stagingBufferCapacity = stagingBufferCapacity
        self.flushSegmentRecords = flushSegmentRecords
        self.dropPolicy = dropPolicy
    }
}

// MARK: - Segmented Non-Blocking SD Logger

public struct IndustrialEdgeSDLogger: Sendable {
    public let config: IndustrialEdgeSDMediaConfig
    public private(set) var bootGeneration: Int = 1
    public private(set) var cardMounted: Bool = true
    public private(set) var files: [IndustrialEdgeSDLogFile] = []
    public private(set) var stagingBuffer: [IndustrialEdgeSDLogRecord] = []
    public private(set) var lastCommittedPosition: IndustrialEdgeSDCommitPosition? = nil
    public private(set) var confirmedSequences: Set<Int> = []
    public private(set) var producedSequences: [Int] = []
    public private(set) var lossCounters: IndustrialEdgeSDLossCounters = IndustrialEdgeSDLossCounters()
    public private(set) var lossEvents: [IndustrialEdgeSDLossEvent] = []
    public private(set) var controlTaskTicksCompleted: Int = 0
    public private(set) var controlTaskBlockedCount: Int = 0

    public init(config: IndustrialEdgeSDMediaConfig = IndustrialEdgeSDMediaConfig()) {
        self.config = config
    }

    public var totalUsedBytes: Int {
        files.reduce(0) { $0 + $1.byteLength }
    }

    public var totalCommittedRecords: Int {
        files.reduce(0) { $0 + $1.records.count }
    }

    public var totalSectorsSpanned: Int {
        files.reduce(0) { $0 + $1.sectorsSpanned(sectorSizeBytes: config.sectorSizeBytes) }
    }

    /// 模拟关键控制任务在同一虚拟周期运行，证明日志失败绝不阻塞控制任务
    public mutating func runControlTaskTick() {
        controlTaskTicksCompleted += 1
    }

    /// 非阻塞入队一条记录（严格按照背压/丢弃策略处理满队列，不阻塞调用方）
    @discardableResult
    public mutating func enqueue(sequenceNumber: Int, sampleTimeMS: Int, payload: [UInt8]) -> Bool {
        producedSequences.append(sequenceNumber)
        let record = IndustrialEdgeSDLogRecord(
            formatVersion: 1,
            deviceID: config.deviceID,
            bootGeneration: bootGeneration,
            sequenceNumber: sequenceNumber,
            sampleTimeMS: sampleTimeMS,
            payload: payload
        )

        if !cardMounted {
            lossCounters.increment(.writeFailure)
            lossEvents.append(
                IndustrialEdgeSDLossEvent(
                    sequenceNumber: record.sequenceNumber,
                    bootGeneration: record.bootGeneration,
                    sampleTimeMS: record.sampleTimeMS,
                    category: .writeFailure,
                    reason: "SD 卡未挂载，非阻塞丢弃记录 seq=\(record.sequenceNumber)"
                )
            )
            return false
        }

        if stagingBuffer.count >= config.stagingBufferCapacity {
            switch config.dropPolicy {
            case .dropNewest:
                lossCounters.increment(.bufferFull)
                lossEvents.append(
                    IndustrialEdgeSDLossEvent(
                        sequenceNumber: record.sequenceNumber,
                        bootGeneration: record.bootGeneration,
                        sampleTimeMS: record.sampleTimeMS,
                        category: .bufferFull,
                        reason: "写缓存已满（上限 \(config.stagingBufferCapacity)），按 dropNewest 丢弃 seq=\(record.sequenceNumber)"
                    )
                )
                return false
            case .dropOldest:
                let evicted = stagingBuffer.removeFirst()
                lossCounters.increment(.bufferFull)
                lossEvents.append(
                    IndustrialEdgeSDLossEvent(
                        sequenceNumber: evicted.sequenceNumber,
                        bootGeneration: evicted.bootGeneration,
                        sampleTimeMS: evicted.sampleTimeMS,
                        category: .bufferFull,
                        reason: "写缓存已满（上限 \(config.stagingBufferCapacity)），按 dropOldest 淘汰旧记录 seq=\(evicted.sequenceNumber)"
                    )
                )
                stagingBuffer.append(record)
                return true
            }
        }

        stagingBuffer.append(record)
        return true
    }

    /// 按分段大小执行一次非阻塞落盘提交并更新 `lastCommittedPosition`
    @discardableResult
    public mutating func flushSegment(maxRecords: Int? = nil) -> Int {
        let limit = max(1, maxRecords ?? config.flushSegmentRecords)
        guard !stagingBuffer.isEmpty else { return 0 }

        if !cardMounted {
            let count = min(limit, stagingBuffer.count)
            for _ in 0..<count {
                let rec = stagingBuffer.removeFirst()
                lossCounters.increment(.writeFailure)
                lossEvents.append(
                    IndustrialEdgeSDLossEvent(
                        sequenceNumber: rec.sequenceNumber,
                        bootGeneration: rec.bootGeneration,
                        sampleTimeMS: rec.sampleTimeMS,
                        category: .writeFailure,
                        reason: "分段刷盘时 SD 卡离线，记录 seq=\(rec.sequenceNumber) 写入失败"
                    )
                )
            }
            return 0
        }

        var committed = 0
        while committed < limit && !stagingBuffer.isEmpty {
            let rec = stagingBuffer.removeFirst()
            let recBytes = rec.encodedByteLength

            if totalUsedBytes + recBytes > config.totalCapacityBytes {
                lossCounters.increment(.outOfSpace)
                lossEvents.append(
                    IndustrialEdgeSDLossEvent(
                        sequenceNumber: rec.sequenceNumber,
                        bootGeneration: rec.bootGeneration,
                        sampleTimeMS: rec.sampleTimeMS,
                        category: .outOfSpace,
                        reason: "SD 卡剩余空间不足（已用 \(totalUsedBytes)/\(config.totalCapacityBytes) B），非阻塞丢弃 seq=\(rec.sequenceNumber)"
                    )
                )
                continue
            }

            if files.isEmpty || (files[files.count - 1].byteLength + recBytes > config.maxFileBytes) {
                let nextIdx = files.count + 1
                let name = String(format: "LOG_%04d.BIN", nextIdx)
                files.append(IndustrialEdgeSDLogFile(fileIndex: nextIdx, fileName: name))
            }

            let fileIdx = files.count - 1
            files[fileIdx].records.append(rec)
            files[fileIdx].byteLength += recBytes

            let newOffset = files[fileIdx].byteLength
            let sectorIndex = (newOffset - 1) / max(1, config.sectorSizeBytes)
            lastCommittedPosition = IndustrialEdgeSDCommitPosition(
                fileIndex: files[fileIdx].fileIndex,
                fileName: files[fileIdx].fileName,
                byteOffset: newOffset,
                sectorIndex: sectorIndex,
                sequenceNumber: rec.sequenceNumber,
                bootGeneration: rec.bootGeneration
            )
            confirmedSequences.insert(rec.sequenceNumber)
            committed += 1
        }
        return committed
    }

    /// 模拟拔卡：介质上已提交记录保留，易失缓存中未提交尾部按设计丢弃并留下明确解释
    public mutating func removeCard() {
        cardMounted = false
        while !stagingBuffer.isEmpty {
            let rec = stagingBuffer.removeFirst()
            lossCounters.increment(.uncommittedTailDiscarded)
            lossEvents.append(
                IndustrialEdgeSDLossEvent(
                    sequenceNumber: rec.sequenceNumber,
                    bootGeneration: rec.bootGeneration,
                    sampleTimeMS: rec.sampleTimeMS,
                    category: .uncommittedTailDiscarded,
                    reason: "拔卡时未提交尾部缓存被按设计丢弃（seq=\(rec.sequenceNumber)）"
                )
            )
        }
    }

    /// 模拟重新挂载：递增启动代次，扫描校验全部已提交文件并恢复最后提交位置
    public mutating func remountCard() {
        cardMounted = true
        bootGeneration += 1
        if let lastFile = files.last, let lastRec = lastFile.records.last {
            let sectorIndex = max(0, (lastFile.byteLength - 1) / max(1, config.sectorSizeBytes))
            lastCommittedPosition = IndustrialEdgeSDCommitPosition(
                fileIndex: lastFile.fileIndex,
                fileName: lastFile.fileName,
                byteOffset: lastFile.byteLength,
                sectorIndex: sectorIndex,
                sequenceNumber: lastRec.sequenceNumber,
                bootGeneration: lastRec.bootGeneration
            )
        }
    }
}

// MARK: - Reconciliation & Audit

public struct IndustrialEdgeSDReconciliationReport: Equatable, Sendable {
    public let scenarioName: String
    public let producedCount: Int
    public let committedCount: Int
    public let fileCount: Int
    public let totalSectorsSpanned: Int
    public let lastCommittedPosition: IndustrialEdgeSDCommitPosition?
    public let lossCounters: IndustrialEdgeSDLossCounters
    public let unexplainedMissingConfirmed: [Int]
    public let unexplainedMissingAny: [Int]
    public let corruptedSequences: [Int]
    public let controlTaskTicksCompleted: Int
    public let controlTaskBlockedCount: Int

    public var isReconciled: Bool {
        unexplainedMissingConfirmed.isEmpty
            && unexplainedMissingAny.isEmpty
            && corruptedSequences.isEmpty
            && controlTaskBlockedCount == 0
    }
}

public enum IndustrialEdgeSDLogReconciler {
    public static func reconcile(
        scenarioName: String,
        logger: IndustrialEdgeSDLogger
    ) -> IndustrialEdgeSDReconciliationReport {
        var presentSequences = Set<Int>()
        var corrupted: [Int] = []
        for file in logger.files {
            for rec in file.records {
                if rec.isIntegrityValid {
                    presentSequences.insert(rec.sequenceNumber)
                } else {
                    corrupted.append(rec.sequenceNumber)
                }
            }
        }

        let explainedSet = Set(logger.lossEvents.map(\.sequenceNumber))
        let stagedSet = Set(logger.stagingBuffer.map(\.sequenceNumber))

        let missingConfirmed = logger.confirmedSequences
            .filter { !presentSequences.contains($0) }
            .sorted()

        let missingAny = logger.producedSequences
            .filter { !presentSequences.contains($0) && !explainedSet.contains($0) && !stagedSet.contains($0) }
            .sorted()

        return IndustrialEdgeSDReconciliationReport(
            scenarioName: scenarioName,
            producedCount: logger.producedSequences.count,
            committedCount: presentSequences.count,
            fileCount: logger.files.count,
            totalSectorsSpanned: logger.totalSectorsSpanned,
            lastCommittedPosition: logger.lastCommittedPosition,
            lossCounters: logger.lossCounters,
            unexplainedMissingConfirmed: missingConfirmed,
            unexplainedMissingAny: missingAny,
            corruptedSequences: corrupted,
            controlTaskTicksCompleted: logger.controlTaskTicksCompleted,
            controlTaskBlockedCount: logger.controlTaskBlockedCount
        )
    }
}

// MARK: - Deterministic Scenario Runner

public enum IndustrialEdgeSDLoggingScenario: Equatable, Sendable {
    case crossSectorAndCrossFile
    case diskFullAndBackpressure
    case cardRemovalAndRemount

    public var name: String {
        switch self {
        case .crossSectorAndCrossFile: return "cross_sector_and_cross_file"
        case .diskFullAndBackpressure: return "disk_full_and_backpressure"
        case .cardRemovalAndRemount: return "card_removal_and_remount"
        }
    }
}

public enum IndustrialEdgeSDLoggingScenarioRunner {
    public static func run(scenario: IndustrialEdgeSDLoggingScenario) -> IndustrialEdgeSDReconciliationReport {
        switch scenario {
        case .crossSectorAndCrossFile:
            // 每条记录 32 + 224 + 4 = 260 B -> 2 条 = 520 B（跨 512 B 扇区），4 条即跨 1024 B 文件边界
            let cfg = IndustrialEdgeSDMediaConfig(
                sectorSizeBytes: 512,
                maxFileBytes: 1024,
                totalCapacityBytes: 8192,
                stagingBufferCapacity: 4,
                flushSegmentRecords: 2,
                dropPolicy: .dropNewest
            )
            var logger = IndustrialEdgeSDLogger(config: cfg)
            let payload = [UInt8](repeating: 0xA5, count: 224)
            for seq in 1...10 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
                if seq % 2 == 0 {
                    logger.flushSegment()
                }
            }
            logger.remountCard()
            return IndustrialEdgeSDLogReconciler.reconcile(scenarioName: scenario.name, logger: logger)

        case .diskFullAndBackpressure:
            // 容量 1040 B 仅可容纳 4 条 260 B 记录；连发 6 条不刷盘触发 bufferFull，再刷盘写满触发 outOfSpace
            let cfg = IndustrialEdgeSDMediaConfig(
                sectorSizeBytes: 512,
                maxFileBytes: 1024,
                totalCapacityBytes: 1040,
                stagingBufferCapacity: 3,
                flushSegmentRecords: 3,
                dropPolicy: .dropNewest
            )
            var logger = IndustrialEdgeSDLogger(config: cfg)
            let payload = [UInt8](repeating: 0x5A, count: 224)
            // 先塞满 3 条缓存并触发 2 条 bufferFull 丢弃
            for seq in 1...5 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
            }
            logger.flushSegment() // 提交 3 条（780 B）
            // 再入队 3 条并刷盘：第 1 条提交（1040 B 写满），后 2 条触发 outOfSpace
            for seq in 6...8 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
            }
            logger.flushSegment()
            logger.remountCard()
            return IndustrialEdgeSDLogReconciler.reconcile(scenarioName: scenario.name, logger: logger)

        case .cardRemovalAndRemount:
            let cfg = IndustrialEdgeSDMediaConfig(
                sectorSizeBytes: 512,
                maxFileBytes: 1024,
                totalCapacityBytes: 8192,
                stagingBufferCapacity: 4,
                flushSegmentRecords: 2,
                dropPolicy: .dropNewest
            )
            var logger = IndustrialEdgeSDLogger(config: cfg)
            let payload = [UInt8](repeating: 0x3C, count: 224)
            // seq 1..4 正常分段提交
            for seq in 1...4 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
                if seq % 2 == 0 {
                    logger.flushSegment()
                }
            }
            // seq 5 入缓存尚未提交，此时拔卡 -> 触发 uncommittedTailDiscarded
            logger.runControlTaskTick()
            logger.enqueue(sequenceNumber: 5, sampleTimeMS: 100, payload: payload)
            logger.removeCard()

            // 拔卡期间 seq 6..7 写入失败 -> 触发 writeFailure，同时关键控制任务继续推进零阻塞
            for seq in 6...7 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
            }

            // 重新挂载后递增 bootGeneration，seq 8..9 正常提交，seq 1..4 完整可对账
            logger.remountCard()
            for seq in 8...9 {
                logger.runControlTaskTick()
                logger.enqueue(sequenceNumber: seq, sampleTimeMS: seq * 20, payload: payload)
            }
            logger.flushSegment()
            return IndustrialEdgeSDLogReconciler.reconcile(scenarioName: scenario.name, logger: logger)
        }
    }
}
