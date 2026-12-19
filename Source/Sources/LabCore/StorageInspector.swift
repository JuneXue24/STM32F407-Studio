import Foundation

public extension MediaChip {
    var imageSize: Int { imageSize(norModel: .w25q64) }
    func imageSize(norModel: NORFlashModel = .w25q64) -> Int {
        self == .nor ? norModel.capacityBytes : self == .eeprom ? 256 : 0
    }
    func displayName(norModel: NORFlashModel = .w25q64) -> String {
        self == .nor ? norModel.title : rawValue
    }
    func imageURL(in folder: URL, norModel: NORFlashModel = .w25q64, sdCapacity: MicroSDCapacity = .mb32) -> URL {
        folder.appendingPathComponent(self == .nor ? norModel.imageFilename : self == .eeprom ? "eeprom.bin" : sdCapacity.imageFilename)
    }
    func readImage(_ url: URL, norModel: NORFlashModel = .w25q64) throws -> Data {
        let expected = imageSize(norModel: norModel)
        guard expected > 0 else { throw LabFailure("请选择 EEPROM 或 NOR。") }
        // Read from one open descriptor. URL resource values can retain an earlier file size after replacement.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: expected + 1) ?? Data()
        guard data.count == expected else {
            throw LabFailure("需要恰好 \(expected) 字节的 \(displayName(norModel: norModel)) 原始镜像。")
        }
        return data
    }
    func importImage(_ source: URL, into folder: URL, norModel: NORFlashModel = .w25q64) throws {
        let bytes = try readImage(source, norModel: norModel)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = imageURL(in: folder, norModel: norModel)
        if fm.fileExists(atPath: destination.path) {
            try fm.copyItem(at: destination, to: destination.appendingPathExtension(UUID().uuidString + ".bak"))
        }
        try bytes.write(to: destination, options: .atomic)
    }
}

public struct StorageSnapshot {
    public let bytes: Data
    public let state: String
    public let events: [String]

    public init(bytes: Data, report: String = "") {
        self.bytes = bytes
        let fields = report.split(separator: "|")
        state = fields.first.map(String.init) ?? ""
        events = fields.dropFirst().reversed().map { String($0) }
    }

    public func find(_ input: String, after: Int) throws -> Int? {
        let hex = input.filter { !$0.isWhitespace }
        guard !hex.isEmpty, hex.count <= 512, hex.count.isMultiple(of: 2), hex.allSatisfy({ $0.isHexDigit }) else {
            throw LabFailure("输入 1–256 个完整十六进制字节，如 EF 40 17。")
        }
        let pattern = try LineEnding.none.decodeHex(hex, maximum: 256)
        let start = after >= bytes.count ? bytes.count : max(0, after + 1)
        return bytes.range(of: pattern, in: start..<bytes.count)?.lowerBound ?? bytes.range(of: pattern)?.lowerBound
    }

    public static func describe(_ event: String, chip: MediaChip) -> String {
        let parts = event.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return event }
        let time = String(parts[0]) + " ns  "
        let fields = parts[1].split(separator: " ")
        if chip == .eeprom {
            return time + parts[1].replacingOccurrences(of: "WRAP", with: "页内回绕")
                .replacingOccurrences(of: "WRITE ", with: "写 地址+数据 ")
                .replacingOccurrences(of: "READ ", with: "读 地址及数据 ")
                .replacingOccurrences(of: "WP_HIGH", with: "WP 高电平 · 数据未写入")
                .replacingOccurrences(of: "PTR ", with: "设置指针 ")
        }
        guard fields.count >= 3 else { return event }
        let names = ["01":"写 SR1 / SR2","31":"写 SR2","9F":"JEDEC ID","06":"写使能","04":"写禁止","05":"读 SR1","35":"读 SR2","15":"读 SR3",
                     "02":"页编程","03":"读取","0B":"快速读取","20":"扇区擦除","52":"32 KiB 擦除","D8":"64 KiB 擦除",
                     "C7":"整片擦除","60":"整片擦除","B9":"休眠","AB":"唤醒","90":"厂商 ID"]
        let op = String(fields[0].prefix(2))
        let note = fields.dropFirst(3).joined(separator: " ").replacingOccurrences(of: "WRAP", with: "页内回绕")
            .replacingOccurrences(of: "BLOCKED", with: "写入被拒绝").replacingOccurrences(of: "INCOMPLETE", with: "指令不完整")
            .replacingOccurrences(of: "SRP_LOCK", with: "拒绝 · SRP 与 /WP 锁定状态寄存器")
            .replacingOccurrences(of: "SRL_LOCK", with: "拒绝 · SRL 已锁定，停止并重新载入后解锁")
            .replacingOccurrences(of: "NO_WEL", with: "拒绝 · 请先发送 06")
            .replacingOccurrences(of: "PROTECTED", with: "拒绝 · 地址受保护")
            .replacingOccurrences(of: "BUSY", with: "拒绝 · 芯片忙")
            .replacingOccurrences(of: "ACCEPT", with: "已受理")
            .replacingOccurrences(of: "SLEEP", with: "休眠中")
        return time + "0x\(op) \(names[op] ?? "未建模") · \(fields[2]) B \(note)\nTX \(fields[0].prefix(24))  RX \(fields[1].prefix(24))"
    }
}

