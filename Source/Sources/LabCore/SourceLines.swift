import Foundation

public struct SourceLocation: Equatable, Sendable {
    public let file: String
    public let line: Int
}

// Only decode 32-bit DWARF 2–4 line tables. Never open filenames from an ELF automatically.
public struct SourceLines: Sendable {
    private struct Row: Sendable {
        let start: UInt32
        let end: UInt32
        let source: SourceLocation
    }
    private var rows: [Row] = []
    public var isEmpty: Bool { rows.isEmpty }
    public init(firmware: Firmware) {
        let bytes = Array(firmware.data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i+1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i+2) << 16 }
        let offset = u32(32), size = u16(46), count = u16(48), names = u16(50)
        guard size >= 40, names < count, offset + count * size <= bytes.count else { return }
        let table = offset + names * size
        let strings = u32(table+16), length = u32(table+20)
        guard strings + length <= bytes.count else { return }
        let target = Array(".debug_line".utf8) + [0]
        for index in 0..<count {
            let section = offset + index * size
            let name = strings + u32(section)
            guard name + target.count <= strings + length, bytes[name..<name+target.count].elementsEqual(target) else { continue }
            let start = u32(section+16), end = start + u32(section+20)
            guard end <= bytes.count else { return }
            var pos = start
            while pos + 4 <= end && rows.count < 250_000 {
                let next = pos + 4 + u32(pos)
                guard next <= end else { break }
                var reader = LineReader(bytes: bytes, i: pos + 4, end: next)
                try? decode(&reader)
                pos = next
            }
            rows.sort { $0.start < $1.start }
            return
        }
    }

    // First instruction of each distinct run of a source line, including inlined copies.
    public func breakpoints(file: String) -> [Int: Set<UInt32>] {
        var result: [Int: Set<UInt32>] = [:]
        var last: Row?
        for row in rows {
            defer { last = row }
            guard row.source.file == file, DebugAddress.code(row.start) else { continue }
            if last?.end == row.start && last?.source == row.source { continue }
            result[row.source.line, default: []].insert(row.start)
        }
        return result
    }

    public func lookup(_ address: UInt32) -> SourceLocation? {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[mid].start <= address { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, address < rows[lo-1].end else { return nil }
        return rows[lo-1].source
    }

    private mutating func decode(_ r: inout LineReader) throws {
        let version = try r.uint(2)
        guard (2...4).contains(version) else { return }
        let header = try r.uint(4)
        let program = r.i + header
        let step = try r.uint(1)
        if version == 4 { guard try r.uint(1) == 1 else { return } }
        _ = try r.uint(1)
        let base = Int(Int8(truncatingIfNeeded: try r.uint(1)))
        let range = try r.uint(1), first = try r.uint(1)
        guard step > 0, range > 0, first > 0, program <= r.end else { return }
        var lengths = [0]
        for _ in 1..<first { lengths.append(try r.uint(1)) }
        while !(try r.string()).isEmpty {}
        var files = [""]
        while r.i < program && files.count < 65536 {
            let name = try r.string()
            if name.isEmpty { break }
            files.append(name)
            for _ in 0..<3 { _ = try r.leb() }
        }
        guard r.i <= program else { return }
        r.i = program
        var pc = 0, line = 1, file = 1
        var last: (UInt32, SourceLocation)?
        while r.i < r.end && rows.count < 250_000 {
            let op = try r.uint(1)
            var stop = false
            switch op {
            case 0:
                let length = try r.leb()
                let next = r.i + length
                guard length > 0, next <= r.end else { return }
                let code = try r.uint(1)
                if code == 2 && length == 5 { pc = try r.uint(4) }
                if code == 3 {
                    let name = try r.string()
                    guard files.count < 65536, r.i <= next else { return }
                    files.append(name)
                }
                r.i = next
                if code != 1 { continue }
                stop = true
            case 1: break
            case 2: pc += try r.leb() * step; guard pc <= Int(UInt32.max) else { return }; continue
            case 3: line += try r.leb(signed: true); continue
            case 4: file = try r.leb(); continue
            case 8: pc += ((255-first)/range)*step; continue
            case 9: pc += try r.uint(2); continue
            default:
                if op < first {
                    for _ in 0..<lengths[op] { _ = try r.leb() }
                    continue
                }
                pc += (op-first)/range*step
                line += base + (op-first)%range
            }
            guard let address = UInt32(exactly: pc) else { return }
            if let (start, source) = last, start < address {
                rows.append(Row(start: start, end: address, source: source))
            }
            last = nil
            if stop { pc = 0; line = 1; file = 1 }
            else if files.indices.contains(file), file != 0, line > 0 {
                last = (address, SourceLocation(file: files[file], line: line))
            }
        }
    }
}

private struct LineReader {
    let bytes: [UInt8]
    var i: Int
    let end: Int
    func invalid() -> LabFailure { LabFailure("无法解析 DWARF 行号表。") }
    mutating func uint(_ width: Int) throws -> Int {
        guard i + width <= end else { throw invalid() }
        var result = 0
        for shift in 0..<width { result |= Int(bytes[i]) << (8*shift); i += 1 }
        return result
    }
    mutating func leb(signed: Bool = false) throws -> Int {
        var value = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            let byte = try uint(1)
            value |= (byte & 127) << shift
            if byte < 128 {
                if signed && byte & 64 != 0 { value -= 1 << (shift + 7) }
                guard value <= Int(UInt32.max), value >= Int(Int32.min) else { throw invalid() }
                return value
            }
        }
        throw invalid()
    }
    mutating func string() throws -> String {
        let start = i
        while i < end && bytes[i] != 0 { i += 1 }
        guard i < end, i-start <= 4096 else { throw invalid() }
        defer { i += 1 }
        return String(decoding: bytes[start..<i], as: UTF8.self)
    }
}
