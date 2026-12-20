import Foundation

public enum IRQEventKind: String, Equatable, Sendable {
    case request = "REQ"
    case pending = "PEND"
    case enter = "ENTER"
    case exit = "EXIT"

    public var label: String {
        switch self {
        case .request: return "请求"
        case .pending: return "挂起"
        case .enter: return "↳ 进入"
        case .exit: return "↰ 退出"
        }
    }
}

public struct IRQEvent: Identifiable, Equatable, Sendable {
    public let id, vector, depth: Int
    public let time: Int64
    public let duration: Int64?
    public let kind: IRQEventKind

    public init(
        id: Int,
        vector: Int,
        depth: Int,
        time: Int64,
        duration: Int64?,
        kind: IRQEventKind? = nil
    ) {
        self.id = id
        self.vector = vector
        self.depth = depth
        self.time = time
        self.duration = duration
        self.kind = kind ?? (duration == nil ? .enter : .exit)
    }

    public var isExecutionBoundary: Bool {
        kind == .enter || kind == .exit
    }

    public var name: String {
        Self.vectorName(vector)
    }

    public static func vectorName(_ vector: Int) -> String {
        if vector == 0 { return "线程模式" }
        if vector >= 16 { return IRQState(id: vector - 16, enabled: true, pending: false, active: true, priority: 0).name }
        return [2:"NMI", 3:"HardFault", 4:"MemManage", 5:"BusFault", 6:"UsageFault",
                11:"SVCall", 12:"DebugMon", 14:"PendSV", 15:"SysTick"][vector] ?? "异常 \(vector)"
    }
}

public struct IRQTimeline: Sendable {
    public let recording: Bool
    public let dropped: Int
    public let events: [IRQEvent]
    public let priorityGrouping: NVICPriorityGrouping?
    public let masks: NVICMaskState
    public let activeVector: Int
    public let pendingVector: Int

    public var hasDroppedEvents: Bool { dropped > 0 }

    public var executionEvents: [IRQEvent] {
        events.filter(\.isExecutionBoundary)
    }

    public init(
        recording: Bool,
        dropped: Int,
        events: [IRQEvent],
        priorityGrouping: NVICPriorityGrouping? = nil,
        masks: NVICMaskState = NVICMaskState(),
        activeVector: Int = 0,
        pendingVector: Int = 0
    ) {
        self.recording = recording
        self.dropped = dropped
        self.events = events
        self.priorityGrouping = priorityGrouping
        self.masks = masks
        self.activeVector = activeVector
        self.pendingVector = pendingVector
    }

    public init(_ data: String) throws {
        let rows = data.split(whereSeparator: \.isNewline)
        let header = rows.first?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        guard (header.count == 2 || header.count == 8),
              ["0", "1"].contains(header[0]),
              let lost = Int(header[1]),
              lost >= 0, lost <= Int.max - 256,
              rows.count <= 257 else {
            throw LabFailure("中断记录头无效")
        }
        recording = header[0] == "1"
        dropped = lost

        if header.count == 8 {
            guard let prigroup = Int(header[2]), (0...7).contains(prigroup),
                  let primaskRaw = Int(header[3]), (-1...1).contains(primaskRaw),
                  let basepriRaw = Int(header[4]), (-1...255).contains(basepriRaw),
                  let faultmaskRaw = Int(header[5]), (-1...1).contains(faultmaskRaw),
                  let active = Int(header[6]), (0...511).contains(active),
                  let pending = Int(header[7]), (0...511).contains(pending) else {
                throw LabFailure("中断扩展记录头无效")
            }
            priorityGrouping = NVICPriorityGrouping(prigroup: prigroup)
            masks = NVICMaskState(
                primask: primaskRaw < 0 ? nil : (primaskRaw != 0),
                basepri: basepriRaw < 0 ? nil : UInt8(basepriRaw),
                faultmask: faultmaskRaw < 0 ? nil : (faultmaskRaw != 0)
            )
            activeVector = active
            pendingVector = pending
        } else {
            priorityGrouping = nil
            masks = NVICMaskState()
            activeVector = 0
            pendingVector = 0
        }

        events = try rows.dropFirst().enumerated().map { index, row in
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard (fields.count == 4 || fields.count == 5),
                  let time = Int64(fields[0]), time >= 0,
                  let vector = Int(fields[1]), (2...97).contains(vector),
                  let depth = Int(fields[2]), (0...96).contains(depth),
                  let elapsed = Int64(fields[3]), elapsed >= -1, elapsed <= time else {
                throw LabFailure("中断事件数据无效")
            }
            let kind: IRQEventKind
            if fields.count == 5 {
                guard let parsed = IRQEventKind(rawValue: String(fields[4])) else {
                    throw LabFailure("中断事件类型无效")
                }
                kind = parsed
            } else {
                guard depth >= 1 else { throw LabFailure("中断事件层级无效") }
                kind = elapsed < 0 ? .enter : .exit
            }
            if (kind == .enter || kind == .exit) && depth < 1 {
                throw LabFailure("中断进入/退出层级无效")
            }
            return IRQEvent(
                id: lost + index,
                vector: vector,
                depth: depth,
                time: time,
                duration: kind == .exit ? elapsed : nil,
                kind: kind
            )
        }
    }
}

