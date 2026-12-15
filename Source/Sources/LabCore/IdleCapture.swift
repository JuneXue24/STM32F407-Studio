import Foundation

/// An IDLE observation is a candidate RTU frame. CRC alone cannot confirm protocol timing.
public enum IdleCRC: Equatable, Sendable {
    case valid(UInt16)
    case mismatch(received: UInt16, calculated: UInt16)
    case tooShort, truncated, rejected

    init(bytes: Data, count: Int, rejected: Int) {
        guard rejected == 0 else { self = .rejected; return }
        guard count == bytes.count else { self = .truncated; return }
        guard count >= 4 else { self = .tooShort; return }
        let tail = bytes.suffix(2)
        let received = UInt16(tail[tail.startIndex]) | UInt16(tail[tail.startIndex + 1]) << 8
        let calculated = IdleFrame.crc16(Data(bytes.dropLast(2)))
        self = received == calculated ? .valid(received) : .mismatch(received: received, calculated: calculated)
    }

    fileprivate var columns: [String] {
        func hex(_ value: UInt16) -> String { String(format: "0x%04X", Int(value)) }
        switch self {
        case .valid(let value): return ["ok", hex(value), hex(value)]
        case .mismatch(let rx, let expected): return ["mismatch", hex(rx), hex(expected)]
        case .tooShort: return ["short", "", ""]
        case .truncated: return ["truncated", "", ""]
        case .rejected: return ["rejected", "", ""]
        }
    }
}

public enum IdleFilter: String, CaseIterable, Sendable {
    case all = "全部帧", valid = "CRC 正确", mismatch = "CRC 错误", unchecked = "未校验"

    func matches(_ result: IdleCRC) -> Bool {
        switch result {
        case .valid: return self == .all || self == .valid
        case .mismatch: return self == .all || self == .mismatch
        default: return self == .all || self == .unchecked
        }
    }
}

public extension SerialDMAState {
    var overwrittenFrames: Int { (frames.last?.id ?? 1) - 1 }

    func idleFrames(matching filter: IdleFilter) -> [IdleFrame] {
        frames.filter { filter.matches($0.crc) }
    }

    /// Preserve the original sequence even when timestamps coincide or a filter skips records.
    func idleCSV(matching filter: IdleFilter = .all) -> String {
        var result = "sequence,uart,controller,stream,idle_ns,last_byte_ns,delay_ns,ndtr,idle_ie,bytes,captured_bytes,rejected_requests,overwritten_total,rtu_crc,received_crc,calculated_crc,hex\r\n"
        for frame in idleFrames(matching: filter).reversed() {
            var row: [String] = [String(frame.id), String(uart), String(stream.controller),
                                 String(frame.stream), String(frame.time)]
            row.append(frame.lastByteTime.map { String($0) } ?? "")
            row.append(frame.observationDelay.map { String($0) } ?? "")
            row += [String(frame.remaining), frame.interruptEnabled ? "1" : "0",
                    String(frame.count), String(frame.bytes.count)]
            row.append(frame.rejectedRequests.map { String($0) } ?? "")
            row.append(String(overwrittenFrames))
            row += frame.crc.columns
            row.append(SerialBytes.hex(frame.bytes))
            result += row.joined(separator: ",") + "\r\n"
        }
        return result
    }
}

public extension IdleFrame {
    /// At the demo's 115200 baud, allow one extra 8N1 character for IDLE and a
    /// millisecond for the handler. Round to 10 ms steps, without changing the UART.
    static func suggestedAdvanceMS(byteCount: Int) -> Int {
        SerialAdvance(byteCount: byteCount, settings: nil).milliseconds
    }

    /// Eight distinct 256-byte blocks. Deliberately exceed the preview and, on
    /// the 16-byte demo ring, the entire DMA event history.
    static let stressBurst = Data((0..<2048).map { UInt8(truncatingIfNeeded: $0 ^ ($0 >> 8)) })

    /// Read holding registers response with 125 registers containing 0...124.
    static let longResponse: Data = {
        var bytes = Data([1, 3, 250])
        for value in 0..<125 { bytes.append(contentsOf: [0, UInt8(value)]) }
        let checksum = crc16(bytes)
        bytes.append(UInt8(truncatingIfNeeded: checksum))
        bytes.append(UInt8(checksum >> 8))
        return bytes
    }()
}
