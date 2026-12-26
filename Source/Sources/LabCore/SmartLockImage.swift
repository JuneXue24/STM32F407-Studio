import Foundation

/// Flash-boot images only. Do not widen BoardProfile or silently inherit F407 RAM banks.
public struct SmartLockImage: Sendable {
    public static let flash = 0x08000000..<0x08080000
    public static let ram = 0x20000000..<0x20018000
    public let bytes: Data
    public let initialSP: UInt32
    public let reset: UInt32
    public let format: String
    public let count: Int
    public let name: String
    public let taskEntries: [String: UInt32]

    public init(url: URL) throws {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, (1...32_000_000).contains(size)
        else { throw LabFailure("请选择不超过 32 MB 的 ELF、AXF 或 Intel HEX。") }
        try self.init(data: Data(contentsOf: url), name: url.lastPathComponent)
    }

    public init(data: Data, name: String) throws {
        guard !data.isEmpty, data.count <= 32_000_000 else { throw LabFailure("固件为空或过大。") }
        self.name = name
        var image = FlashBuilder()
        if data.first == 58 {
            format = "Intel HEX"
            taskEntries = [:]
            try image.parseHEX(data)
        } else {
            format = "ARM ELF / AXF"
            let raw = Array(data)
            try image.parseELF(raw)
            taskEntries = SmartLockEntry.symbols(raw, loaded: image.used)
        }
        guard image.used.prefix(8).allSatisfy({ $0 }) else {
            throw LabFailure("需要从 0x08000000 启动的完整向量表。")
        }
        let sp = image.buffer.word(0), pc = image.buffer.word(4)
        guard sp & 7 == 0, sp > Self.ram.lowerBound, sp <= Self.ram.upperBound else {
            throw LabFailure("初始 MSP \(hex(sp)) 不符合 F401 的 96 KB SRAM 范围或 8 字节对齐要求。")
        }
        let offset = Int(pc & ~1) - Self.flash.lowerBound
        guard pc & 1 == 1, offset >= 8, offset + 1 < image.used.count,
              image.used[offset], image.used[offset+1] else {
            throw LabFailure("复位入口 \(hex(pc)) 未指向已加载的 Thumb 指令。")
        }
        initialSP = sp
        reset = pc
        bytes = Data(image.buffer.prefix(image.end))
        count = image.count
    }
}

private extension Array where Element == UInt8 {
    func half(_ i: Int) -> Int { Int(self[i]) | Int(self[i+1]) << 8 }
    func word(_ i: Int) -> UInt32 { UInt32(half(i)) | UInt32(half(i+2)) << 16 }
}

private struct FlashBuilder {
    let flash = SmartLockImage.flash
    var buffer = [UInt8](repeating: 0xff, count: SmartLockImage.flash.count)
    var used = [Bool](repeating: false, count: SmartLockImage.flash.count)
    var end = 0
    var count = 0

    mutating func place(_ data: ArraySlice<UInt8>, at address: Int) throws {
        guard flash.contains(address), address + data.count <= flash.upperBound else {
            throw LabFailure(String(format: "加载地址 0x%llX 超出 F401 的 512 KB Flash。", Int64(address)))
        }
        var pos = address - flash.lowerBound
        for byte in data {
            guard !used[pos] else { throw LabFailure("固件数据段重叠。") }
            used[pos] = true
            buffer[pos] = byte
            pos += 1
        }
        count += data.count
        end = max(end, pos)
    }

    mutating func parseELF(_ b: [UInt8]) throws {
        guard b.count >= 52, b.starts(with: [127,69,76,70,1,1,1]),
              b.half(16) == 2, b.half(18) == 40, b.word(20) == 1 else {
            throw LabFailure("需要 ARM ELF32 小端可执行文件或 Intel HEX。")
        }
        let start = Int(b.word(28)), step = b.half(42), n = b.half(44)
        guard start >= 52, step >= 32, n > 0, start + n*step <= b.count else {
            throw LabFailure("ELF 段表无效。")
        }
        for i in 0..<n {
            let h = start+i*step
            guard b.word(h) == 1 else { continue }
            let file = Int(b.word(h+4)), vma = Int(b.word(h+8)), lma = Int(b.word(h+12))
            let size = Int(b.word(h+16)), memory = Int(b.word(h+20))
            guard size <= memory, file + size <= b.count,
                  [flash,SmartLockImage.ram].contains(where: { $0.contains(vma) && vma+memory <= $0.upperBound })
            else { throw LabFailure("ELF 段被截断或运行地址超出 F401 Flash / SRAM。") }
            if size > 0 { try place(b[file..<(file+size)], at: lma == 0 ? vma : lma) }
        }
    }

    mutating func parseHEX(_ data: Data) throws {
        var base = 0, eof = false
        for (index,line) in data.split(whereSeparator: { $0 == 10 }).enumerated() {
            let fail = LabFailure("Intel HEX 第 \(index+1) 行格式、地址或校验和错误。")
            let record = line.last == 13 ? line.dropLast() : line[...]
            guard !eof, (11...521).contains(record.count), record.first == 58, record.count%2 == 1 else { throw fail }
            func digit(_ c: UInt8) throws -> UInt8 {
                switch c {
                case 48...57: return c-48
                case 65...70: return c-55
                case 97...102: return c-87
                default: throw fail
                }
            }
            var b = [UInt8]()
            var i = record.startIndex+1
            while i < record.endIndex {
                b.append(try digit(record[i]) << 4 | digit(record[i+1]))
                i += 2
            }
            let n = Int(b[0]), offset = Int(b[1])*256+Int(b[2])
            guard n+5 == b.count, b.reduce(UInt8(0), &+) == 0 else { throw fail }
            switch b[3] {
            case 0: try place(b[4..<(4+n)], at: base+offset)
            case 1:
                guard n == 0, offset == 0 else { throw fail }
                eof = true
            case 2,4:
                guard n == 2, offset == 0 else { throw fail }
                base = (Int(b[4])*256+Int(b[5])) << (b[3] == 2 ? 4 : 16)
            case 3,5:
                // Cortex-M boots via the vector table, never a HEX start record.
                guard n == 4, offset == 0 else { throw fail }
            default: throw fail
            }
        }
        guard eof else { throw LabFailure("Intel HEX 缺少文件结束记录。") }
    }
}