/// 固件侧在 ISR 入口/退出写入 SRAM 的带序号环形表条目。
public struct IRQFirmwareLogEntry: Equatable, Sendable {
    public let sequence: UInt32
    public let vector: Int
    public let kind: IRQEventKind
    public let scenario: Int
    public let metadata: UInt8
    public let priorityByte: UInt8

    public init(
        sequence: UInt32,
        vector: Int,
        kind: IRQEventKind,
        scenario: Int,
        metadata: UInt8 = 0,
        priorityByte: UInt8 = 0
    ) {
        self.sequence = sequence
        self.vector = vector
        self.kind = kind
        self.scenario = scenario
        self.metadata = metadata
        self.priorityByte = priorityByte
    }
}

/// 固件写入 SRAM 0x2000_0000 起的带序号环形表快照。
public struct IRQFirmwareRingLog: Equatable, Sendable {
    public static let magic: UInt32 = 0x4E56_4943 // "NVIC"

    public let capacity: Int
    public let writeCount: Int
    public let dropped: Int
    public let statusFlags: UInt32
    public let entries: [IRQFirmwareLogEntry]
    public let sequenceContiguous: Bool

    public var priorityGrouping: NVICPriorityGrouping {
        NVICPriorityGrouping(prigroup: Int((statusFlags >> 8) & 0x7))
    }

    public var hasDroppedOrGap: Bool {
        dropped > 0 || !sequenceContiguous
    }

    public var executionEntries: [IRQFirmwareLogEntry] {
        entries.filter { $0.kind == .enter || $0.kind == .exit }
    }

