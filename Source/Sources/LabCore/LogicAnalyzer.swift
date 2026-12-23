import Foundation

// MARK: - 逻辑分析仪 2.0：16 路时间戳+变化位掩码存储、时间块索引、通道分组、边沿/脉宽筛选、多条件触发与缺口安全 VCD 导出

/// 逻辑分析仪采集数据丢失/缺口原因。
public enum LogicLostRangeReason: String, Codable, Equatable, Sendable {
    /// 环形缓冲前段已被覆盖，丢失 `[start, availableFrom)` 区间。
    case bufferOverwritten = "环形缓冲前段覆盖"
    /// 预览帧存在省略事件，完整原始记录尚未加载。
    case previewOmitted = "预览省略"
    /// 通道在采集区间内出现未知电平（`Int32.min`），不跨缺口桥接。
    case unknownSignalGap = "信号状态未知/缺口"
}

/// 明确标记的丢失或未知区间，严禁跨区间合成脉冲或伪造边沿。
public struct LogicLostRange: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    public let reason: LogicLostRangeReason
    public let affectedMask: UInt16
    public let overwrittenEvents: Int64
    public let omittedEvents: Int

    public var durationNS: Int64 { max(0, endNS - startNS) }

    public init(startNS: Int64, endNS: Int64, reason: LogicLostRangeReason,
                affectedMask: UInt16 = 0xFFFF, overwrittenEvents: Int64 = 0, omittedEvents: Int = 0) {
        self.startNS = startNS
        self.endNS = endNS
        self.reason = reason
        self.affectedMask = affectedMask
        self.overwrittenEvents = overwrittenEvents
        self.omittedEvents = omittedEvents
    }
}

/// 16 路数字输入在单一虚拟时间戳上的聚合跳变记录（时间戳 + 变化位掩码 + 已知掩码 + 当前值掩码）。
public struct LogicMaskTransition: Equatable, Sendable {
    public let timeNS: Int64
    /// 本时间戳内发生状态变化的通道位掩码（bit `i` 对应通道 `i`）。
    public let changedMask: UInt16
    /// 本时间戳后的 16 路电平值位掩码（仅当对应 `knownMask` 位为 1 时有效）。
    public let valueMask: UInt16
    /// 本时间戳后的 16 路已知状态掩码（1 = 已知 0/1，0 = 未知/缺口 x）。
    public let knownMask: UInt16

    public init(timeNS: Int64, changedMask: UInt16, valueMask: UInt16, knownMask: UInt16) {
        self.timeNS = timeNS
        self.changedMask = changedMask
        self.valueMask = valueMask
        self.knownMask = knownMask
    }

    @inline(__always)
    public func level(forChannel index: Int) -> Int32? {
        guard (0..<16).contains(index) else { return nil }
        let bit: UInt16 = 1 << UInt16(index)
        guard (knownMask & bit) != 0 else { return nil }
        return (valueMask & bit) != 0 ? 1 : 0
    }
}

/// 固定时间跨度的块索引，用于对长时采集执行 $O(\log B)$ 快速定位与空闲块跳过。
public struct LogicTimeBlock: Equatable, Sendable {
    public let blockIndex: Int
    public let startNS: Int64
    public let endNS: Int64
    public let transitionStartIndex: Int
    public let transitionEndIndex: Int
    public let entryValueMask: UInt16
    public let entryKnownMask: UInt16
    public let changedUnionMask: UInt16
    public let hasLostData: Bool

    public var transitionCount: Int { max(0, transitionEndIndex - transitionStartIndex) }

    public init(blockIndex: Int, startNS: Int64, endNS: Int64,
                transitionStartIndex: Int, transitionEndIndex: Int,
                entryValueMask: UInt16, entryKnownMask: UInt16,
                changedUnionMask: UInt16, hasLostData: Bool) {
        self.blockIndex = blockIndex
        self.startNS = startNS
        self.endNS = endNS
        self.transitionStartIndex = transitionStartIndex
        self.transitionEndIndex = transitionEndIndex
        self.entryValueMask = entryValueMask
        self.entryKnownMask = entryKnownMask
        self.changedUnionMask = changedUnionMask
        self.hasLostData = hasLostData
    }
}

/// 总线数值进制显示格式。
public enum LogicBusRadix: String, Codable, CaseIterable, Identifiable, Sendable {
    case hex = "十六进制"
    case unsignedDecimal = "无符号十进制"
    case signedDecimal = "有符号十进制"
    case binary = "二进制"

    public var id: Self { self }
}

