import Foundation

public struct DebugInstruction: Identifiable, Equatable, Sendable {
    public let address: UInt32
    public let bytes: String
    public let assembly: String
    public let width: Int
    public var id: UInt32 { address }

    public init(address: UInt32, bytes: String, assembly: String, width: Int? = nil) {
        self.address = address
        self.bytes = bytes
        self.assembly = assembly
        self.width = width ?? (bytes.contains(" ") ? 4 : 2)
    }

    static func callWidth(_ op: Int, _ tail: Int) -> UInt32? {
        if op & 0xff87 == 0x4780 { return 2 }
        if op & 0xf800 == 0xf000 && tail & 0xd000 == 0xd000 { return 4 }
        return nil
    }

    private static func regName(_ r: Int) -> String {
        switch r {
        case 13: return "sp"
        case 14: return "lr"
        case 15: return "pc"
        default: return "r\(r)"
        }
    }

    private static func branchTarget(_ op: Int, _ tail: Int, pc: UInt32) -> UInt32 {
        let sign = (op >> 10) & 1
        let i1 = 1 ^ sign ^ ((tail >> 13) & 1)
        let i2 = 1 ^ sign ^ ((tail >> 11) & 1)
        let offset = (i1 << 23) | (i2 << 22) | ((op & 1023) << 12) | ((tail & 2047) << 1)
        return pc &+ 4 &+ UInt32(truncatingIfNeeded: offset - (sign << 24))
    }

