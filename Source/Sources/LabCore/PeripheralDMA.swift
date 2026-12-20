import Foundation

/// 外设总线 DMA 联动归属总线类型。
public enum PeripheralDMABus: String, Equatable, Sendable {
    case usart1 = "USART1"
    case usart2 = "USART2"
    case spi1 = "SPI1"
    case i2c1 = "I2C1"
    case i2c2 = "I2C2"
    case mem2mem = "MEM2MEM"
}

/// 总线事务与 DMA 计数的同序号关联记录。
public struct BusDMATransaction: Equatable, Sendable {
    public let sequence: Int
    public let bus: PeripheralDMABus
    public let stream: Int
    public let phase: String
    public let dmaCount: Int
    public let remaining: Int
    public let lastByte: UInt8?
    public let note: String

    public init(
        sequence: Int,
        bus: PeripheralDMABus,
        stream: Int,
        phase: String,
        dmaCount: Int,
        remaining: Int,
        lastByte: UInt8?,
        note: String
    ) {
        self.sequence = sequence
        self.bus = bus
        self.stream = stream
        self.phase = phase
        self.dmaCount = dmaCount
        self.remaining = remaining
        self.lastByte = lastByte
        self.note = note
    }
}

/// 单个 DMA 控制器的总线事务关联日志快照。
public struct BusDMAJournalSnapshot: Equatable, Sendable {
    public let controller: Int
    public let entries: [BusDMATransaction]

    public func entries(for bus: PeripheralDMABus) -> [BusDMATransaction] {
        entries.filter { $0.bus == bus }
    }

    /// 解析 `BUSDMA_<controller>|<seq>,<bus>,<stream>,<phase>,<dmaCount>,<rem>,<lastByte>,<note>;...`
    public static func parse(_ raw: String) throws -> BusDMAJournalSnapshot {
        let cleaned = raw.hasPrefix("BUSDMA_") ? String(raw.dropFirst(7)) : raw
        let parts = cleaned.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let controller = Int(parts[0]), (1...2).contains(controller) else {
            throw LabFailure("总线 DMA 关联日志头部无效。")
        }
        let body = String(parts[1])
        if body == "-" || body.isEmpty {
            return BusDMAJournalSnapshot(controller: controller, entries: [])
        }
        var items: [BusDMATransaction] = []
        for token in body.split(separator: ";", omittingEmptySubsequences: true) {
            let f = token.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 8,
                  let seq = Int(f[0]), seq > 0,
                  let bus = PeripheralDMABus(rawValue: String(f[1])),
                  let stream = Int(f[2]), (0...7).contains(stream),
                  let count = Int(f[4]), count >= 0,
                  let rem = Int(f[5]), rem >= 0,
                  let lastRaw = Int(f[6]), lastRaw >= -1, lastRaw <= 255 else {
                throw LabFailure("总线 DMA 关联日志记录格式无效。")
            }
            items.append(BusDMATransaction(
                sequence: seq,
                bus: bus,
                stream: stream,
                phase: String(f[3]),
                dmaCount: count,
                remaining: rem,
                lastByte: lastRaw >= 0 ? UInt8(lastRaw) : nil,
                note: String(f[7])
            ))
        }
        return BusDMAJournalSnapshot(controller: controller, entries: items)
    }
}

/// 核对 UART、SPI、I²C 联动 DMA 关联序号、缓存长度、末字节、撤销与重复完成中断守卫。
public enum BusDMACorrelator {
    /// 验证关联序号严格单调递增。
    public static func verifyMonotonicSequences(_ entries: [BusDMATransaction]) -> Bool {
        guard !entries.isEmpty else { return false }
        for i in 1..<entries.count {
            if entries[i].sequence <= entries[i - 1].sequence { return false }
        }
        return true
    }

    /// 核对指定总线与数据流的完成事件次数精确匹配预期（禁止重复完成中断）。
    public static func verifyExactCompletions(
        _ entries: [BusDMATransaction],
        bus: PeripheralDMABus,
        stream: Int,
        tcPhase: String,
        expectedCount: Int
    ) -> Bool {
        let tcCount = entries.filter { $0.bus == bus && $0.stream == stream && $0.phase == tcPhase }.count
        return tcCount == expectedCount
    }

    /// 核对指定阶段关联的缓存长度与末字节。
    public static func verifyBufferAndLastByte(
        _ entries: [BusDMATransaction],
        bus: PeripheralDMABus,
        phase: String,
        expectedLength: Int,
        expectedLastByte: UInt8
    ) -> Bool {
        entries.contains {
            $0.bus == bus
                && $0.phase == phase
                && $0.dmaCount == expectedLength
                && $0.lastByte == expectedLastByte
        }
    }

    /// 核对中途撤销请求：存在 ABORT 且剩余计数 > 0，且该次撤销后未产生虚假 TC 完成事件。
    public static func verifyMidTransferRevoke(
        _ entries: [BusDMATransaction],
        bus: PeripheralDMABus,
        stream: Int,
        tcPhase: String
    ) -> Bool {
        let filtered = entries.filter { $0.bus == bus && $0.stream == stream }
        guard let abortIdx = filtered.lastIndex(where: { $0.phase == "ABORT" && $0.note == "mid_transfer_disable" }) else {
            return false
        }
        let abortEntry = filtered[abortIdx]
        guard abortEntry.remaining > 0 else { return false }
        let trailingTC = filtered[(abortIdx + 1)...].contains { $0.phase == tcPhase }
        return !trailingTC
    }
}

public extension LabSession {
    /// 读取指定 DMA 控制器（1 或 2）的总线事务与 DMA 计数关联日志。
    func busDMAJournal(_ controller: Int) throws -> BusDMAJournalSnapshot {
        guard (1...2).contains(controller) else { throw LabFailure("DMA 控制器编号无效（仅支持 1 或 2）。") }
        let device = controller == 2 ? "rx1" : "rx2"
        let raw = try tagged("sysbus.\(device) BusDMAJournal", "BUSDMA_")
        return try BusDMAJournalSnapshot.parse(raw)
    }
}
