import Foundation

/// Cortex-M3/M4 内核 SCB 故障状态与故障地址寄存器快照（只读采集，不清除故障位）。
public struct HardFaultSCBRegisters: Equatable, Codable, Sendable {
    public static let icsrAddress: UInt32  = 0xE000_ED04
    public static let shcsrAddress: UInt32 = 0xE000_ED24
    public static let cfsrAddress: UInt32  = 0xE000_ED28
    public static let hfsrAddress: UInt32  = 0xE000_ED2C
    public static let dfsrAddress: UInt32  = 0xE000_ED30
    public static let mmfarAddress: UInt32 = 0xE000_ED34
    public static let bfarAddress: UInt32  = 0xE000_ED38
    public static let afsrAddress: UInt32  = 0xE000_ED3C

    public static let allAddresses: [UInt32] = [
        icsrAddress, shcsrAddress, cfsrAddress, hfsrAddress,
        dfsrAddress, mmfarAddress, bfarAddress, afsrAddress
    ]

    public let icsr: UInt32
    public let shcsr: UInt32
    public let cfsr: UInt32
    public let hfsr: UInt32
    public let dfsr: UInt32?
    public let mmfar: UInt32
    public let bfar: UInt32
    public let afsr: UInt32?

    public init(icsr: UInt32 = 0, shcsr: UInt32 = 0, cfsr: UInt32 = 0, hfsr: UInt32 = 0,
                dfsr: UInt32? = nil, mmfar: UInt32 = 0, bfar: UInt32 = 0, afsr: UInt32? = nil) {
        self.icsr = icsr
        self.shcsr = shcsr
        self.cfsr = cfsr
        self.hfsr = hfsr
        self.dfsr = dfsr
        self.mmfar = mmfar
        self.bfar = bfar
        self.afsr = afsr
    }

    // MARK: - CFSR 拆分子寄存器
    public var mmfsr: UInt8 { UInt8(cfsr & 0xFF) }
    public var bfsr: UInt8  { UInt8((cfsr >> 8) & 0xFF) }
    public var ufsr: UInt16 { UInt16((cfsr >> 16) & 0xFFFF) }

    // MARK: - MMFSR 位 (CFSR[7:0])
    public var iaccviol: Bool  { (mmfsr & 0x01) != 0 }
    public var daccviol: Bool  { (mmfsr & 0x02) != 0 }
    public var munstkerr: Bool { (mmfsr & 0x08) != 0 }
    public var mstkerr: Bool   { (mmfsr & 0x10) != 0 }
    public var mlsperr: Bool   { (mmfsr & 0x20) != 0 }
    public var mmarvalid: Bool { (mmfsr & 0x80) != 0 }

    // MARK: - BFSR 位 (CFSR[15:8])
    public var ibuserr: Bool     { (bfsr & 0x01) != 0 }
    public var preciserr: Bool   { (bfsr & 0x02) != 0 }
    public var impreciserr: Bool { (bfsr & 0x04) != 0 }
    public var unstkerr: Bool    { (bfsr & 0x08) != 0 }
    public var stkerr: Bool      { (bfsr & 0x10) != 0 }
    public var lsperr: Bool      { (bfsr & 0x20) != 0 }
    public var bfarvalid: Bool   { (bfsr & 0x80) != 0 }

    // MARK: - UFSR 位 (CFSR[31:16])
    public var undefinstr: Bool { (ufsr & 0x0001) != 0 }
    public var invstate: Bool   { (ufsr & 0x0002) != 0 }
    public var invpc: Bool      { (ufsr & 0x0004) != 0 }
    public var nocp: Bool       { (ufsr & 0x0008) != 0 }
    public var unaligned: Bool  { (ufsr & 0x0100) != 0 }
    public var divbyzero: Bool  { (ufsr & 0x0200) != 0 }

    // MARK: - HFSR 位
    public var vecttbl: Bool  { (hfsr & (1 << 1)) != 0 }
    public var forced: Bool   { (hfsr & (1 << 30)) != 0 }
    public var debugevt: Bool { (hfsr & (1 << 31)) != 0 }

    // MARK: - SHCSR 与 ICSR 辅助属性
    public var activeExceptionNumber: UInt32 { icsr & 0x1FF }
    public var memFaultEnabled: Bool   { (shcsr & (1 << 16)) != 0 }
    public var busFaultEnabled: Bool   { (shcsr & (1 << 17)) != 0 }
    public var usageFaultEnabled: Bool { (shcsr & (1 << 18)) != 0 }

    public var hasMemManageFault: Bool { (mmfsr & 0x3B) != 0 }
    public var hasBusFault: Bool       { (bfsr & 0x3F) != 0 }
    public var hasUsageFault: Bool     { (ufsr & 0x030F) != 0 }
    public var hasAnyHardwareFaultBit: Bool {
        hasMemManageFault || hasBusFault || hasUsageFault || vecttbl || forced || debugevt
    }
    public var isInFaultException: Bool {
        (3...6).contains(activeExceptionNumber)
    }