    public static func decode(_ data: Data, at base: UInt32) -> [DebugInstruction] {
        let b = Array(data)
        func half(_ index: Int) -> Int { Int(b[index]) | Int(b[index+1]) << 8 }
        var result: [DebugInstruction] = []
        var i = 0
        while i + 1 < b.count {
            let op = half(i)
            let wide = op >= 0xe800
            if wide && i+3 >= b.count { break }
            let pc = base &+ UInt32(i)
            let raw = wide ? String(format: "%04X %04X", op, half(i+2)) : String(format: "%04X", op)
            let d = (op >> 8) & 7
            let imm = op & 255
            let spec: String
            switch op {
            case 0x0000...0x17ff:
                let kind = (op >> 11) & 3
                let shift = (op >> 6) & 31
                let rm = (op >> 3) & 7
                let rd = op & 7
                if kind == 0 && shift == 0 {
                    spec = "movs r\(rd), r\(rm)"
                } else {
                    let name = ["lsls", "lsrs", "asrs"][kind]
                    spec = "\(name) r\(rd), r\(rm), #\(shift)"
                }
            case 0x1800...0x1fff:
                let rd = op & 7, rn = (op >> 3) & 7, rm = (op >> 6) & 7
                let isImm = (op & 0x0400) != 0
                let isSub = (op & 0x0200) != 0
                spec = (isSub ? "subs" : "adds") + " r\(rd), r\(rn), " + (isImm ? "#\(rm)" : "r\(rm)")
            case 0xb000...0xb0ff:
                let sub = (op & 0x80) != 0
                spec = (sub ? "sub" : "add") + " sp, #\((op & 0x7f) * 4)"
            case 0xb400...0xb5ff, 0xbc00...0xbdff:
                let push = op & 0x800 == 0
                var names = (0..<8).filter { op & (1 << $0) != 0 }.map { "r" + String($0) }
                if op & 256 != 0 { names.append(push ? "lr" : "pc") }
                spec = (push ? "push {" : "pop {") + names.joined(separator: ", ") + "}"
            case 0xbf00: spec = "nop"
            case 0x2000...0x3fff:
                let name = ["movs","cmp","adds","subs"][(op >> 11) & 3]
                spec = "\(name) r\(d), #\(imm)"
            case 0x4400...0x44ff:
                let rd = ((op >> 4) & 8) | (op & 7)
                let rm = (op >> 3) & 15
                spec = "add \(regName(rd)), \(regName(rm))"
            case 0x4600...0x46ff:
                let rd = ((op >> 4) & 8) | (op & 7)
                let rm = (op >> 3) & 15
                spec = "mov \(regName(rd)), \(regName(rm))"
            case 0x4800...0x4fff:
                let literal = ((pc &+ 4) & ~3) &+ UInt32(imm * 4)
                spec = "ldr r\(d), [pc, #\(imm*4)]  → " + hex(literal)
            case 0x6000...0x8fff:
                let group = (op - 0x6000) >> 11
                let name = ["str","ldr","strb","ldrb","strh","ldrh"][group]
                let offset = ((op >> 6) & 31) * [4,1,2][group / 2]
                spec = "\(name) r\(op & 7), [r\((op >> 3) & 7), #\(offset)]"
            case 0x9000...0x9fff:
                let isLoad = (op & 0x0800) != 0
                spec = (isLoad ? "ldr" : "str") + " r\(d), [sp, #\(imm * 4)]"
            case 0xa800...0xafff:
                spec = "add r\(d), sp, #\(imm * 4)"
            case 0x4700...0x47ff where op & 7 == 0:
                let reg = (op >> 3) & 15
                spec = (op & 128 == 0 ? "bx " : "blx ") + regName(reg)
            case 0xd000...0xddff:
                let condition = ["eq","ne","cs","cc","mi","pl","vs","vc","hi","ls","ge","lt","gt","le"][(op >> 8) & 15]
                spec = "b" + condition + " " + hex(pc &+ 4 &+ UInt32(truncatingIfNeeded: (imm < 128 ? imm : imm - 256) * 2))
            case 0xe000...0xe7ff:
                let n = op & 2047
                spec = "b " + hex(pc &+ 4 &+ UInt32(truncatingIfNeeded: (n < 1024 ? n : n-2048)*2))
            default:
                if wide && op & 0xf800 == 0xf000 && [0x9000, 0xd000].contains(half(i+2) & 0xd000) {
                    let tail = half(i+2)
                    spec = (tail & 0x4000 != 0 ? "bl " : "b.w ") + hex(branchTarget(op, tail, pc: pc))
                } else if wide && (op & 0xfbf0 == 0xf240 || op & 0xfbf0 == 0xf2c0) && half(i+2) & 0x8000 == 0 {
                    let tail = half(i+2)
                    let value = ((op & 15) << 12) | ((op & 1024) << 1) | ((tail & 0x7000) >> 4) | (tail & 255)
                    spec = (op & 128 == 0 ? "movw" : "movt") + " \(regName((tail >> 8) & 15)), #\(value)"
                } else if wide && (op == 0xe92d || op == 0xe8bd) {
                    let tail = half(i+2)
                    var names = (0..<13).filter { tail & (1 << $0) != 0 }.map { "r\($0)" }
                    if tail & 0x4000 != 0 { names.append("lr") }
                    if tail & 0x8000 != 0 { names.append("pc") }
                    spec = (op == 0xe92d ? "push.w {" : "pop.w {") + names.joined(separator: ", ") + "}"
                } else if wide && op == 0xf3bf {
                    let tail = half(i+2)
                    if (tail & 0xfff0) == 0x8f60 { spec = "isb sy" }
                    else if (tail & 0xfff0) == 0x8f40 { spec = "dsb sy" }
                    else if (tail & 0xfff0) == 0x8f50 { spec = "dmb sy" }
                    else { spec = "barrier.w" }
                } else if wide && (op & 0xfff0) == 0xf380 {
                    let tail = half(i+2)
                    let sysReg = tail & 0xff
                    let sysName = sysReg == 8 ? "msp" : (sysReg == 9 ? "psp" : (sysReg == 20 ? "control" : "sys#\(sysReg)"))
                    spec = "msr \(sysName), \(regName(op & 15))"
                } else if wide && op == 0xf3ef {
                    let tail = half(i+2)
                    let sysReg = tail & 0xff
                    let sysName = sysReg == 8 ? "msp" : (sysReg == 9 ? "psp" : (sysReg == 20 ? "control" : "sys#\(sysReg)"))
                    spec = "mrs \(regName((tail >> 8) & 15)), \(sysName)"
                } else if wide && op == 0xf04f && (half(i+2) & 0x8000) == 0 {
                    let tail = half(i+2)
                    spec = "mov.w \(regName((tail >> 8) & 15)), #\(tail & 0xff)"
                } else if wide && (op & 0xfbe0) == 0xf100 && (half(i+2) & 0x8000) == 0 {
                    let tail = half(i+2)
                    let rn = op & 15, rd = (tail >> 8) & 15
                    spec = "add.w \(regName(rd)), \(regName(rn)), #\(tail & 0xff)"
                } else { spec = wide ? "未解码 · 32 位" : "未解码 · 16 位" }
            }
            result.append(DebugInstruction(address: pc, bytes: raw, assembly: spec, width: wide ? 4 : 2))
            i += wide ? 4 : 2
        }
        return result
    }
}