public extension LabSession {
    func storageSnapshot(_ chip: MediaChip) throws -> StorageSnapshot {
        guard chip != .card else { throw LabFailure("请选择 EEPROM 或 NOR。") }
        let bytes = try chip.readImage(chip.imageURL(in: directory, norModel: settings.norModel).resolvingSymlinksInPath(), norModel: settings.norModel)
        let report = try tagged("\(chip.peripheral) MediaReport", "MEDIA_")
        return StorageSnapshot(bytes: bytes, report: report)
    }
}

public extension StorageSnapshot {
    /// Require an exact CS interval, byte count and both directions. Never guess the nearest transfer.
    static func spiInterval(_ event: String, in frame: TraceFrame) -> TraceAnnotation? {
        guard let range = spiBounds(event, in: frame) else { return nil }
        guard let first = frame.events[(range.lowerBound+1)...range.upperBound].first(where: { $0.source == 261 }) else { return nil }
        let opcode = (first.value >> 12) & 255
        return TraceAnnotation(time: frame.events[range.lowerBound].time, end: frame.events[range.upperBound].time,
                               text: String(format: "SPI1 · 0x%02X", opcode))
    }

    // Preserve event order when CS release and the next clock transition have the same time.
    internal static func spiBounds(_ event: String, in frame: TraceFrame) -> ClosedRange<Int>? {
        let fields = event.split(whereSeparator: { $0 == ":" || $0 == " " })
        guard frame.omitted == 0, fields.count >= 4, let end = Int64(fields[0]),
              let length = Int(fields[3]), length > 0 else { return nil }
        guard fields[1].count == fields[2].count, fields[1].count.isMultiple(of: 2),
              fields[1].count / 2 == min(length, fields[1].hasPrefix("0B") ? 517 :
                fields[1].hasPrefix("03") ? 516 : fields[1].hasPrefix("02") ? 260 : 12) else { return nil }
        let indices = frame.events.indices.filter { frame.events[$0].source == 261 }
        let bus = indices.map { frame.events[$0] }
        let endings = bus.indices.filter { bus[$0].time == end && bus[$0].value == 0x201 }
        var match: ClosedRange<Int>?
        for stop in endings where stop > length {
            let start = stop - length - 1
            guard bus[start].value == 0x200 else { continue }
            let bytes = bus[(start+1)..<stop]
            guard bytes.allSatisfy({ $0.value & 0x400 != 0 }) else { continue }
            let tx = bytes.prefix(fields[1].count / 2).map { String(format: "%02X", ($0.value >> 12) & 255) }.joined()
            let rx = bytes.prefix(fields[1].count / 2).map { String(format: "%02X", $0.value & 255) }.joined()
            guard tx == fields[1], rx == fields[2] else { continue }
            guard match == nil else { return nil }
            match = indices[start]...indices[stop]
        }
        return match
    }
}

public struct NORStatus {
    public let sr1: UInt8
    public let sr2: UInt8
    public let mode: String
    public let protectedRange: ClosedRange<Int>?
    public var busy: Bool { sr1 & 1 != 0 }
    public var enabled: Bool { sr1 & 2 != 0 }
    public var bp: Int { Int(sr1 >> 2) & 7 }
    public var bottom: Bool { sr1 & 32 != 0 }
    public var sectors: Bool { sr1 & 64 != 0 }
    public var srp: Bool { sr1 & 0x80 != 0 }
    public var srl: Bool { sr2 & 1 != 0 }
    public var qe: Bool { sr2 & 2 != 0 }
    public func registerLock(wpLow: Bool) -> String {
        if srl { return "SRL 锁定 · 停止并重新载入后解锁" }
        if qe { return "QE 已开启 · /WP 不参与保护" }
        if srp && wpLow { return "状态寄存器已锁定 · SRP 与 /WP 生效" }
        return "状态寄存器未锁定 · 写入前需 06"
    }
    public var inverted: Bool { sr2 & 64 != 0 }

    public init?(_ raw: String, capacity: Int = NORFlashModel.w25q64.capacityBytes) {
        let parts = raw.split(separator: " ")
        guard parts.count == 4, let first = UInt8(parts[0], radix: 16),
              let second = UInt8(parts[1], radix: 16) else { return nil }
        sr1 = first
        sr2 = second
        mode = String(parts[2])
        if parts[3] == "NONE" { protectedRange = nil; return }
        let bounds = parts[3].split(separator: "-")
        guard bounds.count == 2, let lo = Int(bounds[0], radix: 16),
              let hi = Int(bounds[1], radix: 16), lo >= 0, lo <= hi, hi < capacity else { return nil }
        protectedRange = lo...hi
    }
}

public extension StorageSnapshot {
    /// Address carried on the bus, even if the operation was rejected.
    static func targetAddress(_ event: String, chip: MediaChip, norModel: NORFlashModel = .w25q64) -> Int? {
        let fields = event.split(whereSeparator: { $0 == ":" || $0 == " " })
        if chip == .eeprom, fields.count >= 4, ["READ","WRITE","PTR"].contains(String(fields[2])) {
            return Int(fields[3].prefix(2), radix: 16)
        }
        guard chip == .nor, fields.count >= 4, fields[1].count >= 8,
              ["02","03","0B","20","52","D8"].contains(String(fields[1].prefix(2))),
              let address = Int(fields[1].dropFirst(2).prefix(6), radix: 16) else { return nil }
        return address & (chip.imageSize(norModel: norModel) - 1)
    }
}
