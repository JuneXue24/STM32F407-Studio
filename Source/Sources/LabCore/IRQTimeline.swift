import Foundation

public struct IRQEvent: Identifiable, Sendable {
    public let id, vector, depth: Int
    public let time: Int64
    public let duration: Int64?

    public var name: String {
        if vector >= 16 { return IRQState(id: vector - 16, enabled: true, pending: false, active: true, priority: 0).name }
        return [2:"NMI", 3:"HardFault", 4:"MemManage", 5:"BusFault", 6:"UsageFault",
                11:"SVCall", 12:"DebugMon", 14:"PendSV", 15:"SysTick"][vector] ?? "异常 \(vector)"
    }
}

public struct IRQTimeline: Sendable {
    public let recording: Bool
    public let dropped: Int
    public let events: [IRQEvent]

    init(_ data: String) throws {
        let rows = data.split(whereSeparator: \.isNewline)
        let header = rows.first?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        guard header.count == 2, ["0","1"].contains(header[0]), let lost = Int(header[1]),
              lost >= 0, lost <= Int.max - 256, rows.count <= 257 else { throw LabFailure("中断记录头无效") }
        recording = header[0] == "1"
        dropped = lost
        events = try rows.dropFirst().enumerated().map { index, row in
            let fields = row.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 4, let time = Int64(fields[0]), time >= 0,
                  let vector = Int(fields[1]), (2...97).contains(vector),
                  let depth = Int(fields[2]), (1...96).contains(depth),
                  let elapsed = Int64(fields[3]), elapsed >= -1, elapsed <= time else {
                throw LabFailure("中断事件数据无效")
            }
            return IRQEvent(id: lost + index, vector: vector, depth: depth, time: time,
                            duration: elapsed < 0 ? nil : elapsed)
        }
    }
}

extension LabSession {
    public func irqTimeline() throws -> IRQTimeline {
        _ = try tagged("sysbus.trace IRQSnapshot", "IRQ_")
        return try IRQTimeline(String(contentsOf: directory.appendingPathComponent("trace.irq"), encoding: .utf8))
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
