import Foundation

public struct DebugWatch: Hashable, Sendable {
    public let name: String
    public let address: UInt32
    public init(name: String, address: UInt32) {
        self.name = name
        self.address = address
    }

    public static func valid(_ address: UInt32) -> Bool {
        (Board.sram.contains(address) || Board.ccm.contains(address)) && DebugAddress.readable(address, count: 4)
    }

    // Only defined, aligned 32-bit RAM objects. No guessing types from DWARF.
    public static func symbols(_ firmware: Firmware) -> [DebugWatch] {
        ramObjects(firmware, sizes: nil)
    }

    // A named opt-in allows kernel-private objects without exposing them as editable watches.
    static func ramObjects(_ firmware: Firmware, sizes: [String:Int]?) -> [DebugWatch] {
        let data = Array(firmware.data)
        func half(_ i: Int) -> Int { Int(data[i]) | Int(data[i+1]) << 8 }
        func word(_ i: Int) -> Int { half(i) | half(i+2) << 16 }
        let start = word(32), size = half(46), count = half(48)
        guard firmware.hasSymbols else { return [] }
        var watches = Set<DebugWatch>()
        for index in 0..<count {
            let section = start + index * size
            guard word(section+4) == 2 else { continue }
            let link = word(section+24), entry = word(section+36)
            let offset = word(section+16), length = word(section+20)
            guard link < count, entry >= 16, offset + length <= data.count else { continue }
            let names = start + link * size
            let strings = word(names+16), end = strings + word(names+20)
            guard word(names+4) == 3, end <= data.count else { continue }
            for sym in stride(from: offset, to: offset + length - 15, by: entry) {
                let info = data[sym+12]
                let width = word(sym+8)
                guard info == 0x11 || info == 0x21 || (sizes != nil && info == 0x01),
                      half(sym+14) != 0, half(sym+14) < count,
                      width == 4 || (sizes?.values.contains(width) == true) else { continue }
                let address = UInt32(word(sym+4)), begin = strings + word(sym)
                guard valid(address), begin < end,
                      let nul = data[begin..<min(end,begin+256)].firstIndex(of: 0), nul > begin,
                      let name = String(bytes: data[begin..<nul], encoding: .utf8) else { continue }
                if let sizes, sizes[name] != width { continue }
                guard [Board.sram, Board.ccm].contains(where: {
                    $0.contains(address) && UInt64(address) + UInt64(width) <= UInt64($0.upperBound)
                }) else { continue }
                watches.insert(DebugWatch(name: name, address: address))
                if watches.count >= 4096 { break }
            }
            break
        }
        return watches.sorted { ($0.name, $0.address) < ($1.name, $1.address) }
    }
}

extension LabSession {
    public func editDebugWord(_ address: UInt32, expected: UInt32, value: UInt32) throws {
        guard !running, DebugWatch.valid(address) else { throw LabFailure("只允许暂停时修改对齐的 SRAM 或 CCM 字。") }
        guard try readWords([address])[0] == expected else { throw LabFailure("值已变化，请刷新后重新确认。") }
        try command("sysbus WriteDoubleWord \(hex(address)) \(hex(value))")
        guard try readWords([address])[0] == value else { throw LabFailure("写入后读回值不一致，请刷新。") }
    }
}
