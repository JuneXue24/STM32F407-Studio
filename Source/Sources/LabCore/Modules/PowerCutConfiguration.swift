import Foundation

public enum PowerCutTarget: String, Codable, CaseIterable, Identifiable, Sendable {
    case norFlash = "nor_flash"
    case eeprom = "eeprom"
    case microSD = "microsd"
    case usbFlashDrive = "usb_msc"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .norFlash: return "SPI NOR Flash (W25Qxx)"
        case .eeprom: return "I²C EEPROM (AT24C02)"
        case .microSD: return "SDIO microSD 卡"
        case .usbFlashDrive: return "USB U 盘 (MSC)"
        }
    }
}

public enum PowerCutTriggerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual = "manual"
    case midWrite = "mid_write"
    case afterOperations = "after_ops"
    case scheduledDelay = "scheduled_delay"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .manual: return "手动立即断电"
        case .midWrite: return "写入中断电 (按进度 %)"
        case .afterOperations: return "第 N 次写入后断电"
        case .scheduledDelay: return "延时自动断电 (ms)"
        }
    }
}

public enum PowerCutCorruptionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case tornWrite = "torn_write"
    case erasedTail = "erased_tail"
    case bitFlip = "bit_flip"
    case fatTableMismatch = "fat_table_mismatch"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .tornWrite: return "撕裂写入 (部分新数据 + 旧尾部)"
        case .erasedTail: return "擦除态残留 (后半段 0xFF)"
        case .bitFlip: return "掉电亚稳态位翻转"
        case .fatTableMismatch: return "FAT1/FAT2 副本不一致"
        }
    }
}

public enum PowerCutIntegrityState: String, Codable, Sendable {
    case clean = "clean"
    case tornWrite = "torn_write"
    case erasedTail = "erased_tail"
    case bitFlip = "bit_flip"
    case fatMismatch = "fat_mismatch"
    case powerOff = "power_off"
    case recovered = "recovered"

    public var title: String {
        switch self {
        case .clean: return "数据一致"
        case .tornWrite: return "检出撕裂写入"
        case .erasedTail: return "检出擦除残留 (0xFF)"
        case .bitFlip: return "检出位翻转损坏"
        case .fatMismatch: return "检出 FAT 副本不一致"
        case .powerOff: return "已断电"
        case .recovered: return "已回滚恢复"
        }
    }

    public var isDamaged: Bool {
        switch self {
        case .tornWrite, .erasedTail, .bitFlip, .fatMismatch: return true
        default: return false
        }
    }
}

public struct PowerCutConfiguration: Codable, Equatable, Sendable {
    public var target: PowerCutTarget = .norFlash
    public var triggerMode: PowerCutTriggerMode = .midWrite
    public var corruptionMode: PowerCutCorruptionMode = .tornWrite
    public var cutAtPercent: Int = 50
    public var triggerAfterWrites: Int = 1
    public var delayMS: Int = 250
    public var nominalVoltageMV: Int = 3300
    public var brownoutThresholdMV: Int = 2700
    public var pvdPin: String = ""
    public var autoResetMCU: Bool = false

    public init(
        target: PowerCutTarget = .norFlash,
        triggerMode: PowerCutTriggerMode = .midWrite,
        corruptionMode: PowerCutCorruptionMode = .tornWrite,
        cutAtPercent: Int = 50,
        triggerAfterWrites: Int = 1,
        delayMS: Int = 250,
        nominalVoltageMV: Int = 3300,
        brownoutThresholdMV: Int = 2700,
        pvdPin: String = "",
        autoResetMCU: Bool = false
    ) {
        self.target = target
        self.triggerMode = triggerMode
        self.corruptionMode = corruptionMode
        self.cutAtPercent = cutAtPercent
        self.triggerAfterWrites = triggerAfterWrites
        self.delayMS = delayMS
        self.nominalVoltageMV = nominalVoltageMV
        self.brownoutThresholdMV = brownoutThresholdMV
        self.pvdPin = pvdPin
        self.autoResetMCU = autoResetMCU
    }

