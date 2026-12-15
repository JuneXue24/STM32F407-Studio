import Foundation

/// The physical destinations validated by the DMA observer during this frame.
/// A later frame or a CPU store can change SRAM independently of this record.
public struct IdleLayout: Sendable {
    public let bases: [UInt32]
    public let capacity: Int
    public let start: Int
    public var period: Int { bases.count * capacity }

    init(_ descriptor: Substring) throws {
        let fields = descriptor.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 4, let m0 = UInt32(fields[0]), let m1 = UInt32(fields[1]),
              let size = Int(fields[2]), (1...65535).contains(size), let first = Int(fields[3]) else {
            throw LabFailure("IDLE 缓冲区描述无效。")
        }
        let addresses = m1 == 0 ? [m0] : [m0, m1]
        guard addresses.allSatisfy({ Board.sram.contains($0) && size <= Int(Board.sram.upperBound - $0) }),
              m1 == 0 || abs(Int(m1) - Int(m0)) >= size,
              (0..<(size * addresses.count)).contains(first) else {
            throw LabFailure("IDLE 缓冲区越界、重叠或起点无效。")
        }
        bases = addresses
        capacity = size
        start = first
    }
}

public struct IdleWrite: Identifiable, Sendable {
    /// The zero-based offset in the original receive order.
    public let id: Int
    public let value: UInt8
    public let bank, index: Int
    public let address: UInt32
    /// The next byte in the same frame that replaced this byte, if any.
    public let replacedBy: Int?
}

public extension IdleFrame {
    var writes: [IdleWrite] {
        guard let layout else { return [] }
        return bytes.enumerated().map { offset, byte in
            let position = (layout.start + offset) % layout.period
            let bank = position / layout.capacity
            let index = position % layout.capacity
            let next = offset + layout.period
            return IdleWrite(id: offset, value: byte, bank: bank, index: index,
                             address: layout.bases[bank] + UInt32(index),
                             replacedBy: next < count ? next : nil)
        }
    }

    func writesCSV(uart: Int) -> String {
        var csv = "uart,frame_sequence,frame_bytes,captured_bytes,frame_offset,byte,bank,bank_index,address,replaced_by_offset\r\n"
        for write in writes {
            let row = [String(uart), String(id), String(count), String(bytes.count), String(write.id),
                       String(format: "0x%02X", Int(write.value)), String(write.bank), String(write.index),
                       String(format: "0x%08X", write.address), write.replacedBy.map { String($0) } ?? ""]
            csv += row.joined(separator: ",") + "\r\n"
        }
        return csv
    }
}
