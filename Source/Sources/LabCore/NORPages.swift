import Foundation

public struct NORProgram {
    public let address: Int
    public let count: Int
    public let before: Data
    public let after: Data
    public let payload: Data?
    public var base: Int { address & ~255 }
    public var wraps: Bool { count > 256 - (address & 255) }
    public var changed: [Int] { (0..<256).filter { before[$0] != after[$0] } }

    public init?(_ report: String, capacity: Int = NORFlashModel.w25q64.capacityBytes) {
        let fields = report.split(separator: " ")
        guard (4...5).contains(fields.count), let start = Int(fields[0], radix: 16),
              (0..<capacity).contains(start), let length = Int(fields[1]), length > 0,
              fields[2].count == 512, fields[3].count == 512,
              let old = try? LineEnding.none.decodeHex(String(fields[2]), maximum: 256),
              let new = try? LineEnding.none.decodeHex(String(fields[3]), maximum: 256) else { return nil }
        address = start
        count = length
        if fields.count == 5 {
            guard length <= 256, fields[4].count == length * 2,
                  let data = try? LineEnding.none.decodeHex(String(fields[4]), maximum: 256) else { return nil }
            payload = data
        } else { payload = nil }
        before = old
        after = new
    }
}

public struct NORTransaction {
    public let rawEvent: String
    public let trailingBits: Int
    public let timestamp: Int64
    public let opcode: UInt8
    public let address: Int?
    public let length: Int
    public let tx: Data
    public let rx: Data
    public let result: String
    public let gpioMode: Int?
    public let capacity: Int
    public var isTransfer: Bool { opcode == 2 || opcode == 3 || opcode == 11 }
    public var header: Int { opcode == 11 ? 5 : 4 }
    public var payloadCount: Int { isTransfer ? max(0,length - header) : 0 }
    public var payload: Data { isTransfer ? Data((opcode == 2 ? tx : rx).dropFirst(header)) : Data() }
    public var wraps: Bool {
        guard opcode == 2, let address else { return false }
        return payloadCount > 256 - (address & 255)
    }
    public var rejected: Bool {
        ["BUSY", "SLEEP", "NO_WEL", "INCOMPLETE", "PROTECTED", "SRP_LOCK", "SRL_LOCK"].contains(result)
    }
    public var title: String {
        let names: [UInt8:String] = [2:"页编程",3:"读取",11:"快速读取",6:"写使能",4:"写禁止",
            5:"读 SR1",0x35:"读 SR2",0x15:"读 SR3",1:"写状态",0x31:"写 SR2",0x20:"扇区擦除",
            0x52:"32 KiB 擦除",0xd8:"64 KiB 擦除",0xc7:"整片擦除",0x60:"整片擦除",
            0x9f:"JEDEC ID",0x90:"厂商 ID",0xb9:"休眠",0xab:"唤醒"]
        return String(format:"%02X  ",opcode) + (names[opcode] ?? "其他指令")
    }

    public init?(_ event: String) {
        self.init(event, norModel: .w25q64)
    }

    public init?(_ event: String, norModel: NORFlashModel) {
        let fields = event.split(whereSeparator: { $0 == ":" || $0 == " " })
        guard fields.count >= 4, let time = Int64(fields[0]), let count = Int(fields[3]), count > 0,
              fields[1].count == fields[2].count, fields[1].count <= 1034,
              let sent = try? LineEnding.none.decodeHex(String(fields[1]), maximum: 517),
              let received = try? LineEnding.none.decodeHex(String(fields[2]), maximum: 517),
              let op = sent.first, sent.count <= count else { return nil }
        rawEvent = event
        opcode = op
        timestamp = time
        tx = sent
        rx = received
        length = count
        capacity = norModel.capacityBytes
        address = StorageSnapshot.targetAddress(event, chip: .nor, norModel: norModel)
        let mode: Int? = fields.last == "GPIO0" ? 0 : fields.last == "GPIO3" ? 3 : nil
        gpioMode = mode
        let tokens = fields.dropFirst(4).dropLast(mode == nil ? 0 : 1)
        if let token = tokens.last, token.hasPrefix("BITS"), let bits = Int(token.dropFirst(4)), (1...7).contains(bits) {
            trailingBits = bits
            result = tokens.dropLast().joined(separator: " ")
        } else {
            trailingBits = 0
            result = tokens.joined(separator: " ")
        }
    }

    // Addresses are the requested byte positions. A rejected request never updates the cells.
    public func destination(_ index: Int) -> Int? {
        guard let address, (0..<payloadCount).contains(index) else { return nil }
        if opcode == 2 { return (address & ~255) | ((address + (index & 255)) & 255) }
        return (address + (index % capacity)) % capacity
    }
}

public struct NORPageDiff {
    public let pages: [Int]
    public let byteCount: Int

    public init?(baseline: Data, current: Data, maxCapacity: Int = NORFlashModel.w25q128.capacityBytes) {
        guard baseline.count == current.count, current.count.isMultiple(of: 256),
              current.count <= maxCapacity else { return nil }
        var changed = [Int]()
        var total = 0
        baseline.withUnsafeBytes { (old: UnsafeRawBufferPointer) in
            current.withUnsafeBytes { (new: UnsafeRawBufferPointer) in
                for start in stride(from: 0, to: current.count, by: 256) {
                    if memcmp(old.baseAddress! + start, new.baseAddress! + start, 256) == 0 { continue }
                    changed.append(start / 256)
                    for i in start..<(start+256) where old[i] != new[i] { total += 1 }
                }
            }
        }
        pages = changed
        byteCount = total
    }
}

public extension LabSession {
    func lastNORProgram() throws -> NORProgram? {
        guard !running else { throw LabFailure("暂停后查看最后一次完成的页编程。") }
        let raw = try tagged("sysbus.spi1.nor LastProgram", "PROGRAM_")
        if raw == "NONE" { return nil }
        guard let result = NORProgram(raw, capacity: settings.norModel.capacityBytes) else { throw LabFailure("无法读取页编程快照。") }
        return result
    }
}
