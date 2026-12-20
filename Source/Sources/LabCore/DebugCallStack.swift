import Foundation

/// 可执行代码区间（严格区别于向量表、SRAM 数据区、.rodata 与外设 MMIO，避免把数据区误判为调用链）。
public struct DebugCodeRange: Equatable, Sendable {
    public let name: String
    public let start: UInt32
    public let end: UInt32

    public init(name: String, start: UInt32, end: UInt32) {
        self.name = name
        self.start = start
        self.end = end
    }

    public func contains(_ address: UInt32) -> Bool {
        address >= start && address < end
    }
}

/// 由函数入口指令序言解析出的确定性栈帧展开信息。
public struct DebugPrologueUnwindInfo: Equatable, Sendable {
    public let prologueBytes: Int
    public let frameSize: Int
    public let lrOffsetFromSP: Int?
    public let pushesLR: Bool

    public init(prologueBytes: Int, frameSize: Int, lrOffsetFromSP: Int?, pushesLR: Bool) {
        self.prologueBytes = prologueBytes
        self.frameSize = frameSize
        self.lrOffsetFromSP = lrOffsetFromSP
        self.pushesLR = pushesLR
    }
}

/// ELF 符号表与 DWARF 合并的函数元数据条目。
public struct DebugFunctionSymbol: Equatable, Sendable {
    public let name: String
    public let startAddress: UInt32
    public let endAddress: UInt32
    public let hasUnwindMetadata: Bool
    public let prologue: DebugPrologueUnwindInfo?

    public init(name: String, startAddress: UInt32, endAddress: UInt32,
                hasUnwindMetadata: Bool = false, prologue: DebugPrologueUnwindInfo? = nil) {
        self.name = name
        self.startAddress = startAddress
        self.endAddress = endAddress
        self.hasUnwindMetadata = hasUnwindMetadata
        self.prologue = prologue
    }

    public func contains(_ address: UInt32) -> Bool {
        address >= startAddress && address < endAddress
    }
}

/// 函数符号、可执行代码边界与展开元数据索引器。
public struct DebugFunctionIndex: Sendable {
    public let functions: [DebugFunctionSymbol]
    public let codeRanges: [DebugCodeRange]
    public let hasARMExidx: Bool
    public let hasDebugFrame: Bool
    private let flashBytes: Data
    private let flashBase: UInt32

    public init(functions: [DebugFunctionSymbol] = [],
                codeRanges: [DebugCodeRange] = [],
                hasARMExidx: Bool = false,
                hasDebugFrame: Bool = false,
                flashBytes: Data = Data(),
                flashBase: UInt32 = Board.flash.lowerBound) {
        self.functions = functions.sorted { $0.startAddress < $1.startAddress }
        self.codeRanges = codeRanges
        self.hasARMExidx = hasARMExidx
        self.hasDebugFrame = hasDebugFrame
        self.flashBytes = flashBytes
        self.flashBase = flashBase
    }

