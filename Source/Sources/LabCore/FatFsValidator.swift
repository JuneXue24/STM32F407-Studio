#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

public enum FatFsType: String, Sendable, Equatable {
    case fat12 = "FAT12"
    case fat16 = "FAT16"
    case fat32 = "FAT32"
    case unknown = "未知"
}

public struct FatFsEntry: Sendable, Equatable, Identifiable {
    public var id: String { "\(name)-\(firstCluster)-\(sizeBytes)" }
    public let name: String
    public let isDirectory: Bool
    public let isReadOnly: Bool
    public let isHidden: Bool
    public let sizeBytes: UInt32
    public let firstCluster: UInt32
}

public struct FatFsReport: Sendable, Equatable {
    public let fsType: FatFsType
    public let partitionStartLBA: UInt32
    public let bytesPerSector: Int
    public let sectorsPerCluster: Int
    public let reservedSectors: Int
    public let fatCount: Int
    public let sectorsPerFat: UInt32
    public let totalSectors: UInt32
    public let totalClusters: UInt32
    public let volumeLabel: String
    public let fatCopiesConsistent: Bool
    public let fsInfoValid: Bool
    public let rootEntries: [FatFsEntry]
    public let issues: [String]

    public var isValid: Bool { issues.isEmpty && (fsType == .fat16 || fsType == .fat32) }
    public var clusterSizeBytes: Int { bytesPerSector * sectorsPerCluster }
    public var totalBytes: UInt64 { UInt64(totalSectors) * UInt64(bytesPerSector) }

    public var summaryLine: String {
        let sizeMB = Double(totalBytes) / Double(1024 * 1024)
        let sizeText = sizeMB >= 1024 ? String(format: "%.1f GiB", sizeMB / 1024.0) : String(format: "%.0f MiB", sizeMB)
        return "\(fsType.rawValue) · \(sizeText) · 簇 \(clusterSizeBytes / 1024) KiB · \(rootEntries.count) 项 · \(isValid ? "校验通过" : "存在 \(issues.count) 项异常")"
    }
}