    /// 列出所有当前置位的故障状态位（含子寄存器分组与中文含义）。
    public var activeFlags: [HardFaultFlagItem] {
        var list: [HardFaultFlagItem] = []
        // MMFSR
        if iaccviol  { list.append(.init(register: "MMFSR", name: "IACCVIOL",  bit: 0,  meaning: "取指访问违规（试图从不可执行区域取指）")) }
        if daccviol  { list.append(.init(register: "MMFSR", name: "DACCVIOL",  bit: 1,  meaning: "数据访问违规（MPU 或存储器保护拒绝）")) }
        if munstkerr { list.append(.init(register: "MMFSR", name: "MUNSTKERR", bit: 3,  meaning: "异常返回出栈阶段触发 MemManage 错误")) }
        if mstkerr   { list.append(.init(register: "MMFSR", name: "MSTKERR",   bit: 4,  meaning: "异常进入压栈阶段触发 MemManage 错误（常见于栈溢出/SP 越界）")) }
        if mlsperr   { list.append(.init(register: "MMFSR", name: "MLSPERR",   bit: 5,  meaning: "浮点上下文惰性保存阶段触发 MemManage 错误")) }
        if mmarvalid { list.append(.init(register: "MMFSR", name: "MMARVALID", bit: 7,  meaning: "MMFAR 保存有有效的存储器管理故障地址")) }
        // BFSR
        if ibuserr     { list.append(.init(register: "BFSR", name: "IBUSERR",     bit: 8,  meaning: "取指总线错误")) }
        if preciserr   { list.append(.init(register: "BFSR", name: "PRECISERR",   bit: 9,  meaning: "精确数据总线错误（异常栈帧 PC 指向故障指令）")) }
        if impreciserr { list.append(.init(register: "BFSR", name: "IMPRECISERR", bit: 10, meaning: "非精确数据总线错误（写缓冲延迟上报，BFAR 无效且 PC 可能已前进）")) }
        if unstkerr    { list.append(.init(register: "BFSR", name: "UNSTKERR",    bit: 11, meaning: "异常返回出栈阶段触发总线错误")) }
        if stkerr      { list.append(.init(register: "BFSR", name: "STKERR",      bit: 12, meaning: "异常进入压栈阶段触发总线错误（SP 指向非法区域导致硬件压栈失败）")) }
        if lsperr      { list.append(.init(register: "BFSR", name: "LSPERR",      bit: 13, meaning: "浮点上下文惰性保存阶段触发总线错误")) }
        if bfarvalid   { list.append(.init(register: "BFSR", name: "BFARVALID",   bit: 15, meaning: "BFAR 保存有有效的总线故障地址")) }
        // UFSR
        if undefinstr { list.append(.init(register: "UFSR", name: "UNDEFINSTR", bit: 16, meaning: "执行了未定义指令（如 UDF 或非法指令编码）")) }
        if invstate   { list.append(.init(register: "UFSR", name: "INVSTATE",   bit: 17, meaning: "非法执行状态（如尝试以 Thumb 位为 0 的地址执行代码）")) }
        if invpc      { list.append(.init(register: "UFSR", name: "INVPC",      bit: 18, meaning: "非法 PC 加载或非法 EXC_RETURN 返回值")) }
        if nocp       { list.append(.init(register: "UFSR", name: "NOCP",       bit: 19, meaning: "访问了未使能或不存在的协处理器（常见于未开启 FPU CP10/CP11）")) }
        if unaligned  { list.append(.init(register: "UFSR", name: "UNALIGNED",  bit: 24, meaning: "触发了未对齐内存访问陷阱")) }
        if divbyzero  { list.append(.init(register: "UFSR", name: "DIVBYZERO",  bit: 25, meaning: "触发了整数除以零陷阱")) }
        // HFSR
        if vecttbl  { list.append(.init(register: "HFSR", name: "VECTTBL",  bit: 1,  meaning: "异常处理读取向量表时发生总线错误")) }
        if forced   { list.append(.init(register: "HFSR", name: "FORCED",   bit: 30, meaning: "强制升级 HardFault（由可配置故障未使能或优先级受限升级而来）")) }
        if debugevt { list.append(.init(register: "HFSR", name: "DEBUGEVT", bit: 31, meaning: "调试事件升级为 HardFault")) }
        return list
    }
}

public struct HardFaultFlagItem: Equatable, Identifiable, Codable, Sendable {
    public let register: String
    public let name: String
    public let bit: Int
    public let meaning: String

    public var id: String { "\(register).\(name)" }

    public init(register: String, name: String, bit: Int, meaning: String) {
        self.register = register
        self.name = name
        self.bit = bit
        self.meaning = meaning
    }
}

public enum HardFaultOriginKind: String, Equatable, Codable, Sendable {
    case memManage = "MemManage"
    case busFault = "BusFault"
    case usageFault = "UsageFault"
    case vectorTable = "向量表读取"
    case debugEvent = "调试事件"
    case unknown = "未定位故障源"
}

/// 严格区分「原始故障」与「升级后的 HardFault 异常」以及「平台未产生该异常」。
public enum HardFaultEscalation: Equatable, Codable, Sendable {
    case directHardFault(reason: String)
    case escalatedFrom(origins: [HardFaultOriginKind], reason: String)
    case directConfigurableFault(origin: HardFaultOriginKind, reason: String)
    case unobservedOrPlatformUnsupported(reason: String)

    public var summary: String {
        switch self {
        case .directHardFault(let reason):
            return "直接 HardFault：\(reason)"
        case .escalatedFrom(let origins, let reason):
            let names = origins.map(\.rawValue).joined(separator: " + ")
            return "由 \(names) 升级为 HardFault：\(reason)"
        case .directConfigurableFault(let origin, let reason):
            return "原始 \(origin.rawValue)（未升级）：\(reason)"
        case .unobservedOrPlatformUnsupported(let reason):
            return "未观测到硬件故障状态 / 平台未产生该异常：\(reason)"
        }
    }

    public var isEscalated: Bool {
        if case .escalatedFrom = self { return true }
        return false
    }
}

public enum HardFaultFrameLayout: String, Equatable, Codable, Sendable {
    case basic32 = "基本栈帧（8 字 / 32 B）"
    case extendedFPU104 = "扩展浮点栈帧（26 字 / 104 B）"
    case unknown = "未知帧布局"

    public var baseByteSize: Int {
        switch self {
        case .basic32: return 32
        case .extendedFPU104: return 104
        case .unknown: return 32
        }
    }
}

/// 故障地址状态：地址无效或平台不产生该异常时严禁报告确定的故障地址。
public enum HardFaultAddressStatus: Equatable, Codable, Sendable {
    case valid(UInt32)
    case invalid(reason: String)
    case unsupportedByPlatform(reason: String)

    public var confirmedAddress: UInt32? {
        if case .valid(let addr) = self { return addr }
        return nil
    }

    public var displayText: String {
        switch self {
        case .valid(let addr):
            return "\(hex(addr))（有效标志已置位）"
        case .invalid(let reason):
            return "无确定故障地址（\(reason)）"
        case .unsupportedByPlatform(let reason):
            return "无确定故障地址（\(reason)）"
        }
    }
}