    public init(firmware: Firmware) {
        let b = Array(firmware.data)
        func half(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func word(_ i: Int) -> Int { half(i) | half(i + 2) << 16 }

        var codeRanges: [DebugCodeRange] = []
        var funcMap: [UInt32: (name: String, size: UInt32, hasMeta: Bool)] = [:]
        var hasExidx = false
        var hasDFrame = false
        var flashPayload = Data()
        var flashLoadBase = Board.flash.lowerBound

        if b.count >= 52 {
            // 读取首个 Flash PT_LOAD 段用于离线序言/调用点校验
            let phoff = word(28), phsize = half(42), phnum = half(44)
            if phsize >= 32, phoff + phnum * phsize <= b.count {
                for p in 0..<phnum {
                    let off = phoff + p * phsize
                    if word(off) == 1 {
                        let fOff = word(off + 4), vAddr = UInt32(truncatingIfNeeded: word(off + 8)), fSz = word(off + 16)
                        if Board.flash.contains(vAddr), fOff >= 0, fOff + fSz <= b.count {
                            flashLoadBase = vAddr
                            flashPayload = Data(b[fOff..<(fOff + fSz)])
                            break
                        }
                    }
                }
            }

            let shoff = word(32), shsize = half(46), shnum = half(48), shstrndx = half(50)
            if shsize >= 40, shstrndx < shnum, shoff + shnum * shsize <= b.count {
                func secRange(_ idx: Int) -> Range<Int>? {
                    guard idx >= 0, idx < shnum else { return nil }
                    let s = shoff + idx * shsize
                    let lo = word(s + 16), hi = lo + word(s + 20)
                    guard lo >= 0, hi <= b.count else { return nil }
                    return lo..<hi
                }
                let shstr = secRange(shstrndx)
                func secName(_ nameOff: Int) -> String {
                    guard let shstr, shstr.lowerBound + nameOff < shstr.upperBound else { return "" }
                    let start = shstr.lowerBound + nameOff
                    guard let z = b[start..<min(shstr.upperBound, start + 256)].firstIndex(of: 0) else { return "" }
                    return String(decoding: b[start..<z], as: UTF8.self)
                }

                var rawExecRanges: [(String, UInt32, UInt32)] = []
                for idx in 0..<shnum {
                    let s = shoff + idx * shsize
                    let name = secName(word(s))
                    let shType = word(s + 4)
                    let shFlags = word(s + 8)
                    let shAddr = UInt32(truncatingIfNeeded: word(s + 12))
                    let shSize = UInt32(truncatingIfNeeded: word(s + 20))
                    if name == ".ARM.exidx" { hasExidx = true }
                    if name == ".debug_frame" || name == ".eh_frame" { hasDFrame = true }
                    if (shFlags & 0x4) != 0 && shSize > 0 { // SHF_EXECINSTR
                        rawExecRanges.append((name, shAddr, shAddr &+ shSize))
                    }
                    if shType == 2, let symRange = secRange(idx), let strRange = secRange(word(s + 24)) {
                        let entsize = max(16, word(s + 36))
                        var p = symRange.lowerBound
                        while p + entsize <= symRange.upperBound {
                            let stName = word(p)
                            let stValue = UInt32(truncatingIfNeeded: word(p + 4))
                            let stSize = UInt32(truncatingIfNeeded: word(p + 8))
                            let stInfo = b[p + 12]
                            let stType = stInfo & 0xF
                            if stType == 2 && stValue != 0 { // STT_FUNC
                                let addr = stValue & ~1
                                let sStart = strRange.lowerBound + stName
                                if sStart < strRange.upperBound,
                                   let z = b[sStart..<min(strRange.upperBound, sStart + 256)].firstIndex(of: 0) {
                                    let fnName = String(decoding: b[sStart..<z], as: UTF8.self)
                                    if !fnName.isEmpty {
                                        let prev = funcMap[addr]
                                        funcMap[addr] = (fnName, max(stSize, prev?.size ?? 0), hasExidx || hasDFrame)
                                    }
                                }
                            }
                            p += entsize
                        }
                    }
                }

                // 排除向量表前缀（0x08000000..<resetEntry），防止向量表数据字被误判为可执行指令
                let resetEntry = firmware.resetVector & ~1
                let lowestFunc = funcMap.keys.min() ?? resetEntry
                let codeFloor = min(lowestFunc, resetEntry)
                for (nm, lo, hi) in rawExecRanges {
                    let effectiveLo = (lo == Board.flash.lowerBound && codeFloor > lo && codeFloor < hi) ? codeFloor : lo
                    if effectiveLo < hi {
                        codeRanges.append(DebugCodeRange(name: nm, start: effectiveLo, end: hi))
                    }
                }
            }
        }

        if codeRanges.isEmpty {
            let resetEntry = firmware.resetVector & ~1
            let hi = flashLoadBase &+ UInt32(flashPayload.count)
            if resetEntry < hi {
                codeRanges.append(DebugCodeRange(name: ".text", start: resetEntry, end: hi))
            }
        }

        // 构造排序后的函数表并解析每个函数的 Thumb/Thumb-2 序言
        let sortedAddrs = funcMap.keys.sorted()
        var functions: [DebugFunctionSymbol] = []
        for (i, addr) in sortedAddrs.enumerated() {
            guard let info = funcMap[addr] else { continue }
            let nextAddr = (i + 1 < sortedAddrs.count) ? sortedAddrs[i + 1] : (codeRanges.first(where: { $0.contains(addr) })?.end ?? (addr &+ max(info.size, 4)))
            let endAddr = info.size > 0 ? (addr &+ info.size) : max(addr &+ 2, nextAddr)
            let prologue = Self.analyzePrologue(start: addr, end: endAddr, flashBytes: flashPayload, flashBase: flashLoadBase)
            functions.append(DebugFunctionSymbol(
                name: info.name,
                startAddress: addr,
                endAddress: endAddr,
                hasUnwindMetadata: hasExidx || hasDFrame || prologue != nil,
                prologue: prologue
            ))
        }

        self.init(
            functions: functions,
            codeRanges: codeRanges,
            hasARMExidx: hasExidx,
            hasDebugFrame: hasDFrame,
            flashBytes: flashPayload,
            flashBase: flashLoadBase
        )
    }

    public func function(containing address: UInt32) -> DebugFunctionSymbol? {
        let pc = address & ~1
        return functions.first { $0.contains(pc) }
    }

    public func isExecutableCode(_ address: UInt32) -> Bool {
        guard address % 2 == 0 else { return false }
        return codeRanges.contains { $0.contains(address) }
    }

    /// 返回移除函数符号与展开元数据但保留可执行代码区间与 Flash 载荷的副本（用于缺元数据推测展开验证）。
    public func strippingFunctionMetadata() -> DebugFunctionIndex {
        DebugFunctionIndex(
            functions: [],
            codeRanges: codeRanges,
            hasARMExidx: false,
            hasDebugFrame: false,
            flashBytes: flashBytes,
            flashBase: flashBase
        )
    }

    /// 读取镜像中的 16 位半字（仅限已载入 Flash 段，用于离线验证调用点与序言）。
    public func readFlashHalfword(at address: UInt32) -> UInt16? {
        guard address >= flashBase else { return nil }
        let off = Int(address - flashBase)
        guard off >= 0, off + 2 <= flashBytes.count else { return nil }
        return UInt16(flashBytes[off]) | (UInt16(flashBytes[off + 1]) << 8)
    }

    /// 校验候选返回地址是否具备 Thumb 位、位于可执行代码区且紧邻前一条指令为合法 `BL`/`BLX`。
    public func isValidReturnSite(_ rawThumbAddress: UInt32,
                                  readHalfword: ((UInt32) -> UInt16?)? = nil) -> Bool {
        guard (rawThumbAddress & 1) == 1 else { return false }
        let retPC = rawThumbAddress & ~1
        guard isExecutableCode(retPC) else { return false }
        let reader: (UInt32) -> UInt16? = { addr in
            if let r = readHalfword, let v = r(addr) { return v }
            return self.readFlashHalfword(at: addr)
        }
        // 1) 前 2 字节为 16-bit BLX Rm (0100 0111 1 Rm 000)
        if retPC >= 2, isExecutableCode(retPC &- 2), let hw2 = reader(retPC &- 2) {
            if (hw2 & 0xFF87) == 0x4780 { return true }
        }
        // 2) 前 4 字节为 32-bit BL / BLX (11110 ... / 11x1 ...)
        if retPC >= 4, isExecutableCode(retPC &- 4),
           let hw1 = reader(retPC &- 4), let hw2 = reader(retPC &- 2) {
            if DebugInstruction.callWidth(Int(hw1), Int(hw2)) == 4 { return true }
        }
        return false
    }

    /// 解析 Cortex-M Thumb/Thumb-2 函数入口序言（push / push.w / sub sp），恢复确定性栈帧大小与 LR 偏移。
    public static func analyzePrologue(start: UInt32, end: UInt32,
                                       flashBytes: Data, flashBase: UInt32) -> DebugPrologueUnwindInfo? {
        guard start >= flashBase, end > start else { return nil }
        let maxScan = min(Int(end - start), 24)
        var offset = 0
        var totalFrameSize = 0
        var lrOffsetFromBottomAfterPush: Int?
        var pushesLR = false
        var subAfterPush = 0

        func halfAt(_ rel: Int) -> UInt16? {
            let abs = Int(start - flashBase) + rel
            guard abs >= 0, abs + 2 <= flashBytes.count else { return nil }
            return UInt16(flashBytes[abs]) | (UInt16(flashBytes[abs + 1]) << 8)
        }

        while offset + 2 <= maxScan {
            guard let hw1 = halfAt(offset) else { break }
            let wide = hw1 >= 0xE800
            if wide && offset + 4 > maxScan { break }

            if (hw1 & 0xFE00) == 0xB400 {
                // 16-bit PUSH {reglist[, lr]}
                let regMask = Int(hw1 & 0x00FF)
                let hasLR = (hw1 & 0x0100) != 0
                let count = regMask.nonzeroBitCount + (hasLR ? 1 : 0)
                totalFrameSize += count * 4
                if hasLR {
                    pushesLR = true
                    lrOffsetFromBottomAfterPush = (count - 1) * 4
                }
                offset += 2
                continue
            }
            if (hw1 & 0xFF80) == 0xB080 {
                // 16-bit SUB SP, #imm7*4
                let imm = Int(hw1 & 0x7F) * 4
                totalFrameSize += imm
                if pushesLR { subAfterPush += imm }
                offset += 2
                continue
            }
            if hw1 == 0xE92D, let hw2 = halfAt(offset + 2) {
                // 32-bit PUSH.W {reglist} (STMDB SP!, {reglist})
                let regMask = Int(hw2 & 0x1FFF)
                let hasLR = (hw2 & 0x4000) != 0
                let count = regMask.nonzeroBitCount + (hasLR ? 1 : 0)
                totalFrameSize += count * 4
                if hasLR {
                    pushesLR = true
                    lrOffsetFromBottomAfterPush = (count - 1) * 4
                }
                offset += 4
                continue
            }
            if (hw1 & 0xFF00) == 0xAF00 {
                // 16-bit ADD r7, sp, #imm8*4 (frame pointer setup, does not change SP)
                offset += 2
                continue
            }
            break
        }

        guard totalFrameSize > 0 else { return nil }
        let lrOffset = lrOffsetFromBottomAfterPush.map { $0 + subAfterPush }
        return DebugPrologueUnwindInfo(
            prologueBytes: offset,
            frameSize: totalFrameSize,
            lrOffsetFromSP: lrOffset,
            pushesLR: pushesLR
        )
    }
}

public enum DebugStackKind: String, Equatable, Sendable {
    case msp = "MSP"
    case psp = "PSP"
}

public enum DebugFrameConfidence: String, Equatable, Sendable {
    case current = "当前帧"
    case verified = "已验证"
    case exceptionFrame = "异常栈帧"
    case candidate = "候选推测"
}

public enum DebugUnwindStopReason: Equatable, Sendable {
    case reachedEntry
    case corruptedStackPointer(address: UInt32, detail: String)
    case nonMonotonicStack(current: UInt32, next: UInt32)
    case speculativeLimitReached(limit: Int)
    case frameLimitReached(limit: Int)
    case memoryReadFailed(address: UInt32, detail: String)