/// 通道分组定义（用于将多路数字通道按位序组合为并行总线）。
public struct LogicChannelGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// 组成总线的 `TraceSource.id` 列表；`msbFirst == false` 时下标 0 为最低位（LSB），`msbFirst == true` 时下标 0 为最高位（MSB）。
    public var sourceIDs: [Int]
    public var msbFirst: Bool
    public var radix: LogicBusRadix
    public var collapsed: Bool

    public init(id: UUID = UUID(), name: String, sourceIDs: [Int], msbFirst: Bool = false,
                radix: LogicBusRadix = .hex, collapsed: Bool = false) {
        self.id = id
        self.name = name
        self.sourceIDs = sourceIDs
        self.msbFirst = msbFirst
        self.radix = radix
        self.collapsed = collapsed
    }

    public func isValid() -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && (1...16).contains(sourceIDs.count)
            && Set(sourceIDs).count == sourceIDs.count
            && sourceIDs.allSatisfy { (0..<128).contains($0) }
    }

    public func formatValue(_ value: UInt16?) -> String {
        guard let value else { return "X（未知/缺失）" }
        let width = max(1, min(16, sourceIDs.count))
        let mask: UInt16 = width == 16 ? 0xFFFF : ((1 << UInt16(width)) - 1)
        let masked = value & mask
        switch radix {
        case .hex:
            let digits = (width + 3) / 4
            return String(format: "0x%0\(digits)X", masked)
        case .unsignedDecimal:
            return String(masked)
        case .signedDecimal:
            let signBit: UInt16 = 1 << UInt16(width - 1)
            if (masked & signBit) != 0 {
                let signedVal = Int(masked) - (1 << width)
                return String(signedVal)
            }
            return String(masked)
        case .binary:
            var bits = ""
            bits.reserveCapacity(width + 2)
            bits.append("0b")
            for bit in (0..<width).reversed() {
                bits.append(((masked >> UInt16(bit)) & 1) == 1 ? "1" : "0")
            }
            return bits
        }
    }
}

/// 通道分组在某段连续区间内的并行总线数值。
public struct LogicBusSegment: Equatable, Sendable {
    public let startNS: Int64
    public let endNS: Int64
    /// 若组内所有通道在该区间内均已知且无丢失，则为组合后的数值；否则为 `nil`。
    public let value: UInt16?
    public let knownBitMask: UInt16
    public let formattedValue: String
    public var durationNS: Int64 { max(0, endNS - startNS) }
}

/// 边沿搜索方向。
public enum LogicEdgeDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case rising = "上升沿"
    case falling = "下降沿"
    case either = "任意沿"
    public var id: Self { self }
}

/// 边沿搜索命中记录。
public struct LogicEdgeHit: Equatable, Sendable {
    public let timeNS: Int64
    public let channelIndex: Int
    public let source: TraceSource
    public let rising: Bool
    public let blockIndex: Int
}

/// 脉宽筛选条件。
public struct LogicPulseFilter: Equatable, Sendable {
    /// `true` 仅高脉冲，`false` 仅低脉冲，`nil` 高低均包含。
    public var high: Bool?
    public var minWidthNS: Int64?
    public var maxWidthNS: Int64?
    public var window: ClosedRange<Int64>?

    public init(high: Bool? = nil, minWidthNS: Int64? = nil, maxWidthNS: Int64? = nil, window: ClosedRange<Int64>? = nil) {
        self.high = high
        self.minWidthNS = minWidthNS
        self.maxWidthNS = maxWidthNS
        self.window = window
    }
}

/// 经过缺口安全校验的完整脉冲（绝不跨丢失/未知区间合成）。
public struct LogicFilteredPulse: Equatable, Sendable {
    public let channelIndex: Int
    public let source: TraceSource
    public let startNS: Int64
    public let endNS: Int64
    public let high: Bool
    public let startBlockIndex: Int
    public let endBlockIndex: Int

    public var widthNS: Int64 { endNS - startNS }
    public var crossesBlockBoundary: Bool { startBlockIndex != endBlockIndex }
}

/// 单通道多条件触发项。
public enum LogicChannelCondition: String, Codable, CaseIterable, Identifiable, Sendable {
    case dontCare = "X"
    case low = "0"
    case high = "1"
    case rising = "↑"
    case falling = "↓"
    case eitherEdge = "↕"

    public var id: Self { self }

    public var isEdgeCondition: Bool {
        switch self {
        case .rising, .falling, .eitherEdge: return true
        default: return false
        }
    }
}

/// 多条件逻辑触发配置（支持 16 路电平+边沿 AND/OR 组合与最小保持时间）。
public struct LogicMultiTriggerCondition: Codable, Equatable, Sendable {
    /// 键为 `LogicCaptureStore` 内的通道下标（`0..<16`）。
    public var channelConditions: [Int: LogicChannelCondition]
    /// `true` 表示全部激活条件同时满足（AND）；`false` 表示任一激活条件满足（OR）。
    public var requireAll: Bool
    /// 电平条件至少持续的最短时间（ns，默认 0 表示瞬时满足即可）。
    public var minHoldNS: Int64
    /// 是否拒绝在丢失/未知区间内触发（默认 `true`）。
    public var requireNoLostData: Bool

    public init(channelConditions: [Int: LogicChannelCondition], requireAll: Bool = true,
                minHoldNS: Int64 = 0, requireNoLostData: Bool = true) {
        self.channelConditions = channelConditions
        self.requireAll = requireAll
        self.minHoldNS = max(0, minHoldNS)
        self.requireNoLostData = requireNoLostData
    }
}

