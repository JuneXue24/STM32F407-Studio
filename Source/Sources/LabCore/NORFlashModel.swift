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

public enum NORInFlightOperation: String, Codable, Equatable, Sendable {
    case idle = "idle"
    case statusWrite = "status_write"
    case pageProgram = "page_program"
    case sectorErase = "sector_erase"
    case blockErase = "block_erase"
    case chipErase = "chip_erase"
    case none = "none"

    public var title: String {
        switch self {
        case .idle, .none: return "空闲（已提交）"
        case .statusWrite: return "状态寄存器写入中"
        case .pageProgram: return "页编程中 (0x02)"
        case .sectorErase: return "4 KiB 扇区擦除中 (0x20)"
        case .blockErase: return "32/64 KiB 块擦除中"
        case .chipErase: return "整片擦除中"
        }
    }
}

public struct NORPowerCutStatus: Equatable, Sendable {
    public let busy: Bool
    public let inflightOperation: NORInFlightOperation
    public let inflightStart: Int
    public let inflightLength: Int
    public let lastCutOperation: NORInFlightOperation
    public let lastCutStart: Int
    public let lastCutLength: Int
    public let lastCutWritten: Int

    public var lastAffectedRange: Range<Int>? {
        guard lastCutLength > 0 else { return nil }
        return lastCutStart..<(lastCutStart + lastCutLength)
    }

    public init(
        busy: Bool,
        inflightOperation: NORInFlightOperation,
        inflightStart: Int,
        inflightLength: Int,
        lastCutOperation: NORInFlightOperation,
        lastCutStart: Int,
        lastCutLength: Int,
        lastCutWritten: Int
    ) {
        self.busy = busy
        self.inflightOperation = inflightOperation
        self.inflightStart = inflightStart
        self.inflightLength = inflightLength
        self.lastCutOperation = lastCutOperation
        self.lastCutStart = lastCutStart
        self.lastCutLength = lastCutLength
        self.lastCutWritten = lastCutWritten
    }

    public static func parse(_ raw: String) throws -> NORPowerCutStatus {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("NORPWRCUT_") ? String(trimmed.dropFirst("NORPWRCUT_".count)) : trimmed
        let parts = body.split(separator: " ")
        guard parts.count == 8,
              let busyInt = Int(parts[0]),
              let inflightOp = NORInFlightOperation(rawValue: String(parts[1])),
              let inflightStart = Int(parts[2], radix: 16),
              let inflightLen = Int(parts[3]),
              let lastOp = NORInFlightOperation(rawValue: String(parts[4])),
              let lastStart = Int(parts[5], radix: 16),
              let lastLen = Int(parts[6]),
              let lastWritten = Int(parts[7]) else {
            throw LabFailure("无法解析 NOR Flash 掉电状态快照：\(trimmed)")
        }
        return NORPowerCutStatus(
            busy: busyInt != 0,
            inflightOperation: inflightOp,
            inflightStart: inflightStart,
            inflightLength: inflightLen,
            lastCutOperation: lastOp,
            lastCutStart: lastStart,
            lastCutLength: lastLen,
            lastCutWritten: lastWritten
        )
    }
}

/// Evaluates raw NOR Flash media geometry and physical power-cut blast radius,
/// independent of any application-layer WAL/journal commit protocol.
public struct NORRawMediaCutOutcome: Equatable, Sendable {
    public let model: NORFlashModel
    public let operation: NORInFlightOperation
    public let alignedRange: Range<Int>
    public let completedBytes: Int
    public let uncommittedBytes: Int
    public let outsideRangePreserved: Bool

    public static func evaluate(
        model: NORFlashModel,
        operation: NORInFlightOperation,
        address: Int,
        requestedLength: Int,
        cutPercent: Int
    ) -> NORRawMediaCutOutcome {
        let pct = max(1, min(99, cutPercent))
        switch operation {
        case .pageProgram:
            let pageStart = max(0, min(model.capacityBytes - 256, address & ~255))
            let req = max(0, min(256, requestedLength))
            let written = req <= 1 ? 0 : max(1, min(req - 1, (req * pct) / 100))
            return NORRawMediaCutOutcome(
                model: model,
                operation: operation,
                alignedRange: pageStart..<(pageStart + 256),
                completedBytes: written,
                uncommittedBytes: max(0, req - written),
                outsideRangePreserved: true
            )
        case .sectorErase:
            let secStart = max(0, min(model.capacityBytes - 4096, address & ~4095))
            let erased = max(1, min(4095, (4096 * pct) / 100))
            return NORRawMediaCutOutcome(
                model: model,
                operation: operation,
                alignedRange: secStart..<(secStart + 4096),
                completedBytes: erased,
                uncommittedBytes: 4096 - erased,
                outsideRangePreserved: true
            )
        case .blockErase:
            let size = requestedLength == 32768 ? 32768 : 65536
            let blkStart = max(0, min(model.capacityBytes - size, address & ~(size - 1)))
            let erased = max(1, min(size - 1, (size * pct) / 100))
            return NORRawMediaCutOutcome(
                model: model,
                operation: operation,
                alignedRange: blkStart..<(blkStart + size),
                completedBytes: erased,
                uncommittedBytes: size - erased,
                outsideRangePreserved: true
            )
        case .chipErase:
            let size = model.capacityBytes
            let erased = max(1, min(size - 1, (size * pct) / 100))
            return NORRawMediaCutOutcome(
                model: model,
                operation: operation,
                alignedRange: 0..<size,
                completedBytes: erased,
                uncommittedBytes: size - erased,
                outsideRangePreserved: false
            )
        case .idle, .statusWrite, .none:
            return NORRawMediaCutOutcome(
                model: model,
                operation: operation,
                alignedRange: 0..<0,
                completedBytes: 0,
                uncommittedBytes: 0,
                outsideRangePreserved: true
            )
        }
    }
}