    public var summary: String {
        switch self {
        case .reachedEntry:
            return "已到达调用链起点"
        case .corruptedStackPointer(let addr, let detail):
            return "栈指针损坏 \(hex(addr))（\(detail)），已停止展开"
        case .nonMonotonicStack(let cur, let next):
            return "栈指针未单调回退（\(hex(cur)) → \(hex(next))），已停止展开"
        case .speculativeLimitReached(let limit):
            return "缺少展开元数据，已达候选推测深度上限（\(limit) 层）"
        case .frameLimitReached(let limit):
            return "已达最大调用栈展开层数上限（\(limit) 层）"
        case .memoryReadFailed(let addr, let detail):
            return "栈内存读取失败 \(hex(addr))（\(detail)），已停止展开"
        }
    }
}

public struct DebugUnwindLimits: Equatable, Sendable {
    public let maxFrames: Int
    public let maxSpeculativeDepth: Int
    public let maxStackScanBytes: Int

    public init(maxFrames: Int = 24, maxSpeculativeDepth: Int = 4, maxStackScanBytes: Int = 256) {
        self.maxFrames = max(2, min(maxFrames, 64))
        self.maxSpeculativeDepth = max(1, min(maxSpeculativeDepth, 8))
        self.maxStackScanBytes = max(32, min(maxStackScanBytes, 1024))
    }
}

public struct DebugStackFrame: Equatable, Identifiable, Sendable {
    public let index: Int
    public let pc: UInt32
    public let callSite: UInt32?
    public let stackPointer: UInt32
    public let stackKind: DebugStackKind
    public let functionName: String?
    public let functionOffset: UInt32
    public let sourceLocation: SourceLocation?
    public let displaySource: String?
    public let confidence: DebugFrameConfidence
    public let exceptionNumber: UInt32?
    public let excReturn: UInt32?
    public let note: String?