/// 多条件触发命中结果。
public struct LogicTriggerMatch: Equatable, Sendable {
    public let timeNS: Int64
    public let blockIndex: Int
    public let valueMask: UInt16
    public let changedMask: UInt16
    public let holdDurationNS: Int64
}

/// 逻辑分析仪 2.0 核心存储与查询引擎：16 路时间戳+变化位掩码存储 + 时间块索引 + 丢失区间追踪。
public struct LogicCaptureStore: Sendable {
    public static let maxChannels = 16

    public let channels: [TraceSource]
    public let startNS: Int64
    public let endNS: Int64
    public let availableFromNS: Int64
    public let triggerNS: Int64?
    public let overwritten: Int64
    public let omitted: Int
    public let initialValueMask: UInt16
    public let initialKnownMask: UInt16
    public let transitions: [LogicMaskTransition]
    public let lostRanges: [LogicLostRange]
    public let blockDurationNS: Int64
    public let blocks: [LogicTimeBlock]

    private let sourceIDToIndex: [Int: Int]

    public var hasLostData: Bool { !lostRanges.isEmpty }

    public func channelIndex(for source: TraceSource) -> Int? {
        sourceIDToIndex[source.id]
    }

    public func channelIndex(forSourceID sourceID: Int) -> Int? {
        sourceIDToIndex[sourceID]
    }

    /// 从现有 `TraceFrame` 构建 16 路时间戳+变化位掩码存储与时间块索引。
    public init(frame: TraceFrame, sources: [TraceSource]? = nil, blockDurationNS: Int64? = nil) {
        let resolvedSources: [TraceSource]
        if let sources {
            var seen = Set<Int>()
            resolvedSources = Array(sources.filter { $0.isDigital && seen.insert($0.id).inserted }.prefix(Self.maxChannels))
        } else {
            let eventIDs = Set(frame.events.map(\.source)).filter { $0 >= 0 && $0 < 128 }
            resolvedSources = Array(TraceSource.pins.filter { eventIDs.contains($0.id) }.prefix(Self.maxChannels))
        }

        self.channels = resolvedSources
        var map: [Int: Int] = [:]
        for (idx, src) in resolvedSources.enumerated() { map[src.id] = idx }
        self.sourceIDToIndex = map

        self.startNS = frame.start
        self.endNS = frame.end
        let effectiveAvailable = max(frame.start, frame.availableFrom)
        self.availableFromNS = effectiveAvailable
        self.triggerNS = frame.trigger
        self.overwritten = frame.overwritten
        self.omitted = frame.omitted

        let allChannelMask: UInt16 = resolvedSources.isEmpty
            ? 0
            : (resolvedSources.count == 16 ? 0xFFFF : ((1 << UInt16(resolvedSources.count)) - 1))

        // 构建初态掩码（位于 availableFromNS 处的有效基线）。
        var initVal: UInt16 = 0
        var initKnown: UInt16 = 0
        for (idx, src) in resolvedSources.enumerated() {
            let bit: UInt16 = 1 << UInt16(idx)
            let raw = src.id < frame.initial.count ? frame.initial[src.id] : Int32.min
            if raw == 0 || raw == 1 {
                initKnown |= bit
                if raw == 1 { initVal |= bit }
            }
        }
        self.initialValueMask = initVal
        self.initialKnownMask = initKnown

        // 收集丢失区间：1) 环形缓冲前段覆盖；2) 预览省略；3) 单通道或全通道未知状态区间。
        var builtLost: [LogicLostRange] = []
        if frame.overwritten > 0 || effectiveAvailable > frame.start {
            let lostEnd = min(frame.end, max(effectiveAvailable, frame.start))
            builtLost.append(LogicLostRange(
                startNS: frame.start,
                endNS: lostEnd,
                reason: .bufferOverwritten,
                affectedMask: allChannelMask,
                overwrittenEvents: frame.overwritten,
                omittedEvents: 0
            ))
        }
        if frame.omitted > 0 {
            builtLost.append(LogicLostRange(
                startNS: effectiveAvailable,
                endNS: frame.end,
                reason: .previewOmitted,
                affectedMask: allChannelMask,
                overwrittenEvents: 0,
                omittedEvents: frame.omitted
            ))
        }

        // 将同一时间戳的多路同时翻转聚合为单条 LogicMaskTransition。
        var curVal = initVal
        var curKnown = initKnown
        var unknownStart: [Int64?] = Array(repeating: nil, count: resolvedSources.count)
        for idx in 0..<resolvedSources.count {
            let bit: UInt16 = 1 << UInt16(idx)
            if (initKnown & bit) == 0 {
                unknownStart[idx] = effectiveAvailable
            }
        }

        var builtTransitions: [LogicMaskTransition] = []
        let digitalEvents = frame.events.filter { map[$0.source] != nil && $0.time >= effectiveAvailable && $0.time <= frame.end }
        var i = 0
        while i < digitalEvents.count {
            let t = digitalEvents[i].time
            let prevVal = curVal
            let prevKnown = curKnown
            var j = i
            while j < digitalEvents.count && digitalEvents[j].time == t {
                let ev = digitalEvents[j]
                if let chIdx = map[ev.source] {
                    let bit: UInt16 = 1 << UInt16(chIdx)
                    if ev.value == 0 || ev.value == 1 {
                        if let uStart = unknownStart[chIdx] {
                            if t > uStart {
                                builtLost.append(LogicLostRange(
                                    startNS: uStart, endNS: t, reason: .unknownSignalGap, affectedMask: bit
                                ))
                            }
                            unknownStart[chIdx] = nil
                        }
                        curKnown |= bit
                        if ev.value == 1 { curVal |= bit } else { curVal &= ~bit }
                    } else {
                        if unknownStart[chIdx] == nil {
                            unknownStart[chIdx] = t
                        }
                        curKnown &= ~bit
                        curVal &= ~bit
                    }
                }
                j += 1
            }
            let changed = (curVal ^ prevVal) | (curKnown ^ prevKnown)
            if changed != 0 {
                builtTransitions.append(LogicMaskTransition(
                    timeNS: t,
                    changedMask: changed,
                    valueMask: curVal,
                    knownMask: curKnown
                ))
            }
            i = j
        }
        for idx in 0..<resolvedSources.count {
            if let uStart = unknownStart[idx], frame.end > uStart {
                builtLost.append(LogicLostRange(
                    startNS: uStart, endNS: frame.end, reason: .unknownSignalGap, affectedMask: 1 << UInt16(idx)
                ))
            }
        }

        self.transitions = builtTransitions
        self.lostRanges = builtLost.sorted { ($0.startNS, $0.endNS) < ($1.startNS, $1.endNS) }

        // 构建固定跨度时间块索引，加速长时采集定位与跨块事件检索。
        let totalSpan = max(1, frame.end - frame.start)
        let resolvedBlockNS: Int64
        if let requested = blockDurationNS, requested > 0 {
            resolvedBlockNS = requested
        } else {
            resolvedBlockNS = max(1_000, totalSpan / 64)
        }
        self.blockDurationNS = resolvedBlockNS

        var builtBlocks: [LogicTimeBlock] = []
        let blockCount = max(1, Int((totalSpan + resolvedBlockNS - 1) / resolvedBlockNS))
        builtBlocks.reserveCapacity(blockCount)

        var txCursor = 0
        var blockEntryVal = initVal
        var blockEntryKnown = initKnown

        for b in 0..<blockCount {
            let bStart = frame.start + Int64(b) * resolvedBlockNS
            let bEnd = (b == blockCount - 1) ? frame.end : min(frame.end, bStart + resolvedBlockNS)
            let isLast = (b == blockCount - 1)

            // 推进至首个落在本块内的跳变（正常情况下 txCursor 已经对齐）。
            let startIdx = txCursor
            var unionMask: UInt16 = 0
            var exitVal = blockEntryVal
            var exitKnown = blockEntryKnown

            while txCursor < builtTransitions.count {
                let tx = builtTransitions[txCursor]
                let inside = isLast ? (tx.timeNS <= bEnd) : (tx.timeNS < bEnd)
                if !inside { break }
                unionMask |= tx.changedMask
                exitVal = tx.valueMask
                exitKnown = tx.knownMask
                txCursor += 1
            }

            let blockLost = builtLost.contains { lr in
                lr.endNS > bStart && lr.startNS < bEnd
            }

            builtBlocks.append(LogicTimeBlock(
                blockIndex: b,
                startNS: bStart,
                endNS: bEnd,
                transitionStartIndex: startIdx,
                transitionEndIndex: txCursor,
                entryValueMask: blockEntryVal,
                entryKnownMask: blockEntryKnown,
                changedUnionMask: unionMask,
                hasLostData: blockLost
            ))

            blockEntryVal = exitVal
            blockEntryKnown = exitKnown
        }
        self.blocks = builtBlocks
    }