public enum HardFaultFrameValidity: Equatable, Codable, Sendable {
    case valid
    case corrupted(reason: String)
    case unavailable(reason: String)

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var summary: String {
        switch self {
        case .valid:
            return "异常栈帧有效"
        case .corrupted(let reason):
            return "异常栈帧已损坏：\(reason)"
        case .unavailable(let reason):
            return "异常栈帧不可用：\(reason)"
        }
    }
}

/// Cortex-M 异常入口由硬件压栈的 8 字核心上下文。
public struct HardFaultStackedFrame: Equatable, Codable, Sendable {
    public let r0: UInt32
    public let r1: UInt32
    public let r2: UInt32
    public let r3: UInt32
    public let r12: UInt32
    public let lr: UInt32
    public let pc: UInt32
    public let xpsr: UInt32
    public let frameAddress: UInt32
    public let stackKind: String
    public let layout: HardFaultFrameLayout
    public let hasAlignmentPadding: Bool

    public var totalFrameBytes: Int {
        layout.baseByteSize + (hasAlignmentPadding ? 4 : 0)
    }

    public var thumbStateBit: Bool { (xpsr & (1 << 24)) != 0 }

    public init(r0: UInt32, r1: UInt32, r2: UInt32, r3: UInt32, r12: UInt32,
                lr: UInt32, pc: UInt32, xpsr: UInt32, frameAddress: UInt32,
                stackKind: DebugStackKind, layout: HardFaultFrameLayout) {
        self.r0 = r0
        self.r1 = r1
        self.r2 = r2
        self.r3 = r3
        self.r12 = r12
        self.lr = lr
        self.pc = pc
        self.xpsr = xpsr
        self.frameAddress = frameAddress
        self.stackKind = stackKind.rawValue
        self.layout = layout
        self.hasAlignmentPadding = (xpsr & (1 << 9)) != 0
    }
}

public struct HardFaultSourceMapping: Equatable, Codable, Sendable {
    public let label: String
    public let address: UInt32
    public let functionName: String?
    public let functionOffset: UInt32
    public let sourceFile: String?
    public let sourceLine: Int?
    public let instruction: String?

    public var displayLocation: String {
        var parts: [String] = [hex(address)]
        if let fn = functionName {
            parts.append(functionOffset > 0 ? "\(fn)+0x\(String(functionOffset, radix: 16))" : fn)
        }
        if let file = sourceFile, let line = sourceLine {
            parts.append("\(file):\(line)")
        }
        return parts.joined(separator: " · ")
    }

    public init(label: String, address: UInt32, functionName: String?, functionOffset: UInt32,
                sourceFile: String?, sourceLine: Int?, instruction: String? = nil) {
        self.label = label
        self.address = address
        self.functionName = functionName
        self.functionOffset = functionOffset
        self.sourceFile = sourceFile
        self.sourceLine = sourceLine
        self.instruction = instruction
    }
}

public struct HardFaultEvidenceReason: Equatable, Identifiable, Codable, Sendable {
    public let id: String
    public let title: String
    public let evidence: String
    public let checkAction: String

    public init(id: String, title: String, evidence: String, checkAction: String) {
        self.id = id
        self.title = title
        self.evidence = evidence
        self.checkAction = checkAction
    }
}

/// 固件故障处理函数（如 debug-hardfault-demo.c 中的 HardFault_Handler）在 SRAM 中保存的 22 字结构化现场记录。
public struct HardFaultFirmwareRecord: Equatable, Codable, Sendable {
    public static let magicValue: UInt32 = 0x4846_5243 // "HFRC"
    public static let wordCount: Int = 22

    public let magic: UInt32
    public let scenario: UInt32
    public let excReturn: UInt32
    public let faultSP: UInt32
    public let mspAtEntry: UInt32
    public let pspAtEntry: UInt32
    public let scb: HardFaultSCBRegisters
    public let frameValid: Bool
    public let stackedR0: UInt32
    public let stackedR1: UInt32
    public let stackedR2: UInt32
    public let stackedR3: UInt32
    public let stackedR12: UInt32
    public let stackedLR: UInt32
    public let stackedPC: UInt32
    public let stackedXPSR: UInt32
    public let handlerHits: UInt32

    public static func parse(words: [UInt32]) throws -> HardFaultFirmwareRecord {
        guard words.count >= wordCount else {
            throw LabFailure("固件 HardFault 记录长度不足（需要 \(wordCount) 字，实得 \(words.count) 字）。")
        }
        guard words[0] == magicValue else {
            throw LabFailure("固件 HardFault 记录魔数无效（实得 \(hex(words[0]))，预期 \(hex(magicValue))）。")
        }
        let scb = HardFaultSCBRegisters(
            icsr: words[11],
            shcsr: words[10],
            cfsr: words[6],
            hfsr: words[7],
            dfsr: nil,
            mmfar: words[8],
            bfar: words[9],
            afsr: nil
        )
        return HardFaultFirmwareRecord(
            magic: words[0],
            scenario: words[1],
            excReturn: words[2],
            faultSP: words[3],
            mspAtEntry: words[4],
            pspAtEntry: words[5],
            scb: scb,
            frameValid: words[12] != 0,
            stackedR0: words[13],
            stackedR1: words[14],
            stackedR2: words[15],
            stackedR3: words[16],
            stackedR12: words[17],
            stackedLR: words[18],
            stackedPC: words[19],
            stackedXPSR: words[20],
            handlerHits: words[21]
        )
    }
}

public struct HardFaultCrossCheck: Equatable, Codable, Sendable {
    public let matchesCFSR: Bool
    public let matchesHFSR: Bool
    public let matchesStackPointer: Bool
    public let matchesStackedPC: Bool
    public let matchesFrameValidity: Bool
    public let discrepancies: [String]

    public var isConsistent: Bool {
        matchesCFSR && matchesHFSR && matchesStackPointer && matchesStackedPC && matchesFrameValidity && discrepancies.isEmpty
    }
}

