#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

// MARK: - v0.41.2 录制与离线回放（带格式版本的分块捕获包、尾部截断恢复、旧格式兼容与只读回放）

/// 捕获包格式版本：显式区分旧版 `trace.bin` (v1) 与新版分块捕获包 `.stm32cap` (v2)。
public enum CaptureBundleFormatVersion: Int, Codable, Equatable, Sendable {
    case legacyV1 = 1
    case chunkedV2 = 2

    public var title: String {
        switch self {
        case .legacyV1: return "旧格式 v1 (trace.bin)"
        case .chunkedV2: return "分块捕获包 v2 (.stm32cap)"
        }
    }
}

/// 捕获包时间单位定义。
public enum CaptureTimeUnit: String, CaseIterable, Codable, Equatable, Sendable {
    case nanoseconds = "ns"
    case microseconds = "us"
    case milliseconds = "ms"

    public var nanosecondsPerUnit: Int64 {
        switch self {
        case .nanoseconds: return 1
        case .microseconds: return 1_000
        case .milliseconds: return 1_000_000
        }
    }

    public var title: String {
        switch self {
        case .nanoseconds: return "纳秒 (ns)"
        case .microseconds: return "微秒 (µs)"
        case .milliseconds: return "毫秒 (ms)"
        }
    }
}

/// 通道信号类别。
public enum CaptureChannelKind: String, Codable, Equatable, Sendable {
    case digital
    case analog
    case bus
}

/// 捕获包通道表条目。
public struct CaptureChannelEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { sourceID }
    public let sourceID: Int
    public let name: String
    public let kind: CaptureChannelKind
    public let origin: String
    public let probeAttenuation: Double
    public let samplingOffsetNS: Int64
    public let resolutionNS: UInt64
    public let initialValue: Int32

    public init(
        sourceID: Int,
        name: String,
        kind: CaptureChannelKind,
        origin: String,
        probeAttenuation: Double = 1.0,
        samplingOffsetNS: Int64 = 0,
        resolutionNS: UInt64 = 1,
        initialValue: Int32 = Int32.min
    ) {
        self.sourceID = sourceID
        self.name = name
        self.kind = kind
        self.origin = origin
        self.probeAttenuation = probeAttenuation
        self.samplingOffsetNS = samplingOffsetNS
        self.resolutionNS = max(1, resolutionNS)
        self.initialValue = initialValue
    }

    public init(source: TraceSource, initialValue: Int32, probeAttenuation: Double = 1.0,
                samplingOffsetNS: Int64 = 0, resolutionNS: UInt64 = 1) {
        let k: CaptureChannelKind = source.isAnalog ? .analog : (source.isBus ? .bus : .digital)
        self.init(
            sourceID: source.id,
            name: source.name,
            kind: k,
            origin: source.origin.rawValue,
            probeAttenuation: probeAttenuation,
            samplingOffsetNS: samplingOffsetNS,
            resolutionNS: resolutionNS,
            initialValue: initialValue
        )
    }

    public var traceSource: TraceSource? {
        if let known = (TraceSource.pins + TraceSource.buses).first(where: { $0.id == sourceID }) {
            return known
        }
        if (128..<256).contains(sourceID),
           let gpio = TraceSource.pins.first(where: { $0.id == sourceID - 128 }),
           let pin = Pin(gpio.name) {
            return .analog(pin)
        }
        return nil
    }
}

/// 捕获包数据来源类别。
public enum CaptureDataOriginKind: String, Codable, Equatable, Sendable {
    case liveCapture = "live_capture"
    case syncTriggerCapture = "sync_trigger_capture"
    case legacyTraceBin = "legacy_trace_bin"

    public var title: String {
        switch self {
        case .liveCapture: return "实时仿真采集"
        case .syncTriggerCapture: return "多仪器同步触发采集"
        case .legacyTraceBin: return "旧格式 trace.bin 导入"
        }
    }
}

/// 捕获包数据来源元数据。
public struct CaptureDataOrigin: Codable, Equatable, Sendable {
    public let sourceKind: CaptureDataOriginKind
    public let boardName: String
    public let firmwareHash: String
    public let provenanceNote: String
    public let capturedAtISO8601: String

    public init(
        sourceKind: CaptureDataOriginKind = .liveCapture,
        boardName: String = "STM32F407VET6",
        firmwareHash: String = "",
        provenanceNote: String = "由 STM32F407 Studio 虚拟仪器捕获",
        capturedAtISO8601: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.sourceKind = sourceKind
        self.boardName = boardName
        self.firmwareHash = firmwareHash
        self.provenanceNote = provenanceNote
        self.capturedAtISO8601 = capturedAtISO8601
    }
}

/// 捕获包内缺口原因分类。
public enum CaptureGapReason: String, Codable, Equatable, Sendable {
    case bufferOverwrite = "buffer_overwrite"
    case samplingDrop = "sampling_drop"
    case tailTruncated = "tail_truncated"
    case corruptedChunk = "corrupted_chunk"

    public var title: String {
        switch self {
        case .bufferOverwrite: return "环形缓冲前段覆盖"
        case .samplingDrop: return "采集丢失区间"
        case .tailTruncated: return "录制文件尾部截断"
        case .corruptedChunk: return "分块校验损坏"
        }
    }
}