    public func checked() throws -> Self {
        var copy = self
        guard (1...99).contains(copy.cutAtPercent) else {
            throw LabFailure("写入中断电进度须在 1%–99% 之间。")
        }
        guard (1...1000).contains(copy.triggerAfterWrites) else {
            throw LabFailure("触发断电的写入次数须在 1–1000 之间。")
        }
        guard (1...60_000).contains(copy.delayMS) else {
            throw LabFailure("延时断电时间须在 1–60,000 ms 之间。")
        }
        guard (1800...5500).contains(copy.nominalVoltageMV) else {
            throw LabFailure("标称供电电压须在 1.8–5.5 V (1800–5500 mV) 之间。")
        }
        guard (1200...(copy.nominalVoltageMV - 100)).contains(copy.brownoutThresholdMV) else {
            throw LabFailure("掉电检测阈值 (PVD/BOR) 须低于标称电压至少 100 mV 且不低于 1.2 V。")
        }
        copy.pvdPin = copy.pvdPin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !copy.pvdPin.isEmpty {
            guard let pin = Pin(copy.pvdPin) else {
                throw LabFailure("PVD 掉电预警引脚无效，例如 PC5（可留空不接）。")
            }
            copy.pvdPin = pin.description
        }
        return copy
    }
}

public struct PowerCutAttachment: Sendable, Equatable {
    public let id: UUID
    public let device: String
    public let config: PowerCutConfiguration

    public init(id: UUID, config: PowerCutConfiguration) {
        self.id = id
        self.device = "pwrcut_" + id.uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        self.config = config
    }
}

public struct PowerCutSnapshot: Equatable, Sendable {
    public let powerOn: Bool
    public let armed: Bool
    public let railVoltageMV: Int
    public let brownoutThresholdMV: Int
    public let target: PowerCutTarget
    public let triggerMode: PowerCutTriggerMode
    public let corruptionMode: PowerCutCorruptionMode
    public let cutAtPercent: Int
    public let cutEvents: Int
    public let tornWrites: Int
    public let recoveriesSucceeded: Int
    public let recoveriesFailed: Int
    public let lastCutOffset: Int
    public let lastCutWritten: Int
    public let lastCutExpected: Int
    public let baselineCRC: UInt32
    public let currentCRC: UInt32
    public let integrityState: PowerCutIntegrityState

    public static func parse(_ raw: String) throws -> Self {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard parts.count == 18,
              let powerOnInt = Int(parts[0]),
              let armedInt = Int(parts[1]),
              let railMV = Int(parts[2]),
              let borMV = Int(parts[3]),
              let target = PowerCutTarget(rawValue: String(parts[4])),
              let triggerMode = PowerCutTriggerMode(rawValue: String(parts[5])),
              let corruptionMode = PowerCutCorruptionMode(rawValue: String(parts[6])),
              let cutPercent = Int(parts[7]),
              let cutEvents = Int(parts[8]),
              let tornWrites = Int(parts[9]),
              let recOk = Int(parts[10]),
              let recFail = Int(parts[11]),
              let lastOffset = Int(parts[12]),
              let lastWritten = Int(parts[13]),
              let lastExpected = Int(parts[14]),
              let baseCRC = UInt32(parts[15], radix: 16),
              let curCRC = UInt32(parts[16], radix: 16),
              let state = PowerCutIntegrityState(rawValue: String(parts[17])) else {
            throw LabFailure("可控断电装置状态快照格式无效。")
        }
        return Self(
            powerOn: powerOnInt != 0,
            armed: armedInt != 0,
            railVoltageMV: railMV,
            brownoutThresholdMV: borMV,
            target: target,
            triggerMode: triggerMode,
            corruptionMode: corruptionMode,
            cutAtPercent: cutPercent,
            cutEvents: cutEvents,
            tornWrites: tornWrites,
            recoveriesSucceeded: recOk,
            recoveriesFailed: recFail,
            lastCutOffset: lastOffset,
            lastCutWritten: lastWritten,
            lastCutExpected: lastExpected,
            baselineCRC: baseCRC,
            currentCRC: curCRC,
            integrityState: state
        )
    }
}