/// 完整的 HardFault / 故障异常现场分析报告。
public struct HardFaultReport: Equatable, Codable, Sendable {
    public let pauseSequence: UInt64
    public let scb: HardFaultSCBRegisters
    public let excReturn: UInt32?
    public let selectedStack: String
    public let frameLayout: HardFaultFrameLayout
    public let frameAddress: UInt32
    public let frameValidity: HardFaultFrameValidity
    public let stackedFrame: HardFaultStackedFrame?
    public let escalation: HardFaultEscalation
    public let activeFlags: [HardFaultFlagItem]
    public let bfarStatus: HardFaultAddressStatus
    public let mmfarStatus: HardFaultAddressStatus
    /// 仅当 BFARVALID 或 MMARVALID 置位且平台产生有效地址时才非 nil，否则严禁报告确定故障地址。
    public let confirmedFaultAddress: UInt32?
    public let faultPCMapping: HardFaultSourceMapping?
    public let callerLRMapping: HardFaultSourceMapping?
    public let reasons: [HardFaultEvidenceReason]
    public let firmwareRecord: HardFaultFirmwareRecord?
    public let crossCheck: HardFaultCrossCheck?

    public var isFaultDetected: Bool {
        scb.hasAnyHardwareFaultBit || scb.isInFaultException || firmwareRecord != nil
    }

