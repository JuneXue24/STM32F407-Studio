import Foundation

/// Read-only settings from the selected Renode UART. BRR is shown verbatim,
/// and the baud rate comes from the model, without assuming a host clock.
public struct SerialTiming: Sendable {
    public let divider: UInt16
    public let baud: Int?
    public let dataBits: Int
    public let parity: String
    public let stopHalfBits: Int
    public var halfBitsPerCharacter: Int {
        2 + 2 * (dataBits + (parity == "N" ? 0 : 1)) + stopHalfBits
    }
    public var format: String {
        let stop = stopHalfBits.isMultiple(of: 2) ? String(stopHalfBits / 2) : "\(stopHalfBits / 2).5"
        return "\(dataBits)\(parity)\(stop)"
    }

    init(_ report: String) throws {
        let fields = report.split(separator: " ")
        guard fields.count == 4, let divider = UInt16(fields[0]), let cr1 = UInt32(fields[1]),
              let cr2 = UInt32(fields[2]), let rate = UInt32(fields[3]) else {
            throw LabFailure("串口时序参数无效。")
        }
        self.divider = divider
        baud = rate == 0 || divider < 16 ? nil : Int(rate)
        let parityEnabled = cr1 & (1 << 10) != 0
        dataBits = (cr1 & (1 << 12) != 0 ? 9 : 8) - (parityEnabled ? 1 : 0)
        parity = !parityEnabled ? "N" : (cr1 & (1 << 9) != 0 ? "O" : "E")
        stopHalfBits = [2, 1, 4, 3][Int((cr2 >> 12) & 3)]
    }
}

public struct SerialAdvance: Sendable {
    public let milliseconds: Int
    public let capped: Bool
    public let estimatedBaud: Int
    public let fallback: Bool

    public init(byteCount: Int, settings: SerialTiming?) {
        let rate = settings?.baud ?? 115_200
        let halfBits = settings?.baud == nil ? 20 : (settings?.halfBitsPerCharacter ?? 20)
        let count = min(4096, max(0, byteCount))
        // Include one idle character, round up, then leave 1 ms for the handler.
        let elapsed = ((count + 1) * halfBits * 500 + rate - 1) / rate + 1
        let rounded = ((elapsed + 9) / 10) * 10
        milliseconds = min(10_000, rounded)
        capped = rounded > 10_000
        estimatedBaud = rate
        fallback = settings?.baud == nil
    }
}

public extension LabSession {
    func serialTiming(_ uart: Int) throws -> SerialTiming {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        return try SerialTiming(tagged("sysbus.rx\(uart) LineSettings", "LINE_"))
    }
}
