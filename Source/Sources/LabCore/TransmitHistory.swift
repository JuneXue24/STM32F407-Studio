import Foundation

/// One arm attempt on the modeled USART TX stream. Events use simulation ns.
public struct TransmitAttempt: Identifiable, Sendable {
    public let id: Int
    public let phase: SerialTransmit.Phase
    public let total, moved: Int
    public let origin, control: UInt32
    public let start: Int64
    public let first, end: Int64?
    public let bytes: Data
    public var waitNS: Int64? { first.map { $0 - start } }
    public var channel: UInt32 { control >> 25 & 7 }
    public var increment: Bool { control & 1024 != 0 }

    init(_ row: Substring) throws {
        let f = row.split(separator: " ")
        guard f.count == 10, let id = Int(f[0]), id > 0,
              let phase = SerialTransmit.Phase(rawValue: String(f[1])), phase != .none,
              let total = UInt16(f[2]), let moved = UInt16(f[3]), moved <= total,
              let origin = UInt32(f[4]), let cr = UInt32(f[5]), cr & 0xc1 == 0x41,
              let start = Int64(f[6]), start >= 0, let first = Int64(f[7]), let end = Int64(f[8]),
              moved == 0 ? first == -1 : first >= start,
              phase == .active ? end == -1 : end >= max(start, first),
              phase != .done || (total > 0 && moved == total) else {
            throw LabFailure("发送历史的状态、字节数或时间无效。")
        }
        let data = try LineEnding.none.decodeHex(f[9] == "-" ? "" : String(f[9]), maximum: 256)
        guard data.count == min(Int(moved),256) else { throw LabFailure("发送历史的预览长度无效。") }
        self.id = id
        self.phase = phase
        self.total = Int(total)
        self.moved = Int(moved)
        self.origin = origin
        control = cr
        self.start = start
        self.first = first < 0 ? nil : first
        self.end = end < 0 ? nil : end
        bytes = data
    }
}

public struct TransmitHistory: Sendable {
    public let uart: Int
    public let attempts: [TransmitAttempt]
    public var dropped: Int { (attempts.first?.id ?? 1) - 1 }

    public init(uart: Int, report: String) throws {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        self.uart = uart
        if report == "-" { attempts = []; return }
        let rows = report.split(separator: "|", omittingEmptySubsequences: false)
        guard rows.count <= 32 else { throw LabFailure("发送历史超过 32 次。") }
        let values = try rows.map(TransmitAttempt.init)
        for (previous, next) in zip(values, values.dropFirst()) {
            guard previous.id == next.id - 1, let end = previous.end, end <= next.start else {
                throw LabFailure("发送历史的顺序或时间不连续。")
            }
        }
        attempts = values
    }

    public func csv() -> String {
        var text = "uart,controller,stream,sequence,phase,channel,minc,origin,control,requested_bytes,moved_bytes,captured_bytes,start_ns,first_write_ns,wait_ns,end_ns,overwritten_total,hex\r\n"
        for item in attempts {
            var fields = [String(uart), String(3 - uart), String(8 - uart), String(item.id), item.phase.rawValue,
                          String(item.channel), item.increment ? "1" : "0", hex(item.origin), hex(item.control)]
            fields += [String(item.total),String(item.moved),String(item.bytes.count),String(item.start)]
            fields += [item.first.map { String($0) } ?? "", item.waitNS.map { String($0) } ?? "",
                       item.end.map { String($0) } ?? "", String(dropped), SerialBytes.hex(item.bytes)]
            text += fields.joined(separator: ",") + "\r\n"
        }
        return text
    }
}

public extension LabSession {
    func transmitHistory(_ uart: Int) throws -> TransmitHistory {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        return try TransmitHistory(uart: uart, report: tagged("sysbus.rx\(uart) TransmitHistory", "TXLOG_"))
    }
}
