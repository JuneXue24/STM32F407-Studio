import CryptoKit
import Foundation
import LabCore

/// Stable slot order for SL01. Only media, selected models and a firmware identifier.
struct SmartLockProject: Sendable {
    static let parts: [SmartLockMedium] = [.c02, .c04, .flash(.w25q16), .flash(.w25q32),
                                          .flash(.w25q64), .flash(.w25q128)]
    static let eepromModes: [SmartEEPROMMode] = [.off, .absent, .c02, .protectedC02, .c04, .protected]
    static let flashModes: [SmartNORMode] = [.off, .absent, .chip(.w25q16), .chip(.w25q32),
                                            .chip(.w25q64), .chip(.w25q128)]
    let media: SmartLockStorage
    let eeprom: SmartEEPROMMode
    let flash: SmartNORMode

    static func key(_ firmware: Data?) -> Data {
        Data(SHA256.hash(data: firmware ?? Data("F401/RecordLesson/1".utf8)))
    }

    func save(_ url: URL, key: Data) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "slstore", key.count == 32,
              let e = Self.eepromModes.firstIndex(of: eeprom),
              let f = Self.flashModes.firstIndex(of: flash)
        else { throw LabFailure("请选择新的 .slstore 文件。") }
        var data = Data("SL01".utf8) + key
        let mask = Self.parts.enumerated().reduce(UInt8(0)) { value, item in
            media[item.element] == nil ? value : value | (1 << item.offset)
        }
        data.append(contentsOf: [UInt8(e), UInt8(f), mask])
        for part in Self.parts {
            if let copy = media[part] { data.append(copy.bytes) }
        }
        let digest = SHA256.hash(data: data)
        data.append(contentsOf: digest)
        // Publish a complete checkpoint without ever replacing a source file.
        let temp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.linkItem(at: temp, to: url)
    }

    static func load(_ url: URL, key: Data) throws -> Self {
        let invalid = LabFailure("存储工程格式、容量或校验不符，原副本保留。")
        guard url.isFileURL, url.pathExtension.lowercased() == "slstore" else { throw invalid }
        let limit = 71 + parts.reduce(0) { $0 + $1.capacity }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              (71...limit).contains(size) else { throw invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: size + 1), data.count == size,
              data.prefix(4) == Data("SL01".utf8), data[38] < 64,
              eepromModes.indices.contains(Int(data[36])), flashModes.indices.contains(Int(data[37])),
              data.suffix(32).elementsEqual(SHA256.hash(data: data.dropLast(32))) else { throw invalid }
        guard data[4..<36] == key else { throw LabFailure("请先载入保存时的固件或首次开机练习。") }
        var copies = SmartLockStorage()
        var offset = 39
        for (i, part) in parts.enumerated() where data[38] & (1 << i) != 0 {
            let end = offset + part.capacity
            guard end <= size - 32 else { throw invalid }
            try copies.replace(part, bytes: data.subdata(in: offset..<end), origin: .imported)
            offset = end
        }
        guard offset == size - 32 else { throw invalid }
        return Self(media: copies, eeprom: eepromModes[Int(data[36])], flash: flashModes[Int(data[37])])
    }
}

/// Only the serialized working bytes participate. Editor references and undo history stay independent.
struct SmartLockProjectBaseline: Sendable {
    struct Comparison: Sendable {
        let part: SmartLockMedium
        let differences: Int
        let first: Int?

        var summary: String {
            if let first {
                return part.name + String(format: " · %d 字节不同，首处 0x%X", differences, first)
            }
            return "\(part.name) · \(part.capacity) 字节一致"
        }
    }

    let restored: Bool
    private let bytes: [SmartLockMedium: Data]
    private(set) var firstInputs: [SmartLockMedium: Comparison] = [:]

    init(project: SmartLockProject, restored: Bool) {
        self.restored = restored
        var saved: [SmartLockMedium: Data] = [:]
        for part in SmartLockProject.parts { saved[part] = project.media[part]?.bytes }
        bytes = saved
    }

    // A missing working copy starts erased, exactly as SmartLockStorage.seed does.
    func compare(_ part: SmartLockMedium, input: Data) -> Comparison {
        let reference = bytes[part] ?? Data(repeating: 0xff, count: part.capacity)
        if reference == input { return Comparison(part: part, differences: 0, first: nil) }
        var first: Int?
        var count = abs(reference.count - input.count)
        reference.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
            input.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                for offset in 0..<min(a.count, b.count) where a[offset] != b[offset] {
                    if first == nil { first = offset }
                    count += 1
                }
            }
        }
        return Comparison(part: part, differences: count, first: first ?? min(reference.count, input.count))
    }

    func check(_ media: SmartLockStorage) -> [Comparison] {
        SmartLockProject.parts.compactMap { part in
            guard bytes[part] != nil || media[part] != nil,
                  let input = media.seed(part, selfTest: false) else { return nil }
            return compare(part, input: input)
        }
    }

    mutating func observe(_ part: SmartLockMedium?, seed: Data?) {
        guard let part, let seed, firstInputs[part] == nil else { return }
        firstInputs[part] = compare(part, input: seed)
    }
}