public struct DebugMemoryRange: Equatable, Sendable {
    public let name: String
    public let start: UInt32
    public let end: UInt32

    public init(name: String, start: UInt32, end: UInt32) {
        self.name = name
        self.start = start
        self.end = end
    }

    public static let standardReadable: [DebugMemoryRange] = [
        DebugMemoryRange(name: "Flash", start: Board.flash.lowerBound, end: Board.flash.upperBound),
        DebugMemoryRange(name: "SRAM", start: Board.sram.lowerBound, end: Board.sram.upperBound),
        DebugMemoryRange(name: "CCM", start: Board.ccm.lowerBound, end: Board.ccm.upperBound)
    ]
}

public struct DebugSnapshot: Sendable {
    public let pc: UInt32
    public let array: DebugArray?
    public let elements: [UInt32]
    public let watched: [UInt32: UInt32]
    public let frames: [DebugFrame]
    public let registers: [String:UInt32]
    public let instructions: [DebugInstruction]
    public let memory: Data
    public let base: UInt32
    /// 当前快照所属的暂停点序号，用于严格隔离不同时间点的调试状态。
    public let pauseSequence: UInt64
    /// 当前快照对应的固件 SHA-256 摘要。
    public let firmwareSHA256: String
    /// 当前 PC 的源码定位结果（含缺失、无行表覆盖、优化跳跃原因，始终保留地址视图）。
    public let sourceResolution: SourceResolution?
    /// 当前固件可安全读取的内存范围。
    public let readableRanges: [DebugMemoryRange]
    /// 采集本次快照时的读取失败原因列表（非致命项在此记录）。
    public let readErrors: [String]
    /// 恢复执行后旧快照标记为只读，防止与新暂停点的数据混拼。
    public let isReadOnly: Bool

    public init(pc: UInt32, array: DebugArray?, elements: [UInt32], watched: [UInt32: UInt32],
                frames: [DebugFrame], registers: [String: UInt32], instructions: [DebugInstruction],
                memory: Data, base: UInt32, pauseSequence: UInt64 = 0, firmwareSHA256: String = "",
                sourceResolution: SourceResolution? = nil,
                readableRanges: [DebugMemoryRange] = DebugMemoryRange.standardReadable,
                readErrors: [String] = [], isReadOnly: Bool = false) {
        self.pc = pc
        self.array = array
        self.elements = elements
        self.watched = watched
        self.frames = frames
        self.registers = registers
        self.instructions = instructions
        self.memory = memory
        self.base = base
        self.pauseSequence = pauseSequence
        self.firmwareSHA256 = firmwareSHA256
        self.sourceResolution = sourceResolution
        self.readableRanges = readableRanges
        self.readErrors = readErrors
        self.isReadOnly = isReadOnly
    }

    public func markedReadOnly() -> DebugSnapshot {
        DebugSnapshot(pc: pc, array: array, elements: elements, watched: watched, frames: frames,
                      registers: registers, instructions: instructions, memory: memory, base: base,
                      pauseSequence: pauseSequence, firmwareSHA256: firmwareSHA256,
                      sourceResolution: sourceResolution, readableRanges: readableRanges,
                      readErrors: readErrors, isReadOnly: true)
    }
}