    public var id: String { "\(index):\(pc):\(stackPointer):\(confidence.rawValue)" }

    public var displayTitle: String {
        if let fn = functionName {
            return functionOffset > 0 ? "\(fn) +0x\(String(functionOffset, radix: 16))" : fn
        }
        return hex(pc)
    }

    public init(index: Int, pc: UInt32, callSite: UInt32? = nil, stackPointer: UInt32,
                stackKind: DebugStackKind, functionName: String? = nil, functionOffset: UInt32 = 0,
                sourceLocation: SourceLocation? = nil, displaySource: String? = nil,
                confidence: DebugFrameConfidence, exceptionNumber: UInt32? = nil,
                excReturn: UInt32? = nil, note: String? = nil) {
        self.index = index
        self.pc = pc
        self.callSite = callSite
        self.stackPointer = stackPointer
        self.stackKind = stackKind
        self.functionName = functionName
        self.functionOffset = functionOffset
        self.sourceLocation = sourceLocation
        self.displaySource = displaySource
        self.confidence = confidence
        self.exceptionNumber = exceptionNumber
        self.excReturn = excReturn
        self.note = note
    }
}

public struct DebugCallStack: Equatable, Sendable {
    public let frames: [DebugStackFrame]
    public let activeStack: DebugStackKind
    public let msp: UInt32?
    public let psp: UInt32?
    public let control: UInt32?
    public let xpsr: UInt32?
    public let stopReason: DebugUnwindStopReason
    public let usedMetadata: Bool
    public let speculativeCount: Int
    public let pauseSequence: UInt64

    public init(frames: [DebugStackFrame], activeStack: DebugStackKind,
                msp: UInt32?, psp: UInt32?, control: UInt32?, xpsr: UInt32?,
                stopReason: DebugUnwindStopReason, usedMetadata: Bool,
                speculativeCount: Int, pauseSequence: UInt64 = 0) {
        self.frames = frames
        self.activeStack = activeStack
        self.msp = msp
        self.psp = psp
        self.control = control
        self.xpsr = xpsr
        self.stopReason = stopReason
        self.usedMetadata = usedMetadata
        self.speculativeCount = speculativeCount
        self.pauseSequence = pauseSequence
    }
}

/// Cortex-M4 调用栈展开引擎：优先使用展开元数据/序言与硬件异常栈帧（MSP/PSP/EXC_RETURN），缺元数据时限制推测深度并单独标注候选地址。
public enum DebugCallStackUnwinder {
    public typealias WordReader = (_ address: UInt32, _ count: Int) throws -> [UInt32]

    public static func isExcReturn(_ lr: UInt32) -> Bool {
        // ARMv7-M EXC_RETURN 魔数：0xFFFF_FFE1 / E9 / ED / F1 / F9 / FD
        guard (lr & 0xFFFF_FFE0) == 0xFFFF_FFE0 else { return false }
        let low = lr & 0x0F
        return low == 0x1 || low == 0x9 || low == 0xD
    }

    public static func validateStackPointer(_ sp: UInt32) -> String? {
        if sp == 0 { return "SP 为 0x00000000" }
        if sp % 4 != 0 { return "SP 未按 4 字节对齐" }
        let inSRAM = sp >= Board.sram.lowerBound && sp <= Board.sram.upperBound
        let inCCM = sp >= Board.ccm.lowerBound && sp <= Board.ccm.upperBound
        if !inSRAM && !inCCM {
            return "SP 超出 SRAM/CCM 有效栈空间"
        }
        return nil
    }

    public static func activeStackKind(registers: [String: UInt32]) -> DebugStackKind {
        let xpsr = registers["XPSR"] ?? 0
        let vectActive = xpsr & 0x1FF
        if vectActive != 0 { return .msp }
        let control = registers["CONTROL"] ?? 0
        return (control & 0x2) != 0 ? .psp : .msp
    }

