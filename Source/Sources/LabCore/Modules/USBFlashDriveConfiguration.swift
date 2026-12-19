import Foundation

public enum USBFlashDriveCapacity: String, Codable, CaseIterable, Identifiable, Sendable {
    case mb32 = "32m"
    case mb128 = "128m"
    case mb512 = "512m"
    case gb2 = "2g"
    case gb4 = "4g"

    public var id: Self { self }

    public var capacityBytes: UInt64 {
        switch self {
        case .mb32:  return 32 * 1024 * 1024
        case .mb128: return 128 * 1024 * 1024
        case .mb512: return 512 * 1024 * 1024
        case .gb2:   return 2 * 1024 * 1024 * 1024
        case .gb4:   return 4 * 1024 * 1024 * 1024
        }
    }

    public var sectorCount: UInt32 {
        UInt32(capacityBytes / 512)
    }

    public var microSDCapacity: MicroSDCapacity {
        switch self {
        case .mb32:  return .mb32
        case .mb128: return .mb128
        case .mb512: return .mb512
        case .gb2:   return .gb2
        case .gb4:   return .gb4
        }
    }

    public var imageFilename: String {
        "usb-\(rawValue).img"
    }

    public var fileSystemLabel: String {
        self == .mb32 ? "FAT16" : "FAT32"
    }

    public var title: String {
        switch self {
        case .mb32:  return "32 MiB"
        case .mb128: return "128 MiB"
        case .mb512: return "512 MiB"
        case .gb2:   return "2 GiB"
        case .gb4:   return "4 GiB"
        }
    }

    public var pickerTitle: String {
        "\(title) (\(fileSystemLabel))"
    }
}

public enum USBHostState: String, Codable, CaseIterable, Sendable {
    case detached, attached, addressed, configured, mscReady, suspended, fault

    public var title: String {
        switch self {
        case .detached:   return "未插入"
        case .attached:   return "已插入（待枚举）"
        case .addressed:  return "已分配地址"
        case .configured: return "已配置"
        case .mscReady:   return "MSC 就绪"
        case .suspended:  return "挂起"
        case .fault:      return "总线异常"
        }
    }
}

public enum USBSCSIOpcode: UInt8, Sendable {
    case testUnitReady  = 0x00
    case requestSense   = 0x03
    case inquiry        = 0x12
    case modeSense6     = 0x1A
    case preventRemoval = 0x1E
    case readCapacity10 = 0x25
    case read10         = 0x28
    case write10        = 0x2A
    case syncCache10    = 0x35

    public var title: String {
        switch self {
        case .testUnitReady:  return "TEST UNIT READY (0x00)"
        case .requestSense:   return "REQUEST SENSE (0x03)"
        case .inquiry:        return "INQUIRY (0x12)"
        case .modeSense6:     return "MODE SENSE(6) (0x1A)"
        case .preventRemoval: return "PREVENT REMOVAL (0x1E)"
        case .readCapacity10: return "READ CAPACITY(10) (0x25)"
        case .read10:         return "READ(10) (0x28)"
        case .write10:        return "WRITE(10) (0x2A)"
        case .syncCache10:    return "SYNC CACHE(10) (0x35)"
        }
    }
}

/// USB Mass Storage Bulk-Only Transport (BOT) CBW/CSW and SCSI Transparent Command builder/parser.
public enum USBMSCBOT {
    public static let cbwSignature: UInt32 = 0x4342_5355 // "USBC"
    public static let cswSignature: UInt32 = 0x5342_5355 // "USBS"

    public enum CSWStatus: UInt8, Sendable, Equatable {
        case passed = 0x00
        case failed = 0x01
        case phaseError = 0x02

        public var title: String {
            switch self {
            case .passed:     return "成功 (0x00)"
            case .failed:     return "失败 (0x01)"
            case .phaseError: return "阶段错误 (0x02)"
            }
        }
    }

    public struct CSW: Sendable, Equatable {
        public let tag: UInt32
        public let dataResidue: UInt32
        public let status: CSWStatus
    }

    public struct InquiryInfo: Sendable, Equatable {
        public let peripheralType: UInt8
        public let removable: Bool
        public let vendor: String
        public let product: String
        public let revision: String
    }