    // MARK: - 时间块索引快速定位

    /// 二分查找包含 `timeNS` 的时间块下标。
    public func blockIndex(at timeNS: Int64) -> Int? {
        guard !blocks.isEmpty, timeNS >= startNS, timeNS <= endNS else { return nil }
        var low = 0
        var high = blocks.count - 1
        while low < high {
            let mid = (low + high) / 2
            let blk = blocks[mid]
            if timeNS < blk.startNS {
                high = mid - 1
            } else if timeNS >= blk.endNS && mid < blocks.count - 1 {
                low = mid + 1
            } else {
                return mid
            }
        }
        return low
    }

    /// 借助时间块索引以 $O(\log B + \log k)$ 查询任意虚拟时刻的 16 路状态掩码。
    /// 若时刻落在前段覆盖区（`< availableFromNS`）或采集范围之外，返回 `nil`。
    public func state(at timeNS: Int64) -> (valueMask: UInt16, knownMask: UInt16)? {
        guard timeNS >= availableFromNS, timeNS <= endNS, let bIdx = blockIndex(at: timeNS) else { return nil }
        let blk = blocks[bIdx]
        var low = blk.transitionStartIndex
        var high = blk.transitionEndIndex
        while low < high {
            let mid = (low + high) / 2
            if transitions[mid].timeNS <= timeNS {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == blk.transitionStartIndex {
            return (blk.entryValueMask, blk.entryKnownMask)
        }
        let tx = transitions[low - 1]
        return (tx.valueMask, tx.knownMask)
    }

    /// 借助时间块索引获取落入指定时间窗口内的跳变切片。
    public func transitions(in range: ClosedRange<Int64>) -> ArraySlice<LogicMaskTransition> {
        guard !transitions.isEmpty, range.upperBound >= startNS, range.lowerBound <= endNS else {
            return transitions[0..<0]
        }
        let clampedLow = max(startNS, range.lowerBound)
        let clampedHigh = min(endNS, range.upperBound)
        guard clampedLow <= clampedHigh,
              let firstBlock = blockIndex(at: clampedLow),
              let lastBlock = blockIndex(at: clampedHigh) else {
            return transitions[0..<0]
        }
        var lo = blocks[firstBlock].transitionStartIndex
        var hi = blocks[firstBlock].transitionEndIndex
        while lo < hi {
            let mid = (lo + hi) / 2
            if transitions[mid].timeNS < clampedLow { lo = mid + 1 } else { hi = mid }
        }
        let startIdx = lo

        lo = blocks[lastBlock].transitionStartIndex
        hi = blocks[lastBlock].transitionEndIndex
        while lo < hi {
            let mid = (lo + hi) / 2
            if transitions[mid].timeNS <= clampedHigh { lo = mid + 1 } else { hi = mid }
        }
        let endIdx = lo
        guard startIdx <= endIdx else { return transitions[0..<0] }
        return transitions[startIdx..<endIdx]
    }

    /// 判断区间 `(startNS, endNS)` 是否与指定通道掩码的丢失/未知区间重叠。
    public func crossesLostRange(from lhs: Int64, to rhs: Int64, channelMask: UInt16) -> Bool {
        guard rhs > lhs else { return false }
        for lr in lostRanges where (lr.affectedMask & channelMask) != 0 {
            if lr.endNS > lhs && lr.startNS < rhs {
                return true
            }
        }
        return false
    }

    /// 判断单一时刻是否位于丢失/未知区间内。
    public func isTimeInLostRange(_ timeNS: Int64, channelMask: UInt16 = 0xFFFF) -> Bool {
        for lr in lostRanges where (lr.affectedMask & channelMask) != 0 {
            if timeNS >= lr.startNS && timeNS < lr.endNS {
                return true
            }
        }
        return false
    }

    // MARK: - 边沿搜索（利用块级 changedUnionMask 跳过空闲块）

    public func searchEdges(channelIndex: Int, direction: LogicEdgeDirection = .either,
                            in window: ClosedRange<Int64>? = nil, limit: Int? = nil) -> [LogicEdgeHit] {
        guard (0..<channels.count).contains(channelIndex) else { return [] }
        let bit: UInt16 = 1 << UInt16(channelIndex)
        let source = channels[channelIndex]
        let queryLow = max(availableFromNS, window?.lowerBound ?? availableFromNS)
        let queryHigh = min(endNS, window?.upperBound ?? endNS)
        guard queryLow <= queryHigh,
              let firstBlock = blockIndex(at: queryLow),
              let lastBlock = blockIndex(at: queryHigh) else { return [] }

        var hits: [LogicEdgeHit] = []
        for b in firstBlock...lastBlock {
            let blk = blocks[b]
            guard (blk.changedUnionMask & bit) != 0 else { continue }
            var prevVal = blk.entryValueMask
            var prevKnown = blk.entryKnownMask
            for idx in blk.transitionStartIndex..<blk.transitionEndIndex {
                let tx = transitions[idx]
                defer {
                    prevVal = tx.valueMask
                    prevKnown = tx.knownMask
                }
                guard (tx.changedMask & bit) != 0 else { continue }
                guard tx.timeNS >= queryLow && tx.timeNS <= queryHigh else { continue }
                // 仅统计明确已知电平间的真实跳变（0 -> 1 或 1 -> 0），绝不把出入缺口算作边沿。
                guard (prevKnown & bit) != 0 && (tx.knownMask & bit) != 0 else { continue }
                let wasHigh = (prevVal & bit) != 0
                let isHigh = (tx.valueMask & bit) != 0
                guard wasHigh != isHigh else { continue }
                let rising = isHigh
                switch direction {
                case .rising where !rising: continue
                case .falling where rising: continue
                default: break
                }
                hits.append(LogicEdgeHit(timeNS: tx.timeNS, channelIndex: channelIndex, source: source, rising: rising, blockIndex: b))
                if let limit, hits.count >= limit { return hits }
            }
        }
        return hits
    }

    public func edgeCount(channelIndex: Int, direction: LogicEdgeDirection = .either,
                          in window: ClosedRange<Int64>? = nil) -> Int {
        searchEdges(channelIndex: channelIndex, direction: direction, in: window).count
    }

    public func nextEdge(channelIndex: Int, after timeNS: Int64, direction: LogicEdgeDirection = .either) -> LogicEdgeHit? {
        guard timeNS < endNS else { return nil }
        return searchEdges(channelIndex: channelIndex, direction: direction, in: (timeNS + 1)...endNS, limit: 1).first
    }

    public func previousEdge(channelIndex: Int, before timeNS: Int64, direction: LogicEdgeDirection = .either) -> LogicEdgeHit? {
        guard timeNS > availableFromNS else { return nil }
        return searchEdges(channelIndex: channelIndex, direction: direction, in: availableFromNS...(timeNS - 1)).last
    }

    // MARK: - 缺口安全脉宽筛选（绝不跨缺口合成脉冲）

    public func filterPulses(channelIndex: Int, filter: LogicPulseFilter = LogicPulseFilter()) -> [LogicFilteredPulse] {
        guard (0..<channels.count).contains(channelIndex) else { return [] }
        // 若存在预览省略，直接返回空以防跨省略区间合成假脉冲。
        guard omitted == 0 else { return [] }
        let bit: UInt16 = 1 << UInt16(channelIndex)
        let source = channels[channelIndex]

        var result: [LogicFilteredPulse] = []
        var prevKnown = (initialKnownMask & bit) != 0
        var prevHigh = (initialValueMask & bit) != 0
        var edgeStartTime: Int64?
        var edgeStartBlock: Int = 0
        var pulseLevelHigh = false

        for blk in blocks {
            guard (blk.changedUnionMask & bit) != 0 else { continue }
            for idx in blk.transitionStartIndex..<blk.transitionEndIndex {
                let tx = transitions[idx]
                guard (tx.changedMask & bit) != 0 else { continue }
                let nowKnown = (tx.knownMask & bit) != 0
                let nowHigh = (tx.valueMask & bit) != 0

                if !nowKnown {
                    // 进入未知/缺口区：立即打断任何未闭合脉冲，防止跨缺口合成脉冲。
                    edgeStartTime = nil
                    prevKnown = false
                    prevHigh = false
                    continue
                }

                if !prevKnown {
                    // 从未知/缺口恢复：仅建立新基线，不能作为闭合脉冲的结束边沿。
                    edgeStartTime = nil
                    prevKnown = true
                    prevHigh = nowHigh
                    continue
                }

                guard nowHigh != prevHigh else { continue }

                if let startT = edgeStartTime, tx.timeNS > startT {
                    if !crossesLostRange(from: startT, to: tx.timeNS, channelMask: bit) {
                        let width = tx.timeNS - startT
                        let highOK = (filter.high == nil) || (filter.high == pulseLevelHigh)
                        let minOK = (filter.minWidthNS == nil) || (width >= filter.minWidthNS!)
                        let maxOK = (filter.maxWidthNS == nil) || (width <= filter.maxWidthNS!)
                        let winOK = filter.window.map { startT >= $0.lowerBound && tx.timeNS <= $0.upperBound } ?? true
                        if highOK && minOK && maxOK && winOK {
                            result.append(LogicFilteredPulse(
                                channelIndex: channelIndex,
                                source: source,
                                startNS: startT,
                                endNS: tx.timeNS,
                                high: pulseLevelHigh,
                                startBlockIndex: edgeStartBlock,
                                endBlockIndex: blk.blockIndex
                            ))
                        }
                    }
                }

                edgeStartTime = tx.timeNS
                edgeStartBlock = blk.blockIndex
                pulseLevelHigh = nowHigh
                prevHigh = nowHigh
            }
        }
        return result
    }

    // MARK: - 通道分组与并行总线数值

    public func busSegments(for group: LogicChannelGroup, in window: ClosedRange<Int64>? = nil) -> [LogicBusSegment] {
        guard group.isValid() else { return [] }
        let mappedIndices = group.sourceIDs.compactMap { sourceIDToIndex[$0] }
        guard mappedIndices.count == group.sourceIDs.count else { return [] }

        let queryLow = max(startNS, window?.lowerBound ?? startNS)
        let queryHigh = min(endNS, window?.upperBound ?? endNS)
        guard queryLow < queryHigh else { return [] }

        var groupMask: UInt16 = 0
        for chIdx in mappedIndices { groupMask |= (1 << UInt16(chIdx)) }

        func extractBus(valueMask: UInt16, knownMask: UInt16) -> (value: UInt16?, knownBits: UInt16) {
            var busVal: UInt16 = 0
            var busKnown: UInt16 = 0
            let width = mappedIndices.count
            for (pos, chIdx) in mappedIndices.enumerated() {
                let targetBit = group.msbFirst ? (width - 1 - pos) : pos
                let chBit: UInt16 = 1 << UInt16(chIdx)
                if (knownMask & chBit) != 0 {
                    busKnown |= (1 << UInt16(targetBit))
                    if (valueMask & chBit) != 0 {
                        busVal |= (1 << UInt16(targetBit))
                    }
                }
            }
            let fullKnownMask: UInt16 = width == 16 ? 0xFFFF : ((1 << UInt16(width)) - 1)
            return (busKnown == fullKnownMask ? busVal : nil, busKnown)
        }

        var segments: [LogicBusSegment] = []
        var cursor = queryLow

        // 若窗口前段被环形缓冲覆盖，先显式输出未知段。
        if availableFromNS > cursor {
            let cut = min(queryHigh, availableFromNS)
            segments.append(LogicBusSegment(
                startNS: cursor, endNS: cut, value: nil, knownBitMask: 0,
                formattedValue: group.formatValue(nil)
            ))
            cursor = cut
            if cursor >= queryHigh { return segments }
        }

        let startState = state(at: cursor) ?? (initialValueMask, initialKnownMask)
        var curExtracted = extractBus(valueMask: startState.valueMask, knownMask: startState.knownMask)

        for tx in transitions(in: cursor...queryHigh) {
            guard (tx.changedMask & groupMask) != 0 else { continue }
            let nextExtracted = extractBus(valueMask: tx.valueMask, knownMask: tx.knownMask)
            if nextExtracted.value != curExtracted.value || nextExtracted.knownBits != curExtracted.knownBits {
                if tx.timeNS > cursor {
                    segments.append(LogicBusSegment(
                        startNS: cursor, endNS: tx.timeNS,
                        value: curExtracted.value, knownBitMask: curExtracted.knownBits,
                        formattedValue: group.formatValue(curExtracted.value)
                    ))
                }
                cursor = tx.timeNS
                curExtracted = nextExtracted
            }
        }
        if queryHigh > cursor {
            segments.append(LogicBusSegment(
                startNS: cursor, endNS: queryHigh,
                value: curExtracted.value, knownBitMask: curExtracted.knownBits,
                formattedValue: group.formatValue(curExtracted.value)
            ))
        }
        return segments
    }

    // MARK: - 多条件触发求值

    public func evaluateTrigger(_ condition: LogicMultiTriggerCondition,
                                in window: ClosedRange<Int64>? = nil) -> [LogicTriggerMatch] {
        let activeConditions = condition.channelConditions.filter {
            (0..<channels.count).contains($0.key) && $0.value != .dontCare
        }.sorted { $0.key < $1.key }
        guard !activeConditions.isEmpty else { return [] }

        let queryLow = max(availableFromNS, window?.lowerBound ?? availableFromNS)
        let queryHigh = min(endNS, window?.upperBound ?? endNS)
        guard queryLow <= queryHigh,
              let firstBlock = blockIndex(at: queryLow),
              let lastBlock = blockIndex(at: queryHigh) else { return [] }

        var relevantMask: UInt16 = 0
        for (ch, _) in activeConditions { relevantMask |= (1 << UInt16(ch)) }

        func matchesPostTriggerState(valueMask: UInt16, knownMask: UInt16, triggerValueMask: UInt16) -> Bool {
            func singleHold(ch: Int, cond: LogicChannelCondition) -> Bool {
                let bit: UInt16 = 1 << UInt16(ch)
                guard (knownMask & bit) != 0 else { return false }
                let high = (valueMask & bit) != 0
                switch cond {
                case .dontCare: return true
                case .high, .rising: return high
                case .low, .falling: return !high
                case .eitherEdge: return high == ((triggerValueMask & bit) != 0)
                }
            }
            if condition.requireAll {
                return activeConditions.allSatisfy { singleHold(ch: $0.key, cond: $0.value) }
            } else {
                return activeConditions.contains { singleHold(ch: $0.key, cond: $0.value) }
            }
        }

        func matchesTransition(prevVal: UInt16, prevKnown: UInt16, tx: LogicMaskTransition) -> Bool {
            func singleMatch(ch: Int, cond: LogicChannelCondition) -> Bool {
                let bit: UInt16 = 1 << UInt16(ch)
                guard (tx.knownMask & bit) != 0 else { return false }
                let nowHigh = (tx.valueMask & bit) != 0
                switch cond {
                case .dontCare:
                    return true
                case .low:
                    return !nowHigh
                case .high:
                    return nowHigh
                case .rising:
                    guard (tx.changedMask & bit) != 0, (prevKnown & bit) != 0 else { return false }
                    return ((prevVal & bit) == 0) && nowHigh
                case .falling:
                    guard (tx.changedMask & bit) != 0, (prevKnown & bit) != 0 else { return false }
                    return ((prevVal & bit) != 0) && !nowHigh
                case .eitherEdge:
                    guard (tx.changedMask & bit) != 0, (prevKnown & bit) != 0 else { return false }
                    return ((prevVal & bit) != 0) != nowHigh
                }
            }
            if condition.requireAll {
                return activeConditions.allSatisfy { singleMatch(ch: $0.key, cond: $0.value) }
            } else {
                return activeConditions.contains { singleMatch(ch: $0.key, cond: $0.value) }
            }
        }

        func computeHoldDuration(fromIndex idx: Int, startTime: Int64, triggerValueMask: UInt16) -> Int64 {
            var nextIdx = idx + 1
            while nextIdx < transitions.count {
                let nextTx = transitions[nextIdx]
                if nextTx.timeNS > queryHigh { break }
                if (nextTx.changedMask & relevantMask) != 0 {
                    if !matchesPostTriggerState(valueMask: nextTx.valueMask, knownMask: nextTx.knownMask, triggerValueMask: triggerValueMask) {
                        return nextTx.timeNS - startTime
                    }
                }
                nextIdx += 1
            }
            return queryHigh - startTime
        }

        var matches: [LogicTriggerMatch] = []
        for b in firstBlock...lastBlock {
            let blk = blocks[b]
            guard (blk.changedUnionMask & relevantMask) != 0 else { continue }
            var prevVal = blk.entryValueMask
            var prevKnown = blk.entryKnownMask
            for idx in blk.transitionStartIndex..<blk.transitionEndIndex {
                let tx = transitions[idx]
                defer {
                    prevVal = tx.valueMask
                    prevKnown = tx.knownMask
                }
                guard (tx.changedMask & relevantMask) != 0 else { continue }
                guard tx.timeNS >= queryLow && tx.timeNS <= queryHigh else { continue }
                if condition.requireNoLostData && isTimeInLostRange(tx.timeNS, channelMask: relevantMask) {
                    continue
                }
                guard matchesTransition(prevVal: prevVal, prevKnown: prevKnown, tx: tx) else { continue }

                let hold = computeHoldDuration(fromIndex: idx, startTime: tx.timeNS, triggerValueMask: tx.valueMask)
                if condition.minHoldNS > 0 {
                    guard hold >= condition.minHoldNS else { continue }
                    if condition.requireNoLostData && crossesLostRange(from: tx.timeNS, to: tx.timeNS + condition.minHoldNS, channelMask: relevantMask) {
                        continue
                    }
                }
                matches.append(LogicTriggerMatch(
                    timeNS: tx.timeNS,
                    blockIndex: b,
                    valueMask: tx.valueMask,
                    changedMask: tx.changedMask,
                    holdDurationNS: hold
                ))
            }
        }
        return matches
    }

    // MARK: - 缺口安全 VCD 导出

    /// 导出标准 IEEE 1364 VCD 字符串：保留同时翻转时间戳、明确写入丢失区间注释，并在前段覆盖或未知缺口处输出 `x`。
    public func exportVCD(groups: [LogicChannelGroup] = []) -> String {
        guard !channels.isEmpty else { return "" }
        var lines: [String] = []
        lines.append("$version STM32F407 Studio Logic Analyzer 2.0 $end")
        lines.append("$timescale 1ns $end")
        let lostSummary = lostRanges.map { "\($0.reason.rawValue):\($0.startNS)-\($0.endNS)" }.joined(separator: ";")
        lines.append("$comment overwritten=\(overwritten) available_from_ns=\(availableFromNS) omitted=\(omitted) trigger_ns=\(triggerNS ?? -1) lost_ranges=\(lostSummary.isEmpty ? "none" : lostSummary) $end")
        if !groups.isEmpty {
            let groupSummary = groups.filter { $0.isValid() }.map { "\($0.name)(\($0.sourceIDs.count)b)" }.joined(separator: ",")
            if !groupSummary.isEmpty {
                lines.append("$comment groups=\(groupSummary) $end")
            }
        }
        lines.append("$scope module logic $end")
        let ids = channels.indices.map { "c\($0)" }
        for (idx, src) in channels.enumerated() {
            lines.append("$var wire 1 \(ids[idx]) \(src.name) $end")
        }
        lines.append("$upscope $end")
        lines.append("$enddefinitions $end")

        var lastTime = startNS
        lines.append("#\(startNS)")
        lines.append("$dumpvars")
        let hasLeadingOverwrite = overwritten > 0 || availableFromNS > startNS
        for idx in channels.indices {
            if hasLeadingOverwrite {
                lines.append("x\(ids[idx])")
            } else {
                let bit: UInt16 = 1 << UInt16(idx)
                let sym = (initialKnownMask & bit) == 0 ? "x" : ((initialValueMask & bit) != 0 ? "1" : "0")
                lines.append("\(sym)\(ids[idx])")
            }
        }
        lines.append("$end")

        // 若前段存在环形缓冲覆盖，则在 availableFromNS 恢复已知基线。
        if hasLeadingOverwrite && availableFromNS <= endNS {
            if availableFromNS != lastTime {
                lastTime = availableFromNS
                lines.append("#\(availableFromNS)")
            }
            for idx in channels.indices {
                let bit: UInt16 = 1 << UInt16(idx)
                let sym = (initialKnownMask & bit) == 0 ? "x" : ((initialValueMask & bit) != 0 ? "1" : "0")
                lines.append("\(sym)\(ids[idx])")
            }
        }

        for tx in transitions {
            if tx.timeNS != lastTime {
                lastTime = tx.timeNS
                lines.append("#\(tx.timeNS)")
            }
            for idx in channels.indices {
                let bit: UInt16 = 1 << UInt16(idx)
                guard (tx.changedMask & bit) != 0 else { continue }
                let sym = (tx.knownMask & bit) == 0 ? "x" : ((tx.valueMask & bit) != 0 ? "1" : "0")
                lines.append("\(sym)\(ids[idx])")
            }
        }

        if endNS > lastTime {
            lines.append("#\(endNS)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
