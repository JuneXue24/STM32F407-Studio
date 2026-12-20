import Foundation

public struct DMAFlowEvent: Identifiable, Equatable, Sendable {
    public let id: Int
    public let time: Int64
    public let stream: DMAStream
    public let mode, action: String
    public let remaining, bank: Int
    public let source, target: UInt32

    public init(
        id: Int,
        time: Int64,
        stream: DMAStream,
        mode: String,
        action: String,
        remaining: Int,
        bank: Int,
        source: UInt32,
        target: UInt32
    ) {
        self.id = id
        self.time = time
        self.stream = stream
        self.mode = mode
        self.action = action
        self.remaining = remaining
        self.bank = bank
        self.source = source
        self.target = target
    }

    func columns(dropped: Int) -> [String] {
        let irq = self.mode == "IRQ"
        let address = !irq && self.action != "IDLE"
        return [
            String(self.id), String(self.time), String(self.stream.controller), String(self.stream.index), self.mode, self.action,
            irq ? "" : String(self.remaining), self.mode == "RX" ? String(self.bank) : "",
            address ? String(format: "0x%08X", self.source) : "",
            address ? String(format: "0x%08X", self.target) : "",
            irq ? String(self.stream.irq) : "", String(dropped)
        ]
    }
}

public struct DMAFlow: Equatable, Sendable {
    public let recording: Bool
    public let dropped: Int
    public let events: [DMAFlowEvent]
    static let csvHeader = "sequence,time_ns,controller,stream,mode,action,ndtr,bank,source,target,irq,overwritten_total"

    public init(recording: Bool = false, dropped: Int = 0, events: [DMAFlowEvent] = []) {
        self.recording = recording
        self.dropped = dropped
        self.events = events
    }

    /// Export in capture order, including the global sequence so a truncated buffer is apparent.
    public func csv(stream: DMAStream? = nil) -> String {
        var result = Self.csvHeader + "\r\n"
        for e in events where stream == nil || e.stream == stream {
            let fields = e.columns(dropped: dropped)
            result += fields.joined(separator: ",") + "\r\n"
        }
        return result
    }

    public init(_ text: String) throws {
        let rows = text.split(whereSeparator: { $0.isNewline })
        let header = rows.first?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        guard rows.count <= 257, header.count == 2, ["0","1"].contains(header[0]),
              let lost = Int(header[1]), (0...Int.max-256).contains(lost) else {
            throw LabFailure("DMA 时间轴头部无效。")
        }
        recording = header[0] == "1"
        dropped = lost
        let actions = ["RX": ["REQUEST","HT","TC","SWITCH","IDLE","ERROR"],
                       "TX": ["ARM","REQUEST","HT","TC","ERROR"],
                       "COPY": ["ARM","REQUEST","HT","TC","ERROR"], "IRQ": ["ENTER","EXIT"]]
        events = try rows.dropFirst().enumerated().map { index, row in
            let f = row.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 9, let time = Int64(f[0]), time >= 0,
                  let controller = Int(f[1]), let number = Int(f[2]), let stream = DMAStream(controller, number),
                  actions[String(f[3])]?.contains(String(f[4])) == true,
                  let left = UInt16(f[5]), let bank = Int(f[6]), (0...1).contains(bank),
                  let source = UInt32(f[7]), let target = UInt32(f[8]) else {
                throw LabFailure("DMA 事件数据无效。")
            }
            return DMAFlowEvent(id: lost + index, time: time, stream: stream, mode: String(f[3]),
                                action: String(f[4]), remaining: Int(left), bank: bank, source: source, target: target)
        }
    }
}

// MARK: - v0.28.3 DMA 数据流区段聚合、缓冲区定位与外设线路分离模型

/// DMA 数据流业务类型分类。
public enum DMAFlowTransferKind: String, Equatable, Codable, Sendable {
    case uartTX = "uart_tx"
    case uartRX = "uart_rx"
    case adcCircularRX = "adc_circular_rx"
    case spi = "spi"
    case i2c = "i2c"
    case memCopy = "mem_copy"
    case generic = "generic"
    case invalidChannel = "invalid_channel"

    public var label: String {
        switch self {
        case .uartTX: return "UART 发送"
        case .uartRX: return "UART 接收"
        case .adcCircularRX: return "ADC 环形接收"
        case .spi: return "SPI 联动"
        case .i2c: return "I²C 联动"
        case .memCopy: return "内存复制"
        case .generic: return "通用传输"
        case .invalidChannel: return "错误通道配置"
        }
    }
}

