import Foundation

public enum SmartEEPROMMode: String, CaseIterable, Sendable {
    case off, c04, c02, protected, absent

    public var capacity: Int? {
        switch self {
        case .off, .absent: nil
        case .c02: 256
        case .c04, .protected: 512
        }
    }

    public var title: String {
        switch self {
        case .off: "未接入模型"
        case .c04: "AT24C04A · 512 B · 16 B/页"
        case .c02: "AT24C02 · 256 B · 8 B/页"
        case .protected: "AT24C04A · 写保护"
        case .absent: "设备断开 · NACK"
        }
    }
}

public struct SmartEEPROMReport: Sendable {
    public let mode: SmartEEPROMMode
    public let reads, writes, busy, rejected, blocked: UInt32

    public init(mode: SmartEEPROMMode, snapshot: Data) throws {
        guard mode != .off, snapshot.count == 24 else { throw LabFailure("EEPROM 记录长度或模式错误。") }
        let words = snapshot.withUnsafeBytes { bytes in
            (0..<6).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
        }
        guard words[0] == 1,
              mode != .absent || words[1] == 0,
              mode == .protected || words[5] == 0,
              mode == .c02 || mode == .c04 || (words[2] == 0 && words[3] == 0)
        else { throw LabFailure("EEPROM 记录版本或计数与场景不符。") }
        self.mode = mode
        (reads, writes, busy, rejected, blocked) = (words[1], words[2], words[3], words[4], words[5])
    }

    public var summary: String {
        "EEPROM · \(mode.title) · 读 \(reads) B · 写入 \(writes) 次 · 忙时 NACK \(busy) · 地址 NACK \(rejected) · 写保护拦截 \(blocked)"
    }

    public func validateProbe(_ row: SmartLockSample, warnings: String) throws {
        let expected: Bool
        switch mode {
        case .c04, .c02:
            let large = mode == .c04
            expected = reads == (large ? 10 : 8) && writes == 2 && (10...12).contains(busy)
                && rejected == (large ? 1 : 2) && row.ram0 == (large ? 0x2404 : 0x2402)
                && row.ram4 == 0xc3ff && row.ram18 == 0xff96
        case .protected:
            expected = reads == 6 && blocked == 1 && rejected == 1 && row.ram0 == 0x57
                && row.ram4 == 0 && row.ram18 == 0
        case .absent:
            expected = rejected == 2 && row.ram0 == 0xaf && row.ram4 == 0 && row.ram18 == 0
        case .off: expected = false
        }
        guard expected, row.exception == 0, warnings.isEmpty else {
            throw LabFailure("EEPROM 自检失败，请核对寻址、页回绕、写周期与固件读回结果。")
        }
    }
}

/// Deterministic teaching outcomes at a stopped virtual-time boundary.
public enum SmartEEPROMCut: String, Sendable {
    case idle = "EE_CUT_IDLE"
    case buffered = "EE_CUT_BUFFERED"
    case pending = "EE_CUT_PENDING"

    public init(response: String) throws {
        let rows = response.components(separatedBy: .newlines).filter { $0.hasPrefix("EE_CUT_") }
        guard rows.count == 1, let result = Self(rawValue: rows[0]) else {
            throw LabFailure("EEPROM 掉电记录缺失或格式错误。")
        }
        self = result
    }

    public var summary: String {
        switch self {
        case .idle: "无待提交页"
        case .buffered: "STOP 前，丢弃页缓冲"
        case .pending: "写周期内，丢弃未完成页"
        }
    }
}