public struct PowerCutTestResult: Equatable, Sendable {
    public let offset: Int
    public let bytesWritten: Int
    public let bytesExpected: Int
    public let cutAtPercent: Int
    public let baselineCRC: UInt32
    public let expectedCRC: UInt32
    public let actualCRC: UInt32
    public let integrityState: PowerCutIntegrityState

    public static func parse(_ raw: String) throws -> Self {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("ERR") else {
            throw LabFailure("写入中断电测试执行失败：\(trimmed)")
        }
        let parts = trimmed.split(separator: " ")
        guard parts.count == 8,
              let offset = Int(parts[0]),
              let written = Int(parts[1]),
              let expected = Int(parts[2]),
              let percent = Int(parts[3]),
              let baseCRC = UInt32(parts[4], radix: 16),
              let expCRC = UInt32(parts[5], radix: 16),
              let actCRC = UInt32(parts[6], radix: 16),
              let state = PowerCutIntegrityState(rawValue: String(parts[7])) else {
            throw LabFailure("写入中断电测试结果格式无效。")
        }
        return Self(
            offset: offset,
            bytesWritten: written,
            bytesExpected: expected,
            cutAtPercent: percent,
            baselineCRC: baseCRC,
            expectedCRC: expCRC,
            actualCRC: actCRC,
            integrityState: state
        )
    }
}

public struct FatFsPowerCutRecoveryReport: Equatable, Sendable {
    public let beforeValid: Bool
    public let afterCutValid: Bool
    public let afterCutIssues: [String]
    public let afterRecoveryValid: Bool
    public let repairedBytes: Int
    public let fat1Offset: UInt64
    public let fat2Offset: UInt64
}