/// 缓冲区定位时刻（点击半传输 HT 或传输完成 TC 定位对应目标缓冲区）。
public enum DMAFlowBufferMoment: String, Equatable, Codable, Sendable {
    case halfTransfer = "HT"
    case transferComplete = "TC"

    public var label: String {
        switch self {
        case .halfTransfer: return "半传输 HT"
        case .transferComplete: return "传输完成 TC"
        }
    }
}

/// DMA 缓冲区定位区间（按基址、元素位宽、起始槽位与长度精确计算）。
public struct DMABufferRegion: Equatable, Codable, Sendable {
    public let label: String
    public let bank: Int
    public let halfIndex: Int?
    public let baseAddress: UInt32
    public let elementBytes: Int
    public let startElement: Int
    public let elementCount: Int

    public init(
        label: String,
        bank: Int,
        halfIndex: Int?,
        baseAddress: UInt32,
        elementBytes: Int,
        startElement: Int,
        elementCount: Int
    ) {
        self.label = label
        self.bank = bank
        self.halfIndex = halfIndex
        self.baseAddress = baseAddress
        self.elementBytes = max(1, elementBytes)
        self.startElement = max(0, startElement)
        self.elementCount = max(0, elementCount)
    }

    /// 定位区间字节长度。
    public var byteLength: Int { elementCount * elementBytes }

    /// 定位区间起始地址（含起始槽位偏移）。
    public var startAddress: UInt32 { baseAddress &+ UInt32(startElement * elementBytes) }

    /// 定位区间结束地址（闭区间末字节，空区间时等于起始地址）。
    public var inclusiveEndAddress: UInt32 {
        byteLength > 0 ? (startAddress &+ UInt32(byteLength - 1)) : startAddress
    }

    public var formattedRange: String {
        String(
            format: "0x%08X..0x%08X (%d 单元 / %d B)",
            startAddress,
            inclusiveEndAddress,
            elementCount,
            byteLength
        )
    }
}

/// 大块传输区段展开后的单条采样片段。
public struct DMAFlowSampleSlice: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let offset: Int
    public let address: UInt32
    public let label: String
    public let rawHex: String
    public let detail: String

    public init(id: Int, offset: Int, address: UInt32, label: String, rawHex: String, detail: String) {
        self.id = id
        self.offset = offset
        self.address = address
        self.label = label
        self.rawHex = rawHex
        self.detail = detail
    }
}

/// 聚合后的单个 DMA 传输区段，关联请求源、Stream、实际读写地址、NDTR、中断及外设线路状态。
public struct DMAFlowSegment: Identifiable, Equatable, Sendable {
    public let id: String
    public let stream: DMAStream
    public let requestSource: String
    public let channel: Int?
    public let kind: DMAFlowTransferKind
    public let workMode: DMAWorkMode?
    public let startTimeNS: Int64
    public let endTimeNS: Int64
    public let readAddress: UInt32
    public let writeAddress: UInt32
    public let initialNDTR: Int
    public let finalNDTR: Int
    public let transferredUnits: Int
    public let elementBytes: Int
    public let eventCount: Int
    public let irqNumber: Int
    public let irqEnterCount: Int
    public let irqExitCount: Int
    /// DMA 半传输标志是否命中（错误通道恒为 false）。
    public let htReached: Bool
    /// DMA 传输完成标志是否命中（与外设线路发送完成/空闲严格分离）。
    public let tcReached: Bool
    /// 外设发送线真正完成移出（如 USART `LINE_TC` / `SR.TC`），与 DMA `TC` 分开显示。
    public let peripheralLineCompleted: Bool
    /// 外设接收/通信线路空闲（如 USART `IDLE` / `IDLE_FRAME`），与 DMA `TC` 分开显示。
    public let peripheralLineIdle: Bool
    public let error: DMAStreamError
    /// 是否因错误通道或非法配置被拒绝（此时绝不显示虚构搬运或虚构采样片段）。
    public let isErrorRejected: Bool
    /// 点击半传输 HT 时刻定位到的缓冲区区间（错误通道恒为 nil）。
    public let htBuffer: DMABufferRegion?
    /// 点击传输完成 TC 时刻定位到的缓冲区区间（错误通道恒为 nil）。
    public let tcBuffer: DMABufferRegion?
    /// 展开区段时查看的采样片段（大块传输按上限采样，错误通道恒为空）。
    public let sampleSlices: [DMAFlowSampleSlice]
    /// 大块传输采样时省略的中间条目数。
    public let truncatedSampleCount: Int
    public let events: [DMAFlowEvent]
    public let busTransactions: [BusDMATransaction]
    public let statusSummary: String

