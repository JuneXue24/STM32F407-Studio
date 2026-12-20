import Foundation

/// Read only ELF32 symbols and fixed-layout DWARF 2–4 types. Never execute
/// DWARF expressions, follow file paths or invoke an external debugger.
struct RTOSDebugInfo {
    struct Record: Equatable {
        let size: Int
        var offsets: [String:Int] = [:]
        var lengths: [String:Int] = [:]
        func offset(_ field: String) throws -> Int {
            guard let value = offsets[field], value >= 0, value < size else {
                throw LabFailure("调试信息缺少可用的 \(field) 偏移。")
            }
            return value
        }
    }
    struct Object: Hashable { let address: UInt32; let size: Int }
    private var symbols: [String:Set<Object>] = [:]
    private var records: [String:Record] = [:]
    private var conflicts = Set<String>()
    private(set) var handles = Set<String>()
    private(set) var semaphoreHandles = Set<String>()
    private(set) var eventHandles = Set<String>()

    func object(_ name: String) -> Object? {
        guard let found = symbols[name], found.count == 1 else { return nil }
        return found.first
    }
    // 句柄变量本身通常在 .bss。只有控制块实际地址和长度匹配才能判为静态存储。
    func storageEvidence(at address: UInt32, layout: String) -> RTOSObjectStorage {
        guard let record = try? record(layout), record.size > 0 else { return .unknown }
        let size = record.size
        let matches = symbols.filter { entry in
            entry.key != "ucHeap" && entry.value.count == 1 &&
                entry.value.contains(Object(address: address, size: size))
        }
        return .classify(address, size: size, heap: object("ucHeap"), staticMatches: matches.count)
    }

    func record(_ name: String) throws -> Record {
        guard let r = records[name], !conflicts.contains(name) else {
            throw LabFailure("无法确定 \(name) 布局。请在 Keil 勾选 Options for Target → Output → Debug Information，完整重编并载入 AXF。")
        }
        return r
    }
    private static let invalid = LabFailure("调试类型信息损坏或格式不支持。请使用带符号和 DWARF 2–4 的 32 位 AXF / ELF。")
    private struct Reader {
        let b: [UInt8]
        var i: Int
        let end: Int
        mutating func number(_ n: Int) throws -> Int {
            guard n <= 4, i + n <= end else { throw RTOSDebugInfo.invalid }
            var x = 0
            for k in 0..<n { x |= Int(b[i+k]) << (8*k) }
            i += n
            return x
        }
        mutating func leb() throws -> Int {
            var x = 0
            for shift in stride(from: 0, to: 35, by: 7) {
                let v = try number(1)
                x |= (v & 127) << shift
                if v < 128 { return x }
            }
            throw RTOSDebugInfo.invalid
        }
        mutating func string() throws -> String {
            guard i < end, let z = b[i..<min(end,i+4096)].firstIndex(of: 0) else { throw RTOSDebugInfo.invalid }
            defer { i = z+1 }
            return String(decoding: b[i..<z], as: UTF8.self)
        }
    }
    private struct Die {
        let tag: Int
        let parent: Int
        var name = ""
        var size = 0
        var type = -1
        var location: Int?
        var count: Int?
    }
    private struct Abbrev {
        let tag: Int
        let children: Bool
        var attributes: [(Int,Int)] = []
    }

