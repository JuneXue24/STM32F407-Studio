import Foundation

public struct FlashComparison: Sendable {
    private let reference: Data
    private let flash: Data
    public let ramBase: UInt32?

    public let range: Range<Int>
    public let mismatches: Int
    public let first: Int?
    public let expected: UInt8?
    public let actual: UInt8?

    public init(image: Data, address: Int, file: Data, ramBase: UInt32? = nil) throws {
        if let ramBase, !Self.validBuffer(ramBase, count: file.count) {
            throw LabFailure("缓冲区必须完整位于 SRAM 或 CCM 内。")
        }
        self.ramBase = ramBase
        reference = file
        flash = image
        guard image.count == MediaChip.nor.imageSize, !file.isEmpty, address >= 0,
              file.count <= image.count, address <= image.count - file.count else {
            throw LabFailure("数据为空或对比范围超出 W25Q64 容量。")
        }
        range = address..<(address + file.count)
        var n = 0, start: Int?
        image.withUnsafeBytes { (memory: UnsafeRawBufferPointer) in
            file.withUnsafeBytes { (data: UnsafeRawBufferPointer) in
                for i in data.indices where data[i] != memory[address+i] {
                    n += 1
                    if start == nil { start = i }
                }
            }
        }
        mismatches = n
        first = start.map { address + $0 }
        expected = start.map { file[file.startIndex + $0] }
        actual = start.map { image[image.startIndex + address + $0] }
    }
}

public extension FlashComparison {
    static func validBuffer(_ address: UInt32, count: Int) -> Bool {
        count > 0 && [Board.sram, Board.ccm].contains { bank in
            bank.contains(address) && count <= Int(bank.upperBound - address)
        }
    }

    var firstRAM: UInt32? {
        guard let ramBase, let first else { return nil }
        return ramBase + UInt32(first - range.lowerBound)
    }

    // Keep both sides of this comparison immutable even if the simulation resumes.
    func exportCSV(to url: URL) throws {
        let fm = FileManager.default
        let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: temp) }
        let output = temp.appendingPathComponent("comparison.csv")
        try Data().write(to: output)
        let handle = try FileHandle(forWritingTo: output)
        do {
            try writeRows { try handle.write(contentsOf: $0) }
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: output)
        } else { try fm.moveItem(at: output, to: url) }
    }

    private func writeRows(_ flush: (Data) throws -> Void) throws {
        let header = ramBase == nil ? "offset,flash_address,reference_hex,flash_hex" :
            "offset,flash_address,ram_address,ram_hex,flash_hex"
        var buffer = Data((header + "\r\n").utf8)
        let hexDigits = Array("0123456789ABCDEF".utf8)
        func appendHex(_ value: Int, digits: Int) {
            buffer.append(0x30)
            buffer.append(0x78)
            for place in (0..<digits).reversed() {
                buffer.append(hexDigits[(value >> (place*4)) & 15])
            }
        }
        try flash.withUnsafeBytes { (memory: UnsafeRawBufferPointer) in
            try reference.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for i in bytes.indices {
                    let address = range.lowerBound + i
                    guard bytes[i] != memory[address] else { continue }
                    buffer.append(contentsOf: String(i).utf8)
                    buffer.append(44)
                    appendHex(address, digits: 6)
                    if let ramBase {
                        buffer.append(44)
                        appendHex(Int(ramBase)+i, digits: 8)
                    }
                    buffer.append(44)
                    appendHex(Int(bytes[i]), digits: 2)
                    buffer.append(44)
                    appendHex(Int(memory[address]), digits: 2)
                    buffer.append(13)
                    buffer.append(10)
                    if buffer.count >= 65536 {
                        try flush(buffer)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
            }
        }
        if !buffer.isEmpty { try flush(buffer) }
    }
}

public struct NORChange: Sendable {
    public let time: Int64
    public let erase: Bool
    public let address: Int
    public let count: Int
    public let changed: Int
    public var wraps: Bool { !erase && count > 256 - (address & 255) }

    public init?(_ record: String) {
        let fields = record.split(separator: " ")
        guard fields.count == 5, let stamp = Int64(fields[0]), stamp >= 0,
              fields[1] == "PROGRAM" || fields[1] == "ERASE",
              let start = Int(fields[2]), (0..<MediaChip.nor.imageSize).contains(start),
              let length = Int(fields[3]), length > 0,
              let difference = Int(fields[4]), (0...length).contains(difference) else { return nil }
        erase = fields[1] == "ERASE"
        if erase {
            guard length <= MediaChip.nor.imageSize - start else { return nil }
        } else if difference > 256 { return nil }
        time = stamp
        address = start
        count = length
        changed = difference
    }
}

public extension LabSession {
    func norChanges() throws -> [NORChange] {
        guard !running else { throw LabFailure("请先暂停再查看写入历史。") }
        let report = try tagged("sysbus.spi1.nor ChangeReport", "CHANGES_")
        if report == "EMPTY" { return [] }
        return try report.split(separator: "|").reversed().map {
            guard let item = NORChange(String($0)) else { throw LabFailure("无法解析写入历史。") }
            return item
        }
    }

    func compareRAM(flash: Int, ram: UInt32, count: Int) throws -> (StorageSnapshot, FlashComparison) {
        guard !running else { throw LabFailure("请暂停后再对比 RAM。") }
        guard NORWritePlan(address: flash, count: count) != nil,
              FlashComparison.validBuffer(ram, count: count) else {
            throw LabFailure("请检查 Flash、RAM 的起始地址和长度。")
        }
        let file = directory.appendingPathComponent("trace.ram")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        defer { try? FileManager.default.removeItem(at: file) }
        let size = try tagged("sysbus.trace CaptureRAM \(hex(ram)) \(count)", "RAM_")
        guard Int(size) == count else { throw LabFailure("读取 RAM 失败。") }
        let buffer = try Data(contentsOf: file)
        guard buffer.count == count else { throw LabFailure("RAM 快照不完整。") }
        let snapshot = try storageSnapshot(.nor)
        return (snapshot, try FlashComparison(image: snapshot.bytes, address: flash, file: buffer, ramBase: ram))
    }
}