    /// DMA 状态短标签（不含外设线路状态，二者分开展示）。
    public var dmaCompletionBadge: String {
        if isErrorRejected {
            return "错误拒绝 · 0 搬运"
        }
        if tcReached && htReached {
            return "DMA HT + TC"
        }
        if tcReached {
            return "DMA 完成 TC"
        }
        if htReached {
            return "DMA 半传输 HT"
        }
        return transferredUnits > 0 ? "DMA 搬运中" : "已使能待触发"
    }

    /// 外设线路状态短标签（与 DMA TC 分开显示）。
    public var peripheralLineBadge: String {
        if isErrorRejected {
            return "外设未触发"
        }
        if peripheralLineCompleted {
            return "外设线路发送完成 (LINE_TC)"
        }
        if peripheralLineIdle {
            return "外设线路空闲 (IDLE)"
        }
        if kind == .uartTX {
            return tcReached ? "DMA 已写完，等待线路发送完成" : "发送线路未完成"
        }
        if kind == .uartRX {
            return "等待线路空闲 (IDLE)"
        }
        if kind == .adcCircularRX {
            return "ADC 连续扫描中"
        }
        return "无独立线路空闲信号"
    }
}

/// v0.28.3 统一的 DMA 数据流关联与区段聚合快照（严格只读，不修改任何硬件状态）。
public struct DMAFlowCorrelationSnapshot: Equatable, Sendable {
    public let segments: [DMAFlowSegment]
    public let activeStreamCount: Int
    public let rejectedStreamCount: Int
    public let totalTransferredUnits: Int
    public let hasDroppedEvents: Bool
    public let droppedEvents: Int
    public let observabilityNote: String

    /// 按区段 ID 与 HT/TC 时刻定位对应缓冲区（错误通道返回 nil）。
    public func bufferLocation(forSegmentID segmentID: String, moment: DMAFlowBufferMoment) -> DMABufferRegion? {
        guard let segment = segments.first(where: { $0.id == segmentID }),
              !segment.isErrorRejected else {
            return nil
        }
        switch moment {
        case .halfTransfer: return segment.htBuffer
        case .transferComplete: return segment.tcBuffer
        }
    }

    /// 按控制器与流编号查找聚合区段。
    public func segment(controller: Int, stream: Int) -> DMAFlowSegment? {
        segments.first { $0.stream.controller == controller && $0.stream.index == stream }
    }