    public static func parse(words: [UInt32]) throws -> IRQFirmwareRingLog {
        guard words.count >= 4 else { throw LabFailure("SRAM 中断环形表头不完整") }
        guard words[0] == magic else { throw LabFailure("SRAM 中断环形表魔数不匹配") }
        let capacity = Int(words[1])
        let writeCount = Int(words[2])
        let statusFlags = words[3]
        guard (1...256).contains(capacity), writeCount >= 0 else {
            throw LabFailure("SRAM 中断环形表容量或计数无效")
        }
        let storedCount = min(writeCount, capacity)
        guard words.count >= 4 + storedCount * 2 else {
            throw LabFailure("SRAM 中断环形表长度不足")
        }
        let dropped = max(0, writeCount - capacity)
        let startSlot = writeCount > capacity ? (writeCount % capacity) : 0
        var parsed: [IRQFirmwareLogEntry] = []
        parsed.reserveCapacity(storedCount)

        for i in 0..<storedCount {
            let slot = (startSlot + i) % capacity
            let offset = 4 + slot * 2
            let seq = words[offset]
            let meta = words[offset + 1]
            let vector = Int(meta & 0x1FF)
            let kindCode = (meta >> 9) & 0x7
            let kind: IRQEventKind
            switch kindCode {
            case 1: kind = .enter
            case 2: kind = .exit
            case 3: kind = .request
            case 4: kind = .pending
            default: throw LabFailure("SRAM 中断环形表事件类型无效")
            }
            let scenario = Int((meta >> 12) & 0xF)
            let extra = UInt8((meta >> 16) & 0xFF)
            let priorityByte = UInt8((meta >> 24) & 0xFF)
            parsed.append(IRQFirmwareLogEntry(
                sequence: seq,
                vector: vector,
                kind: kind,
                scenario: scenario,
                metadata: extra,
                priorityByte: priorityByte
            ))
        }

        let expectedFirst = UInt32(dropped + 1)
        let contiguous = parsed.enumerated().allSatisfy { idx, item in
            item.sequence == expectedFirst + UInt32(idx)
        }
        return IRQFirmwareRingLog(
            capacity: capacity,
            writeCount: writeCount,
            dropped: dropped,
            statusFlags: statusFlags,
            entries: parsed,
            sequenceContiguous: contiguous
        )
    }
}

public enum IRQNestingEvidenceStatus: Equatable, Sendable {
    case complete
    case incompleteDueToDrops(dropped: Int)
    case incompleteDueToUnbalancedStack
}

public struct IRQNestingPair: Equatable, Sendable {
    public let outerVector: Int
    public let innerVector: Int
    public init(outerVector: Int, innerVector: Int) {
        self.outerVector = outerVector
        self.innerVector = innerVector
    }
}

public struct IRQNestingReport: Equatable, Sendable {
    public let evidenceStatus: IRQNestingEvidenceStatus
    public let maxObservedDepth: Int
    public let nestedPairs: [IRQNestingPair]
    public let nonPreemptedSequentialPairs: [(first: Int, second: Int)]

    /// 严格约束：丢事件或栈不闭合时绝不推断完整嵌套。
    public var canInferCompleteNesting: Bool {
        evidenceStatus == .complete
    }

    public static func == (lhs: IRQNestingReport, rhs: IRQNestingReport) -> Bool {
        lhs.evidenceStatus == rhs.evidenceStatus
            && lhs.maxObservedDepth == rhs.maxObservedDepth
            && lhs.nestedPairs == rhs.nestedPairs
            && lhs.nonPreemptedSequentialPairs.count == rhs.nonPreemptedSequentialPairs.count
            && zip(lhs.nonPreemptedSequentialPairs, rhs.nonPreemptedSequentialPairs).allSatisfy {
                $0.first == $1.first && $0.second == $1.second
            }
    }
}

public struct IRQCrossCheckReport: Equatable, Sendable {
    public let nesting: IRQNestingReport
    public let firmwareComplete: Bool
    public let observerComplete: Bool
    public let executionSequenceMatches: Bool
    public let matchedExecutionEvents: Int
    public let reason: String?

    public var canInferCompleteNesting: Bool {
        firmwareComplete && observerComplete && nesting.canInferCompleteNesting && executionSequenceMatches
    }
}