public enum FatFsImageBuilder {
    /// Create a sparse microSD image formatted as FAT16 (32 MiB) or FAT32 (128 MiB – 16 GiB).
    public static func createImage(at url: URL, capacity: MicroSDCapacity, volumeLabel: String = "VIRTUAL LAB") throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tmp) }
        guard fm.createFile(atPath: tmp.path, contents: nil) else {
            throw LabFailure("创建 microSD 镜像失败。")
        }
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        try handle.truncate(atOffset: capacity.capacityBytes)

        let labelBytes = paddedLabel(volumeLabel)
        if capacity == .mb32 {
            try formatFAT16_32MiB(handle: handle, labelBytes: labelBytes)
        } else {
            try formatFAT32(handle: handle, capacity: capacity, labelBytes: labelBytes)
        }
        try handle.synchronize()
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.moveItem(at: tmp, to: url)
    }

    private static func paddedLabel(_ label: String) -> [UInt8] {
        let upper = label.uppercased().filter { $0.isASCII && $0.isLetter || $0.isNumber || $0 == " " || $0 == "_" || $0 == "-" }
        let bytes = Array(upper.utf8.prefix(11))
        return bytes + Array(repeating: UInt8(0x20), count: max(0, 11 - bytes.count))
    }

    private static func putLE(_ data: inout Data, _ offset: Int, _ value: UInt64, _ count: Int) {
        for i in 0..<count {
            data[offset + i] = UInt8(truncatingIfNeeded: value >> (i * 8))
        }
    }

    /// Preserves legacy 32 MiB FAT16 boot sector layout (including `EB 3C 90 "XYD LAB "` for regression compatibility).
    private static func formatFAT16_32MiB(handle: FileHandle, labelBytes: [UInt8]) throws {
        var boot = Data(repeating: 0, count: 512)
        boot.replaceSubrange(0..<11, with: [0xEB, 0x3C, 0x90] + Array("XYD LAB ".utf8))
        putLE(&boot, 11, 512, 2)        // BytsPerSec
        putLE(&boot, 13, 4, 1)          // SecPerClus (2 KiB)
        putLE(&boot, 14, 1, 2)          // RsvdSecCnt
        putLE(&boot, 16, 2, 1)          // NumFATs
        putLE(&boot, 17, 512, 2)        // RootEntCnt (32 sectors)
        putLE(&boot, 21, 0xF8, 1)       // Media
        putLE(&boot, 22, 64, 2)         // FATSz16
        putLE(&boot, 24, 32, 2)         // SecPerTrk
        putLE(&boot, 26, 64, 2)         // NumHeads
        putLE(&boot, 32, 65536, 4)      // TotSec32
        putLE(&boot, 36, 0x80, 1)       // DrvNum
        putLE(&boot, 38, 0x29, 1)       // BootSig
        putLE(&boot, 39, 0x0407_0321, 4)// VolID
        boot.replaceSubrange(43..<54, with: labelBytes)
        boot.replaceSubrange(54..<62, with: Array("FAT16   ".utf8))
        boot[510] = 0x55
        boot[511] = 0xAA

        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: boot)
        let fatHeader = Data([0xF8, 0xFF, 0xFF, 0xFF])
        for sector in [UInt64(1), UInt64(65)] {
            try handle.seek(toOffset: sector * 512)
            try handle.write(contentsOf: fatHeader)
        }
    }

    private static func formatFAT32(handle: FileHandle, capacity: MicroSDCapacity, labelBytes: [UInt8]) throws {
        let totalSectors = UInt64(capacity.totalSectors)
        let reservedSectors: UInt64 = 32
        let numFATs: UInt64 = 2
        let sectorsPerCluster: UInt64
        switch capacity {
        case .mb128: sectorsPerCluster = 2     // 1 KiB -> ~129,000 clusters (>= 65525 for FAT32)
        case .mb512: sectorsPerCluster = 8     // 4 KiB -> ~130,000 clusters
        case .gb2:   sectorsPerCluster = 8     // 4 KiB -> ~523,000 clusters
        case .gb4:   sectorsPerCluster = 16    // 8 KiB -> ~523,000 clusters
        case .gb16:  sectorsPerCluster = 64    // 32 KiB -> ~524,000 clusters
        case .mb32:  sectorsPerCluster = 1
        }

        // Standard Microsoft FAT32 FATSz32 calculation
        let tmpVal1 = totalSectors - reservedSectors
        let tmpVal2 = (256 * sectorsPerCluster + numFATs) / 2
        let fatSize32 = (tmpVal1 + tmpVal2 - 1) / tmpVal2
        let dataStartSector = reservedSectors + numFATs * fatSize32
        let dataSectors = totalSectors - dataStartSector
        let totalClusters = dataSectors / sectorsPerCluster

        var boot = Data(repeating: 0, count: 512)
        boot.replaceSubrange(0..<11, with: [0xEB, 0x58, 0x90] + Array("XYDFAT32".utf8))
        putLE(&boot, 11, 512, 2)                // BytsPerSec
        putLE(&boot, 13, sectorsPerCluster, 1)  // SecPerClus
        putLE(&boot, 14, reservedSectors, 2)    // RsvdSecCnt
        putLE(&boot, 16, numFATs, 1)            // NumFATs
        putLE(&boot, 17, 0, 2)                  // RootEntCnt = 0 for FAT32
        putLE(&boot, 21, 0xF8, 1)               // Media
        putLE(&boot, 22, 0, 2)                  // FATSz16 = 0 for FAT32
        putLE(&boot, 24, 63, 2)                 // SecPerTrk
        putLE(&boot, 26, 255, 2)                // NumHeads
        putLE(&boot, 32, totalSectors, 4)       // TotSec32
        putLE(&boot, 36, fatSize32, 4)          // FATSz32
        putLE(&boot, 40, 0, 2)                  // ExtFlags
        putLE(&boot, 42, 0, 2)                  // FSVer
        putLE(&boot, 44, 2, 4)                  // RootClus = 2
        putLE(&boot, 48, 1, 2)                  // FSInfo = sector 1
        putLE(&boot, 50, 6, 2)                  // BkBootSec = sector 6
        putLE(&boot, 64, 0x80, 1)               // DrvNum
        putLE(&boot, 66, 0x29, 1)               // BootSig
        putLE(&boot, 67, 0x0407_1620, 4)        // VolID
        boot.replaceSubrange(71..<82, with: labelBytes)
        boot.replaceSubrange(82..<90, with: Array("FAT32   ".utf8))
        boot[510] = 0x55
        boot[511] = 0xAA

        // FSInfo sector (sector 1)
        var fsInfo = Data(repeating: 0, count: 512)
        putLE(&fsInfo, 0, 0x4161_5252, 4)       // LeadSig "RRaA"
        putLE(&fsInfo, 484, 0x6141_7272, 4)     // StrucSig "rrAa"
        putLE(&fsInfo, 488, max(0, totalClusters - 1), 4) // Free_Count
        putLE(&fsInfo, 492, 3, 4)               // Nxt_Free
        putLE(&fsInfo, 508, 0xAA55_0000, 4)     // TrailSig

        // Write primary & backup boot + FSInfo
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: boot)
        try handle.seek(toOffset: 512)
        try handle.write(contentsOf: fsInfo)
        try handle.seek(toOffset: 6 * 512)
        try handle.write(contentsOf: boot)
        try handle.seek(toOffset: 7 * 512)
        try handle.write(contentsOf: fsInfo)

        // FAT1 & FAT2 initial entries: [0]=0x0FFFFFF8, [1]=0x0FFFFFFF, [2]=0x0FFFFFFF (root dir EOC)
        var fatHead = Data(repeating: 0, count: 12)
        putLE(&fatHead, 0, 0x0FFF_FFF8, 4)
        putLE(&fatHead, 4, 0x0FFF_FFFF, 4)
        putLE(&fatHead, 8, 0x0FFF_FFFF, 4)
        for fatIndex in 0..<numFATs {
            let offset = (reservedSectors + fatIndex * fatSize32) * 512
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: fatHead)
        }

        // Root directory volume label entry at cluster 2 (dataStartSector)
        var volEntry = Data(repeating: 0, count: 32)
        volEntry.replaceSubrange(0..<11, with: labelBytes)
        volEntry[11] = 0x08 // ATTR_VOLUME_ID
        try handle.seek(toOffset: dataStartSector * 512)
        try handle.write(contentsOf: volEntry)
    }
}