    /// 导出区段聚合 CSV（包含请求源、读写地址、NDTR、DMA 完成与外设线路状态分离列及错误标记）。
    public func exportCSV() -> String {
        var lines = [
            "segment_id,stream,request_source,channel,kind,mode,read_address,write_address,initial_ndtr,final_ndtr,transferred_units,element_bytes,irq,irq_enter,irq_exit,ht_reached,dma_tc_reached,peripheral_line_complete,peripheral_line_idle,error,is_error_rejected,ht_buffer,tc_buffer"
        ]
        for seg in segments {
            let cols: [String] = [
                seg.id,
                seg.stream.name,
                seg.requestSource,
                seg.channel.map(String.init) ?? "",
                seg.kind.rawValue,
                seg.workMode?.rawValue ?? "",
                seg.readAddress == 0 ? "" : String(format: "0x%08X", seg.readAddress),
                seg.writeAddress == 0 ? "" : String(format: "0x%08X", seg.writeAddress),
                String(seg.initialNDTR),
                String(seg.finalNDTR),
                String(seg.transferredUnits),
                String(seg.elementBytes),
                String(seg.irqNumber),
                String(seg.irqEnterCount),
                String(seg.irqExitCount),
                seg.htReached ? "1" : "0",
                seg.tcReached ? "1" : "0",
                seg.peripheralLineCompleted ? "1" : "0",
                seg.peripheralLineIdle ? "1" : "0",
                seg.error.rawValue,
                seg.isErrorRejected ? "1" : "0",
                seg.htBuffer?.formattedRange ?? "",
                seg.tcBuffer?.formattedRange ?? ""
            ]
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// 复用 `DMAFlow` 与 v0.25 统一事件（`DMAStreamRecord` / `BusDMAJournalSnapshot` / `ADCCircularSnapshot`）的只读聚合器。
public enum DMAFlowAggregator {
    /// 构建统一 DMA 数据流聚合快照：
    /// 1. 关联请求源、Stream、实际读写地址、NDTR 与中断；
    /// 2. 大块传输按区段聚合，展开时提供上限受控的采样片段；
    /// 3. 将 DMA 发送完成（TC）与外设线路发送完成/空闲（LINE_TC / IDLE）分开记录；
    /// 4. 错误通道配置明确标记拒绝，强制 `transferredUnits == 0`、无虚构缓冲区与采样片段。
    public static func build(
        flow: DMAFlow,
        streams: [DMAStreamRecord] = [],
        journals: [BusDMAJournalSnapshot] = [],
        adcCircular: ADCCircularSnapshot? = nil,
        samplePreviewLimit: Int = 8
    ) -> DMAFlowCorrelationSnapshot {
        let previewLimit = max(2, samplePreviewLimit)
        var streamLookup: [DMAStream: DMAStreamRecord] = [:]
        for record in streams {
            if let key = record.stream {
                streamLookup[key] = record
            }
        }

        var journalLookup: [DMAStream: [BusDMATransaction]] = [:]
        for journal in journals {
            for entry in journal.entries {
                if let key = DMAStream(journal.controller, entry.stream) {
                    journalLookup[key, default: []].append(entry)
                }
            }
        }

        var eventsLookup: [DMAStream: [DMAFlowEvent]] = [:]
        for event in flow.events {
            eventsLookup[event.stream, default: []].append(event)
        }

        // 汇总全部出现过活动、错误、总线事件或 ADC 循环采集的 Stream
        var involvedStreams = Set<DMAStream>()
        involvedStreams.formUnion(eventsLookup.keys)
        involvedStreams.formUnion(journalLookup.keys)
        for (stream, record) in streamLookup {
            let hasActivity = record.enabled
                || record.htCount > 0
                || record.tcCount > 0
                || record.teCount > 0
                || record.abortCount > 0
                || record.lastError != .none
                || record.pathOwnership != .idle
            if hasActivity {
                involvedStreams.insert(stream)
            }
        }
        if let adc = adcCircular,
           let adcStream = DMAStream(2, adc.streamIndex),
           (adc.totalTransfers > 0 || adc.bufferLength > 0 || adc.dmaEnabled) {
            involvedStreams.insert(adcStream)
        }

        let orderedStreams = involvedStreams.sorted { lhs, rhs in
            if lhs.controller != rhs.controller { return lhs.controller < rhs.controller }
            return lhs.index < rhs.index
        }

        var segments: [DMAFlowSegment] = []
        for stream in orderedStreams {
            let record = streamLookup[stream]
            let streamEvents = eventsLookup[stream] ?? []
            let streamJournal = journalLookup[stream] ?? []
            let matchingADC: ADCCircularSnapshot? = {
                guard let adc = adcCircular, stream.controller == 2, stream.index == adc.streamIndex else { return nil }
                return adc
            }()
            let segment = buildSegment(
                stream: stream,
                record: record,
                events: streamEvents,
                journal: streamJournal,
                adc: matchingADC,
                previewLimit: previewLimit
            )
            segments.append(segment)
        }

        let rejected = segments.filter(\.isErrorRejected).count
        let totalUnits = segments.reduce(0) { $0 + $1.transferredUnits }
        return DMAFlowCorrelationSnapshot(
            segments: segments,
            activeStreamCount: segments.count - rejected,
            rejectedStreamCount: rejected,
            totalTransferredUnits: totalUnits,
            hasDroppedEvents: flow.dropped > 0,
            droppedEvents: flow.dropped,
            observabilityNote: "只读聚合视图：打开或关闭本视图不向 DMA 或外设发起写操作，不影响传输结果。"
        )
    }

    private static func buildSegment(
        stream: DMAStream,
        record: DMAStreamRecord?,
        events: [DMAFlowEvent],
        journal: [BusDMATransaction],
        adc: ADCCircularSnapshot?,
        previewLimit: Int
    ) -> DMAFlowSegment {
        let irqEnterCount = events.filter { $0.mode == "IRQ" && $0.action == "ENTER" }.count
        let irqExitCount = events.filter { $0.mode == "IRQ" && $0.action == "EXIT" }.count
        let nonIRQEvents = events.filter { $0.mode != "IRQ" }

        // 判断错误类型与是否属于错误通道/非法配置拒绝
        let journalInvalidChannel = journal.contains {
            $0.phase == "ERROR" && ($0.note.contains("invalid_channel") || $0.note.contains("channel"))
        }
        let flowHasError = nonIRQEvents.contains { $0.action == "ERROR" }
        let flowHasValidTransfer = nonIRQEvents.contains { ["REQUEST", "HT", "TC", "SWITCH"].contains($0.action) }
        let journalHasValidTransfer = journal.contains {
            ["TX_TC", "RX_REQ", "RX_TC", "SPI_XFER", "I2C_TX", "I2C_RX", "COPY_TC"].contains($0.phase)
        }

        let resolvedError: DMAStreamError = {
            if let err = record?.lastError, err != .none { return err }
            if journalInvalidChannel { return .invalidChannel }
            if flowHasError && !flowHasValidTransfer { return .invalidChannel }
            return .none
        }()

        let recordCompletedAny = (record?.htCount ?? 0) > 0 || (record?.tcCount ?? 0) > 0
        let adcTransferredAny = (adc?.totalTransfers ?? 0) > 0
        let isErrorRejected: Bool = {
            if resolvedError == .invalidChannel {
                return !recordCompletedAny && !flowHasValidTransfer && !journalHasValidTransfer && !adcTransferredAny
            }
            if resolvedError != .none && resolvedError != .midTransferDisable {
                return !recordCompletedAny && !flowHasValidTransfer && !journalHasValidTransfer && !adcTransferredAny
            }
            return false
        }()

        // 推断请求源与业务类型
        let requestSource: String = {
            if let src = record?.requestSource, !src.isEmpty, src != "-" {
                return src
            }
            if adc != nil { return "ADC1" }
            if let bus = journal.first?.bus {
                if bus == .usart1 || bus == .usart2 {
                    let isTX = journal.contains { $0.phase.hasPrefix("TX") || $0.phase == "LINE_TC" }
                    return "\(bus.rawValue)_\(isTX ? "TX" : "RX")"
                }
                return bus.rawValue
            }
            if let first = nonIRQEvents.first {
                switch first.mode {
                case "TX": return stream.controller == 2 ? "USART1_TX" : "USART2_TX"
                case "RX": return stream.controller == 2 ? "USART1_RX" : "USART2_RX"
                case "COPY": return "MEM2MEM"
                default: break
                }
            }
            return stream.name
        }()

        let kind: DMAFlowTransferKind = {
            if isErrorRejected && resolvedError == .invalidChannel {
                return .invalidChannel
            }
            if adc != nil || requestSource.hasPrefix("ADC1") {
                return .adcCircularRX
            }
            if requestSource.contains("USART") && requestSource.contains("TX") {
                return .uartTX
            }
            if requestSource.contains("USART") && requestSource.contains("RX") {
                return .uartRX
            }
            if requestSource.hasPrefix("SPI") || journal.contains(where: { $0.bus == .spi1 }) {
                return .spi
            }
            if requestSource.hasPrefix("I2C") || journal.contains(where: { $0.bus == .i2c1 || $0.bus == .i2c2 }) {
                return .i2c
            }
            if requestSource == "MEM2MEM" || record?.direction == .m2m || nonIRQEvents.contains(where: { $0.mode == "COPY" }) {
                return .memCopy
            }
            if nonIRQEvents.contains(where: { $0.mode == "TX" }) { return .uartTX }
            if nonIRQEvents.contains(where: { $0.mode == "RX" }) { return .uartRX }
            return .generic
        }()

        // 元素位宽（字节）
        let elementBytes: Int = {
            if let rec = record {
                return max(1, rec.memoryBits / 8)
            }
            if adc != nil { return 2 } // ADC1 12-bit 常规采集按半字（16-bit）写入 SRAM
            return 1
        }()

        // 错误通道严格零搬运、零虚构地址、零缓冲区、零采样片段
        if isErrorRejected {
            let startNS = events.first?.time ?? 0
            let endNS = events.last?.time ?? startNS
            let initialNDTR = record?.initialCount ?? nonIRQEvents.first?.remaining ?? 0
            let finalNDTR = record?.remainingCount ?? nonIRQEvents.last?.remaining ?? initialNDTR
            let summary = "\(requestSource) 配置校验失败（\(resolvedError.rawValue)），已拦截且未发生任何数据搬运（0 单元）。"
            return DMAFlowSegment(
                id: "\(stream.name)-rejected",
                stream: stream,
                requestSource: requestSource,
                channel: record?.channel,
                kind: kind,
                workMode: record?.workMode,
                startTimeNS: startNS,
                endTimeNS: endNS,
                readAddress: 0,
                writeAddress: 0,
                initialNDTR: initialNDTR,
                finalNDTR: finalNDTR,
                transferredUnits: 0,
                elementBytes: elementBytes,
                eventCount: events.count + journal.count,
                irqNumber: stream.irq,
                irqEnterCount: irqEnterCount,
                irqExitCount: irqExitCount,
                htReached: false,
                tcReached: false,
                peripheralLineCompleted: false,
                peripheralLineIdle: false,
                error: resolvedError,
                isErrorRejected: true,
                htBuffer: nil,
                tcBuffer: nil,
                sampleSlices: [],
                truncatedSampleCount: 0,
                events: events,
                busTransactions: journal,
                statusSummary: summary
            )
        }

        // 正常 / 活跃传输：解析读写地址、NDTR、HT/TC 与外设线路状态
        let readAddress: UInt32 = {
            if let rec = record {
                switch rec.direction {
                case .p2m, .m2m: return rec.peripheralAddress
                case .m2p: return rec.memory0Address
                case .reserved: return 0
                }
            }
            if adc != nil { return 0x4001_204C }
            return nonIRQEvents.first(where: { $0.source != 0 })?.source ?? 0
        }()

        let writeAddress: UInt32 = {
            if let rec = record {
                switch rec.direction {
                case .p2m, .m2m: return rec.memory0Address
                case .m2p: return rec.peripheralAddress
                case .reserved: return 0
                }
            }
            return nonIRQEvents.first(where: { $0.target != 0 })?.target ?? 0
        }()

        let bufferBaseAddress: UInt32 = {
            if let rec = record, rec.memory0Address != 0 { return rec.memory0Address }
            if kind == .uartTX { return readAddress }
            return writeAddress
        }()

        let initialNDTR: Int = {
            if let rec = record, rec.initialCount > 0 { return rec.initialCount }
            if let adc = adc, adc.bufferLength > 0 { return adc.bufferLength }
            if let arm = nonIRQEvents.first(where: { $0.action == "ARM" }) { return arm.remaining }
            if let maxRem = nonIRQEvents.map(\.remaining).max(), maxRem > 0 { return maxRem }
            if let jMax = journal.map(\.dmaCount).max(), jMax > 0 { return jMax }
            return 0
        }()

        let finalNDTR: Int = {
            if let rec = record { return rec.remainingCount }
            if let adc = adc { return adc.remaining }
            if let last = nonIRQEvents.last { return last.remaining }
            if let lastJ = journal.last { return lastJ.remaining }
            return initialNDTR
        }()

        let htReached = (record?.htCount ?? 0) > 0
            || (adc?.halfTransferCount ?? 0) > 0
            || nonIRQEvents.contains { $0.action == "HT" }
            || journal.contains { $0.phase == "HT" }

        let tcReached = (record?.tcCount ?? 0) > 0
            || (adc?.fullTransferCount ?? 0) > 0
            || nonIRQEvents.contains { $0.action == "TC" }
            || journal.contains { ["TX_TC", "RX_TC", "COPY_TC", "TC"].contains($0.phase) }

        // 严格分离外设线路发送完成 (LINE_TC) 与线路空闲 (IDLE)
        let peripheralLineCompleted = journal.contains { $0.phase == "LINE_TC" }
        let peripheralLineIdle = nonIRQEvents.contains { $0.action == "IDLE" }
            || journal.contains { $0.phase == "IDLE_FRAME" }

        let transferredUnits: Int = {
            if let adc = adc, adc.totalTransfers > 0 {
                return adc.totalTransfers
            }
            if let rec = record {
                if rec.tcCount > 0 && rec.initialCount > 0 {
                    let partial = rec.workMode == .normal ? 0 : max(0, rec.initialCount - rec.remainingCount)
                    return rec.tcCount * rec.initialCount + partial
                }
                if rec.initialCount > 0 {
                    return max(0, rec.initialCount - rec.remainingCount)
                }
            }
            if let maxJ = journal.map(\.dmaCount).max(), maxJ > 0 {
                return maxJ
            }
            if initialNDTR > 0 {
                return max(0, initialNDTR - finalNDTR)
            }
            return nonIRQEvents.filter { ["REQUEST", "HT", "TC"].contains($0.action) }.count
        }()

        // 构造 HT / TC 缓冲区定位区间
        let workMode: DMAWorkMode? = record?.workMode ?? (adc != nil ? .circular : nil)
        let bufferLength = max(initialNDTR, adc?.bufferLength ?? 0)
        let halfCount = bufferLength / 2

        let htBuffer: DMABufferRegion? = {
            guard htReached, bufferBaseAddress != 0, halfCount > 0 else { return nil }
            let label = (workMode == .circular || kind == .adcCircularRX)
                ? "半区 0（前半循环缓冲）"
                : "前半缓冲区（HT 时刻）"
            return DMABufferRegion(
                label: label,
                bank: 0,
                halfIndex: 0,
                baseAddress: bufferBaseAddress,
                elementBytes: elementBytes,
                startElement: 0,
                elementCount: halfCount
            )
        }()

        let tcBuffer: DMABufferRegion? = {
            guard tcReached, bufferBaseAddress != 0, bufferLength > 0 else { return nil }
            if workMode == .doubleBuffer, let m1 = record?.memory1Address, m1 != 0 {
                let bank = (record?.switchCount ?? 0) % 2
                return DMABufferRegion(
                    label: "M\(bank) 缓冲区（双缓冲完成）",
                    bank: bank,
                    halfIndex: nil,
                    baseAddress: bank == 0 ? bufferBaseAddress : m1,
                    elementBytes: elementBytes,
                    startElement: 0,
                    elementCount: bufferLength
                )
            }
            if workMode == .circular || kind == .adcCircularRX, halfCount > 0 {
                return DMABufferRegion(
                    label: "半区 1（后半循环缓冲）",
                    bank: 0,
                    halfIndex: 1,
                    baseAddress: bufferBaseAddress,
                    elementBytes: elementBytes,
                    startElement: halfCount,
                    elementCount: bufferLength - halfCount
                )
            }
            return DMABufferRegion(
                label: "完整缓冲区（TC 时刻）",
                bank: 0,
                halfIndex: nil,
                baseAddress: bufferBaseAddress,
                elementBytes: elementBytes,
                startElement: 0,
                elementCount: bufferLength
            )
        }()

        // 生成区段展开采样片段（大块传输按首尾与关键节点采样，限制条数并记录省略数量）
        let (sampleSlices, truncatedCount) = buildSampleSlices(
            adc: adc,
            events: nonIRQEvents,
            journal: journal,
            bufferBaseAddress: bufferBaseAddress,
            elementBytes: elementBytes,
            previewLimit: previewLimit
        )

        let startNS = events.first?.time ?? 0
        let endNS = events.last?.time ?? startNS
        let summary = buildStatusSummary(
            requestSource: requestSource,
            kind: kind,
            transferredUnits: transferredUnits,
            htReached: htReached,
            tcReached: tcReached,
            peripheralLineCompleted: peripheralLineCompleted,
            peripheralLineIdle: peripheralLineIdle,
            irqEnterCount: irqEnterCount
        )

        return DMAFlowSegment(
            id: "\(stream.name)-\(kind.rawValue)",
            stream: stream,
            requestSource: requestSource,
            channel: record?.channel,
            kind: kind,
            workMode: workMode,
            startTimeNS: startNS,
            endTimeNS: endNS,
            readAddress: readAddress,
            writeAddress: writeAddress,
            initialNDTR: initialNDTR,
            finalNDTR: finalNDTR,
            transferredUnits: transferredUnits,
            elementBytes: elementBytes,
            eventCount: events.count + journal.count + (adc?.recentTransfers.count ?? 0),
            irqNumber: stream.irq,
            irqEnterCount: irqEnterCount,
            irqExitCount: irqExitCount,
            htReached: htReached,
            tcReached: tcReached,
            peripheralLineCompleted: peripheralLineCompleted,
            peripheralLineIdle: peripheralLineIdle,
            error: resolvedError,
            isErrorRejected: false,
            htBuffer: htBuffer,
            tcBuffer: tcBuffer,
            sampleSlices: sampleSlices,
            truncatedSampleCount: truncatedCount,
            events: events,
            busTransactions: journal,
            statusSummary: summary
        )
    }

    private static func buildSampleSlices(
        adc: ADCCircularSnapshot?,
        events: [DMAFlowEvent],
        journal: [BusDMATransaction],
        bufferBaseAddress: UInt32,
        elementBytes: Int,
        previewLimit: Int
    ) -> ([DMAFlowSampleSlice], Int) {
        // 优先使用 ADC 非侵入转存记录（大块循环采集按首尾采样）
        if let adc = adc, !adc.recentTransfers.isEmpty {
            let all = adc.recentTransfers
            let selected = sampleArray(all, limit: previewLimit)
            let slices = selected.map { rec in
                let addr = bufferBaseAddress &+ UInt32(rec.slot * elementBytes)
                return DMAFlowSampleSlice(
                    id: rec.sequence,
                    offset: rec.slot,
                    address: addr,
                    label: "IN\(rec.channel) 槽 #\(rec.slot)",
                    rawHex: String(format: "0x%04X", rec.value),
                    detail: "半区 \(rec.half) · 轮次 \(rec.wrap) · 样本 #\(rec.sequence)"
                )
            }
            return (slices, max(0, all.count - slices.count))
        }

        // 其次使用 v0.25.2 同序号总线 DMA 关联日志
        if !journal.isEmpty {
            let selected = sampleArray(journal, limit: previewLimit)
            let slices = selected.map { entry in
                let byteHex = entry.lastByte.map { String(format: "0x%02X", $0) } ?? "--"
                let offset = max(0, entry.dmaCount - 1)
                let addr = bufferBaseAddress == 0 ? 0 : (bufferBaseAddress &+ UInt32(offset * elementBytes))
                return DMAFlowSampleSlice(
                    id: entry.sequence,
                    offset: offset,
                    address: addr,
                    label: "\(entry.bus.rawValue) \(entry.phase)",
                    rawHex: byteHex,
                    detail: "已搬运 \(entry.dmaCount) · 剩余 NDTR \(entry.remaining) · \(entry.note)"
                )
            }
            return (slices, max(0, journal.count - slices.count))
        }

        // 回退至 DMAFlow 原始传输事件采样
        if !events.isEmpty {
            let selected = sampleArray(events, limit: previewLimit)
            let slices = selected.map { ev in
                let addr = ev.target != 0 ? ev.target : ev.source
                return DMAFlowSampleSlice(
                    id: ev.id,
                    offset: ev.id,
                    address: addr,
                    label: "\(ev.mode) \(ev.action)",
                    rawHex: String(format: "NDTR %d", ev.remaining),
                    detail: String(format: "%.3f µs · 0x%08X → 0x%08X", Double(ev.time) / 1000.0, ev.source, ev.target)
                )
            }
            return (slices, max(0, events.count - slices.count))
        }

        return ([], 0)
    }

    private static func sampleArray<T>(_ items: [T], limit: Int) -> [T] {
        guard items.count > limit else { return items }
        let headCount = max(1, limit / 2)
        let tailCount = max(1, limit - headCount)
        return Array(items.prefix(headCount)) + Array(items.suffix(tailCount))
    }

    private static func buildStatusSummary(
        requestSource: String,
        kind: DMAFlowTransferKind,
        transferredUnits: Int,
        htReached: Bool,
        tcReached: Bool,
        peripheralLineCompleted: Bool,
        peripheralLineIdle: Bool,
        irqEnterCount: Int
    ) -> String {
        var parts: [String] = ["\(requestSource) 累计搬运 \(transferredUnits) 单元"]
        if htReached { parts.append("已达半传输 HT") }
        if tcReached { parts.append("DMA 传输完成 TC") }
        if kind == .uartTX {
            parts.append(peripheralLineCompleted ? "外设线路发送完成 LINE_TC" : "外设线路尚未完成发送")
        } else if peripheralLineIdle {
            parts.append("外设线路已空闲 IDLE")
        }
        if irqEnterCount > 0 {
            parts.append("进入中断 \(irqEnterCount) 次")
        }
        return parts.joined(separator: " · ")
    }
}

public extension LabSession {
    func dmaFlow() throws -> DMAFlow {
        _ = try tagged("sysbus.trace DMASnapshot", "FLOW_")
        return try DMAFlow(String(contentsOf: directory.appendingPathComponent("trace.dma"), encoding: .utf8))
    }

    /// 读取 v0.28.3 统一的 DMA 数据流关联与区段聚合快照（严格只读，不写入任何寄存器）。
    func dmaFlowCorrelation(samplePreviewLimit: Int = 8) throws -> DMAFlowCorrelationSnapshot {
        let flow = try dmaFlow()
        let streams = (try? allDMAStreams()) ?? []
        var journals: [BusDMAJournalSnapshot] = []
        if let j1 = try? busDMAJournal(1) { journals.append(j1) }
        if let j2 = try? busDMAJournal(2) { journals.append(j2) }
        let adc = try? adcCircularSnapshot()
        return DMAFlowAggregator.build(
            flow: flow,
            streams: streams,
            journals: journals,
            adcCircular: adc,
            samplePreviewLimit: samplePreviewLimit
        )
    }
}