/// 捕获包内显式缺口记录（离线回放时绝不跨缺口补零或伪造数据）。
public struct CaptureGapRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let startNS: Int64
    public let endNS: Int64
    public let reason: CaptureGapReason
    public let overwrittenCount: Int64
    public let summary: String

    public init(
        id: String = UUID().uuidString,
        startNS: Int64,
        endNS: Int64,
        reason: CaptureGapReason,
        overwrittenCount: Int64 = 0,
        summary: String
    ) {
        self.id = id
        self.startNS = startNS
        self.endNS = max(startNS, endNS)
        self.reason = reason
        self.overwrittenCount = overwrittenCount
        self.summary = summary
    }
}

/// 分块索引条目（用于快速按时间跳转与独立校验）。
public struct CaptureChunkIndexEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UInt32 { chunkIndex }
    public let chunkIndex: UInt32
    public let fileOffset: UInt64
    public let byteLength: UInt32
    public let startNS: Int64
    public let endNS: Int64
    public let eventCount: UInt32
    public let crc32: UInt32

    public init(
        chunkIndex: UInt32,
        fileOffset: UInt64,
        byteLength: UInt32,
        startNS: Int64,
        endNS: Int64,
        eventCount: UInt32,
        crc32: UInt32
    ) {
        self.chunkIndex = chunkIndex
        self.fileOffset = fileOffset
        self.byteLength = byteLength
        self.startNS = startNS
        self.endNS = endNS
        self.eventCount = eventCount
        self.crc32 = crc32
    }
}

/// 捕获包完整性校验信息。
public struct CaptureChecksumInfo: Codable, Equatable, Sendable {
    public let algorithm: String
    public let headerCRC32: UInt32
    public let footerCRC32: UInt32?
    /// 按事件二进制流（16B/条）计算的 SHA-256 十六进制摘要。
    public let eventDigestSHA256: String
    public let verifiedChunkCount: Int
    public let totalChunkCount: Int
    public let digestVerified: Bool

    public init(
        algorithm: String = "CRC32+SHA256",
        headerCRC32: UInt32,
        footerCRC32: UInt32?,
        eventDigestSHA256: String,
        verifiedChunkCount: Int,
        totalChunkCount: Int,
        digestVerified: Bool
    ) {
        self.algorithm = algorithm
        self.headerCRC32 = headerCRC32
        self.footerCRC32 = footerCRC32
        self.eventDigestSHA256 = eventDigestSHA256
        self.verifiedChunkCount = verifiedChunkCount
        self.totalChunkCount = totalChunkCount
        self.digestVerified = digestVerified
    }
}

/// 原始事件摘要，用于关闭 Renode 后重开录制时逐项核对完整性。
public struct CaptureEventSummary: Equatable, Sendable {
    public let formatVersion: CaptureBundleFormatVersion
    public let totalEvents: Int
    public let startNS: Int64
    public let endNS: Int64
    public let triggerNS: Int64?
    public let chunkCount: Int
    public let eventDigestSHA256: String
    public let isTruncated: Bool
}

/// 显式区分「离线波形回放」与「固件重新执行」，防止误判。
public enum ReplayExecutionMode: String, Codable, Equatable, Sendable {
    case offlineWaveformReplay = "offline_waveform_replay"
    case liveFirmwareExecution = "live_firmware_execution"

    public var executesFirmware: Bool {
        self == .liveFirmwareExecution
    }

    public var title: String {
        switch self {
        case .offlineWaveformReplay: return "离线波形回放（只读 · 不执行固件）"
        case .liveFirmwareExecution: return "实时固件执行（Renode 仿真）"
        }
    }
}

/// 捕获包二进制头部 JSON 载荷（写入文件起始位置）。
private struct CaptureBundleHeaderPayload: Codable {
    let formatVersion: Int
    let timeUnit: CaptureTimeUnit
    let channels: [CaptureChannelEntry]
    let origin: CaptureDataOrigin
    let startNS: Int64
    let endNS: Int64
    let triggerNS: Int64?
    let overwritten: Int64
    let availableFromNS: Int64
    let gaps: [CaptureGapRecord]
    let syncCapture: SyncTriggerFrozenCapture?
}

/// 捕获包二进制尾部索引 JSON 载荷（全部块写完后落盘）。
private struct CaptureBundleFooterPayload: Codable {
    let totalChunks: Int
    let totalEvents: Int
    let eventDigestSHA256: String
    let chunks: [CaptureChunkIndexEntry]
    let finalEndNS: Int64
}

/// 已载入内存的只读捕获包对象（兼容 v2 分块包与旧版 v1 `trace.bin`）。
public struct LoadedCaptureBundle: Sendable {
    public let fileURL: URL?
    public let formatVersion: CaptureBundleFormatVersion
    public let timeUnit: CaptureTimeUnit
    public let channels: [CaptureChannelEntry]
    public let origin: CaptureDataOrigin
    public let chunkIndex: [CaptureChunkIndexEntry]
    public let gaps: [CaptureGapRecord]
    public let checksum: CaptureChecksumInfo
    public let frame: TraceFrame
    public let syncCapture: SyncTriggerFrozenCapture?
    public let isTruncated: Bool
    public let truncatedTailBytes: Int
    public let warningMessage: String?
    public let isReadOnly: Bool = true