    public struct CapacityInfo: Sendable, Equatable {
        public let lastLBA: UInt32
        public let blockSize: UInt32
        public var totalBlocks: UInt64 { UInt64(lastLBA) + 1 }
        public var totalBytes: UInt64 { totalBlocks * UInt64(blockSize) }
    }

    public static func buildCBW(tag: UInt32, dataLength: UInt32, directionIn: Bool, lun: UInt8 = 0, cdb: [UInt8]) throws -> Data {
        guard !cdb.isEmpty, cdb.count <= 16 else {
            throw LabFailure("SCSI CDB 长度须在 1–16 字节之间。")
        }
        var buf = Data(repeating: 0, count: 31)
        putLE32(&buf, 0, cbwSignature)
        putLE32(&buf, 4, tag)
        putLE32(&buf, 8, dataLength)
        buf[12] = directionIn ? 0x80 : 0x00
        buf[13] = lun & 0x0F
        buf[14] = UInt8(cdb.count)
        buf.replaceSubrange(15..<(15 + cdb.count), with: cdb)
        return buf
    }

    public static func testUnitReadyCBW(tag: UInt32 = 1) throws -> Data {
        try buildCBW(tag: tag, dataLength: 0, directionIn: false, cdb: [0x00, 0, 0, 0, 0, 0])
    }

    public static func requestSenseCBW(tag: UInt32 = 2, allocationLength: UInt8 = 18) throws -> Data {
        try buildCBW(tag: tag, dataLength: UInt32(allocationLength), directionIn: true, cdb: [0x03, 0, 0, 0, allocationLength, 0])
    }

    public static func inquiryCBW(tag: UInt32 = 3, allocationLength: UInt8 = 36) throws -> Data {
        try buildCBW(tag: tag, dataLength: UInt32(allocationLength), directionIn: true, cdb: [0x12, 0, 0, 0, allocationLength, 0])
    }

    public static func modeSense6CBW(tag: UInt32 = 4) throws -> Data {
        try buildCBW(tag: tag, dataLength: 4, directionIn: true, cdb: [0x1A, 0, 0x3F, 0, 4, 0])
    }