    public func exportMarkdown() -> String {
        var lines: [String] = []
        lines.append("# HardFault 现场分析报告（暂停 #\(pauseSequence)）")
        lines.append("")
        lines.append("- **异常分类**：\(escalation.summary)")
        lines.append("- **选用栈与帧布局**：\(selectedStack) · \(frameLayout.rawValue) · SP=\(hex(frameAddress))")
        if let exc = excReturn {
            lines.append("- **EXC_RETURN**：\(hex(exc))")
        }
        lines.append("- **栈帧状态**：\(frameValidity.summary)")
        lines.append("- **SCB 寄存器**：CFSR=\(hex(scb.cfsr)) · HFSR=\(hex(scb.hfsr)) · SHCSR=\(hex(scb.shcsr)) · ICSR=\(hex(scb.icsr))")
        lines.append("- **BFAR**：\(bfarStatus.displayText)")
        lines.append("- **MMFAR**：\(mmfarStatus.displayText)")
        lines.append("- **确定故障地址**：\(confirmedFaultAddress.map(hex) ?? "无（地址无效或平台未产生该异常）")")
        if let pcMap = faultPCMapping {
            lines.append("- **故障 PC 映射**：\(pcMap.displayLocation)" + (pcMap.instruction.map { " · `\($0)`" } ?? ""))
        }
        if let lrMap = callerLRMapping {
            lines.append("- **返回 LR 映射**：\(lrMap.displayLocation)")
        }
        if !activeFlags.isEmpty {
            lines.append("")
            lines.append("## 置位故障标志")
            for flag in activeFlags {
                lines.append("- `\(flag.register).\(flag.name)` (bit \(flag.bit))：\(flag.meaning)")
            }
        }
        if !reasons.isEmpty {
            lines.append("")
            lines.append("## 按证据列出的可检查原因")
            for (idx, r) in reasons.enumerated() {
                lines.append("\(idx + 1). **\(r.title)**")
                lines.append("   - 证据：\(r.evidence)")
                lines.append("   - 核查动作：\(r.checkAction)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func exportJSON() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }
}

/// Cortex-M3/M4 HardFault 现场分析器：区分原始故障与升级异常、判断栈与帧布局、校验地址有效性、按证据列原因并交叉核对固件记录。
public enum HardFaultAnalyzer {
    public typealias WordReader = (_ address: UInt32, _ count: Int) throws -> [UInt32]

    /// 校验异常栈帧区间是否完整落在有效 SRAM 或 CCM 范围内且 4 字节对齐。
    public static func validateFrameSpan(_ sp: UInt32, byteLength: Int) -> String? {
        if sp == 0 { return "异常栈指针为 0x00000000" }
        if sp % 4 != 0 { return "异常栈指针 \(hex(sp)) 未按 4 字节对齐" }
        let span = UInt64(byteLength)
        let start = UInt64(sp)
        let inSRAM = start >= UInt64(Board.sram.lowerBound) && start + span <= UInt64(Board.sram.upperBound)
        let inCCM  = start >= UInt64(Board.ccm.lowerBound)  && start + span <= UInt64(Board.ccm.upperBound)
        if !inSRAM && !inCCM {
            return "异常栈帧区间 [\(hex(sp)), +\(byteLength)B) 超出 SRAM/CCM 有效范围"
        }
        return nil
    }

    /// 根据 EXC_RETURN 判断硬件压栈使用的栈（MSP/PSP）与帧布局（基本 32 B / 扩展浮点 104 B）。
    public static func decodeExcReturn(_ excReturn: UInt32?) -> (stack: DebugStackKind, layout: HardFaultFrameLayout) {
        guard let excReturn, DebugCallStackUnwinder.isExcReturn(excReturn) else {
            return (.msp, .basic32)
        }
        let stack: DebugStackKind = (excReturn & 0x04) != 0 ? .psp : .msp
        let layout: HardFaultFrameLayout = (excReturn & 0x10) == 0 ? .extendedFPU104 : .basic32
        return (stack, layout)
    }

    /// 离线/在线统一分析入口。
    public static func analyze(
        registers: [String: UInt32],
        scb: HardFaultSCBRegisters,
        functionIndex: DebugFunctionIndex? = nil,
        lines: SourceLines? = nil,
        remapper: SourcePathRemapper = .init(),
        firmwareRecord: HardFaultFirmwareRecord? = nil,
        pauseSequence: UInt64 = 0,
        readWords: WordReader? = nil
    ) -> HardFaultReport {
        // 1. 优先采用异常入口保存的 EXC_RETURN（固件记录优先于已进入 C 函数的当前 LR）
        let candidateLR = registers["LR"]
        let excReturn: UInt32?
        if let rec = firmwareRecord, DebugCallStackUnwinder.isExcReturn(rec.excReturn) {
            excReturn = rec.excReturn
        } else if let lr = candidateLR, DebugCallStackUnwinder.isExcReturn(lr) {
            excReturn = lr
        } else {
            excReturn = nil
        }

        let decodedExc = decodeExcReturn(excReturn)
        let selectedStack: DebugStackKind
        let frameLayout: HardFaultFrameLayout
        let frameAddress: UInt32

        if let rec = firmwareRecord {
            selectedStack = (rec.excReturn & 0x04) != 0 ? .psp : .msp
            frameLayout = DebugCallStackUnwinder.isExcReturn(rec.excReturn)
                ? (((rec.excReturn & 0x10) == 0) ? .extendedFPU104 : .basic32)
                : .unknown
            frameAddress = rec.faultSP
        } else if excReturn != nil {
            selectedStack = decodedExc.stack
            frameLayout = decodedExc.layout
            frameAddress = selectedStack == .psp
                ? (registers["PSP"] ?? 0)
                : (registers["MSP"] ?? registers["SP"] ?? 0)
        } else {
            let active = DebugCallStackUnwinder.activeStackKind(registers: registers)
            selectedStack = active
            frameLayout = .basic32
            frameAddress = registers["SP"] ?? (active == .psp ? (registers["PSP"] ?? 0) : (registers["MSP"] ?? 0))
        }

        // 2. 区分原始故障与升级后的异常
        let escalation = classifyEscalation(scb: scb)

        // 3. 严格判定 BFAR / MMFAR 有效地址（地址无效或平台不产生该异常时不得报告确定故障地址）
        let (bfarStatus, mmfarStatus, confirmedAddr) = evaluateFaultAddresses(scb: scb, escalation: escalation)

        // 4. 校验并读取异常栈帧（损坏栈指针、STKERR/MSTKERR 或非法压栈 PC 均标记为损坏且绝不伪造源码定位）
        let (frameValidity, stackedFrame) = extractStackedFrame(
            scb: scb,
            frameAddress: frameAddress,
            stackKind: selectedStack,
            layout: frameLayout,
            functionIndex: functionIndex,
            firmwareRecord: firmwareRecord,
            readWords: readWords
        )

        // 5. 仅在异常栈帧有效时映射 PC、LR 与源码行
        var faultPCMapping: HardFaultSourceMapping?
        var callerLRMapping: HardFaultSourceMapping?
        if frameValidity.isValid, let frame = stackedFrame {
            faultPCMapping = mapAddress(
                label: "故障 PC",
                rawAddress: frame.pc,
                isReturnAddress: false,
                functionIndex: functionIndex,
                lines: lines,
                remapper: remapper
            )
            if frame.lr != 0 && frame.lr != 0xFFFF_FFFF && !DebugCallStackUnwinder.isExcReturn(frame.lr) {
                callerLRMapping = mapAddress(
                    label: "返回 LR",
                    rawAddress: frame.lr,
                    isReturnAddress: true,
                    functionIndex: functionIndex,
                    lines: lines,
                    remapper: remapper
                )
            }
        }

        // 6. 按证据列出可检查原因
        let reasons = buildEvidenceReasons(
            scb: scb,
            escalation: escalation,
            frameValidity: frameValidity,
            stackedFrame: stackedFrame,
            bfarStatus: bfarStatus,
            mmfarStatus: mmfarStatus,
            faultPCMapping: faultPCMapping
        )

        // 7. 若存在固件故障处理函数记录，执行逐项交叉核对
        let crossCheck = firmwareRecord.map { rec in
            crossCheckWithFirmwareRecord(
                record: rec,
                liveSCB: scb,
                frameAddress: frameAddress,
                frameValidity: frameValidity,
                stackedFrame: stackedFrame
            )
        }

        return HardFaultReport(
            pauseSequence: pauseSequence,
            scb: scb,
            excReturn: excReturn,
            selectedStack: selectedStack.rawValue,
            frameLayout: frameLayout,
            frameAddress: frameAddress,
            frameValidity: frameValidity,
            stackedFrame: stackedFrame,
            escalation: escalation,
            activeFlags: scb.activeFlags,
            bfarStatus: bfarStatus,
            mmfarStatus: mmfarStatus,
            confirmedFaultAddress: confirmedAddr,
            faultPCMapping: faultPCMapping,
            callerLRMapping: callerLRMapping,
            reasons: reasons,
            firmwareRecord: firmwareRecord,
            crossCheck: crossCheck
        )
    }

    // MARK: - 内部判定逻辑

    private static func classifyEscalation(scb: HardFaultSCBRegisters) -> HardFaultEscalation {
        var origins: [HardFaultOriginKind] = []
        if scb.hasMemManageFault { origins.append(.memManage) }
        if scb.hasBusFault       { origins.append(.busFault) }
        if scb.hasUsageFault     { origins.append(.usageFault) }

        if scb.vecttbl {
            return .directHardFault(reason: "HFSR.VECTTBL=1，向量表读取总线错误直接进入 HardFault")
        }

        if scb.forced {
            if !origins.isEmpty {
                var disabledHints: [String] = []
                if scb.hasUsageFault && !scb.usageFaultEnabled { disabledHints.append("SHCSR.USGFAULTENA=0") }
                if scb.hasBusFault && !scb.busFaultEnabled { disabledHints.append("SHCSR.BUSFAULTENA=0") }
                if scb.hasMemManageFault && !scb.memFaultEnabled { disabledHints.append("SHCSR.MEMFAULTENA=0") }
                let detail = disabledHints.isEmpty
                    ? "HFSR.FORCED=1，原始异常因当前执行优先级不可抢占或处理函数内二次故障升级为 HardFault"
                    : "HFSR.FORCED=1，因 \(disabledHints.joined(separator: "、")) 未使能独立故障向量而强制升级为 HardFault"
                return .escalatedFrom(origins: origins, reason: detail)
            }
            return .directHardFault(reason: "HFSR.FORCED=1，但 CFSR 原始故障位为 0（可能已清零或由不可配置故障升级）")
        }

        if scb.debugevt {
            return .escalatedFrom(origins: [.debugEvent], reason: "HFSR.DEBUGEVT=1，调试事件升级进入 HardFault")
        }

        if !origins.isEmpty {
            if scb.activeExceptionNumber == 3 {
                return .escalatedFrom(origins: origins, reason: "当前处于 HardFault (#3) 且存在 CFSR 原始故障位")
            }
            return .directConfigurableFault(
                origin: origins[0],
                reason: "独立故障向量处理中（ICSR.VECTACTIVE=\(scb.activeExceptionNumber)，HFSR.FORCED=0）"
            )
        }

        return .unobservedOrPlatformUnsupported(
            reason: "CFSR=0x00000000 且 HFSR=0x00000000；当前平台/仿真器未置位硬件故障状态寄存器"
        )
    }

    private static func evaluateFaultAddresses(
        scb: HardFaultSCBRegisters,
        escalation: HardFaultEscalation
    ) -> (bfar: HardFaultAddressStatus, mmfar: HardFaultAddressStatus, confirmed: UInt32?) {
        if case .unobservedOrPlatformUnsupported(let reason) = escalation {
            return (
                .unsupportedByPlatform(reason: reason),
                .unsupportedByPlatform(reason: reason),
                nil
            )
        }

        let bfarStatus: HardFaultAddressStatus
        if scb.bfarvalid && !scb.impreciserr {
            bfarStatus = .valid(scb.bfar)
        } else if scb.impreciserr && !scb.preciserr {
            bfarStatus = .invalid(reason: "BFSR.IMPRECISERR=1（非精确总线错误不保证 BFAR 有效）")
        } else if scb.bfarvalid && scb.impreciserr && scb.preciserr {
            bfarStatus = .valid(scb.bfar)
        } else {
            bfarStatus = .invalid(reason: "BFSR.BFARVALID=0，BFAR 寄存器值不可作为确定故障地址")
        }

        let mmfarStatus: HardFaultAddressStatus
        if scb.mmarvalid {
            mmfarStatus = .valid(scb.mmfar)
        } else {
            mmfarStatus = .invalid(reason: "MMFSR.MMARVALID=0，MMFAR 寄存器值不可作为确定故障地址")
        }

        let confirmed: UInt32?
        if let b = bfarStatus.confirmedAddress {
            confirmed = b
        } else if let m = mmfarStatus.confirmedAddress {
            confirmed = m
        } else {
            confirmed = nil
        }
        return (bfarStatus, mmfarStatus, confirmed)
    }

    private static func extractStackedFrame(
        scb: HardFaultSCBRegisters,
        frameAddress: UInt32,
        stackKind: DebugStackKind,
        layout: HardFaultFrameLayout,
        functionIndex: DebugFunctionIndex?,
        firmwareRecord: HardFaultFirmwareRecord?,
        readWords: WordReader?
    ) -> (HardFaultFrameValidity, HardFaultStackedFrame?) {
        // 压栈阶段本身失败（STKERR / MSTKERR）：硬件未能把完整 8 字帧写入栈
        if scb.stkerr || scb.mstkerr {
            let flag = scb.stkerr ? "BFSR.STKERR=1" : "MMFSR.MSTKERR=1"
            return (.corrupted(reason: "\(flag)，异常进入压栈阶段失败，栈帧未完整保存（SP=\(hex(frameAddress))）"), nil)
        }

        if let spanError = validateFrameSpan(frameAddress, byteLength: layout.baseByteSize) {
            return (.corrupted(reason: spanError), nil)
        }

        // 若固件记录明确标记栈帧无效
        if let rec = firmwareRecord, !rec.frameValid {
            return (.corrupted(reason: "固件故障处理函数判定异常栈指针 \(hex(rec.faultSP)) 超出合法 SRAM 范围"), nil)
        }

        let words: [UInt32]
        if let readWords {
            do {
                let fetched = try readWords(frameAddress, 8)
                guard fetched.count == 8 else {
                    return (.corrupted(reason: "从 \(hex(frameAddress)) 读取异常栈帧不足 8 字"), nil)
                }
                words = fetched
            } catch {
                return (.unavailable(reason: "读取异常栈帧失败（\(hex(frameAddress))）：\(error.localizedDescription)"), nil)
            }
        } else if let rec = firmwareRecord, rec.frameValid {
            words = [
                rec.stackedR0, rec.stackedR1, rec.stackedR2, rec.stackedR3,
                rec.stackedR12, rec.stackedLR, rec.stackedPC, rec.stackedXPSR
            ]
        } else {
            return (.unavailable(reason: "未提供栈内存读取器或固件记录"), nil)
        }

        let frame = HardFaultStackedFrame(
            r0: words[0], r1: words[1], r2: words[2], r3: words[3],
            r12: words[4], lr: words[5], pc: words[6], xpsr: words[7],
            frameAddress: frameAddress, stackKind: stackKind, layout: layout
        )

        // 若压栈 PC 完全不在 Flash/SRAM 范围内且非 INVSTATE/IBUSERR 场景，判定为损坏栈帧
        let pcAligned = frame.pc & ~1
        let pcInCode = functionIndex?.isExecutableCode(pcAligned) ?? DebugAddress.code(pcAligned)
        if !pcInCode && !scb.invstate && !scb.ibuserr && !scb.iaccviol {
            return (.corrupted(reason: "压栈 PC \(hex(frame.pc)) 不在可执行代码区且无取指/非法状态故障位，疑似栈帧已损坏"), frame)
        }

        return (.valid, frame)
    }

    private static func mapAddress(
        label: String,
        rawAddress: UInt32,
        isReturnAddress: Bool,
        functionIndex: DebugFunctionIndex?,
        lines: SourceLines?,
        remapper: SourcePathRemapper
    ) -> HardFaultSourceMapping {
        var addr = rawAddress & ~1
        if isReturnAddress, addr >= 4 {
            addr = addr &- 4
        }
        let fn = functionIndex?.function(containing: addr)
        let offset = fn.map { addr &- $0.startAddress } ?? 0
        let resolution = lines?.resolve(addr, remapper: remapper)
        let loc = resolution?.location ?? lines?.lookup(addr)
        let srcFile = resolution?.fileDescriptor?.displayName ?? loc?.basename
        var instText: String?
        if !isReturnAddress, let fnIdx = functionIndex, let hw1 = fnIdx.readFlashHalfword(at: addr) {
            var bytes = Data([UInt8(hw1 & 0xFF), UInt8((hw1 >> 8) & 0xFF)])
            if hw1 >= 0xE800, let hw2 = fnIdx.readFlashHalfword(at: addr &+ 2) {
                bytes.append(UInt8(hw2 & 0xFF))
                bytes.append(UInt8((hw2 >> 8) & 0xFF))
            }
            if (hw1 & 0xFF00) == 0xDE00 {
                instText = String(format: "%04X  udf #%u", hw1, hw1 & 0xFF)
            } else if let decoded = DebugInstruction.decode(bytes, at: addr).first {
                instText = "\(decoded.bytes)  \(decoded.assembly)"
            }
        }
        return HardFaultSourceMapping(
            label: label,
            address: addr,
            functionName: fn?.name,
            functionOffset: offset,
            sourceFile: srcFile,
            sourceLine: loc?.line,
            instruction: instText
        )
    }

    private static func buildEvidenceReasons(
        scb: HardFaultSCBRegisters,
        escalation: HardFaultEscalation,
        frameValidity: HardFaultFrameValidity,
        stackedFrame: HardFaultStackedFrame?,
        bfarStatus: HardFaultAddressStatus,
        mmfarStatus: HardFaultAddressStatus,
        faultPCMapping: HardFaultSourceMapping?
    ) -> [HardFaultEvidenceReason] {
        var reasons: [HardFaultEvidenceReason] = []

        if scb.undefinstr {
            let pcHint = faultPCMapping.map { "压栈 PC=\($0.displayLocation)" + ($0.instruction.map { " (\($0))" } ?? "") } ?? "查看压栈 PC 处指令"
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.undefinstr",
                title: "执行未定义指令（UsageFault.UNDEFINSTR）",
                evidence: "CFSR.UFSR.UNDEFINSTR=1（CFSR=\(hex(scb.cfsr))），\(pcHint)",
                checkAction: "核对故障 PC 处指令是否为 UDF、未初始化函数指针跳转、或向数据区/已擦除 Flash (0xFFFF) 跳转。"
            ))
        }
        if scb.invstate {
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.invstate",
                title: "非法执行状态（Thumb 位为 0）",
                evidence: "CFSR.UFSR.INVSTATE=1，异常前尝试以非 Thumb 状态执行",
                checkAction: "检查函数指针或中断向量表最低位（bit 0）是否置 1，核对 stacked xPSR bit 24 (T)。"
            ))
        }
        if scb.invpc {
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.invpc",
                title: "非法 PC 加载或非法 EXC_RETURN",
                evidence: "CFSR.UFSR.INVPC=1",
                checkAction: "核对中断返回时的 LR/EXC_RETURN 是否被栈溢出破坏。"
            ))
        }
        if scb.nocp {
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.nocp",
                title: "访问未使能的协处理器 / FPU",
                evidence: "CFSR.UFSR.NOCP=1",
                checkAction: "检查 SCB->CPACR (0xE000ED88) 是否已开启 CP10/CP11 完全访问权限。"
            ))
        }
        if scb.unaligned {
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.unaligned",
                title: "未对齐内存访问陷阱",
                evidence: "CFSR.UFSR.UNALIGNED=1",
                checkAction: "检查 CCR.UNALIGN_TRP 配置及故障 PC 处的 LDRD/STRD/LDM/STM 指针地址对齐。"
            ))
        }
        if scb.divbyzero {
            reasons.append(HardFaultEvidenceReason(
                id: "ufsr.divbyzero",
                title: "整数除以零陷阱",
                evidence: "CFSR.UFSR.DIVBYZERO=1",
                checkAction: "检查故障 PC 处 SDIV/UDIV 指令的除数寄存器（压栈 R0–R3）是否为 0。"
            ))
        }
        if scb.preciserr {
            reasons.append(HardFaultEvidenceReason(
                id: "bfsr.preciserr",
                title: "精确数据总线错误（BusFault.PRECISERR）",
                evidence: "CFSR.BFSR.PRECISERR=1，BFAR：\(bfarStatus.displayText)",
                checkAction: "核对故障 PC 处访存指令的目标地址是否越界、外设时钟未开启或访问保留系统区间。"
            ))
        }
        if scb.impreciserr {
            reasons.append(HardFaultEvidenceReason(
                id: "bfsr.impreciserr",
                title: "非精确数据总线错误（BusFault.IMPRECISERR）",
                evidence: "CFSR.BFSR.IMPRECISERR=1，\(bfarStatus.displayText)",
                checkAction: "写缓冲延迟导致压栈 PC 可能已前进；可在调试时置位 ACTLR.DISDEFWBUF 将其转为精确错误定位源指令。"
            ))
        }
        if scb.ibuserr {
            reasons.append(HardFaultEvidenceReason(
                id: "bfsr.ibuserr",
                title: "取指总线错误（BusFault.IBUSERR）",
                evidence: "CFSR.BFSR.IBUSERR=1",
                checkAction: "检查分支目标或函数指针是否指向未映射 Flash/SRAM 地址。"
            ))
        }
        if scb.stkerr || scb.mstkerr || !frameValidity.isValid {
            reasons.append(HardFaultEvidenceReason(
                id: "stack.corrupted",
                title: "异常压栈失败或栈帧损坏",
                evidence: "\(frameValidity.summary)；BFSR.STKERR=\(scb.stkerr ? 1 : 0)，MMFSR.MSTKERR=\(scb.mstkerr ? 1 : 0)",
                checkAction: "核对 MSP/PSP 是否发生栈溢出、未按 4/8 字节对齐或被任务切换写坏，先检查栈界后再定位调用链。"
            ))
        }
        if scb.daccviol || scb.iaccviol {
            reasons.append(HardFaultEvidenceReason(
                id: "mmfsr.access",
                title: "存储器管理访问违规（MemManage）",
                evidence: "MMFSR=\(String(format: "0x%02X", scb.mmfsr))，MMFAR：\(mmfarStatus.displayText)",
                checkAction: "检查 MPU 区域权限（只读/特权/XN 禁止执行）或空指针解引用。"
            ))
        }
        if scb.vecttbl {
            reasons.append(HardFaultEvidenceReason(
                id: "hfsr.vecttbl",
                title: "向量表读取总线错误（HFSR.VECTTBL）",
                evidence: "HFSR.VECTTBL=1（HFSR=\(hex(scb.hfsr))）",
                checkAction: "检查 SCB->VTOR 是否指向合法对齐的 Flash/SRAM 向量表。"
            ))
        }
        if case .escalatedFrom(let origins, let reason) = escalation {
            reasons.append(HardFaultEvidenceReason(
                id: "hfsr.forced",
                title: "可配置故障升级为 HardFault",
                evidence: "原始故障：\(origins.map(\.rawValue).joined(separator: "、"))；\(reason)",
                checkAction: "若需独立处理该类故障，请在 SCB->SHCSR 开启对应使能位并合理设置异常优先级。"
            ))
        }
        if case .unobservedOrPlatformUnsupported(let reason) = escalation {
            reasons.append(HardFaultEvidenceReason(
                id: "platform.unobserved",
                title: "未观测到硬件故障状态位",
                evidence: reason,
                checkAction: "确认当前仿真平台是否建模了该类访问错误或已清零 CFSR/HFSR；在有效标志未置位前，请勿假定任何故障地址。"
            ))
        }

        if reasons.isEmpty, let frame = stackedFrame {
            reasons.append(HardFaultEvidenceReason(
                id: "generic.fault",
                title: "处于故障异常上下文但无细分标志",
                evidence: "ICSR.VECTACTIVE=\(scb.activeExceptionNumber)，压栈 PC=\(hex(frame.pc))",
                checkAction: "检查压栈 PC 与 LR 附近指令及外设访问。"
            ))
        }
        return reasons
    }

    private static func crossCheckWithFirmwareRecord(
        record: HardFaultFirmwareRecord,
        liveSCB: HardFaultSCBRegisters,
        frameAddress: UInt32,
        frameValidity: HardFaultFrameValidity,
        stackedFrame: HardFaultStackedFrame?
    ) -> HardFaultCrossCheck {
        var diffs: [String] = []
        let mCFSR = record.scb.cfsr == liveSCB.cfsr
        if !mCFSR { diffs.append("CFSR 不一致：固件记录 \(hex(record.scb.cfsr)) vs 实时 \(hex(liveSCB.cfsr))") }
        let mHFSR = record.scb.hfsr == liveSCB.hfsr
        if !mHFSR { diffs.append("HFSR 不一致：固件记录 \(hex(record.scb.hfsr)) vs 实时 \(hex(liveSCB.hfsr))") }
        let mSP = record.faultSP == frameAddress
        if !mSP { diffs.append("异常栈指针不一致：固件记录 \(hex(record.faultSP)) vs 分析器 \(hex(frameAddress))") }
        let mValid = record.frameValid == frameValidity.isValid
        if !mValid { diffs.append("栈帧有效性不一致：固件记录 \(record.frameValid) vs 分析器 \(frameValidity.isValid)") }
        let mPC: Bool
        if record.frameValid, let frame = stackedFrame {
            mPC = (record.stackedPC & ~1) == (frame.pc & ~1)
            if !mPC { diffs.append("压栈 PC 不一致：固件记录 \(hex(record.stackedPC)) vs 分析器 \(hex(frame.pc))") }
        } else {
            mPC = !record.frameValid && !frameValidity.isValid
        }
        return HardFaultCrossCheck(
            matchesCFSR: mCFSR,
            matchesHFSR: mHFSR,
            matchesStackPointer: mSP,
            matchesStackedPC: mPC,
            matchesFrameValidity: mValid,
            discrepancies: diffs
        )
    }
}