public enum PowerCutRecoveryAnalyzer {
    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }

    public static func simulateBufferCut(
        baseline: Data,
        newPayload: Data,
        cutAtPercent: Int,
        mode: PowerCutCorruptionMode
    ) -> (damaged: Data, writtenBytes: Int, baselineCRC: UInt32, expectedCRC: UInt32, actualCRC: UInt32) {
        let count = min(baseline.count, newPayload.count)
        guard count >= 2 else {
            let b = crc32(baseline)
            return (baseline, 0, b, crc32(newPayload), b)
        }
        let pct = max(1, min(99, cutAtPercent))
        let written = max(1, min(count - 1, (count * pct) / 100))
        var out = Data(baseline.prefix(count))
        for i in 0..<written {
            out[i] = newPayload[i]
        }
        switch mode {
        case .erasedTail:
            for i in written..<count { out[i] = 0xFF }
        case .bitFlip:
            out[written - 1] ^= 0x5A
        case .tornWrite, .fatTableMismatch:
            break
        }
        return (out, written, crc32(Data(baseline.prefix(count))), crc32(Data(newPayload.prefix(count))), crc32(out))
    }

    /// Simulates a power cut during FAT1/FAT2 synchronization on a FAT16/FAT32 image,
    /// verifies that FatFsValidator catches the mismatch, then repairs FAT2 from FAT1
    /// and re-validates the filesystem.
    public static func runFatFsSyncCutAndRepair(imageURL: URL) throws -> FatFsPowerCutRecoveryReport {
        let before = try FatFsValidator.inspect(url: imageURL)
        let fh = try FileHandle(forUpdating: imageURL)
        defer { try? fh.close() }

        try fh.seek(toOffset: 0)
        guard let sector0 = try fh.read(upToCount: 512), sector0.count == 512 else {
            throw LabFailure("镜像过小，无法执行 FatFs 掉电恢复测试。")
        }

        var bpbOffset: UInt64 = 0
        if sector0[510] == 0x55 && sector0[511] == 0xAA {
            let pType = sector0[446 + 4]
            let lbaStart = UInt32(sector0[446 + 8])
                | (UInt32(sector0[446 + 9]) << 8)
                | (UInt32(sector0[446 + 10]) << 16)
                | (UInt32(sector0[446 + 11]) << 24)
            if pType != 0 && lbaStart > 0 && sector0[0] != 0xEB && sector0[0] != 0xE9 {
                bpbOffset = UInt64(lbaStart) * 512
            }
        }

        try fh.seek(toOffset: bpbOffset)
        guard let bpb = try fh.read(upToCount: 512), bpb.count == 512 else {
            throw LabFailure("无法读取 FAT 引导扇区 (BPB)。")
        }
        let bytesPerSector = UInt64(UInt16(bpb[11]) | (UInt16(bpb[12]) << 8))
        let reservedSectors = UInt64(UInt16(bpb[14]) | (UInt16(bpb[15]) << 8))
        let numFATs = Int(bpb[16])
        let fatSize16 = UInt64(UInt16(bpb[22]) | (UInt16(bpb[23]) << 8))
        let fatSize32 = UInt64(UInt32(bpb[36]) | (UInt32(bpb[37]) << 8) | (UInt32(bpb[38]) << 16) | (UInt32(bpb[39]) << 24))
        let fatSectors = fatSize16 != 0 ? fatSize16 : fatSize32

        guard bytesPerSector == 512, numFATs >= 2, fatSectors > 0 else {
            throw LabFailure("当前镜像不含双 FAT 表，无法模拟 FAT1/FAT2 同步掉电。")
        }

        let fat1Offset = bpbOffset + reservedSectors * 512
        let fat2Offset = fat1Offset + fatSectors * 512

        // Read first sector of FAT1 (golden) and FAT2.
        try fh.seek(toOffset: fat1Offset)
        guard let fat1Sector = try fh.read(upToCount: 512), fat1Sector.count == 512 else {
            throw LabFailure("无法读取 FAT1 首扇区。")
        }
        try fh.seek(toOffset: fat2Offset)
        guard var fat2Sector = try fh.read(upToCount: 512), fat2Sector.count == 512 else {
            throw LabFailure("无法读取 FAT2 首扇区。")
        }

        // Inject torn sync: flip a byte in FAT2 (simulating power cut before FAT2 flush).
        fat2Sector[16] ^= 0xFF
        fat2Sector[17] ^= 0xAA
        try fh.seek(toOffset: fat2Offset)
        try fh.write(contentsOf: fat2Sector)
        try fh.synchronize()

        let afterCut = try FatFsValidator.inspect(url: imageURL)

        // Recover: synchronize FAT2 from authoritative FAT1.
        try fh.seek(toOffset: fat2Offset)
        try fh.write(contentsOf: fat1Sector)
        try fh.synchronize()

        let afterRecovery = try FatFsValidator.inspect(url: imageURL)
        return FatFsPowerCutRecoveryReport(
            beforeValid: before.isValid,
            afterCutValid: afterCut.isValid,
            afterCutIssues: afterCut.issues,
            afterRecoveryValid: afterRecovery.isValid,
            repairedBytes: 512,
            fat1Offset: fat1Offset,
            fat2Offset: fat2Offset
        )
    }
}

public enum PowerCutStage: String, Codable, CaseIterable, Sendable {
    case idle = "idle"
    case eraseInProgress = "erase_in_progress"
    case pageProgramInProgress = "page_program_in_progress"
    case crossPageProgram = "cross_page_program"
    case dataSync = "data_sync"
    case dirUpdate = "dir_update"