public enum DebugAddress {
    public static func code(_ address: UInt32) -> Bool {
        address % 2 == 0 && (Board.flash.contains(address) || Board.sram.contains(address))
    }

    public static func readable(_ address: UInt32, count: Int) -> Bool {
        guard count > 0, count <= 256, count % 4 == 0, address % 4 == 0 else { return false }
        return [Board.sram, Board.ccm, Board.flash].contains {
            $0.contains(address) && address <= $0.upperBound - UInt32(count)
        }
    }

    public static func parse(_ text: String) -> UInt32? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return UInt32(raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw, radix: 16)
    }
}

public extension LabSession {
    func debugMemory(_ address: UInt32, count: Int = 64) throws -> Data {
        guard !running, DebugAddress.readable(address, count: count) else {
            throw LabFailure("请暂停并选择 4 字节对齐的 Flash、SRAM 或 CCM 地址，整段须在范围内。")
        }
        let words = try readWords((0..<count/4).map { address + UInt32($0*4) })
        var data = Data()
        for word in words { withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    func debugSnapshot(base: UInt32, watches: [DebugWatch] = [], array: DebugArray? = nil,
                       lines: SourceLines? = nil, remapper: SourcePathRemapper = .init(),
                       previousLocation: SourceLocation? = nil, previousPC: UInt32? = nil) throws -> DebugSnapshot {
        guard !running else { throw LabFailure("请先暂停固件。") }
        var readErrors: [String] = []
        var registers = try debugRegisters()
        for index in 4...12 { registers["R\(index)"] = try valuesFor("sysbus.cpu GetRegister \(index)", count: 1)[0] }
        for (name, cmd) in [("MSP", "sysbus.cpu MSPCURR"), ("PSP", "sysbus.cpu PSPCURR"),
                            ("CONTROL", "sysbus.cpu Control"), ("XPSR", "sysbus.cpu CPSR")] {
            if let v = try? valuesFor(cmd, count: 1).first {
                registers[name] = v
            }
        }
        guard let current = registers["PC"] else { throw LabFailure("无法读取 PC。") }
        let pc = current & ~1
        var decodedLines: [DebugInstruction] = []
        if DebugAddress.code(pc) {
            let aligned = pc & ~3
            let limit = Board.flash.contains(pc) ? Board.flash.upperBound : Board.sram.upperBound
            do {
                let bytes = try debugMemory(aligned, count: min(32, Int(limit - aligned)))
                decodedLines = DebugInstruction.decode(Data(bytes.dropFirst(Int(pc-aligned))), at: pc)
            } catch {
                readErrors.append("反汇编指令读取失败（\(hex(pc))）：\(error.localizedDescription)")
            }
        } else {
            readErrors.append("PC \(hex(pc)) 不在可解码的 Flash 或 SRAM 范围内。")
        }
        let addresses = Set(watches.map(\.address)).sorted()
        guard addresses.count <= 12, addresses.allSatisfy(DebugWatch.valid) else {
            throw LabFailure("最多监视 12 个对齐的 RAM 地址。")
        }
        let values = try readWords(addresses)
        let watched = Dictionary(uniqueKeysWithValues: zip(addresses, values))
        let elements = try array.map { try debugArrayValues($0) } ?? []
        let resolution = lines?.resolve(pc, remapper: remapper, previous: previousLocation, previousPC: previousPC)
        let memory = try debugMemory(base)
        return DebugSnapshot(pc: pc, array: array, elements: elements, watched: watched, frames: debugFrames,
                             registers: registers, instructions: decodedLines, memory: memory, base: base,
                             pauseSequence: pauseSequence, firmwareSHA256: firmwareSHA256,
                             sourceResolution: resolution, readableRanges: DebugMemoryRange.standardReadable,
                             readErrors: readErrors, isReadOnly: false)
    }

    // Always leave the CPU paused. A breakpoint on the current PC is stepped over exactly once.
    func debugSteps(until targets: Set<UInt32>, limit: Int) throws -> (pc: UInt32, steps: Int) {
        let result = try debugRun(.breakpoint, lines: nil, targets: targets, limit: limit)
        return (result.pc, result.steps)
    }
}