public extension LabSession {
    /// 只读读取 Cortex-M SCB 故障状态与故障地址寄存器（不写入/清除任何位）。
    func readHardFaultSCBRegisters() throws -> HardFaultSCBRegisters {
        guard !running else { throw LabFailure("请先暂停固件再读取 SCB 故障寄存器。") }
        // Renode 1.17.1 的 NVIC 未实现 DFSR/AFSR。读取它们的异步告警还会截断相邻的数值。
        let scb = HardFaultSCBRegisters.self
        let addresses = [scb.icsrAddress, scb.shcsrAddress, scb.cfsrAddress, scb.hfsrAddress,
                         scb.mmfarAddress, scb.bfarAddress]
        let vals = try readWords(addresses)
        guard vals.count == addresses.count else {
            throw LabFailure("读取 SCB 故障寄存器失败。")
        }
        return HardFaultSCBRegisters(
            icsr: vals[0], shcsr: vals[1], cfsr: vals[2], hfsr: vals[3],
            mmfar: vals[4], bfar: vals[5]
        )
    }

    /// 从固件 SRAM 符号地址读取 HardFault_Handler 保存的 22 字结构化记录。
    func readHardFaultFirmwareRecord(at address: UInt32) throws -> HardFaultFirmwareRecord {
        guard !running else { throw LabFailure("请先暂停固件再读取固件故障记录。") }
        guard DebugAddress.readable(address, count: HardFaultFirmwareRecord.wordCount * 4) else {
            throw LabFailure("固件故障记录地址 \(hex(address)) 不在可读范围内。")
        }
        let words = try readWords((0..<HardFaultFirmwareRecord.wordCount).map { address &+ UInt32($0 * 4) })
        return try HardFaultFirmwareRecord.parse(words: words)
    }

    /// 在当前暂停点执行只读 HardFault 现场分析（采集 SCB、栈帧、源码映射并可选与固件记录交叉核对）。
    func analyzeHardFault(
        registers: [String: UInt32],
        functionIndex: DebugFunctionIndex? = nil,
        lines: SourceLines? = nil,
        remapper: SourcePathRemapper = .init(),
        firmwareRecordAddress: UInt32? = nil
    ) throws -> HardFaultReport {
        guard !running else { throw LabFailure("请先暂停固件再执行 HardFault 现场分析。") }
        let scb = try readHardFaultSCBRegisters()
        let fwRecord = firmwareRecordAddress.flatMap { try? readHardFaultFirmwareRecord(at: $0) }
        return HardFaultAnalyzer.analyze(
            registers: registers,
            scb: scb,
            functionIndex: functionIndex,
            lines: lines,
            remapper: remapper,
            firmwareRecord: fwRecord,
            pauseSequence: pauseSequence
        ) { addr, count in
            guard count > 0, count <= 32, addr % 4 == 0 else {
                throw LabFailure("异常栈帧读取地址 \(hex(addr)) 或长度 \(count) 无效。")
            }
            return try self.readWords((0..<count).map { addr &+ UInt32($0 * 4) })
        }
    }
}
