import Foundation

public struct DMAFlowEvent: Identifiable, Sendable {
    public let id: Int
    public let time: Int64
    public let stream: DMAStream
    public let mode, action: String
    public let remaining, bank: Int
    public let source, target: UInt32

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

public struct DMAFlow: Sendable {
    public let recording: Bool
    public let dropped: Int
    public let events: [DMAFlowEvent]
    static let csvHeader = "sequence,time_ns,controller,stream,mode,action,ndtr,bank,source,target,irq,overwritten_total"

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

public extension LabSession {
    func dmaFlow() throws -> DMAFlow {
        _ = try tagged("sysbus.trace DMASnapshot", "FLOW_")
        return try DMAFlow(String(contentsOf: directory.appendingPathComponent("trace.dma"), encoding: .utf8))
    }
}