    public var title: String {
        switch self {
        case .idle: return "空闲已提交阶段"
        case .eraseInProgress: return "扇区/块擦除进行中"
        case .pageProgramInProgress: return "单页编程进行中"
        case .crossPageProgram: return "跨页写进行中"
        case .dataSync: return "文件系统数据/FAT 同步阶段"
        case .dirUpdate: return "文件系统目录项更新阶段"
        }
    }
}

public struct PowerCutStageSnapshot: Equatable, Sendable {
    public let stage: PowerCutStage
    public let affectedStart: Int
    public let affectedLength: Int
    public let writtenBytes: Int
    public let integrityState: PowerCutIntegrityState
    public let recoveryPolicy: String

    public var affectedRange: Range<Int>? {
        guard affectedLength > 0 else { return nil }
        return affectedStart..<(affectedStart + affectedLength)
    }

    public static func parse(_ raw: String) throws -> PowerCutStageSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("PWRCUT_STAGE_") ? String(trimmed.dropFirst("PWRCUT_STAGE_".count)) : trimmed
        let parts = body.split(separator: " ")
        guard parts.count == 6,
              let stage = PowerCutStage(rawValue: String(parts[0])),
              let start = Int(parts[1], radix: 16),
              let length = Int(parts[2]),
              let written = Int(parts[3]),
              let integrity = PowerCutIntegrityState(rawValue: String(parts[4])) else {
            throw LabFailure("掉电阶段快照格式无效：\(trimmed)")
        }
        return PowerCutStageSnapshot(
            stage: stage,
            affectedStart: start,
            affectedLength: length,
            writtenBytes: written,
            integrityState: integrity,
            recoveryPolicy: String(parts[5])
        )
    }
}

/// Application-layer append-only WAL record stored in NOR Flash.
/// Layout: [0..3]=magic(0x57414C31 "WAL1"), [4..7]=seq, [8..11]=payloadLen,
/// [12..15]=CRC32(seq||len||payload), [16..16+len-1]=payload, [16+len..19+len]=commitMarker(0xC001C0DE).
public struct FlashWALRecord: Equatable, Sendable {
    public static let magic: UInt32 = 0x5741_4C31
    public static let commitMarker: UInt32 = 0xC001_C0DE

    public let offset: Int
    public let sequence: UInt32
    public let payload: Data

    public init(offset: Int, sequence: UInt32, payload: Data) {
        self.offset = offset
        self.sequence = sequence
        self.payload = payload
    }