    public static func unwind(
        registers: [String: UInt32],
        trackedFrames: [DebugFrame] = [],
        functionIndex: DebugFunctionIndex,
        lines: SourceLines? = nil,
        limits: DebugUnwindLimits = .init(),
        pauseSequence: UInt64 = 0,
        readWords: WordReader
    ) -> DebugCallStack {
        let pc = (registers["PC"] ?? 0) & ~1
        let msp = registers["MSP"]
        let psp = registers["PSP"]
        let control = registers["CONTROL"]
        let xpsr = registers["XPSR"]
        let activeKind = activeStackKind(registers: registers)
        var currentSP = registers["SP"] ?? (activeKind == .psp ? (psp ?? 0) : (msp ?? 0))
        var currentLR = registers["LR"] ?? 0
        var currentPC = pc
        var currentKind = activeKind

        func formatSource(_ addr: UInt32) -> (SourceLocation?, String?) {
            guard let loc = lines?.lookup(addr) else { return (nil, nil) }
            let name = lines?.descriptor(for: loc)?.displayName ?? loc.basename
            return (loc, "\(name):\(loc.line)")
        }

        func makeFrame(index: Int, framePC: UInt32, callSite: UInt32?, sp: UInt32, kind: DebugStackKind,
                       confidence: DebugFrameConfidence, exceptionNumber: UInt32? = nil,
                       excReturn: UInt32? = nil, note: String? = nil) -> DebugStackFrame {
            let fn = functionIndex.function(containing: framePC)
            let offset = fn.map { framePC &- $0.startAddress } ?? 0
            let (loc, srcLabel) = formatSource(framePC)
            return DebugStackFrame(
                index: index,
                pc: framePC,
                callSite: callSite,
                stackPointer: sp,
                stackKind: kind,
                functionName: fn?.name,
                functionOffset: offset,
                sourceLocation: loc,
                displaySource: srcLabel,
                confidence: confidence,
                exceptionNumber: exceptionNumber,
                excReturn: excReturn,
                note: note
            )
        }

        var frames: [DebugStackFrame] = []
        var usedMetadata = false
        var speculativeCount = 0

        // Frame #0：当前 PC 现场
        let activeExc = (xpsr ?? 0) & 0x1FF
        frames.append(makeFrame(
            index: 0,
            framePC: currentPC,
            callSite: nil,
            sp: currentSP,
            kind: currentKind,
            confidence: .current,
            exceptionNumber: activeExc > 0 ? activeExc : nil,
            note: activeExc > 0 ? "当前位于异常/中断 #\(activeExc) 处理现场" : nil
        ))

        // 立即校验当前栈指针：损坏则停止展开
        if let err = validateStackPointer(currentSP) {
            return DebugCallStack(
                frames: frames, activeStack: activeKind, msp: msp, psp: psp, control: control, xpsr: xpsr,
                stopReason: .corruptedStackPointer(address: currentSP, detail: err),
                usedMetadata: false, speculativeCount: 0, pauseSequence: pauseSequence
            )
        }

        var stopReason: DebugUnwindStopReason = .reachedEntry
        var usedLRDirectly = false

        while frames.count < limits.maxFrames {
            let fn = functionIndex.function(containing: currentPC)

            // 1) 若当前 LR 为 Cortex-M EXC_RETURN，或当前在无序言的异常入口中：直接展开硬件 8 字异常栈帧（支持 IRQ on MSP 与 PendSV/任务切换 on PSP）
            if isExcReturn(currentLR),
               (fn?.prologue == nil || currentPC < (fn!.startAddress &+ UInt32(fn!.prologue!.prologueBytes)) || frames.count > 1) {
                let targetKind: DebugStackKind = (currentLR & 0x4) != 0 ? .psp : .msp
                let excSP: UInt32
                if targetKind == .psp {
                    excSP = (currentKind == .psp) ? currentSP : (psp ?? 0)
                } else {
                    excSP = (currentKind == .msp) ? currentSP : (msp ?? 0)
                }
                if let err = validateStackPointer(excSP) {
                    stopReason = .corruptedStackPointer(address: excSP, detail: "异常返回栈 \(targetKind.rawValue) 损坏：\(err)")
                    break
                }
                do {
                    let excWords = try readWords(excSP, 8)
                    guard excWords.count == 8 else {
                        stopReason = .memoryReadFailed(address: excSP, detail: "异常栈帧不足 8 字")
                        break
                    }
                    let stackedLR = excWords[5]
                    let stackedPC = excWords[6] & ~1
                    let stackedXPSR = excWords[7]
                    guard functionIndex.isExecutableCode(stackedPC) else {
                        stopReason = .corruptedStackPointer(address: excSP, detail: "异常栈帧保存的返回 PC \(hex(stackedPC)) 不在可执行代码区")
                        break
                    }
                    let isExtendedFP = (currentLR & 0x10) == 0
                    let alignPad: UInt32 = (stackedXPSR & (1 << 9)) != 0 ? 4 : 0
                    let frameBytes: UInt32 = (isExtendedFP ? 104 : 32) + alignPad
                    let restoredSP = excSP &+ frameBytes
                    let excNum = (frames.last?.exceptionNumber) ?? activeExc
                    let switchNote = targetKind == .psp
                        ? "异常返回 EXC_RETURN=\(hex(currentLR)) → 切换至任务栈 PSP"
                        : "异常返回 EXC_RETURN=\(hex(currentLR)) → 返回主栈 MSP"
                    usedMetadata = true
                    frames.append(makeFrame(
                        index: frames.count,
                        framePC: stackedPC,
                        callSite: stackedPC,
                        sp: restoredSP,
                        kind: targetKind,
                        confidence: .exceptionFrame,
                        exceptionNumber: excNum > 0 ? excNum : nil,
                        excReturn: currentLR,
                        note: switchNote
                    ))
                    currentPC = stackedPC
                    currentSP = restoredSP
                    currentKind = targetKind
                    currentLR = stackedLR
                    usedLRDirectly = false
                    continue
                } catch {
                    stopReason = .memoryReadFailed(address: excSP, detail: error.localizedDescription)
                    break
                }
            }

            // 2) 优先使用已解析的确定性函数序言展开（支持多级调用与递归）
            if let fn, let prologue = fn.prologue, currentPC >= fn.startAddress &+ UInt32(prologue.prologueBytes) {
                if let lrOff = prologue.lrOffsetFromSP {
                    let lrSlotAddr = currentSP &+ UInt32(lrOff)
                    let nextSP = currentSP &+ UInt32(prologue.frameSize)
                    if let err = validateStackPointer(lrSlotAddr) {
                        stopReason = .corruptedStackPointer(address: lrSlotAddr, detail: err)
                        break
                    }
                    if nextSP <= currentSP {
                        stopReason = .nonMonotonicStack(current: currentSP, next: nextSP)
                        break
                    }
                    do {
                        let savedLR = try readWords(lrSlotAddr, 1)[0]
                        usedMetadata = true
                        if isExcReturn(savedLR) {
                            // 异常处理函数本身压栈了 EXC_RETURN：弹出本函数帧后再走异常栈帧展开
                            currentSP = nextSP
                            currentLR = savedLR
                            // 直接展开异常栈帧
                            let targetKind: DebugStackKind = (savedLR & 0x4) != 0 ? .psp : .msp
                            let excSP = targetKind == .psp ? (psp ?? 0) : nextSP
                            if let err = validateStackPointer(excSP) {
                                stopReason = .corruptedStackPointer(address: excSP, detail: "异常返回栈 \(targetKind.rawValue) 损坏：\(err)")
                                break
                            }
                            let excWords = try readWords(excSP, 8)
                            guard excWords.count == 8 else {
                                stopReason = .memoryReadFailed(address: excSP, detail: "异常栈帧不足 8 字")
                                break
                            }
                            let stackedLR = excWords[5]
                            let stackedPC = excWords[6] & ~1
                            let stackedXPSR = excWords[7]
                            guard functionIndex.isExecutableCode(stackedPC) else {
                                stopReason = .corruptedStackPointer(address: excSP, detail: "异常栈帧返回 PC \(hex(stackedPC)) 无效")
                                break
                            }
                            let isExtendedFP = (savedLR & 0x10) == 0
                            let alignPad: UInt32 = (stackedXPSR & (1 << 9)) != 0 ? 4 : 0
                            let restoredSP = excSP &+ (isExtendedFP ? 104 : 32) &+ alignPad
                            let switchNote = targetKind == .psp
                                ? "经 \(fn.name) 异常返回 \(hex(savedLR)) → 恢复任务栈 PSP"
                                : "经 \(fn.name) 异常返回 \(hex(savedLR)) → 恢复主栈 MSP"
                            frames.append(makeFrame(
                                index: frames.count,
                                framePC: stackedPC,
                                callSite: stackedPC,
                                sp: restoredSP,
                                kind: targetKind,
                                confidence: .exceptionFrame,
                                exceptionNumber: activeExc > 0 ? activeExc : nil,
                                excReturn: savedLR,
                                note: switchNote
                            ))
                            currentPC = stackedPC
                            currentSP = restoredSP
                            currentKind = targetKind
                            currentLR = stackedLR
                            usedLRDirectly = false
                            continue
                        }

                        // 若 savedLR == 0 或 0xFFFF_FFFF，说明已到入口 reset() 栈底
                        if savedLR == 0 || savedLR == 0xFFFF_FFFF {
                            stopReason = .reachedEntry
                            break
                        }

                        guard functionIndex.isValidReturnSite(savedLR) else {
                            // 入口 reset() 可能压栈了初始 LR（复位态为 0xFFFF_FFFF）或非调用点，安全停止
                            stopReason = .reachedEntry
                            break
                        }
                        let returnPC = savedLR & ~1
                        let callSite = returnPC >= 4 ? (returnPC &- 4) : returnPC
                        frames.append(makeFrame(
                            index: frames.count,
                            framePC: callSite,
                            callSite: callSite,
                            sp: nextSP,
                            kind: currentKind,
                            confidence: .verified,
                            note: "由 \(fn.name) 栈帧序言恢复（帧大小 \(prologue.frameSize) B）"
                        ))
                        currentPC = callSite
                        currentSP = nextSP
                        currentLR = 0
                        usedLRDirectly = false
                        continue
                    } catch {
                        stopReason = .memoryReadFailed(address: lrSlotAddr, detail: error.localizedDescription)
                        break
                    }
                }
            }

            // 3) 若处于叶子函数或尚未压栈（第 0 帧）且 LR 指向合法调用点，使用 LR 恢复上一帧
            if !usedLRDirectly && currentLR != 0 && currentLR != 0xFFFF_FFFF && !isExcReturn(currentLR) {
                if functionIndex.isValidReturnSite(currentLR) {
                    usedLRDirectly = true
                    usedMetadata = true
                    let returnPC = currentLR & ~1
                    let callSite = returnPC >= 4 ? (returnPC &- 4) : returnPC
                    let nextSP = currentSP &+ UInt32(fn?.prologue?.frameSize ?? 0)
                    frames.append(makeFrame(
                        index: frames.count,
                        framePC: callSite,
                        callSite: callSite,
                        sp: nextSP,
                        kind: currentKind,
                        confidence: .verified,
                        note: "由当前 LR 寄存器恢复"
                    ))
                    currentPC = callSite
                    currentSP = nextSP
                    currentLR = 0
                    continue
                }
            }

            // 4) 若存在调试器单步跟踪的已验证帧，补全剩余调用链
            if !trackedFrames.isEmpty {
                let remaining = trackedFrames.reversed().filter { tf in
                    !frames.contains(where: { $0.pc == tf.call && $0.stackPointer == tf.stackPointer })
                }
                if !remaining.isEmpty {
                    usedMetadata = true
                    for tf in remaining {
                        if frames.count >= limits.maxFrames {
                            stopReason = .frameLimitReached(limit: limits.maxFrames)
                            break
                        }
                        frames.append(makeFrame(
                            index: frames.count,
                            framePC: tf.call,
                            callSite: tf.call,
                            sp: tf.stackPointer,
                            kind: currentKind,
                            confidence: tf.kind == .interrupt ? .exceptionFrame : .verified,
                            exceptionNumber: tf.kind == .interrupt ? tf.exceptionNumber : nil,
                            note: "由调试器单步调用跟踪恢复"
                        ))
                    }
                    break
                }
            }

            // 5) 缺少展开元数据时的受限推测栈扫描：严格过滤非代码/数据区，单独标注为 `.candidate`
            if fn?.prologue == nil {
                let maxWords = min(limits.maxStackScanBytes / 4, 128)
                let upperLimit = Board.sram.contains(currentSP) ? Board.sram.upperBound : Board.ccm.upperBound
                let availWords = Int(min(UInt32(maxWords * 4), upperLimit &- currentSP)) / 4
                if availWords <= 0 {
                    stopReason = .reachedEntry
                    break
                }
                do {
                    let words = try readWords(currentSP, availWords)
                    var hitLimit = false
                    for (idx, word) in words.enumerated() {
                        guard frames.count < limits.maxFrames else {
                            stopReason = .frameLimitReached(limit: limits.maxFrames)
                            hitLimit = true
                            break
                        }
                        guard speculativeCount < limits.maxSpeculativeDepth else {
                            stopReason = .speculativeLimitReached(limit: limits.maxSpeculativeDepth)
                            hitLimit = true
                            break
                        }
                        if functionIndex.isValidReturnSite(word) {
                            let retPC = word & ~1
                            let callSite = retPC >= 4 ? (retPC &- 4) : retPC
                            let candidateSP = currentSP &+ UInt32((idx + 1) * 4)
                            speculativeCount += 1
                            frames.append(makeFrame(
                                index: frames.count,
                                framePC: callSite,
                                callSite: callSite,
                                sp: candidateSP,
                                kind: currentKind,
                                confidence: .candidate,
                                note: "缺展开元数据 · 栈偏移 +\(idx * 4) B 候选返回地址"
                            ))
                        }
                    }
                    if !hitLimit && speculativeCount >= limits.maxSpeculativeDepth {
                        stopReason = .speculativeLimitReached(limit: limits.maxSpeculativeDepth)
                    }
                } catch {
                    stopReason = .memoryReadFailed(address: currentSP, detail: error.localizedDescription)
                }
                break
            }

            break
        }

        if frames.count >= limits.maxFrames && stopReason == .reachedEntry {
            stopReason = .frameLimitReached(limit: limits.maxFrames)
        }

        return DebugCallStack(
            frames: frames,
            activeStack: activeKind,
            msp: msp,
            psp: psp,
            control: control,
            xpsr: xpsr,
            stopReason: stopReason,
            usedMetadata: usedMetadata,
            speculativeCount: speculativeCount,
            pauseSequence: pauseSequence
        )
    }
}

/// 单条带双向源码定位的反汇编行。
public struct DebugDisassemblyRow: Equatable, Identifiable, Sendable {
    public let instruction: DebugInstruction
    public let width: Int
    public let isCurrentPC: Bool
    public let isVerifiedBoundary: Bool
    public let functionName: String?
    public let sourceLocation: SourceLocation?
    public let sourceLabel: String?

