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
