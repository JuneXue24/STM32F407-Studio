import Foundation

public struct NORErase {
    public let opcode: UInt8
    public let address: Int
    public let range: Range<Int>
    public let durationUS: Int
    public let changed: Int?
    public let capacity: Int
    public var busy: Bool { changed == nil }

    public static func region(opcode: UInt8, address: Int, capacity: Int = NORFlashModel.w25q64.capacityBytes) -> Range<Int>? {
        guard (0..<capacity).contains(address) else { return nil }
        let size: Int
        switch opcode {
        case 0x20: size = 4096
        case 0x52: size = 32768
        case 0xd8: size = 65536
        case 0xc7, 0x60: size = capacity
        default: return nil
        }
        let start = address & ~(size - 1)
        return start..<(start + size)
    }

    public init?(_ report: String, capacity: Int = NORFlashModel.w25q64.capacityBytes) {
        let fields = report.split(separator: " ")
        guard fields.count >= 4, let op = UInt8(fields[1], radix: 16),
              let start = Int(fields[2], radix: 16), let duration = Int(fields[3]), duration > 0,
              let span = Self.region(opcode: op, address: start, capacity: capacity) else { return nil }
        if fields[0] == "BUSY" && fields.count == 4 {
            changed = nil
        } else if fields[0] == "DONE", fields.count == 5,
                  let n = Int(fields[4]), (0...span.count).contains(n) {
            changed = n
        } else { return nil }
        opcode = op
        address = start
        range = span
        durationUS = duration
        self.capacity = capacity
    }

    // Verify the current image, not the historical contents immediately after erase.
    public func verify(_ image: Data) -> NORVerification? {
        guard !busy, image.count == capacity else { return nil }
        return image.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var failures = 0
            var first: Int?
            for i in range where bytes[i] != 255 {
                failures += 1
                if first == nil { first = i }
            }
            return NORVerification(checked: range.count, failures: failures, first: first)
        }
    }
}

public struct NORVerification {
    public let checked: Int
    public let failures: Int
    public let first: Int?
}

public extension NORProgram {
    // Compare actual programmed bytes with the request. NOR programming cannot set a cleared bit.
    var verification: NORVerification? {
        guard let payload else { return nil }
        var failures = 0
        var first: Int?
        for i in payload.indices {
            let offset = (address + i) & 255
            if after[offset] != payload[i] {
                failures += 1
                if first == nil { first = base + offset }
            }
        }
        return NORVerification(checked: payload.count, failures: failures, first: first)
    }
}

public extension NORTransaction {
    var eraseRange: Range<Int>? {
        guard opcode == 0x60 || opcode == 0xc7 || address != nil else { return nil }
        return NORErase.region(opcode: opcode, address: address ?? 0, capacity: capacity)
    }
    func verifyRead(_ image: Data) -> NORVerification? {
        guard (opcode == 3 || opcode == 11), !rejected, image.count == capacity,
              address != nil, payloadCount > 0 else { return nil }
        let data = payload
        guard !data.isEmpty else { return nil }
        var failures = 0
        var first: Int?
        for i in data.indices {
            guard let target = destination(i) else { return nil }
            if data[i] != image[target] {
                failures += 1
                if first == nil { first = target }
            }
        }
        return NORVerification(checked: data.count, failures: failures, first: first)
    }
}

public extension LabSession {
    func norErase() throws -> NORErase? {
        guard !running else { throw LabFailure("请暂停后查看擦除记录。") }
        let report = try tagged("sysbus.spi1.nor EraseReport", "ERASE_")
        if report == "NONE" { return nil }
        guard let info = NORErase(report, capacity: settings.norModel.capacityBytes) else { throw LabFailure("擦除记录格式错误。") }
        return info
    }
}