public enum FatFsValidator {
    private static func readBytes(_ handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else {
            throw LabFailure("镜像读取越界（偏移 0x\(String(offset, radix: 16))，请求 \(count) B）。")
        }
        return data
    }

    private static func u16(_ d: Data, _ o: Int) -> Int {
        Int(d[o]) | (Int(d[o + 1]) << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func putLE(_ data: inout Data, _ offset: Int, _ value: UInt32, _ count: Int) {
        for i in 0..<count {
            data[offset + i] = UInt8(truncatingIfNeeded: value >> (i * 8))
        }
    }

    private struct Layout {
        let partLBA: UInt32
        let fsType: FatFsType
        let bytesPerSec: Int
        let secPerClus: Int
        let rsvdSec: Int
        let numFATs: Int
        let rootEntCnt: Int
        let fatSz: UInt32
        let totSec: UInt32
        let rootClus: UInt32
        let fsInfoSec: Int
        let totalClusters: UInt32
        let volumeLabel: String
        let firstDataSector: UInt64
        let rootDirSectors: UInt64
    }

    private static func parseLayout(_ handle: FileHandle, issues: inout [String]) throws -> Layout {
        let sector0 = try readBytes(handle, offset: 0, count: 512)
        guard sector0[510] == 0x55 && sector0[511] == 0xAA else {
            throw LabFailure("镜像缺少有效的 0x55AA 引导扇区签名。")
        }

        // Detect MBR vs Superfloppy PBR
        var partLBA: UInt32 = 0
        let looksLikeBPB = (sector0[0] == 0xEB || sector0[0] == 0xE9)
            && u16(sector0, 11) == 512
            && sector0[13] != 0
            && (sector0[13] & (sector0[13] - 1)) == 0
        if !looksLikeBPB {
            for idx in 0..<4 {
                let entryOff = 446 + idx * 16
                let partType = sector0[entryOff + 4]
                if [0x04, 0x06, 0x0B, 0x0C, 0x0E].contains(partType) {
                    let lba = u32(sector0, entryOff + 8)
                    if lba > 0 { partLBA = lba; break }
                }
            }
        }

        let bpb = partLBA == 0 ? sector0 : try readBytes(handle, offset: UInt64(partLBA) * 512, count: 512)
        if bpb[510] != 0x55 || bpb[511] != 0xAA {
            issues.append("分区引导扇区缺少 0x55AA 签名。")
        }
        let bytesPerSec = u16(bpb, 11)
        let secPerClus = Int(bpb[13])
        let rsvdSec = u16(bpb, 14)
        let numFATs = Int(bpb[16])
        let rootEntCnt = u16(bpb, 17)
        let totSec16 = UInt32(u16(bpb, 19))
        let fatSz16 = UInt32(u16(bpb, 22))
        let totSec32 = u32(bpb, 32)
        let fatSz32 = u32(bpb, 36)

        if bytesPerSec != 512 { issues.append("扇区大小不是 512 B（当前 \(bytesPerSec) B）。") }
        if secPerClus == 0 || (secPerClus & (secPerClus - 1)) != 0 {
            issues.append("每簇扇区数不是 2 的整数次幂（当前 \(secPerClus)）。")
        }
        if rsvdSec == 0 { issues.append("保留扇区数为 0。") }
        if numFATs == 0 { issues.append("FAT 表数量为 0。") }

        let fatSz = fatSz16 != 0 ? fatSz16 : fatSz32
        let totSec = totSec16 != 0 ? totSec16 : totSec32
        let rootDirSectors = UInt64((rootEntCnt * 32 + max(1, bytesPerSec) - 1) / max(1, bytesPerSec))
        let firstDataSector = UInt64(rsvdSec) + UInt64(numFATs) * UInt64(fatSz) + rootDirSectors
        let dataSectors = UInt64(totSec) > firstDataSector ? UInt64(totSec) - firstDataSector : 0
        let totalClusters = secPerClus > 0 ? UInt32(dataSectors / UInt64(secPerClus)) : 0

        let fsType: FatFsType
        if totalClusters == 0 {
            fsType = .unknown
            issues.append("数据区簇数为 0，无法识别 FAT 类型。")
        } else if totalClusters < 4085 {
            fsType = .fat12
        } else if totalClusters < 65525 {
            fsType = .fat16
        } else {
            fsType = .fat32
        }

        let rootClus = fsType == .fat32 ? u32(bpb, 44) : 0
        let fsInfoSec = fsType == .fat32 ? u16(bpb, 48) : 0
        let labelRange = fsType == .fat32 ? (71..<82) : (43..<54)
        let label = String(bytes: bpb[labelRange], encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return Layout(
            partLBA: partLBA, fsType: fsType, bytesPerSec: max(512, bytesPerSec),
            secPerClus: max(1, secPerClus), rsvdSec: rsvdSec, numFATs: numFATs,
            rootEntCnt: rootEntCnt, fatSz: fatSz, totSec: totSec, rootClus: rootClus,
            fsInfoSec: fsInfoSec, totalClusters: totalClusters, volumeLabel: label,
            firstDataSector: firstDataSector, rootDirSectors: rootDirSectors
        )
    }

    public static func inspect(url: URL) throws -> FatFsReport {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var issues: [String] = []
        let layout = try parseLayout(handle, issues: &issues)

        // Check FAT1 vs FAT2 consistency (first 8 sectors or fatSz)
        var fatConsistent = true
        if layout.numFATs >= 2 && layout.fatSz > 0 {
            let checkSectors = Int(min(UInt32(8), layout.fatSz))
            let checkBytes = checkSectors * layout.bytesPerSec
            let fat1Off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec)) * UInt64(layout.bytesPerSec)
            let fat2Off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec) + UInt64(layout.fatSz)) * UInt64(layout.bytesPerSec)
            let f1 = try readBytes(handle, offset: fat1Off, count: checkBytes)
            let f2 = try readBytes(handle, offset: fat2Off, count: checkBytes)
            if f1 != f2 {
                fatConsistent = false
                issues.append("FAT1 与 FAT2 前 \(checkSectors) 扇区不一致。")
            }
        }