public enum IRQNestingAnalyzer {
    /// 分析时间轴中的嵌套与同级顺序关系；只要存在丢事件，立即返回 incompleteDueToDrops 且不输出嵌套结论。
    public static func analyze(timeline: IRQTimeline) -> IRQNestingReport {
        if timeline.dropped > 0 {
            return IRQNestingReport(
                evidenceStatus: .incompleteDueToDrops(dropped: timeline.dropped),
                maxObservedDepth: 0,
                nestedPairs: [],
                nonPreemptedSequentialPairs: []
            )
        }
        var stack: [Int] = []
        var maxDepth = 0
        var nested: [IRQNestingPair] = []
        var requestedWhileActive: [Int: Set<Int>] = [:]
        var nonPreempted: [(first: Int, second: Int)] = []
        var lastExitedVector: Int?

        for event in timeline.events {
            switch event.kind {
            case .request, .pending:
                if let current = stack.last, current != event.vector {
                    requestedWhileActive[current, default: []].insert(event.vector)
                }
            case .enter:
                if let outer = stack.last {
                    nested.append(IRQNestingPair(outerVector: outer, innerVector: event.vector))
                } else if let prev = lastExitedVector,
                          requestedWhileActive[prev]?.contains(event.vector) == true {
                    nonPreempted.append((first: prev, second: event.vector))
                }
                stack.append(event.vector)
                maxDepth = max(maxDepth, stack.count)
            case .exit:
                guard let top = stack.last, top == event.vector else {
                    return IRQNestingReport(
                        evidenceStatus: .incompleteDueToUnbalancedStack,
                        maxObservedDepth: maxDepth,
                        nestedPairs: [],
                        nonPreemptedSequentialPairs: []
                    )
                }
                stack.removeLast()
                if stack.isEmpty { lastExitedVector = event.vector }
            }
        }
        guard stack.isEmpty else {
            return IRQNestingReport(
                evidenceStatus: .incompleteDueToUnbalancedStack,
                maxObservedDepth: maxDepth,
                nestedPairs: [],
                nonPreemptedSequentialPairs: []
            )
        }
        return IRQNestingReport(
            evidenceStatus: .complete,
            maxObservedDepth: maxDepth,
            nestedPairs: nested,
            nonPreemptedSequentialPairs: nonPreempted
        )
    }

    /// 对照固件 SRAM 环形表与观察器 IRQTimeline，验证两者无丢事件且进入/退出序列完全一致。
    public static func crossCheck(
        firmwareLog: IRQFirmwareRingLog,
        timeline: IRQTimeline
    ) -> IRQCrossCheckReport {
        let nesting = analyze(timeline: timeline)
        let fwComplete = !firmwareLog.hasDroppedOrGap
        let obsComplete = !timeline.hasDroppedEvents && nesting.canInferCompleteNesting

        if !obsComplete {
            let reason = timeline.hasDroppedEvents
                ? "观察器丢失 \(timeline.dropped) 条事件，不得推断完整嵌套"
                : "观察器中断进入/退出栈未完整闭合，不得推断完整嵌套"
            return IRQCrossCheckReport(
                nesting: nesting,
                firmwareComplete: fwComplete,
                observerComplete: false,
                executionSequenceMatches: false,
                matchedExecutionEvents: 0,
                reason: reason
            )
        }
        if !fwComplete {
            return IRQCrossCheckReport(
                nesting: nesting,
                firmwareComplete: false,
                observerComplete: true,
                executionSequenceMatches: false,
                matchedExecutionEvents: 0,
                reason: "固件 SRAM 环形表存在覆盖或序号跳号，不得推断完整嵌套"
            )
        }

        let fwExec = firmwareLog.executionEntries.map { ($0.vector, $0.kind) }
        let obsExec = timeline.executionEvents.map { ($0.vector, $0.kind) }
        let matches = fwExec.count == obsExec.count && zip(fwExec, obsExec).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        return IRQCrossCheckReport(
            nesting: nesting,
            firmwareComplete: true,
            observerComplete: true,
            executionSequenceMatches: matches,
            matchedExecutionEvents: matches ? fwExec.count : 0,
            reason: matches ? nil : "固件 SRAM 记录 (\(fwExec.count) 条) 与观察器时间轴 (\(obsExec.count) 条) 序列不一致"
        )
    }

