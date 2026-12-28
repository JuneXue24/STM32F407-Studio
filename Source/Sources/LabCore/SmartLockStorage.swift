import Foundation

/// The F401 bench keeps one working copy per simulated part, never a path to the original.
public enum SmartLockMedium: Hashable, Sendable {
    case c02, c04, flash(NORFlashModel)

    public init?(_ mode: SmartEEPROMMode) {
        switch mode {
        case .c02, .protectedC02: self = .c02
        case .c04, .protected: self = .c04
        case .off, .absent: return nil
        }
    }

    public init?(_ mode: SmartNORMode) {
        guard case .chip(let part) = mode else { return nil }
        self = .flash(part)
    }

    public var capacity: Int {
        switch self {
        case .c02: 256
        case .c04: 512
        case .flash(let part): part.capacityBytes
        }
    }

    public var name: String {
        switch self {
        case .c02: "AT24C02"
        case .c04: "AT24C04A"
        case .flash(let part): part.title
        }
    }

    public func read(from url: URL) throws -> Data {
        try checkURL(url)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == capacity else {
            throw LabFailure("请选择与 \(name) 容量一致的普通 .bin 文件（\(capacity) B）。")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: capacity + 1), bytes.count == capacity else {
            throw LabFailure("存储镜像长度不符。")
        }
        return bytes
    }

    public func saveCopy(_ data: Data, to url: URL) throws {
        try checkURL(url)
        guard data.count == capacity else { throw LabFailure("镜像容量错误。") }
        try data.write(to: url, options: .withoutOverwriting)
    }

    private func checkURL(_ url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "bin" else {
            throw LabFailure("请选择本地 .bin 文件。")
        }
    }
}

public struct SmartLockStorage: Sendable {
    public enum Origin: String, Sendable {
        case imported = "导入副本", boot = "上次冷启动", edited = "编辑副本"
    }

    public struct Copy: Sendable {
        public let bytes: Data
        public let origin: Origin
    }

    private struct Reference: Sendable {
        let bytes: Data?
    }

    private var references: [SmartLockMedium: Reference] = [:]
    private var copies: [SmartLockMedium: Copy] = [:]

    public init() {}

    public var hasCopies: Bool { !copies.isEmpty }

    public subscript(_ medium: SmartLockMedium) -> Copy? { copies[medium] }

    public mutating func replace(_ medium: SmartLockMedium, bytes: Data, origin: Origin) throws {
        guard bytes.count == medium.capacity else { throw LabFailure("存储镜像容量不符。") }
        copies[medium] = Copy(bytes: bytes, origin: origin)
    }

    public mutating func clear(_ medium: SmartLockMedium) {
        copies[medium] = nil
    }

    public func seed(_ medium: SmartLockMedium?, selfTest: Bool) -> Data? {
        guard let medium else { return nil }
        if !selfTest, let copy = copies[medium] { return copy.bytes }
        return Data(repeating: 0xff, count: medium.capacity)
    }

    /// Update both devices together only after a complete run. Failed captures preserve the input.
    public mutating func accept(eeprom: SmartEEPROMMode, eepromImage: Data?,
                                nor: SmartNORMode, norImage: Data?) throws {
        var next = self
        for (part, bytes) in [(SmartLockMedium(eeprom), eepromImage), (SmartLockMedium(nor), norImage)] {
            if part == nil && bytes == nil { continue }
            guard let part, let bytes else { throw LabFailure("存储快照与接入状态不符。") }
            try next.replace(part, bytes: bytes, origin: .boot)
        }
        self = next
    }
}

extension SmartLockMedium {
    /// Addresses are hexadecimal, with or without 0x. Never wrap out-of-range input.
    public func address(_ text: String) -> Int? {
        let digits = text.lowercased().hasPrefix("0x") ? text.dropFirst(2) : text[...]
        guard (1...8).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(digits, radix: 16), value < capacity else { return nil }
        return value
    }
}

extension SmartLockStorage {
    public func byte(_ part: SmartLockMedium, at address: Int) -> UInt8? {
        guard (0..<part.capacity).contains(address) else { return nil }
        guard let bytes = self[part]?.bytes else { return 0xff }
        return bytes[bytes.startIndex + address]
    }

    /// An explicit edit of the RAM copy, never an I²C transaction or a NOR program operation.
    public mutating func editEEPROM(_ mode: SmartEEPROMMode, at address: Int, hex: String) throws {
        guard let part = SmartLockMedium(mode), !mode.writeProtected else {
            throw LabFailure("请先接入可写的 EEPROM。")
        }
        guard (0..<part.capacity).contains(address), hex.count == 2,
              hex.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = UInt8(hex, radix: 16) else {
            throw LabFailure("请选择有效地址并输入两位十六进制数。")
        }
        var bytes = self[part]?.bytes ?? Data(repeating: 0xff, count: part.capacity)
        bytes[bytes.startIndex + address] = value
        try replace(part, bytes: bytes, origin: .edited)
    }
}

extension SmartLockStorage {
    /// Pin a value snapshot for one part. An erased device needs no backing allocation.
    public mutating func markReference(_ part: SmartLockMedium) {
        references[part] = Reference(bytes: self[part]?.bytes)
    }

    public mutating func removeReference(_ part: SmartLockMedium) {
        references.removeValue(forKey: part)
    }

    public func hasReference(_ part: SmartLockMedium) -> Bool {
        references[part] != nil
    }

    public func referenceByte(_ part: SmartLockMedium, at address: Int) -> UInt8? {
        guard let reference = references[part], (0..<part.capacity).contains(address) else { return nil }
        guard let bytes = reference.bytes else { return 0xff }
        return bytes[bytes.startIndex + address]
    }

    /// Compare just the visible 64-byte region. Never scan the whole NOR on the UI thread.
    public func changes(_ part: SmartLockMedium, containing address: Int) -> [Int] {
        guard hasReference(part), (0..<part.capacity).contains(address) else { return [] }
        let start = (address / 64) * 64
        return (start..<min(start + 64, part.capacity)).filter {
            referenceByte(part, at: $0) != byte(part, at: $0)
        }
    }
}

/// Two synthetic pairs used only by the bundled first-boot lesson, never external firmware.
public struct SmartLockRecordSnapshot: Sendable, Equatable {
    public enum State: Sendable {
        case blank, initialized, stored, inconsistent
    }

    public let flagAddress: Int
    public let recordAddress: Int
    public let flag: UInt16
    public let record: UInt16

    public var state: State {
        switch (flag, record) {
        case (0xffff, 0xffff): .blank
        case (0xa55a, 0xffff): .initialized
        case (0xa55a, 0x42bd): .stored
        default: .inconsistent
        }
    }

    public init?(_ media: SmartLockStorage, mode: SmartEEPROMMode) {
        guard let part = SmartLockMedium(mode) else { return nil }
        func pair(_ address: Int) -> UInt16? {
            guard let high = media.byte(part, at: address),
                  let low = media.byte(part, at: address + 1) else { return nil }
            return UInt16(high) << 8 | UInt16(low)
        }
        flagAddress = part == .c02 ? 0x20 : 0x120
        recordAddress = part == .c02 ? 0x28 : 0x130
        guard let flag = pair(flagAddress), let record = pair(recordAddress) else { return nil }
        self.flag = flag
        self.record = record
    }
}