    public static func encode(sequence: UInt32, payload: Data) -> Data {
        var crcInput = Data()
        appendLE32(&crcInput, sequence)
        appendLE32(&crcInput, UInt32(payload.count))
        crcInput.append(payload)
        let crc = PowerCutRecoveryAnalyzer.crc32(crcInput)

        var out = Data()
        appendLE32(&out, magic)
        appendLE32(&out, sequence)
        appendLE32(&out, UInt32(payload.count))
        appendLE32(&out, crc)
        out.append(payload)
        appendLE32(&out, commitMarker)
        return out
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}

public struct FlashLogIncompleteSlot: Equatable, Sendable {
    public let offset: Int
    public let slotSize: Int
    public let nonErasedBytes: Int
    public let reason: String
}

public struct FlashLogRecoveryReport: Equatable, Sendable {
    public let committedRecords: [FlashWALRecord]
    public let incompleteTails: [FlashLogIncompleteSlot]
    public let erasedSlotOffsets: [Int]
    public let affectedRange: Range<Int>?
    public let nextAppendOffset: Int?
}

/// Application-layer commit-log recovery analyzer (intentionally separated from raw NOR media rules).
public enum FlashLogRecoveryAnalyzer {
    private static func readLE32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    /// Analyze explicit record slots (supports both single-page and cross-page record offsets).
    public static func analyzeSlots(image: Data, slots: [(offset: Int, maxLength: Int)]) -> FlashLogRecoveryReport {
        var committed: [FlashWALRecord] = []
        var incomplete: [FlashLogIncompleteSlot] = []
        var erased: [Int] = []
        var minAffected: Int?
        var maxAffected: Int?
        var nextFree: Int?

        for slot in slots {
            guard slot.offset >= 0, slot.maxLength >= 20, slot.offset + slot.maxLength <= image.count else {
                continue
            }
            let slice = image.subdata(in: slot.offset..<(slot.offset + slot.maxLength))
            let nonFF = slice.filter { $0 != 0xFF }.count
            if nonFF == 0 {
                erased.append(slot.offset)
                if nextFree == nil { nextFree = slot.offset }
                continue
            }

            let magic = readLE32(slice, 0)
            let seq = readLE32(slice, 4)
            let payloadLen = Int(readLE32(slice, 8))
            let storedCRC = readLE32(slice, 12)

            var failReason: String?
            if magic != FlashWALRecord.magic {
                failReason = "头部魔数不匹配或已撕裂 (0x\(String(magic, radix: 16)))"
            } else if payloadLen <= 0 || 20 + payloadLen > slot.maxLength {
                failReason = "载荷长度非法或未写完 (\(payloadLen) B)"
            } else {
                let payload = slice.subdata(in: 16..<(16 + payloadLen))
                let marker = readLE32(slice, 16 + payloadLen)
                var crcInput = Data()
                crcInput.append(slice.subdata(in: 4..<12))
                crcInput.append(payload)
                let calcCRC = PowerCutRecoveryAnalyzer.crc32(crcInput)
                if marker != FlashWALRecord.commitMarker {
                    failReason = "缺少尾部提交标记 (0x\(String(marker, radix: 16)))，属于未完成尾部"
                } else if calcCRC != storedCRC {
                    failReason = "CRC-32 校验失败（记录 0x\(String(storedCRC, radix: 16)) vs 计算 0x\(String(calcCRC, radix: 16))）"
                } else {
                    committed.append(FlashWALRecord(offset: slot.offset, sequence: seq, payload: payload))
                }
            }

            if let reason = failReason {
                incomplete.append(FlashLogIncompleteSlot(
                    offset: slot.offset,
                    slotSize: slot.maxLength,
                    nonErasedBytes: nonFF,
                    reason: reason
                ))
                minAffected = min(minAffected ?? slot.offset, slot.offset)
                maxAffected = max(maxAffected ?? (slot.offset + slot.maxLength), slot.offset + slot.maxLength)
            }
        }

        let affected: Range<Int>? = if let lo = minAffected, let hi = maxAffected { lo..<hi } else { nil }
        return FlashLogRecoveryReport(
            committedRecords: committed,
            incompleteTails: incomplete,
            erasedSlotOffsets: erased,
            affectedRange: affected,
            nextAppendOffset: nextFree
        )
    }
}

public struct FatFsCorruptionDiagnosis: Equatable, Sendable {
    public let isHealthy: Bool
    public let errors: [String]
    public let autoFormatted: Bool
    public let fabricatedRecovery: Bool
    public let imageUntouched: Bool
    public let beforeSHA256: String
    public let afterSHA256: String
}

/// Strictly validates a potentially power-cut damaged FatFs image without ever auto-formatting
/// or fabricating recovery success.
public enum FatFsPowerCutVerifier {
    public static func diagnose(imageURL: URL) throws -> FatFsCorruptionDiagnosis {
        let beforeHash = try FatFsValidator.fileSHA256(url: imageURL)
        var errors: [String] = []
        var healthy = false
        do {
            let report = try FatFsValidator.inspect(url: imageURL)
            healthy = report.isValid
            errors = report.issues
        } catch {
            healthy = false
            errors = [error.localizedDescription]
        }
        let afterHash = try FatFsValidator.fileSHA256(url: imageURL)
        return FatFsCorruptionDiagnosis(
            isHealthy: healthy,
            errors: errors,
            autoFormatted: false,
            fabricatedRecovery: false,
            imageUntouched: beforeHash == afterHash,
            beforeSHA256: beforeHash,
            afterSHA256: afterHash
        )
    }