    public static func readCapacity10CBW(tag: UInt32 = 5) throws -> Data {
        try buildCBW(tag: tag, dataLength: 8, directionIn: true, cdb: [0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    public static func read10CBW(tag: UInt32 = 6, lba: UInt32, blocks: UInt16 = 1) throws -> Data {
        let cdb: [UInt8] = [
            0x28, 0,
            UInt8((lba >> 24) & 0xFF), UInt8((lba >> 16) & 0xFF),
            UInt8((lba >> 8) & 0xFF), UInt8(lba & 0xFF),
            0,
            UInt8((blocks >> 8) & 0xFF), UInt8(blocks & 0xFF),
            0
        ]
        return try buildCBW(tag: tag, dataLength: UInt32(blocks) * 512, directionIn: true, cdb: cdb)
    }

    public static func write10CBW(tag: UInt32 = 7, lba: UInt32, blocks: UInt16 = 1) throws -> Data {
        let cdb: [UInt8] = [
            0x2A, 0,
            UInt8((lba >> 24) & 0xFF), UInt8((lba >> 16) & 0xFF),
            UInt8((lba >> 8) & 0xFF), UInt8(lba & 0xFF),
            0,
            UInt8((blocks >> 8) & 0xFF), UInt8(blocks & 0xFF),
            0
        ]
        return try buildCBW(tag: tag, dataLength: UInt32(blocks) * 512, directionIn: false, cdb: cdb)
    }

    public static func parseCSW(_ data: Data) throws -> CSW {
        guard data.count == 13 else {
            throw LabFailure("USB MSC CSW 长度须为 13 字节（当前 \(data.count) B）。")
        }
        let sig = getLE32(data, 0)
        guard sig == cswSignature else {
            throw LabFailure(String(format: "USB MSC CSW 签名无效（0x%08X）。", sig))
        }
        let tag = getLE32(data, 4)
        let residue = getLE32(data, 8)
        guard let status = CSWStatus(rawValue: data[12]) else {
            throw LabFailure(String(format: "USB MSC CSW 状态码无效（0x%02X）。", data[12]))
        }
        return CSW(tag: tag, dataResidue: residue, status: status)
    }

    public static func parseInquiry(_ data: Data) throws -> InquiryInfo {
        guard data.count >= 36 else {
            throw LabFailure("SCSI INQUIRY 返回数据不足 36 字节。")
        }
        let vendor = String(bytes: data[8..<16], encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        let product = String(bytes: data[16..<32], encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        let rev = String(bytes: data[32..<36], encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        return InquiryInfo(peripheralType: data[0] & 0x1F, removable: (data[1] & 0x80) != 0,
                           vendor: vendor, product: product, revision: rev)
    }

    public static func parseReadCapacity10(_ data: Data) throws -> CapacityInfo {
        guard data.count >= 8 else {
            throw LabFailure("SCSI READ CAPACITY(10) 返回数据不足 8 字节。")
        }
        return CapacityInfo(lastLBA: getBE32(data, 0), blockSize: getBE32(data, 4))
    }

    private static func putLE32(_ d: inout Data, _ o: Int, _ v: UInt32) {
        d[o]     = UInt8(v & 0xFF)
        d[o + 1] = UInt8((v >> 8) & 0xFF)
        d[o + 2] = UInt8((v >> 16) & 0xFF)
        d[o + 3] = UInt8((v >> 24) & 0xFF)
    }

    private static func getLE32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func getBE32(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
}

public struct USBFlashDriveConfiguration: Codable, Equatable, Sendable {
    public var capacity: USBFlashDriveCapacity = .mb128
    public var volumeLabel: String = "STM32USB"
    public var vendor: String = "XYDLAB"
    public var product: String = "STM32F4-MSC"
    public var serialNumber: String = "40701630"
    public var vid: Int = 0x0483
    public var pid: Int = 0x5720
    public var initialAttached: Bool = true
    public var writeProtect: Bool = false
    public var autoEnumerate: Bool = true

    public init(
        capacity: USBFlashDriveCapacity = .mb128,
        volumeLabel: String = "STM32USB",
        vendor: String = "XYDLAB",
        product: String = "STM32F4-MSC",
        serialNumber: String = "40701630",
        vid: Int = 0x0483,
        pid: Int = 0x5720,
        initialAttached: Bool = true,
        writeProtect: Bool = false,
        autoEnumerate: Bool = true
    ) {
        self.capacity = capacity
        self.volumeLabel = volumeLabel
        self.vendor = vendor
        self.product = product
        self.serialNumber = serialNumber
        self.vid = vid
        self.pid = pid
        self.initialAttached = initialAttached
        self.writeProtect = writeProtect
        self.autoEnumerate = autoEnumerate
    }

    public func checked() throws -> Self {
        var copy = self
        copy.volumeLabel = copy.volumeLabel.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if copy.volumeLabel.isEmpty { copy.volumeLabel = "STM32USB" }
        guard copy.volumeLabel.count <= 11,
              copy.volumeLabel.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " " || $0 == "_" || $0 == "-") }) else {
            throw LabFailure("USB U 盘卷标须为 1–11 位 ASCII 字母/数字。")
        }
        copy.vendor = copy.vendor.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.product = copy.product.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.serialNumber = copy.serialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...8).contains(copy.vendor.count), copy.vendor.allSatisfy(\.isASCII) else {
            throw LabFailure("USB MSC 厂商标识 (Vendor) 须为 1–8 位 ASCII 字符。")
        }
        guard (1...16).contains(copy.product.count), copy.product.allSatisfy(\.isASCII) else {
            throw LabFailure("USB MSC 产品标识 (Product) 须为 1–16 位 ASCII 字符。")
        }
        guard (1...16).contains(copy.serialNumber.count), copy.serialNumber.allSatisfy(\.isASCII) else {
            throw LabFailure("USB 序列号须为 1–16 位 ASCII 字符。")
        }
        guard (0x0001...0xFFFF).contains(copy.vid), (0x0001...0xFFFF).contains(copy.pid) else {
            throw LabFailure("USB VID / PID 须在 0x0001–0xFFFF 之间。")
        }
        return copy
    }

    public var vidPidText: String {
        String(format: "%04X:%04X", vid, pid)
    }
}

public struct USBFlashDriveAttachment: Sendable {
    public let id: UUID
    public let config: USBFlashDriveConfiguration
    public var device: String { "usbMsc_" + id.uuidString.prefix(8).lowercased() }

    public init(id: UUID, config: USBFlashDriveConfiguration) {
        self.id = id
        self.config = config
    }
}

public struct USBFlashDriveSnapshot: Sendable, Equatable {
    public let attached: Bool
    public let hostState: USBHostState
    public let usbAddress: Int
    public let configurationValue: Int
    public let vid: Int
    public let pid: Int
    public let capacityBytes: UInt64
    public let sectorCount: UInt64
    public let writeProtect: Bool
    public let readSectors: Int
    public let writeSectors: Int
    public let cbwCount: Int
    public let cswFailed: Int
    public let lastOpcode: UInt8
    public let lastLBA: UInt64
    public let senseKey: UInt8
    public let asc: UInt8
    public let enumerationCount: Int

    public var vidPidText: String {
        String(format: "%04X:%04X", vid, pid)
    }

    public var capacityText: String {
        let mb = Double(capacityBytes) / Double(1024 * 1024)
        if mb >= 1024 {
            return String(format: "%.1f GiB", mb / 1024.0)
        }
        return String(format: "%.0f MiB", mb)
    }

    public var lastOpcodeText: String {
        if cbwCount == 0 { return "无" }
        return USBSCSIOpcode(rawValue: lastOpcode)?.title ?? String(format: "0x%02X", lastOpcode)
    }

    public var senseText: String {
        if senseKey == 0 && asc == 0 { return "正常 (0x00/0x00)" }
        if senseKey == 0x02 && asc == 0x3A { return "介质未就绪 (02/3A)" }
        if senseKey == 0x07 && asc == 0x27 { return "写保护拒绝 (07/27)" }
        if senseKey == 0x05 && asc == 0x21 { return "LBA 越界 (05/21)" }
        return String(format: "Sense 0x%02X / ASC 0x%02X", senseKey, asc)
    }

    public static func parse(_ raw: String) throws -> Self {
        let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard p.count >= 18,
              let attached = Int(p[0]),
              let hostState = USBHostState(rawValue: String(p[1])),
              let usbAddress = Int(p[2]),
              let configurationValue = Int(p[3]),
              let vid = Int(p[4], radix: 16),
              let pid = Int(p[5], radix: 16),
              let capacityBytes = UInt64(p[6]),
              let sectorCount = UInt64(p[7]),
              let writeProtect = Int(p[8]),
              let readSectors = Int(p[9]),
              let writeSectors = Int(p[10]),
              let cbwCount = Int(p[11]),
              let cswFailed = Int(p[12]),
              let lastOpcode = UInt8(p[13], radix: 16),
              let lastLBA = UInt64(p[14]),
              let senseKey = UInt8(p[15], radix: 16),
              let asc = UInt8(p[16], radix: 16),
              let enumerationCount = Int(p[17]) else {
            throw LabFailure("无法解析 USB U 盘 MSC 状态快照。")
        }
        return Self(
            attached: attached != 0,
            hostState: hostState,
            usbAddress: usbAddress,
            configurationValue: configurationValue,
            vid: vid,
            pid: pid,
            capacityBytes: capacityBytes,
            sectorCount: sectorCount,
            writeProtect: writeProtect != 0,
            readSectors: readSectors,
            writeSectors: writeSectors,
            cbwCount: cbwCount,
            cswFailed: cswFailed,
            lastOpcode: lastOpcode,
            lastLBA: lastLBA,
            senseKey: senseKey,
            asc: asc,
            enumerationCount: enumerationCount
        )
    }
}

public struct USBMSCTransferResult: Sendable, Equatable {
    public let csw: USBMSCBOT.CSW
    public let dataIn: Data

    public static func parse(_ raw: String) throws -> Self {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard !parts.isEmpty else {
            throw LabFailure("USB MSC 事务响应为空。")
        }
        let cswHex = String(parts[0])
        let dataHex = parts.count > 1 ? String(parts[1]) : ""
        let cswBytes = try LineEnding.none.decodeHex(cswHex, maximum: 13)
        let csw = try USBMSCBOT.parseCSW(cswBytes)
        let dataIn = dataHex.isEmpty ? Data() : try LineEnding.none.decodeHex(dataHex, maximum: 65_536)
        return Self(csw: csw, dataIn: dataIn)
    }
}
