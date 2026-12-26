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

    // 记录数组不是可编辑的单字变量。只读路径按协议长度匹配，拒绝同名歧义。
    package static func record(_ name: String, words: Int, in firmware: Firmware) -> DebugWatch? {
        let matches = ramObjects(firmware, sizes: [name: words * 4])
        return matches.count == 1 ? matches[0] : nil
    }

    // A named opt-in allows kernel-private objects without exposing them as editable watches.
    static func ramObjects(_ firmware: Firmware, sizes: [String:Int]?) -> [DebugWatch] {
        var watches = Set<DebugWatch>()
        scan(firmware, accepts: { info, width in
            (info == 0x11 || info == 0x21 || (sizes != nil && info == 0x01)) &&
                (width == 4 || sizes?.values.contains(width) == true)
        }) { name, address, width in
            if let sizes, sizes[name] != width { return true }
            guard valid(address), [Board.sram, Board.ccm].contains(where: {
                $0.contains(address) && UInt64(address) + UInt64(width) <= UInt64($0.upperBound)
            }) else { return true }
            watches.insert(DebugWatch(name: name, address: address))
            return watches.count < 4096
        }
        return watches.sorted { ($0.name, $0.address) < ($1.name, $1.address) }
    }

    // A task write is attributed to a function only inside a unique, sized
    // STT_FUNC. A missing or ambiguous function never disables address tracing.
    static func functionRange(_ target: String, in firmware: Firmware) -> Range<UInt32>? {
        var result: Range<UInt32>?
        scan(firmware, accepts: { $0 & 15 == 2 && $1 > 0 }) { name, address, width in
            guard name == target else { return true }
            let begin = address & ~UInt32(1)
            guard result == nil, [Board.flash, Board.sram].contains(where: {
                $0.contains(begin) && UInt64(begin) + UInt64(width) <= UInt64($0.upperBound)
            }) else { result = nil; return false }
            result = begin..<(begin + UInt32(width))
            return true
        }
        return result
    }

    private static func scan(_ firmware: Firmware, accepts: (UInt8, Int) -> Bool,
                             visit: (String, UInt32, Int) -> Bool) {
        guard firmware.hasSymbols else { return }
        scanELF(Array(firmware.data), executableOnly: false, accepts: accepts, visit: visit)
    }

    static func scanELF(_ data: [UInt8], executableOnly: Bool, accepts: (UInt8, Int) -> Bool,
                        visit: (String, UInt32, Int) -> Bool) {
        guard data.count >= 52 else { return }
        func half(_ i: Int) -> Int { Int(data[i]) | Int(data[i+1]) << 8 }
        func word(_ i: Int) -> Int { half(i) | half(i+2) << 16 }
        let start = word(32), size = half(46), count = half(48)
        guard start >= 52, size >= 40, count > 0, start + size * count <= data.count else { return }
        for index in 0..<count {
            let section = start + index * size
            guard word(section+4) == 2 else { continue }
            let link = word(section+24), entry = word(section+36)
            let offset = word(section+16), length = word(section+20)
            guard link < count, entry >= 16, offset + length <= data.count else { continue }
            if executableOnly && (length % entry != 0 || length / entry > 65536) { return }
            let names = start + link * size
            let strings = word(names+16), end = strings + word(names+20)
            guard word(names+4) == 3, end <= data.count else { continue }
            for sym in stride(from: offset, to: offset + length - 15, by: entry) {
                let info = data[sym+12]
                let width = word(sym+8)
                guard accepts(info, width), half(sym+14) != 0, half(sym+14) < count else { continue }
                let address = UInt32(word(sym+4)), begin = strings + word(sym)
                if executableOnly {
                    let owner = start + half(sym+14) * size
                    let base = word(owner+12), bytes = word(owner+20)
                    let pc = Int(address & ~UInt32(1))
                    guard word(owner+4) == 1, word(owner+8) & 6 == 6,
                          word(owner+16) + bytes <= data.count,
                          pc >= base, pc + width <= base + bytes else { continue }
                }
                guard begin < end,
                      let nul = data[begin..<min(end,begin+256)].firstIndex(of: 0), nul > begin,
                      let name = String(bytes: data[begin..<nul], encoding: .utf8) else { continue }
                if !visit(name, address, width) { return }
            }
            break
        }
    }
}

extension LabSession {
    public func editDebugWord(_ address: UInt32, expected: UInt32, value: UInt32,
                              expectedPauseSequence: UInt64? = nil) throws {
        guard !running, DebugWatch.valid(address) else { throw LabFailure("只允许暂停时修改对齐的 SRAM 或 CCM 字。") }
        if let expectedPauseSequence, pauseSequence != expectedPauseSequence {
            throw LabFailure("暂停序号已过期（当前 #\(pauseSequence)，期望 #\(expectedPauseSequence)），请刷新快照后重新确认。")
        }
        guard try readWords([address])[0] == expected else { throw LabFailure("值已变化，请刷新后重新确认。") }
        guard let stamp = UInt64(try tagged("sysbus.trace ObservationTime", "OBS_US_")) else {
            throw LabFailure("无法确定调试写入时刻。")
        }
        try command("sysbus WriteDoubleWord \(hex(address)) \(hex(value))")
        guard try readWords([address])[0] == value else { throw LabFailure("写入后读回值不一致，请刷新。") }
        recordDebugWrite(at: address, timeUS: stamp)
    }
}