    public var sources: [TraceSource] {
        channels.compactMap(\.traceSource)
    }

    public var eventSummary: CaptureEventSummary {
        CaptureEventSummary(
            formatVersion: formatVersion,
            totalEvents: frame.events.count,
            startNS: frame.start,
            endNS: frame.end,
            triggerNS: frame.trigger,
            chunkCount: chunkIndex.count,
            eventDigestSHA256: checksum.eventDigestSHA256,
            isTruncated: isTruncated
        )
    }
}

// MARK: - 捕获包分块原子写入器

public enum CaptureBundleWriter {
    static let fileMagic = Data("STM32CB2".utf8)   // 8 B
    static let chunkMagic = Data("CHKA".utf8)      // 4 B
    static let footerMagic = Data("END2".utf8)     // 4 B
    static let trailerMagic = Data("2DNE".utf8)    // 4 B
    public static let defaultEventsPerChunk = 4_096

    /// 计算事件数组的确定性 SHA-256 摘要（按 16 字节小端 `time/source/value` 序列化）。
    public static func eventDigestSHA256(events: [TraceEvent]) -> String {
        var hasher = SHA256()
        var block = Data(capacity: 16 * min(events.count, 1024))
        for ev in events {
            appendPackedEvent(ev, to: &block)
            if block.count >= 16 * 1024 {
                hasher.update(data: block)
                block.removeAll(keepingCapacity: true)
            }
        }
        if !block.isEmpty {
            hasher.update(data: block)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 分块写入隐藏临时文件，完成全部块校验与尾部索引后再原子提交到目标路径。
    @discardableResult
    public static func write(
        frame: TraceFrame,
        sources: [TraceSource],
        origin: CaptureDataOrigin = CaptureDataOrigin(),
        timeUnit: CaptureTimeUnit = .nanoseconds,
        eventsPerChunk: Int = defaultEventsPerChunk,
        probeAttenuations: [Int: Double] = [:],
        syncCapture: SyncTriggerFrozenCapture? = nil,
        extraGaps: [CaptureGapRecord] = [],
        to url: URL
    ) throws -> LoadedCaptureBundle {
        let chunkLimit = max(1, eventsPerChunk)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempURL = dir.appendingPathComponent(".capture-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil) else {
            throw LabFailure("无法创建临时捕获包文件。")
        }

        // 构造通道表
        let channelEntries: [CaptureChannelEntry] = sources.map { src in
            let initVal = (src.id >= 0 && src.id < frame.initial.count) ? frame.initial[src.id] : Int32.min
            let atten = probeAttenuations[src.id] ?? 1.0
            let offset = syncCapture?.channelOffsets[src.name] ?? 0
            return CaptureChannelEntry(
                source: src,
                initialValue: initVal,
                probeAttenuation: atten,
                samplingOffsetNS: offset,
                resolutionNS: 1
            )
        }

        // 自动补充环形缓冲前段覆盖缺口
        var allGaps = extraGaps
        if frame.overwritten > 0 && frame.availableFrom > frame.start {
            allGaps.insert(CaptureGapRecord(
                id: "overwrite-head",
                startNS: frame.start,
                endNS: frame.availableFrom,
                reason: .bufferOverwrite,
                overwrittenCount: frame.overwritten,
                summary: "环形缓冲前段覆盖 \(frame.overwritten) 条事件（可用起点 \(frame.availableFrom) ns）"
            ), at: 0)
        }

        let headerPayload = CaptureBundleHeaderPayload(
            formatVersion: CaptureBundleFormatVersion.chunkedV2.rawValue,
            timeUnit: timeUnit,
            channels: channelEntries,
            origin: origin,
            startNS: frame.start,
            endNS: frame.end,
            triggerNS: frame.trigger,
            overwritten: frame.overwritten,
            availableFromNS: frame.availableFrom,
            gaps: allGaps,
            syncCapture: syncCapture
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let headerJSON = try encoder.encode(headerPayload)
        let headerCRC = SerialBytes.crc32(headerJSON)

        let handle = try FileHandle(forWritingTo: tempURL)
        var chunkEntries: [CaptureChunkIndexEntry] = []
        var globalHasher = SHA256()
        var currentOffset: UInt64 = 0

        do {
            // 1. 写入文件头
            var prefix = Data()
            prefix.append(fileMagic)
            appendLE(UInt32(CaptureBundleFormatVersion.chunkedV2.rawValue), to: &prefix)
            appendLE(UInt32(headerJSON.count), to: &prefix)
            appendLE(headerCRC, to: &prefix)
            prefix.append(headerJSON)
            try handle.write(contentsOf: prefix)
            currentOffset += UInt64(prefix.count)

            // 2. 按块流式写入事件（即使 0 事件也允许 0 块）
            let events = frame.events
            var idx = 0
            var chunkIndex: UInt32 = 0
            while idx < events.count {
                let endIdx = min(events.count, idx + chunkLimit)
                let slice = events[idx..<endIdx]
                var payload = Data(capacity: slice.count * 16)
                for ev in slice {
                    appendPackedEvent(ev, to: &payload)
                }
                let crc = SerialBytes.crc32(payload)
                globalHasher.update(data: payload)

                let chunkStartNS = slice.first?.time ?? frame.start
                let chunkEndNS = slice.last?.time ?? frame.end

                var chunkFrame = Data(capacity: 32 + payload.count)
                chunkFrame.append(chunkMagic)
                appendLE(chunkIndex, to: &chunkFrame)
                appendLE(chunkStartNS, to: &chunkFrame)
                appendLE(chunkEndNS, to: &chunkFrame)
                appendLE(UInt32(slice.count), to: &chunkFrame)
                appendLE(crc, to: &chunkFrame)
                chunkFrame.append(payload)

                try handle.write(contentsOf: chunkFrame)
                chunkEntries.append(CaptureChunkIndexEntry(
                    chunkIndex: chunkIndex,
                    fileOffset: currentOffset,
                    byteLength: UInt32(chunkFrame.count),
                    startNS: chunkStartNS,
                    endNS: chunkEndNS,
                    eventCount: UInt32(slice.count),
                    crc32: crc
                ))
                currentOffset += UInt64(chunkFrame.count)
                idx = endIdx
                chunkIndex &+= 1
            }

            // 3. 写入尾部索引与整包校验尾
            let digestHex = globalHasher.finalize().map { String(format: "%02x", $0) }.joined()
            let footerPayload = CaptureBundleFooterPayload(
                totalChunks: chunkEntries.count,
                totalEvents: events.count,
                eventDigestSHA256: digestHex,
                chunks: chunkEntries,
                finalEndNS: frame.end
            )
            let footerJSON = try encoder.encode(footerPayload)
            let footerCRC = SerialBytes.crc32(footerJSON)

            var footerBlock = Data(capacity: 20 + footerJSON.count)
            footerBlock.append(footerMagic)
            appendLE(UInt32(footerJSON.count), to: &footerBlock)
            appendLE(footerCRC, to: &footerBlock)
            footerBlock.append(footerJSON)
            appendLE(UInt32(footerJSON.count), to: &footerBlock)
            footerBlock.append(trailerMagic)
            try handle.write(contentsOf: footerBlock)
            try handle.synchronize()
            try handle.close()

            // 4. 原子提交到目标路径
            let fm = FileManager.default
            if fm.fileExists(atPath: url.path) {
                try fm.replaceStagedItem(at: url, with: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: url)
            }

            return LoadedCaptureBundle(
                fileURL: url,
                formatVersion: .chunkedV2,
                timeUnit: timeUnit,
                channels: channelEntries,
                origin: origin,
                chunkIndex: chunkEntries,
                gaps: allGaps,
                checksum: CaptureChecksumInfo(
                    headerCRC32: headerCRC,
                    footerCRC32: footerCRC,
                    eventDigestSHA256: digestHex,
                    verifiedChunkCount: chunkEntries.count,
                    totalChunkCount: chunkEntries.count,
                    digestVerified: true
                ),
                frame: frame,
                syncCapture: syncCapture,
                isTruncated: false,
                truncatedTailBytes: 0,
                warningMessage: nil
            )
        } catch {
            try? handle.close()
            throw error
        }
    }

    /// 写入旧格式 v1 `trace.bin`（供旧格式兼容测试与互操作使用），同样经临时文件原子落盘。
    public static func writeLegacyTraceBin(frame: TraceFrame, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tempURL = dir.appendingPathComponent(".legacy-trace-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var data = Data(capacity: 56 + 264 * 4 + frame.events.count * 16)
        appendLE(Int32(1), to: &data)
        appendLE(frame.state.rawValue, to: &data)
        appendLE(frame.start, to: &data)
        appendLE(frame.end, to: &data)
        appendLE(frame.trigger ?? -1, to: &data)
        appendLE(frame.overwritten, to: &data)
        appendLE(frame.availableFrom, to: &data)
        appendLE(Int32(frame.omitted), to: &data)
        appendLE(Int32(frame.events.count), to: &data)
        for i in 0..<264 {
            let val: Int32 = i < frame.initial.count ? frame.initial[i] : Int32.min
            appendLE(val, to: &data)
        }
        for ev in frame.events {
            appendPackedEvent(ev, to: &data)
        }
        try data.write(to: tempURL, options: .atomic)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.replaceStagedItem(at: url, with: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
    }

    private static func appendPackedEvent(_ ev: TraceEvent, to data: inout Data) {
        appendLE(ev.time, to: &data)
        appendLE(Int32(ev.source), to: &data)
        appendLE(ev.value, to: &data)
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

// MARK: - 捕获包读取器（支持 v2 完整/尾部截断恢复 + 旧格式 v1 `trace.bin` 兼容）

public enum CaptureBundleReader {
    /// 打开捕获包或旧版 `trace.bin`（完全离线、只读、不启动 Renode、不执行固件）。
    public static func open(url: URL) throws -> LoadedCaptureBundle {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count >= 4 else {
            throw LabFailure("录制文件为空或长度不足，无法识别格式。")
        }

        // 1. 优先识别新版 v2 分块捕获包（魔数 "STM32CB2"）
        if data.count >= 20 && data.prefix(8) == CaptureBundleWriter.fileMagic {
            return try parseV2(data: data, url: url)
        }

        // 2. 兼容读取旧版 v1 `trace.bin`（首 4 字节小端 Int32 == 1）
        let versionWord: Int32 = readLE(data, offset: 0)
        if versionWord == 1 {
            return try parseLegacyV1(url: url)
        }

        throw LabFailure("不支持的录制文件格式（既非 v2 分块捕获包，也非旧版 v1 trace.bin）。")
    }

    private static func parseLegacyV1(url: URL) throws -> LoadedCaptureBundle {
        let legacy = try TraceRecording(url: url)
        let frame = legacy.frame
        let digest = CaptureBundleWriter.eventDigestSHA256(events: frame.events)

        // 从初始值与出现过的事件推断活跃通道表
        var activeIDs = Set<Int>()
        for i in 0..<min(262, frame.initial.count) where frame.initial[i] != Int32.min {
            activeIDs.insert(i)
        }
        for ev in frame.events {
            activeIDs.insert(ev.source)
        }
        let channels: [CaptureChannelEntry] = activeIDs.sorted().compactMap { id in
            let candidate: TraceSource?
            if let known = (TraceSource.pins + TraceSource.buses).first(where: { $0.id == id }) {
                candidate = known
            } else if (128..<256).contains(id),
                      let gpio = TraceSource.pins.first(where: { $0.id == id - 128 }),
                      let pin = Pin(gpio.name) {
                candidate = .analog(pin)
            } else {
                candidate = nil
            }
            guard let src = candidate else { return nil }
            let initVal = id < frame.initial.count ? frame.initial[id] : Int32.min
            return CaptureChannelEntry(source: src, initialValue: initVal)
        }

        var gaps: [CaptureGapRecord] = []
        if frame.overwritten > 0 && frame.availableFrom > frame.start {
            gaps.append(CaptureGapRecord(
                id: "legacy-overwrite",
                startNS: frame.start,
                endNS: frame.availableFrom,
                reason: .bufferOverwrite,
                overwrittenCount: frame.overwritten,
                summary: "旧格式录制前段覆盖 \(frame.overwritten) 条事件"
            ))
        }

        let singleChunk = CaptureChunkIndexEntry(
            chunkIndex: 0,
            fileOffset: 56 + 264 * 4,
            byteLength: UInt32(frame.events.count * 16),
            startNS: frame.events.first?.time ?? frame.start,
            endNS: frame.events.last?.time ?? frame.end,
            eventCount: UInt32(frame.events.count),
            crc32: 0
        )

        return LoadedCaptureBundle(
            fileURL: url,
            formatVersion: .legacyV1,
            timeUnit: .nanoseconds,
            channels: channels,
            origin: CaptureDataOrigin(
                sourceKind: .legacyTraceBin,
                boardName: "STM32F407VET6",
                firmwareHash: "",
                provenanceNote: "从旧版 v1 trace.bin 只读载入（保留旧格式兼容）"
            ),
            chunkIndex: frame.events.isEmpty ? [] : [singleChunk],
            gaps: gaps,
            checksum: CaptureChecksumInfo(
                algorithm: "SHA256(legacy-v1)",
                headerCRC32: 0,
                footerCRC32: nil,
                eventDigestSHA256: digest,
                verifiedChunkCount: frame.events.isEmpty ? 0 : 1,
                totalChunkCount: frame.events.isEmpty ? 0 : 1,
                digestVerified: true
            ),
            frame: frame,
            syncCapture: nil,
            isTruncated: false,
            truncatedTailBytes: 0,
            warningMessage: nil
        )
    }

    private static func parseV2(data: Data, url: URL) throws -> LoadedCaptureBundle {
        let formatVer: UInt32 = readLE(data, offset: 8)
        guard formatVer == UInt32(CaptureBundleFormatVersion.chunkedV2.rawValue) else {
            throw LabFailure("不支持的捕获包格式版本：v\(formatVer)。")
        }
        let headerLen = Int(readLE(data, offset: 12) as UInt32)
        let expectedHeaderCRC: UInt32 = readLE(data, offset: 16)
        guard headerLen > 0, 20 + headerLen <= data.count else {
            throw LabFailure("捕获包头部长度越界或已截断，无法恢复。")
        }
        let headerBytes = data.subdata(in: 20..<(20 + headerLen))
        let actualHeaderCRC = SerialBytes.crc32(headerBytes)
        guard actualHeaderCRC == expectedHeaderCRC else {
            throw LabFailure("捕获包头部 CRC-32 校验失败，文件头已损坏。")
        }
        let header = try JSONDecoder().decode(CaptureBundleHeaderPayload.self, from: headerBytes)

        // 按前向自描述分块扫描，仅恢复完整且 CRC-32 通过的块
        var cursor = 20 + headerLen
        var recoveredChunks: [CaptureChunkIndexEntry] = []
        var recoveredEvents: [TraceEvent] = []
        var globalHasher = SHA256()
        var isTruncated = false
        var truncatedTailBytes = 0
        var truncationDetail: String?
        var footerPayload: CaptureBundleFooterPayload?
        var footerCRC: UInt32?

        while cursor < data.count {
            let remaining = data.count - cursor
            guard remaining >= 4 else {
                isTruncated = true
                truncatedTailBytes = remaining
                truncationDetail = "文件尾部剩余 \(remaining) 字节不足块头长度"
                break
            }
            let magic = data.subdata(in: cursor..<(cursor + 4))
            if magic == CaptureBundleWriter.chunkMagic {
                guard remaining >= 32 else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "第 \(recoveredChunks.count) 块头部不完整（仅余 \(remaining) 字节）"
                    break
                }
                let chunkIndex: UInt32 = readLE(data, offset: cursor + 4)
                let chunkStartNS: Int64 = readLE(data, offset: cursor + 8)
                let chunkEndNS: Int64 = readLE(data, offset: cursor + 16)
                let eventCount: UInt32 = readLE(data, offset: cursor + 24)
                let expectedCRC: UInt32 = readLE(data, offset: cursor + 28)
                let payloadByteCount = Int(eventCount) * 16
                let totalChunkBytes = 32 + payloadByteCount

                guard chunkIndex == UInt32(recoveredChunks.count) else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "块序号不连续（期望 #\(recoveredChunks.count)，实得 #\(chunkIndex)）"
                    break
                }
                guard payloadByteCount >= 0, cursor + totalChunkBytes <= data.count else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "第 \(chunkIndex) 块数据截断（需要 \(totalChunkBytes) 字节，实际仅余 \(remaining) 字节）"
                    break
                }

                let payloadStart = cursor + 32
                let payload = data.subdata(in: payloadStart..<(payloadStart + payloadByteCount))
                let actualCRC = SerialBytes.crc32(payload)
                guard actualCRC == expectedCRC else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "第 \(chunkIndex) 块 CRC-32 校验失败（尾部损坏或未写完）"
                    break
                }

                globalHasher.update(data: payload)
                recoveredEvents.reserveCapacity(recoveredEvents.count + Int(eventCount))
                for i in 0..<Int(eventCount) {
                    let off = i * 16
                    let t: Int64 = readLE(payload, offset: off)
                    let s: Int32 = readLE(payload, offset: off + 8)
                    let v: Int32 = readLE(payload, offset: off + 12)
                    recoveredEvents.append(TraceEvent(time: t, source: Int(s), value: v))
                }

                recoveredChunks.append(CaptureChunkIndexEntry(
                    chunkIndex: chunkIndex,
                    fileOffset: UInt64(cursor),
                    byteLength: UInt32(totalChunkBytes),
                    startNS: chunkStartNS,
                    endNS: chunkEndNS,
                    eventCount: eventCount,
                    crc32: actualCRC
                ))
                cursor += totalChunkBytes
            } else if magic == CaptureBundleWriter.footerMagic {
                guard remaining >= 20 else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "尾部索引块被截断（仅余 \(remaining) 字节）"
                    break
                }
                let footerLen = Int(readLE(data, offset: cursor + 4) as UInt32)
                let expectedFooterCRC: UInt32 = readLE(data, offset: cursor + 8)
                let totalFooterBytes = 12 + footerLen + 8
                guard footerLen > 0, cursor + totalFooterBytes <= data.count else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "尾部索引 JSON 截断（需要 \(totalFooterBytes) 字节，实际仅余 \(remaining) 字节）"
                    break
                }
                let fBytes = data.subdata(in: (cursor + 12)..<(cursor + 12 + footerLen))
                let actualFooterCRC = SerialBytes.crc32(fBytes)
                let trailingLen = Int(readLE(data, offset: cursor + 12 + footerLen) as UInt32)
                let trailingMagic = data.subdata(in: (cursor + 16 + footerLen)..<(cursor + 20 + footerLen))
                guard actualFooterCRC == expectedFooterCRC,
                      trailingLen == footerLen,
                      trailingMagic == CaptureBundleWriter.trailerMagic,
                      let decodedFooter = try? JSONDecoder().decode(CaptureBundleFooterPayload.self, from: fBytes) else {
                    isTruncated = true
                    truncatedTailBytes = remaining
                    truncationDetail = "尾部索引校验失败，已降级为仅回放完整分块"
                    break
                }
                footerPayload = decodedFooter
                footerCRC = actualFooterCRC
                cursor += totalFooterBytes
                if cursor < data.count {
                    isTruncated = true
                    truncatedTailBytes = data.count - cursor
                    truncationDetail = "尾部索引后存在 \(truncatedTailBytes) 字节多余残留"
                }
                break
            } else {
                isTruncated = true
                truncatedTailBytes = remaining
                truncationDetail = "在偏移 \(cursor) 处遇到未知尾部字节，已丢弃后续残段"
                break
            }
        }

        // 若未读取到有效尾部索引（例如恰好在某完整块边界被截断），同样标记尾部截断
        if footerPayload == nil && !isTruncated {
            isTruncated = true
            truncatedTailBytes = 0
            truncationDetail = "缺少尾部索引与整包校验尾"
        }

        let computedDigest = globalHasher.finalize().map { String(format: "%02x", $0) }.joined()
        let digestVerified: Bool
        if let f = footerPayload, !isTruncated {
            digestVerified = (f.eventDigestSHA256 == computedDigest && f.totalEvents == recoveredEvents.count && f.totalChunks == recoveredChunks.count)
            if !digestVerified {
                isTruncated = true
                truncationDetail = "整包事件 SHA-256 摘要或计数与尾部索引不一致"
            }
        } else {
            digestVerified = false
        }

        // 重建 264 通道初值表
        var initial = Array(repeating: Int32.min, count: 264)
        for ch in header.channels where ch.sourceID >= 0 && ch.sourceID < initial.count {
            initial[ch.sourceID] = ch.initialValue
        }

        // 截断时仅暴露完整块覆盖的结束时间，并追加 `.tailTruncated` 缺口与明确告警
        let effectiveEndNS: Int64
        var gaps = header.gaps
        let warning: String?
        if isTruncated {
            let lastRecoveredTime = recoveredChunks.last?.endNS ?? header.startNS
            effectiveEndNS = max(header.startNS, min(header.endNS, lastRecoveredTime))
            if header.endNS > effectiveEndNS {
                gaps.append(CaptureGapRecord(
                    id: "tail-truncated",
                    startNS: effectiveEndNS,
                    endNS: header.endNS,
                    reason: .tailTruncated,
                    overwrittenCount: 0,
                    summary: "尾部截断丢失 [\(effectiveEndNS) ns, \(header.endNS) ns] 区间，仅可回放前 \(recoveredChunks.count) 个完整块"
                ))
            }
            let detailText = truncationDetail ?? "文件尾部不完整"
            warning = "检测到录制文件尾部截断（\(detailText)），已仅恢复前 \(recoveredChunks.count) 个完整块（共 \(recoveredEvents.count) 条事件）供只读回放。"
        } else {
            effectiveEndNS = footerPayload?.finalEndNS ?? header.endNS
            warning = nil
        }

        let frame = TraceFrame(
            state: .complete,
            start: header.startNS,
            end: max(header.startNS + 1, effectiveEndNS),
            trigger: header.triggerNS.flatMap { $0 <= effectiveEndNS ? $0 : nil },
            overwritten: header.overwritten,
            availableFrom: header.availableFromNS,
            omitted: 0,
            initial: initial,
            events: recoveredEvents
        )

        return LoadedCaptureBundle(
            fileURL: url,
            formatVersion: .chunkedV2,
            timeUnit: header.timeUnit,
            channels: header.channels,
            origin: header.origin,
            chunkIndex: recoveredChunks,
            gaps: gaps,
            checksum: CaptureChecksumInfo(
                headerCRC32: actualHeaderCRC,
                footerCRC32: footerCRC,
                eventDigestSHA256: computedDigest,
                verifiedChunkCount: recoveredChunks.count,
                totalChunkCount: footerPayload?.totalChunks ?? recoveredChunks.count,
                digestVerified: digestVerified
            ),
            frame: frame,
            syncCapture: header.syncCapture,
            isTruncated: isTruncated,
            truncatedTailBytes: truncatedTailBytes,
            warningMessage: warning
        )
    }

    private static func readLE<T: FixedWidthInteger>(_ data: Data, offset: Int) -> T {
        data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}

// MARK: - 离线只读回放会话（不执行固件、支持跳转、倍速与只读分析）

/// 录制重开对照报告（核对原始事件摘要、测量值与解码条目一致性）。
public struct ReplayComparisonReport: Equatable, Sendable {
    public let eventCountMatched: Bool
    public let digestMatched: Bool
    public let measurementsMatched: Bool
    public let decodedEntriesMatched: Bool
    public let summary: String

    public var allMatched: Bool {
        eventCountMatched && digestMatched && measurementsMatched && decodedEntriesMatched
    }
}

/// 离线波形回放会话：
/// - 显式标示 `executionMode == .offlineWaveformReplay`（`executesFirmware == false`），与固件重新执行严格区分；
/// - 完全脱离 Renode 运行，严禁修改底层捕获包；
/// - 支持时间跳转、触发点跳转、分块跳转、倍速回放与只读示波器测量/协议解码。
public final class OfflineReplaySession: @unchecked Sendable {
    public static let presetRates: [Double] = [0.25, 0.5, 1.0, 2.0, 5.0, 10.0]

    public let bundle: LoadedCaptureBundle
    public let executionMode: ReplayExecutionMode = .offlineWaveformReplay
    public var executesFirmware: Bool { executionMode.executesFirmware }
    public let requiresRenode: Bool = false

    public private(set) var playheadNS: Int64
    public private(set) var playbackRate: Double = 1.0
    public private(set) var isPlaying: Bool = false

    public init(bundle: LoadedCaptureBundle) {
        self.bundle = bundle
        self.playheadNS = bundle.frame.trigger ?? bundle.frame.start
    }

    public convenience init(url: URL) throws {
        try self.init(bundle: CaptureBundleReader.open(url: url))
    }

    public var durationNS: Int64 {
        max(0, bundle.frame.end - bundle.frame.start)
    }

    public var progress: Double {
        guard durationNS > 0 else { return 0 }
        return min(1.0, max(0.0, Double(playheadNS - bundle.frame.start) / Double(durationNS)))
    }

    public var modeBanner: String {
        let base = "\(executionMode.title) · \(bundle.formatVersion.title)"
        if let warning = bundle.warningMessage {
            return "\(base) · 警告：\(warning)"
        }
        return base
    }

    /// 精确跳转到指定虚拟时间戳（自动钳位在完整可回放时间窗内）。
    @discardableResult
    public func seek(toTimeNS targetNS: Int64) -> Int64 {
        playheadNS = min(bundle.frame.end, max(bundle.frame.start, targetNS))
        return playheadNS
    }

    /// 跳转到触发点（若无触发点则回到起始时刻）。
    @discardableResult
    public func jumpToTrigger() -> Int64 {
        seek(toTimeNS: bundle.frame.trigger ?? bundle.frame.start)
    }

    /// 跳转到指定分块的起始时间戳。
    @discardableResult
    public func jumpToChunk(_ chunkIndex: Int) -> Int64? {
        guard bundle.chunkIndex.indices.contains(chunkIndex) else { return nil }
        return seek(toTimeNS: bundle.chunkIndex[chunkIndex].startNS)
    }

    /// 跳转到解码条目的原始时间起点。
    @discardableResult
    public func jumpToAnnotation(_ annotation: TraceAnnotation) -> Int64 {
        seek(toTimeNS: annotation.time)
    }

    /// 设置倍速（钳位至 0.1x – 100.0x）。
    public func setPlaybackRate(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        playbackRate = min(100.0, max(0.1, rate))
    }

    public func setPlaying(_ playing: Bool) {
        isPlaying = playing
    }

    /// 按挂钟步长与当前倍速推进离线回放游标（仅推进只读时间游标，绝不执行任何固件指令）。
    @discardableResult
    public func stepPlayback(realDeltaMS: Double) -> Int64 {
        guard realDeltaMS > 0 else { return playheadNS }
        let deltaNS = Int64((realDeltaMS * 1_000_000.0 * playbackRate).rounded())
        let next = min(bundle.frame.end, playheadNS.addingReportingOverflow(deltaNS).partialValue)
        playheadNS = max(bundle.frame.start, next)
        if playheadNS >= bundle.frame.end {
            isPlaying = false
        }
        return playheadNS
    }

    /// 返回当前回放游标时刻及之前可见的原始事件列表（只读）。
    public func visibleEventsUpToPlayhead() -> [TraceEvent] {
        bundle.frame.events.filter { $0.time <= playheadNS }
    }

    /// 只读示波器测量（复用 `TraceFrame.measureScope`，绝不修改原始捕获）。
    public func measureScope(
        for source: TraceSource,
        window: ClosedRange<Int64>? = nil,
        probeAttenuation: Double? = nil
    ) -> ScopeMeasurement {
        let atten = probeAttenuation ?? bundle.channels.first(where: { $0.sourceID == source.id })?.probeAttenuation ?? 1.0
        return bundle.frame.measureScope(source, window: window, probeAttenuation: atten)
    }

    /// 只读协议解码（UART）。
    public func decodeUART(
        source: TraceSource,
        baud: Int = 115_200,
        bits: Int = 8,
        parity: TraceParity = .none,
        stops: Int = 1
    ) -> [TraceAnnotation] {
        TraceDecoder.uart(bundle.frame.series(source), baud: baud, bits: bits, parity: parity, stops: stops)
    }

    /// 只读协议解码（CAN 线级）。
    public func decodeCAN(source: TraceSource, bitrate: Int = 500_000) -> [DecodedCANFrame] {
        TraceDecoder.canFromLine(bundle.frame.series(source), bitrate: bitrate)
    }

    /// 只读协议解码（Modbus RTU 线级）。
    public func decodeModbusRTU(
        source: TraceSource,
        baud: Int = 9_600,
        parity: TraceParity = .none,
        stops: Int = 1
    ) -> [DecodedModbusRTUFrame] {
        TraceDecoder.modbusRTUFromUART(bundle.frame.series(source), baud: baud, bits: 8, parity: parity, stops: stops)
    }

    /// 只读协议解码（I²S 线级）。
    public func decodeI2S(
        bck: TraceSource,
        ws: TraceSource,
        sd: TraceSource,
        config: I2SDecodeConfig = I2SDecodeConfig()
    ) -> [DecodedI2SSample] {
        TraceDecoder.i2sFromLine(bundle.frame, bck: bck, ws: ws, sd: sd, config: config)
    }

    /// 核对当前离线回放与参考帧/测量/解码结果是否完全一致。
    public static func compare(
        originalFrame: TraceFrame,
        reopened: OfflineReplaySession,
        scopeSources: [TraceSource],
        originalDecodedTexts: [String],
        reopenedDecodedTexts: [String]
    ) -> ReplayComparisonReport {
        let origDigest = CaptureBundleWriter.eventDigestSHA256(events: originalFrame.events)
        let reopenedDigest = reopened.bundle.checksum.eventDigestSHA256
        let countOk = originalFrame.events.count == reopened.bundle.frame.events.count
        let digestOk = origDigest == reopenedDigest

        var measOk = true
        for src in scopeSources {
            let m1 = originalFrame.measureScope(src)
            let m2 = reopened.measureScope(for: src)
            if m1 != m2 {
                measOk = false
                break
            }
        }
        let decodeOk = originalDecodedTexts == reopenedDecodedTexts
        let summary = "事件数=\(countOk ? "一致" : "不一致") · SHA256=\(digestOk ? "一致" : "不一致") · 测量值=\(measOk ? "一致" : "不一致") · 解码条目=\(decodeOk ? "一致" : "不一致")"
        return ReplayComparisonReport(
            eventCountMatched: countOk,
            digestMatched: digestOk,
            measurementsMatched: measOk,
            decodedEntriesMatched: decodeOk,
            summary: summary
        )
    }
}