    public var id: UInt32 { instruction.address }

    public init(instruction: DebugInstruction, isCurrentPC: Bool, isVerifiedBoundary: Bool,
                functionName: String?, sourceLocation: SourceLocation?, sourceLabel: String?) {
        self.instruction = instruction
        self.width = instruction.width
        self.isCurrentPC = isCurrentPC
        self.isVerifiedBoundary = isVerifiedBoundary
        self.functionName = functionName
        self.sourceLocation = sourceLocation
        self.sourceLabel = sourceLabel
    }
}

/// 从已验证指令边界构建的反汇编窗口，支持混合 16/32 位指令、无源码区域以及「源行 ↔ 反汇编 ↔ 当前 PC」双向定位。
public struct DebugDisassemblyWindow: Equatable, Sendable {
    public let anchorAddress: UInt32
    public let pc: UInt32
    public let rows: [DebugDisassemblyRow]
    public let hasSourceCoverage: Bool
    public let boundaryNote: String

    public init(anchorAddress: UInt32, pc: UInt32, rows: [DebugDisassemblyRow],
                hasSourceCoverage: Bool, boundaryNote: String) {
        self.anchorAddress = anchorAddress
        self.pc = pc
        self.rows = rows
        self.hasSourceCoverage = hasSourceCoverage
        self.boundaryNote = boundaryNote
    }

