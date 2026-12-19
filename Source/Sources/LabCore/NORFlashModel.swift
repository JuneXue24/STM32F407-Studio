import Foundation

public enum NORFlashModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case w25q16
    case w25q32
    case w25q64
    case w25q128

    public var id: Self { self }

    public var title: String {
        switch self {
        case .w25q16: return "W25Q16"
        case .w25q32: return "W25Q32"
        case .w25q64: return "W25Q64"
        case .w25q128: return "W25Q128"
        }
    }

    public var capacityMB: Int {
        switch self {
        case .w25q16: return 2
        case .w25q32: return 4
        case .w25q64: return 8
        case .w25q128: return 16
        }
    }

    public var capacityBytes: Int { capacityMB * 1024 * 1024 }
    public var maxAddress: Int { capacityBytes - 1 }
    public var maxAddressHex: String { String(format: "0x%06X", maxAddress) }
    public var pageCount: Int { capacityBytes / 256 }
    public var sectorCount: Int { capacityBytes / 4096 }
    public var blockCount: Int { capacityBytes / 65536 }

    public var jedecManufacturer: UInt8 { 0xEF }
    public var jedecMemoryType: UInt8 { 0x40 }

    public var jedecCapacityID: UInt8 {
        switch self {
        case .w25q16: return 0x15
        case .w25q32: return 0x16
        case .w25q64: return 0x17
        case .w25q128: return 0x18
        }
    }

    public var deviceID: UInt8 {
        switch self {
        case .w25q16: return 0x14
        case .w25q32: return 0x15
        case .w25q64: return 0x16
        case .w25q128: return 0x17
        }
    }

    public var jedecID: UInt32 {
        (UInt32(jedecManufacturer) << 16) | (UInt32(jedecMemoryType) << 8) | UInt32(jedecCapacityID)
    }

    public var jedecHex: String {
        String(format: "%02X %02X %02X", jedecManufacturer, jedecMemoryType, jedecCapacityID)
    }

    public var summary: String {
        "\(title) · \(capacityMB) MiB · JEDEC \(jedecHex)"
    }

    /// Preserve `nor.bin` for the default W25Q64 so existing workspaces remain 100% compatible,
    /// while isolating other capacities in dedicated files so switching models never corrupts saved images.
    public var imageFilename: String {
        self == .w25q64 ? "nor.bin" : "nor-\(rawValue).bin"
    }

    public static func detect(imageSize: Int) -> NORFlashModel? {
        allCases.first { $0.capacityBytes == imageSize }
    }

    public static func from(jedecCapacityID: UInt8) -> NORFlashModel? {
        allCases.first { $0.jedecCapacityID == jedecCapacityID }
    }
}

public struct NORChipInfo: Equatable, Sendable {
    public let capacityBytes: Int
    public let jedecCapacityID: UInt8
    public let deviceID: UInt8
    public var model: NORFlashModel? { NORFlashModel.detect(imageSize: capacityBytes) }

    public init(capacityBytes: Int, jedecCapacityID: UInt8, deviceID: UInt8) {
        self.capacityBytes = capacityBytes
        self.jedecCapacityID = jedecCapacityID
        self.deviceID = deviceID
    }

    public static func parse(_ raw: String) throws -> NORChipInfo {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ")
        guard parts.count == 3,
              let capacity = Int(parts[0]),
              capacity > 0,
              let jedecCap = UInt8(parts[1], radix: 16),
              let devId = UInt8(parts[2], radix: 16) else {
            throw LabFailure("无法解析 NOR Flash 芯片信息：\(trimmed)")
        }
        return NORChipInfo(capacityBytes: capacity, jedecCapacityID: jedecCap, deviceID: devId)
    }
}
