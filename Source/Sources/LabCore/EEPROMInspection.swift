import Foundation

public struct EEPROMEvent: Identifiable, Sendable {
    public enum Phase: String, Sendable {
        case start = "START", restart = "RESTART", stop = "STOP", address = "ADDR"
        case pointer = "PTR", write = "WRITE", read = "READ", ignored = "IGNORED"
    }
    public enum Reply: String, Sendable {
        case ack = "ACK", end = "END", busy = "BUSY", miss = "MISS", nack = "NACK"
        case wrap = "WRAP", protected = "WP", unknown = "UNKNOWN", none = "NONE"
    }
    public let id: Int
    public let time: Int64
    public let gpio: Bool
    public let phase: Phase
    public let value: UInt8?
    public let address: Int?
    public let reply: Reply
    public let samples: [Int64]

    public var hasIssue: Bool { [.busy,.miss,.nack,.wrap,.protected].contains(reply) }
    public var ninth: Bool? {
        guard gpio, value != nil else { return nil }
        return [.end,.busy,.miss,.nack].contains(reply)
    }
    public var title: String {
        switch phase {
        case .start: return "起始 START"
        case .restart: return "重复起始 Sr"
        case .stop: return "停止 STOP"
        case .address:
            let byte = value ?? 0
            return String(format: "设备 0x%02X", byte >> 1) + (byte & 1 == 0 ? " · 写" : " · 读")
        case .pointer: return "设置地址指针"
        case .read: return "读数据"
        case .write: return "写数据"
        case .ignored: return "未选中器件"
        }
    }
    public var explanation: String {
        switch reply {
        case .miss: return "地址不匹配，检查 7 位地址与读写位。"
        case .busy: return "EEPROM 正在写入，等待完成后重试地址。"
        case .end: return "主机结束读取，最后一个字节的 NACK 正常。"
        case .ack: return phase == .read ? "主机要求继续读取。" : "从机已应答。"
        case .wrap: return "超过 8 字节页边界，数据回绕到本页。"
        case .protected: return "WP 高电平，数据未写入镜像。"
        case .nack: return "地址未应答，后续字节被忽略。"
        case .unknown: return "硬件 I²C1 仅提供字节记录。"
        case .none: return ""
        }
    }

    public init?(_ raw: String, id: Int) {
        let parts = raw.split(separator: " ")
        guard (6...7).contains(parts.count), let stamp = Int64(parts[0]), stamp >= 0,
              parts[1] == "GPIO" || parts[1] == "I2C1",
              let kind = Phase(rawValue: String(parts[2])), let response = Reply(rawValue: String(parts[5])),
              let byte = Int(parts[3]), let offset = Int(parts[4]),
              (-1...255).contains(offset), (-1...255).contains(byte) else { return nil }
        let marker = [Phase.start,.restart,.stop].contains(kind)
        let soft = parts[1] == "GPIO"
        guard marker == (byte == -1), marker == (response == .none),
              (soft && !marker) == (parts.count == 7) else { return nil }
        var stamps: [Int64] = []
        if parts.count == 7 {
            let fields = parts[6].split(separator: ",")
            stamps = fields.compactMap { Int64($0) }
            guard fields.count == 9, stamps.count == 9, stamps.first == stamp,
                  stamps == stamps.sorted(), response != .unknown else { return nil }
        }
        self.id = id
        time = stamp
        gpio = soft
        phase = kind
        value = UInt8(exactly: byte)
        address = offset < 0 ? nil : offset
        reply = response
        samples = stamps
    }
}

public extension LabSession {
    func eepromEvents() throws -> [EEPROMEvent] {
        guard !running else { throw LabFailure("请暂停后读取 I²C 记录。") }
        let raw = try tagged("sysbus.i2c1.eeprom ByteReport", "WIRE_")
        if raw == "EMPTY" { return [] }
        return try raw.split(separator: "|").enumerated().map { index, item in
            guard let event = EEPROMEvent(String(item), id: index) else { throw LabFailure("I²C 记录格式无效。") }
            return event
        }
    }
}

public struct FlashComparison {
    public let range: Range<Int>
    public let mismatches: Int
    public let first: Int?
    public let expected: UInt8?
    public let actual: UInt8?

    public init(image: Data, address: Int, file: Data) throws {
        guard image.count == MediaChip.nor.imageSize, !file.isEmpty, address >= 0,
              file.count <= image.count, address <= image.count - file.count else {
            throw LabFailure("文件为空或对比范围超出 W25Q64 容量。")
        }
        range = address..<(address + file.count)
        var n = 0, start: Int?
        image.withUnsafeBytes { (memory: UnsafeRawBufferPointer) in
            file.withUnsafeBytes { (data: UnsafeRawBufferPointer) in
                for i in data.indices where data[i] != memory[address+i] {
                    n += 1
                    if start == nil { start = i }
                }
            }
        }
        mismatches = n
        first = start.map { address + $0 }
        expected = start.map { file[file.startIndex + $0] }
        actual = start.map { image[image.startIndex + address + $0] }
    }
}