        // Check FSInfo for FAT32
        var fsInfoValid = true
        if layout.fsType == .fat32 {
            if layout.fsInfoSec > 0 && layout.fsInfoSec < layout.rsvdSec {
                let off = (UInt64(layout.partLBA) + UInt64(layout.fsInfoSec)) * UInt64(layout.bytesPerSec)
                let info = try readBytes(handle, offset: off, count: 512)
                fsInfoValid = u32(info, 0) == 0x4161_5252
                    && u32(info, 484) == 0x6141_7272
                    && u32(info, 508) == 0xAA55_0000
                if !fsInfoValid { issues.append("FAT32 FSInfo 扇区签名无效。") }
            } else {
                fsInfoValid = false
                issues.append("FAT32 FSInfo 扇区索引无效。")
            }
        }

        // Parse root directory entries
        let rootEntries = try readRootEntries(handle: handle, layout: layout)

        // Read-only cluster chain integrity verification for non-empty files (never mutates or auto-formats).
        if layout.fsType == .fat16 || layout.fsType == .fat32 {
            let fatEntrySize = layout.fsType == .fat32 ? 4 : 2
            let fat1Off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec)) * UInt64(layout.bytesPerSec)
            let eocThreshold: UInt32 = layout.fsType == .fat32 ? 0x0FFF_FFF8 : 0xFFF8
            let clusterBytes = UInt64(layout.secPerClus * layout.bytesPerSec)
            let maxValidCluster = layout.totalClusters + 1

            for entry in rootEntries where !entry.isDirectory && entry.sizeBytes > 0 {
                if entry.firstCluster < 2 || entry.firstCluster > maxValidCluster {
                    issues.append("文件「\(entry.name)」起始簇无效（cluster=\(entry.firstCluster)）。")
                    continue
                }
                var current = entry.firstCluster
                var visited = Set<UInt32>()
                var chainClusters: UInt64 = 0
                let neededClusters = (UInt64(entry.sizeBytes) + clusterBytes - 1) / clusterBytes
                var chainBroken = false

                while current >= 2 && current <= maxValidCluster && chainClusters < neededClusters + 16 {
                    if !visited.insert(current).inserted {
                        issues.append("文件「\(entry.name)」FAT 簇链存在循环引用（cluster=\(current)）。")
                        chainBroken = true
                        break
                    }
                    let fatOff = fat1Off + UInt64(current) * UInt64(fatEntrySize)
                    let rawFat = try readBytes(handle, offset: fatOff, count: fatEntrySize)
                    let nextVal = layout.fsType == .fat32 ? (u32(rawFat, 0) & 0x0FFF_FFFF) : UInt32(u16(rawFat, 0))
                    if nextVal == 0 {
                        issues.append("文件「\(entry.name)」目录项指向未分配的 FAT 簇（cluster=\(current)，可能因数据同步或目录更新中断）。")
                        chainBroken = true
                        break
                    }
                    chainClusters += 1
                    if nextVal >= eocThreshold {
                        break
                    }
                    if nextVal < 2 || nextVal > maxValidCluster {
                        issues.append("文件「\(entry.name)」FAT 簇链包含越界簇号（\(current)->\(nextVal)）。")
                        chainBroken = true
                        break
                    }
                    current = nextVal
                }
                if !chainBroken && chainClusters * clusterBytes < UInt64(entry.sizeBytes) {
                    issues.append("文件「\(entry.name)」声明长度 (\(entry.sizeBytes) B) 超过已分配簇链容量 (\(chainClusters * clusterBytes) B)，存在未完成尾部。")
                }
            }
        }

        return FatFsReport(
            fsType: layout.fsType,
            partitionStartLBA: layout.partLBA,
            bytesPerSector: layout.bytesPerSec,
            sectorsPerCluster: layout.secPerClus,
            reservedSectors: layout.rsvdSec,
            fatCount: layout.numFATs,
            sectorsPerFat: layout.fatSz,
            totalSectors: layout.totSec,
            totalClusters: layout.totalClusters,
            volumeLabel: layout.volumeLabel,
            fatCopiesConsistent: fatConsistent,
            fsInfoValid: fsInfoValid,
            rootEntries: rootEntries,
            issues: issues
        )
    }

    private static func rootDirByteOffset(_ layout: Layout) -> UInt64 {
        if layout.fsType == .fat32 {
            let clus = max(UInt32(2), layout.rootClus)
            let sector = UInt64(layout.partLBA) + layout.firstDataSector + UInt64(clus - 2) * UInt64(layout.secPerClus)
            return sector * UInt64(layout.bytesPerSec)
        } else {
            let sector = UInt64(layout.partLBA) + UInt64(layout.rsvdSec) + UInt64(layout.numFATs) * UInt64(layout.fatSz)
            return sector * UInt64(layout.bytesPerSec)
        }
    }

    private static func rootDirByteLength(_ layout: Layout) -> Int {
        if layout.fsType == .fat32 {
            return layout.secPerClus * layout.bytesPerSec
        } else {
            return Int(layout.rootDirSectors) * layout.bytesPerSec
        }
    }

    private static func readRootEntries(handle: FileHandle, layout: Layout) throws -> [FatFsEntry] {
        let dirData = try readBytes(handle, offset: rootDirByteOffset(layout), count: min(32768, rootDirByteLength(layout)))
        var entries: [FatFsEntry] = []
        for off in stride(from: 0, to: dirData.count, by: 32) {
            let first = dirData[off]
            if first == 0x00 { break }
            if first == 0xE5 { continue }
            let attr = dirData[off + 11]
            if attr == 0x0F || (attr & 0x08) != 0 { continue } // LFN or Volume ID
            let rawName = String(bytes: dirData[off..<(off + 8)], encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
            let rawExt = String(bytes: dirData[(off + 8)..<(off + 11)], encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
            let fullName = rawExt.isEmpty ? rawName : "\(rawName).\(rawExt)"
            let clusHi = UInt32(u16(dirData, off + 20))
            let clusLo = UInt32(u16(dirData, off + 26))
            let cluster = (clusHi << 16) | clusLo
            let size = u32(dirData, off + 28)
            entries.append(FatFsEntry(
                name: fullName,
                isDirectory: (attr & 0x10) != 0,
                isReadOnly: (attr & 0x01) != 0,
                isHidden: (attr & 0x02) != 0,
                sizeBytes: size,
                firstCluster: cluster
            ))
        }
        return entries
    }

    private static func format83Name(_ name: String) throws -> [UInt8] {
        let upper = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = upper.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let base = String(parts[0])
        let ext = parts.count > 1 ? String(parts[1]) : ""
        guard !base.isEmpty, base.count <= 8, ext.count <= 3,
              (base + ext).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else {
            throw LabFailure("FatFs 8.3 文件名格式无效（例如 HELLO.TXT）。")
        }
        let b = Array(base.utf8) + Array(repeating: UInt8(0x20), count: 8 - base.count)
        let e = Array(ext.utf8) + Array(repeating: UInt8(0x20), count: 3 - ext.count)
        return b + e
    }

    /// Write or overwrite a file in the root directory (supports both FAT16 and FAT32) for FatFs firmware testing.
    public static func writeTestFile(url: URL, name: String, content: Data) throws {
        guard content.count <= 1024 * 1024 else {
            throw LabFailure("单次测试文件写入上限为 1 MiB。")
        }
        let name83 = try format83Name(name)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        var issues: [String] = []
        let layout = try parseLayout(handle, issues: &issues)
        guard layout.fsType == .fat16 || layout.fsType == .fat32 else {
            throw LabFailure("仅支持向 FAT16 或 FAT32 镜像写入测试文件。")
        }

        let clusterBytes = layout.secPerClus * layout.bytesPerSec
        let clustersNeeded = max(1, (content.count + clusterBytes - 1) / clusterBytes)
        let fatEntrySize = layout.fsType == .fat32 ? 4 : 2
        let fat1Off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec)) * UInt64(layout.bytesPerSec)

        // Scan first 4096 FAT entries to find free clusters
        let scanCount = min(4096, Int(layout.totalClusters) + 2)
        var fatData = try readBytes(handle, offset: fat1Off, count: scanCount * fatEntrySize)
        var allocated: [UInt32] = []
        let startCluster = layout.fsType == .fat32 ? 3 : 2
        for c in startCluster..<scanCount {
            let val: UInt32
            if layout.fsType == .fat32 {
                val = u32(fatData, c * 4) & 0x0FFF_FFFF
            } else {
                val = UInt32(u16(fatData, c * 2))
            }
            if val == 0 {
                allocated.append(UInt32(c))
                if allocated.count == clustersNeeded { break }
            }
        }
        guard allocated.count == clustersNeeded else {
            throw LabFailure("FAT 表前 4096 簇空间不足，无法分配 \(clustersNeeded) 个簇。")
        }

        // Link cluster chain in FAT
        for (i, c) in allocated.enumerated() {
            let next: UInt32 = (i + 1 < allocated.count)
                ? allocated[i + 1]
                : (layout.fsType == .fat32 ? 0x0FFF_FFFF : 0xFFFF)
            putLE(&fatData, Int(c) * fatEntrySize, next, fatEntrySize)
        }
        for fatIndex in 0..<layout.numFATs {
            let off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec) + UInt64(fatIndex) * UInt64(layout.fatSz)) * UInt64(layout.bytesPerSec)
            try handle.seek(toOffset: off)
            try handle.write(contentsOf: fatData)
        }

        // Write file payload into allocated clusters
        for (i, c) in allocated.enumerated() {
            let start = i * clusterBytes
            let end = min(content.count, start + clusterBytes)
            var chunk = Data(repeating: 0, count: clusterBytes)
            if start < end {
                chunk.replaceSubrange(0..<(end - start), with: content[start..<end])
            }
            let sector = UInt64(layout.partLBA) + layout.firstDataSector + UInt64(c - 2) * UInt64(layout.secPerClus)
            try handle.seek(toOffset: sector * UInt64(layout.bytesPerSec))
            try handle.write(contentsOf: chunk)
        }

        // Update or insert 32-byte directory entry in root directory
        let dirOff = rootDirByteOffset(layout)
        let dirLen = min(32768, rootDirByteLength(layout))
        var dirData = try readBytes(handle, offset: dirOff, count: dirLen)
        var targetSlot: Int?
        for off in stride(from: 0, to: dirData.count, by: 32) {
            if Array(dirData[off..<(off + 11)]) == name83 {
                targetSlot = off
                break
            }
            if (dirData[off] == 0x00 || dirData[off] == 0xE5) && targetSlot == nil {
                targetSlot = off
            }
            if dirData[off] == 0x00 { break }
        }
        guard let slot = targetSlot else {
            throw LabFailure("根目录已满，无法写入新的测试文件。")
        }
        var entry = Data(repeating: 0, count: 32)
        entry.replaceSubrange(0..<11, with: name83)
        entry[11] = 0x20 // ATTR_ARCHIVE
        let firstClus = allocated[0]
        putLE(&entry, 20, firstClus >> 16, 2)
        putLE(&entry, 26, firstClus & 0xFFFF, 2)
        putLE(&entry, 28, UInt32(content.count), 4)
        dirData.replaceSubrange(slot..<(slot + 32), with: entry)
        try handle.seek(toOffset: dirOff)
        try handle.write(contentsOf: dirData)
        try handle.synchronize()
    }

    /// Read a root-directory file by following its FAT16/FAT32 cluster chain.
    public static func readFile(url: URL, name: String, maxBytes: Int = 1024 * 1024) throws -> Data {
        let targetName = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var issues: [String] = []
        let layout = try parseLayout(handle, issues: &issues)
        let entries = try readRootEntries(handle: handle, layout: layout)
        guard let entry = entries.first(where: { $0.name.uppercased() == targetName && !$0.isDirectory }) else {
            throw LabFailure("根目录中未找到文件「\(name)」。")
        }
        let toRead = min(Int(entry.sizeBytes), maxBytes)
        if toRead == 0 { return Data() }

        let clusterBytes = layout.secPerClus * layout.bytesPerSec
        let fatEntrySize = layout.fsType == .fat32 ? 4 : 2
        let fat1Off = (UInt64(layout.partLBA) + UInt64(layout.rsvdSec)) * UInt64(layout.bytesPerSec)
        let eocThreshold: UInt32 = layout.fsType == .fat32 ? 0x0FFF_FFF8 : 0xFFF8

        var result = Data()
        var current = entry.firstCluster
        var hops = 0
        while result.count < toRead && current >= 2 && current < eocThreshold && hops < 4096 {
            let sector = UInt64(layout.partLBA) + layout.firstDataSector + UInt64(current - 2) * UInt64(layout.secPerClus)
            let chunk = try readBytes(handle, offset: sector * UInt64(layout.bytesPerSec), count: clusterBytes)
            let take = min(chunk.count, toRead - result.count)
            result.append(chunk[0..<take])

            let fatOff = fat1Off + UInt64(current) * UInt64(fatEntrySize)
            let rawFat = try readBytes(handle, offset: fatOff, count: fatEntrySize)
            current = layout.fsType == .fat32 ? (u32(rawFat, 0) & 0x0FFF_FFFF) : UInt32(u16(rawFat, 0))
            hops += 1
        }
        return result
    }

    /// Streaming SHA-256 digest of an image file (read-only) for verifying original image immutability.
    public static func fileSHA256(url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Create an isolated temporary copy of a source card image so firmware tests never mutate the user's original image.
    public static func makeIsolatedCopy(from originalURL: URL, filename: String? = nil) throws -> FatFsIsolatedImage {
        let fm = FileManager.default
        let resolvedOriginal = originalURL.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: resolvedOriginal.path) else {
            throw LabFailure("源 microSD 镜像不存在：\(resolvedOriginal.path)")
        }
        let originalHash = try fileSHA256(url: resolvedOriginal)
        let tempDir = fm.temporaryDirectory.appendingPathComponent("stm32-sdio-fatfs-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let copyName = filename ?? resolvedOriginal.lastPathComponent
        let copyURL = tempDir.appendingPathComponent(copyName)
        try fm.copyItem(at: resolvedOriginal, to: copyURL)
        return FatFsIsolatedImage(
            originalURL: resolvedOriginal,
            originalSHA256: originalHash,
            tempDirectory: tempDir,
            copyURL: copyURL
        )
    }

    /// Independent read-only verification of a file written by firmware after sync/unmount.
    public static func verifyFile(url: URL, name: String, expected: Data) throws -> FatFsFileCheckResult {
        let report = try inspect(url: url)
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let entry = report.rootEntries.first(where: { $0.name.uppercased() == target && !$0.isDirectory }) else {
            return FatFsFileCheckResult(
                name: target,
                exists: false,
                expectedLength: expected.count,
                actualLength: 0,
                bytesMatch: false,
                fatConsistent: report.fatCopiesConsistent,
                firstMismatchOffset: 0
            )
        }
        let actual = try readFile(url: url, name: target, maxBytes: max(expected.count, Int(entry.sizeBytes)) + 16)
        let lengthMatches = Int(entry.sizeBytes) == expected.count && actual.count == expected.count
        var firstMismatch: Int? = nil
        let common = min(actual.count, expected.count)
        for idx in 0..<common where actual[idx] != expected[idx] {
            firstMismatch = idx
            break
        }
        if firstMismatch == nil && !lengthMatches {
            firstMismatch = common
        }
        return FatFsFileCheckResult(
            name: target,
            exists: true,
            expectedLength: expected.count,
            actualLength: Int(entry.sizeBytes),
            bytesMatch: lengthMatches && firstMismatch == nil,
            fatConsistent: report.fatCopiesConsistent,
            firstMismatchOffset: firstMismatch
        )
    }
}

public struct FatFsFileCheckResult: Sendable, Equatable {
    public let name: String
    public let exists: Bool
    public let expectedLength: Int
    public let actualLength: Int
    public let bytesMatch: Bool
    public let fatConsistent: Bool
    public let firstMismatchOffset: Int?

    public var passed: Bool {
        exists && actualLength == expectedLength && bytesMatch && fatConsistent
    }
}

public struct FatFsIsolatedImage: Sendable {
    public let originalURL: URL
    public let originalSHA256: String
    public let tempDirectory: URL
    public let copyURL: URL

    /// Confirm the user's original card image digest was never modified during testing.
    public func verifyOriginalUnchanged() throws -> Bool {
        let current = try FatFsValidator.fileSHA256(url: originalURL)
        return current == originalSHA256
    }

    public func cleanup() {
        try? FileManager.default.removeItem(at: tempDirectory)
    }
}