    /// 验证指定场景在完整证据下的嵌套序列：[outer ENTER, inner ENTER, inner EXIT, outer EXIT]
    public static func verifyPreemption(
        in timeline: IRQTimeline,
        outerVector: Int,
        innerVector: Int
    ) -> Bool {
        let report = analyze(timeline: timeline)
        guard report.canInferCompleteNesting else { return false }
        let exec = timeline.executionEvents
        guard exec.count >= 4 else { return false }
        for i in 0...(exec.count - 4) {
            if exec[i].vector == outerVector && exec[i].kind == .enter && exec[i].depth == 1
                && exec[i + 1].vector == innerVector && exec[i + 1].kind == .enter && exec[i + 1].depth == 2
                && exec[i + 2].vector == innerVector && exec[i + 2].kind == .exit && exec[i + 2].depth == 2
                && exec[i + 3].vector == outerVector && exec[i + 3].kind == .exit && exec[i + 3].depth == 1 {
                return true
            }
        }
        return false
    }

    /// 验证同抢占级不抢占：[first ENTER, first EXIT, second ENTER, second EXIT] 且 second 在 first 期间已请求/挂起
    public static func verifySameGroupNonPreemption(
        in timeline: IRQTimeline,
        firstVector: Int,
        secondVector: Int
    ) -> Bool {
        let report = analyze(timeline: timeline)
        guard report.canInferCompleteNesting else { return false }
        guard !report.nestedPairs.contains(IRQNestingPair(outerVector: firstVector, innerVector: secondVector)) else {
            return false
        }
        guard report.nonPreemptedSequentialPairs.contains(where: { $0.first == firstVector && $0.second == secondVector }) else {
            return false
        }
        let exec = timeline.executionEvents
        guard exec.count >= 4 else { return false }
        for i in 0...(exec.count - 4) {
            if exec[i].vector == firstVector && exec[i].kind == .enter && exec[i].depth == 1
                && exec[i + 1].vector == firstVector && exec[i + 1].kind == .exit && exec[i + 1].depth == 1
                && exec[i + 2].vector == secondVector && exec[i + 2].kind == .enter && exec[i + 2].depth == 1
                && exec[i + 3].vector == secondVector && exec[i + 3].kind == .exit && exec[i + 3].depth == 1 {
                return true
            }
        }
        return false
    }

    /// 验证屏蔽期请求/挂起，解除屏蔽后按单层正常进入与退出
    public static func verifyMaskedPendingThenHandled(
        in timeline: IRQTimeline,
        vector: Int
    ) -> Bool {
        let report = analyze(timeline: timeline)
        guard report.canInferCompleteNesting else { return false }
        guard let reqIndex = timeline.events.firstIndex(where: { $0.vector == vector && ($0.kind == .request || $0.kind == .pending) }),
              let enterIndex = timeline.events.firstIndex(where: { $0.vector == vector && $0.kind == .enter }),
              let exitIndex = timeline.events.firstIndex(where: { $0.vector == vector && $0.kind == .exit }) else {
            return false
        }
        return reqIndex < enterIndex && enterIndex < exitIndex && timeline.events[enterIndex].depth == 1
    }
}

extension LabSession {
    public func irqTimeline() throws -> IRQTimeline {
        _ = try tagged("sysbus.trace IRQSnapshot", "IRQ_")
        return try IRQTimeline(String(contentsOf: directory.appendingPathComponent("trace.irq"), encoding: .utf8))
    }

    public func readIRQFirmwareRingLog(baseAddress: UInt32 = 0x2000_0000, maxEntries: Int = 64) throws -> IRQFirmwareRingLog {
        let totalWords = 4 + maxEntries * 2
        let addresses = (0..<totalWords).map { baseAddress + UInt32($0 * 4) }
        let words = try readWords(addresses)
        return try IRQFirmwareRingLog.parse(words: words)
    }

    public func recordIRQ(_ enabled: Bool) throws {
        let resume = running
        try pause()
        do {
            try command("sysbus.trace ConfigureIRQ " + (enabled ? "true" : "false"))
        } catch {
            if resume { try? start() }
            throw error
        }
        if resume { try start() }
    }
}
