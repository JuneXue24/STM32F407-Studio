import Foundation

public enum RS485Chip: String, Codable, CaseIterable, Sendable {
    case max3485 = "MAX3485", sp3485 = "SP3485"
}

public struct RS485Status: Sendable {
    public let de, nre: Int
    public let sent, delivered, blockedTX, blockedRX, conflicts, echoes: Int
    public let preview: String

    // -1 表示引脚尚未配置成输出，不能当成低电平。
    init(report: String) throws {
        let parts = report.split(separator: " ")
        let values = parts.prefix(8).compactMap { Int($0) }
        guard parts.count == 9, values.count == 8,
              values.prefix(2).allSatisfy({ (-1...1).contains($0) }),
              values.dropFirst(2).allSatisfy({ $0 >= 0 }) else { throw LabFailure("RS485 方向或计数无效。") }
        de = values[0]
        nre = values[1]
        sent = values[2]
        delivered = values[3]
        blockedTX = values[4]
        blockedRX = values[5]
        conflicts = values[6]
        echoes = values[7]
        let hex = parts[8] == "-" ? "" : String(parts[8])
        guard hex.utf8.count == min(32, values[2]) * 2 else { throw LabFailure("RS485 预览长度异常。") }
        let bytes = try LineEnding.none.decodeHex(hex, maximum: 32)
        preview = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var direction: String {
        switch (de, nre) {
        case (0, 0): return "接收"
        case (0, 1): return "收发关闭"
        case (1, 0): return "发送并回读"
        case (1, 1): return "发送"
        default: return "方向脚未就绪"
        }
    }
}

extension LabSession {
    func connectRS485() throws {
        func index(_ text: String) throws -> Int {
            guard let pin = Pin(text), let letter = pin.port.utf8.first else { throw LabFailure("无效的方向脚。") }
            return Int(letter - 65) * 16 + pin.number
        }
        for m in try WiringValidator.validate(settings.rs485) where m.enabled && m.kind == .rs485 {
            let driver = try index(m.pin)
            let receiver = try index(m.receiverPin ?? m.pin)
            try command("sysbus.uart\(m.uart)Capture Connect485 \(driver) \(receiver)")
        }
    }

    func readRS485() throws -> [Int: RS485Status] {
        var result = [Int: RS485Status]()
        for m in settings.rs485 where m.enabled && m.kind == .rs485 {
            let report = try tagged("sysbus.uart\(m.uart)Capture Status485", "LINE485_")
            result[m.uart] = try RS485Status(report: report)
        }
        return result
    }
}