    /// Injects a simulated power cut during directory update on an isolated image copy:
    /// writes a directory entry pointing to an unallocated FAT cluster (dir_update torn before FAT flush).
    public static func injectDirUpdateCut(imageURL: URL, fileName: String = "TORNDIR.BIN", declaredSize: UInt32 = 4096) throws {
        let fh = try FileHandle(forUpdating: imageURL)
        defer { try? fh.close() }
        let report = try FatFsValidator.inspect(url: imageURL)
        guard report.fsType == .fat16 else {
            throw LabFailure("目录更新断电注入当前支持 FAT16 镜像。")
        }
        let rootDirOffset = (UInt64(report.partitionStartLBA) + UInt64(report.reservedSectors) + UInt64(report.fatCount) * UInt64(report.sectorsPerFat)) * 512
        try fh.seek(toOffset: rootDirOffset)
        guard var dirBlock = try fh.read(upToCount: 512), dirBlock.count == 512 else {
            throw LabFailure("无法读取 FAT16 根目录扇区。")
        }
        var slot: Int?
        for off in stride(from: 0, to: 512, by: 32) {
            if dirBlock[off] == 0x00 || dirBlock[off] == 0xE5 {
                slot = off
                break
            }
        }
        guard let targetSlot = slot else { throw LabFailure("根目录首扇区已满。") }
        var entry = Data(repeating: 0, count: 32)
        let parts = fileName.uppercased().split(separator: ".", maxSplits: 1)
        let base = Array(String(parts[0]).utf8.prefix(8))
        let ext = parts.count > 1 ? Array(String(parts[1]).utf8.prefix(3)) : []
        let name83 = base + Array(repeating: UInt8(0x20), count: 8 - base.count)
            + ext + Array(repeating: UInt8(0x20), count: 3 - ext.count)
        entry.replaceSubrange(0..<11, with: name83)
        entry[11] = 0x20
        // Point to cluster 200 which is still 0x0000 (unallocated) in FAT1/FAT2
        entry[26] = 200
        entry[27] = 0
        entry[28] = UInt8(declaredSize & 0xFF)
        entry[29] = UInt8((declaredSize >> 8) & 0xFF)
        entry[30] = UInt8((declaredSize >> 16) & 0xFF)
        entry[31] = UInt8((declaredSize >> 24) & 0xFF)
        dirBlock.replaceSubrange(targetSlot..<(targetSlot + 32), with: entry)
        try fh.seek(toOffset: rootDirOffset)
        try fh.write(contentsOf: dirBlock)
        try fh.synchronize()
    }

    /// Injects a simulated power cut during FAT/data sync (FAT1 updated, FAT2 stale).
    public static func injectDataSyncCut(imageURL: URL) throws {
        let report = try FatFsValidator.inspect(url: imageURL)
        guard report.fatCount >= 2, report.sectorsPerFat > 0 else {
            throw LabFailure("镜像不含双 FAT 表。")
        }
        let fat2Off = (UInt64(report.partitionStartLBA) + UInt64(report.reservedSectors) + UInt64(report.sectorsPerFat)) * 512
        let fh = try FileHandle(forUpdating: imageURL)
        defer { try? fh.close() }
        try fh.seek(toOffset: fat2Off)
        guard var sec = try fh.read(upToCount: 512), sec.count == 512 else {
            throw LabFailure("无法读取 FAT2 首扇区。")
        }
        sec[8] ^= 0xFF
        sec[9] ^= 0x5A
        try fh.seek(toOffset: fat2Off)
        try fh.write(contentsOf: sec)
        try fh.synchronize()
    }
}