    init(_ firmware: Firmware) throws {
        let b = Array(firmware.data)
        func half(_ i: Int) -> Int { Int(b[i]) | Int(b[i+1]) << 8 }
        func word(_ i: Int) -> Int { half(i) | half(i+2) << 16 }
        let first = word(32), stride = half(46), count = half(48), names = half(50)
        guard stride >= 40, names < count, first + count*stride <= b.count else { throw Self.invalid }
        func region(_ k: Int) throws -> Range<Int> {
            guard k < count else { throw Self.invalid }
            let s = first+k*stride, lo = word(s+16), hi = lo+word(s+20)
            guard hi <= b.count else { throw Self.invalid }
            return lo..<hi
        }
        func name(_ range: Range<Int>, _ offset: Int) throws -> String {
            var r = Reader(b: b, i: range.lowerBound+offset, end: range.upperBound)
            return try r.string()
        }
        let strings = try region(names)
        var sections: [String:Range<Int>] = [:]
        var budget = 100_000
        for k in 0..<count {
            let s = first+k*stride
            let key = try name(strings,word(s))
            if [".debug_info",".debug_abbrev",".debug_str"].contains(key) { sections[key] = try region(k) }
            guard word(s+4) == 2, word(s+36) >= 16 else { continue }
            let data = try region(k), labels = try region(word(s+24))
            var j = data.lowerBound
            while j+16 <= data.upperBound {
                defer { j += word(s+36) }
                budget -= 1
                guard budget >= 0 else { throw Self.invalid }
                let addr = UInt32(word(j+4)), size = word(j+8)
                guard b[j+12] & 15 == 1, half(j+14) > 0, half(j+14) < count,
                      addr % 4 == 0, FlashComparison.validBuffer(addr, count: size) else { continue }
                let label = try name(labels,word(j))
                if label.utf8.count <= 256 {
                    symbols[label,default: []].insert(Object(address: addr, size: size))
                }
            }
        }
        guard let info = sections[".debug_info"], let abbrev = sections[".debug_abbrev"] else { return }
        let pool = sections[".debug_str"] ?? (0..<0)
        var pos = info.lowerBound, work = 1_500_000
        while pos+4 <= info.upperBound {
            let end = pos + 4 + word(pos)
            guard end <= info.upperBound, work > 0 else { throw Self.invalid }
            defer { pos = end }
            work -= 10
            guard end >= pos+11, (2...4).contains(half(pos+4)), b[pos+10] == 4 else { continue }
            var r = Reader(b: b, i: pos+11, end: end)
            var a = Reader(b: b, i: abbrev.lowerBound+word(pos+6), end: abbrev.upperBound)
            var defs: [Int:Abbrev] = [:]
            while true {
                let code = try a.leb()
                if code == 0 { break }
                var def = Abbrev(tag: try a.leb(), children: try a.number(1) != 0)
                while true {
                    work -= 1
                    guard work > 0, def.attributes.count < 128 else { throw Self.invalid }
                    let attr = try a.leb(), form = try a.leb()
                    if attr == 0 && form == 0 { break }
                    def.attributes.append((attr,form))
                }
                defs[code] = def
            }
            var dies: [Int:Die] = [:], parents: [Int] = []
            while r.i < end {
                work -= 1
                guard work > 0, parents.count < 128, dies.count < 100_000 else { throw Self.invalid }
                let key = r.i-pos, code = try r.leb()
                if code == 0 { _ = parents.popLast(); continue }
                guard let def = defs[code] else { throw Self.invalid }
                var die = Die(tag: def.tag, parent: parents.last ?? -1)
                for (attr, raw) in def.attributes {
                    work -= 1
                    let form = raw == 22 ? try r.leb() : raw
                    var n: Int?
                    switch form {
                    case 1,6,14,16,19,23: n = try r.number(4)
                    case 5,18: n = try r.number(2)
                    case 11,12,17: n = try r.number(1)
                    case 7,20,32: r.i += 8
                    case 8:
                        let str = try r.string()
                        if attr == 3 { die.name = str }
                    case 13,15,21: n = try r.leb()
                    case 25: n = 1
                    case 3,4,9,10,24:
                        let length = [9,24].contains(form) ? try r.leb() : try r.number(form == 10 ? 1 : form == 3 ? 2 : 4)
                        let stop = r.i+length
                        guard stop <= end else { throw Self.invalid }
                        if attr == 0x38, length > 1, b[r.i] == 0x23 {
                            r.i += 1
                            let value = try r.leb()
                            if r.i == stop { n = value }
                        }
                        r.i = stop
                    default: throw Self.invalid
                    }
                    guard r.i <= end else { throw Self.invalid }
                    guard let v = n else { continue }
                    switch attr {
                    case 3 where form == 14: die.name = try name(pool,v)
                    case 11: die.size = v
                    case 0x49: die.type = form == 16 ? v-(pos-info.lowerBound) : v
                    case 0x38: die.location = v
                    case 0x2f: die.count = v+1
                    case 0x37: die.count = v
                    default: break
                    }
                }
                dies[key] = die
                if def.children { parents.append(key) }
            }
            merge(dies)
        }
    }

    private mutating func merge(_ dies: [Int:Die]) {
        var arrays: [Int:Int] = [:], layouts: [Int:Record] = [:]
        for (key,d) in dies {
            if d.tag == 0x21 { arrays[d.parent] = d.count }
            if d.tag == 0x13 && d.size > 0 && d.size <= 4096 { layouts[key] = Record(size: d.size) }
        }
        for d in dies.values {
            if d.tag == 0x34, !d.name.isEmpty, object(d.name)?.size == 4 {
                var index = d.type
                for _ in 0..<8 {
                    guard let type = dies[index] else { break }
                    if type.name == "QueueHandle_t" { handles.insert(d.name); break }
                    if type.name == "SemaphoreHandle_t" { semaphoreHandles.insert(d.name); break }
                    if type.name == "EventGroupHandle_t" { eventHandles.insert(d.name); break }
                    guard [0x16, 0x26, 0x35].contains(type.tag) else { break }
                    index = type.type
                }
            }
            guard d.tag == 13, let loc = d.location, loc < 4096, layouts[d.parent] != nil else { continue }
            layouts[d.parent]?.offsets[d.name] = loc
            // GCC wraps volatile TCB arrays in qualifier DIEs. Follow only
            // typedef / const / volatile, never pointers or arbitrary references.
            var index = d.type
            for _ in 0..<8 {
                guard let type = dies[index], [0x16, 0x26, 0x35].contains(type.tag) else { break }
                index = type.type
            }
            layouts[d.parent]?.lengths[d.name] = arrays[index]
        }
        for (key,r) in layouts {
            guard let name = dies[key]?.name, !name.isEmpty else { continue }
            if let old = records[name], old != r { conflicts.insert(name) }
            records[name] = r
        }
    }
}