    public var currentRow: DebugDisassemblyRow? {
        rows.first { $0.isCurrentPC }
    }

    /// 源行 → 反汇编地址列表定位。
    public func rows(forFileID fileID: String, line: Int) -> [DebugDisassemblyRow] {
        rows.filter { $0.sourceLocation?.fileID == fileID && $0.sourceLocation?.line == line }
    }

    /// 反汇编地址 → 源码位置定位。
    public func sourceLocation(forAddress address: UInt32) -> SourceLocation? {
        rows.first { $0.instruction.address == address }?.sourceLocation
    }

    /// 从已验证的指令边界（函数入口 / DWARF 行表起点 / 当前 PC）向前与向后构建无截断的反汇编窗口。
    public static func build(
        pc rawPC: UInt32,
        functionIndex: DebugFunctionIndex,
        lines: SourceLines? = nil,
        maxInstructions: Int = 24,
        beforeCount: Int = 6,
        readBytes: (_ address: UInt32, _ count: Int) throws -> Data
    ) -> DebugDisassemblyWindow {
        let pc = rawPC & ~1
        guard DebugAddress.code(pc) else {
            return DebugDisassemblyWindow(anchorAddress: pc, pc: pc, rows: [],
                                          hasSourceCoverage: false,
                                          boundaryNote: "PC \(hex(pc)) 不在可执行代码区")
        }

        // 选择距离 PC 最近的已验证指令边界：优先函数入口，其次 DWARF 行表覆盖起点，无元数据时以 PC 自身为起点
        let fn = functionIndex.function(containing: pc)
        var anchor = pc
        var note = "已从当前 PC 边界 \(hex(pc)) 开始解码（无符号/源码区域）"
        if let fn, pc >= fn.startAddress, pc &- fn.startAddress <= 256 {
            anchor = fn.startAddress
            note = "已从函数入口边界 \(fn.name) (\(hex(anchor))) 对齐解码"
        } else if let lines, let range = lines.addressRanges.first(where: { pc >= $0.start && pc < $0.end }),
                  pc &- range.start <= 256 {
            anchor = range.start
            note = "已从 DWARF 行表边界 \(hex(anchor)) 对齐解码"
        }

        let codeUpper = functionIndex.codeRanges.first(where: { $0.contains(pc) })?.end
            ?? (Board.flash.contains(pc) ? Board.flash.upperBound : Board.sram.upperBound)
        let bytesBefore = Int(pc &- anchor)
        let desiredTotal = min(max(64, bytesBefore + maxInstructions * 4), Int(codeUpper &- anchor), 384)
        let alignedTotal = max(4, desiredTotal)

        var decoded: [DebugInstruction] = []
        var verified = true
        if let raw = try? readBytes(anchor, alignedTotal) {
            decoded = DebugInstruction.decode(raw, at: anchor)
            // 验证当前 PC 严格落在解码后的指令边界上；若因数据池/非标准边界未命中 PC，立即回退至以 PC 自身为起点
            if !decoded.contains(where: { $0.address == pc }) {
                verified = false
                anchor = pc
                note = "前序边界未对齐当前 PC，已回退从 PC \(hex(pc)) 边界解码"
                let fallbackCount = min(maxInstructions * 4, Int(codeUpper &- pc), 128)
                if fallbackCount >= 2, let rawPCBytes = try? readBytes(pc, fallbackCount) {
                    decoded = DebugInstruction.decode(rawPCBytes, at: pc)
                    verified = decoded.first?.address == pc
                } else {
                    decoded = []
                }
            }
        }

        // 围绕当前 PC 截取 [pcIdx - beforeCount ..< pcIdx + remaining]
        let sliced: [DebugInstruction]
        if let pcIdx = decoded.firstIndex(where: { $0.address == pc }) {
            let lo = max(0, pcIdx - beforeCount)
            let hi = min(decoded.count, lo + maxInstructions)
            sliced = Array(decoded[lo..<hi])
        } else {
            sliced = Array(decoded.prefix(maxInstructions))
        }

        let rows: [DebugDisassemblyRow] = sliced.map { inst in
            let loc = lines?.lookup(inst.address)
            let label = loc.map { (lines?.descriptor(for: $0)?.displayName ?? $0.basename) + ":\($0.line)" }
            let instFn = functionIndex.function(containing: inst.address)?.name
            return DebugDisassemblyRow(
                instruction: inst,
                isCurrentPC: inst.address == pc,
                isVerifiedBoundary: verified,
                functionName: instFn,
                sourceLocation: loc,
                sourceLabel: label
            )
        }
        let hasSource = rows.contains { $0.sourceLocation != nil }
        return DebugDisassemblyWindow(
            anchorAddress: sliced.first?.address ?? anchor,
            pc: pc,
            rows: rows,
            hasSourceCoverage: hasSource,
            boundaryNote: note
        )
    }
}

public extension LabSession {
    /// 读取并展开当前暂停点的 Cortex-M4 调用栈（优先使用展开元数据、MSP/PSP/LR 与异常栈帧）。
    func unwindCallStack(
        registers: [String: UInt32],
        functionIndex: DebugFunctionIndex,
        lines: SourceLines? = nil,
        limits: DebugUnwindLimits = .init()
    ) throws -> DebugCallStack {
        guard !running else { throw LabFailure("请先暂停固件。") }
        return DebugCallStackUnwinder.unwind(
            registers: registers,
            trackedFrames: debugFrames,
            functionIndex: functionIndex,
            lines: lines,
            limits: limits,
            pauseSequence: pauseSequence
        ) { addr, count in
            guard count > 0, count <= 128, addr % 4 == 0 else {
                throw LabFailure("栈读取地址 \(hex(addr)) 或长度 \(count) 无效。")
            }
            return try self.readWords((0..<count).map { addr &+ UInt32($0 * 4) })
        }
    }

    /// 从已验证指令边界构建反汇编窗口（含双向源码映射与混合宽度 Thumb-2 解码）。
    func disassembleVerifiedWindow(
        pc: UInt32,
        functionIndex: DebugFunctionIndex,
        lines: SourceLines? = nil,
        maxInstructions: Int = 24
    ) throws -> DebugDisassemblyWindow {
        guard !running else { throw LabFailure("请先暂停固件。") }
        return DebugDisassemblyWindow.build(
            pc: pc,
            functionIndex: functionIndex,
            lines: lines,
            maxInstructions: maxInstructions
        ) { addr, count in
            try self.debugReadSafeBytes(addr, count: count)
        }
    }
}
