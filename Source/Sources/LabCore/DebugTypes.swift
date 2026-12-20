import Foundation

/// 调试类型描述符（由 DWARF 2–4 `.debug_info` / `.debug_abbrev` 索引构建，永不执行任意表达式）。
public struct DebugStructField: Equatable, Sendable {
    public let name: String
    public let typeID: Int
    public let typeName: String
    public let offset: Int
    public let byteSize: Int

    public init(name: String, typeID: Int, typeName: String, offset: Int, byteSize: Int) {
        self.name = name
        self.typeID = typeID
        self.typeName = typeName
        self.offset = offset
        self.byteSize = byteSize
    }
}

public enum DebugTypeKind: Equatable, Sendable {
    case signedInt(bits: Int)
    case unsignedInt(bits: Int)
    case boolean
    case float32
    case pointer(targetTypeID: Int?, targetName: String)
    case array(elementTypeID: Int, count: Int)
    case structure(name: String, byteSize: Int, fields: [DebugStructField])
    case union(name: String, byteSize: Int, fields: [DebugStructField])
    case void
    case unknown(name: String)

    public var byteSize: Int {
        switch self {
        case .signedInt(let bits), .unsignedInt(let bits): return max(1, bits / 8)
        case .boolean: return 1
        case .float32, .pointer: return 4
        case .structure(_, let size, _), .union(_, let size, _): return max(0, size)
        case .array, .void, .unknown: return 0
        }
    }
}

public struct DebugTypeDescriptor: Equatable, Sendable {
    public let id: Int
    public let name: String
    public let kind: DebugTypeKind
    public let byteSize: Int

    public init(id: Int, name: String, kind: DebugTypeKind, byteSize: Int) {
        self.id = id
        self.name = name
        self.kind = kind
        self.byteSize = byteSize
    }
}

public enum DebugFrameBaseRule: Equatable, Sendable {
    case none
    case register(Int)
    case registerOffset(reg: Int, offset: Int)
    case cfa
}

public enum DebugVariableLocation: Equatable, Sendable {
    case memory(UInt32)
    case register(Int)
    case frameBaseOffset(Int)
    case registerOffset(reg: Int, offset: Int)
    case optimizedOut(reason: String)
    case unsupported(reason: String)
}

public struct DebugVariableDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let typeID: Int
    public let typeName: String
    public let isGlobal: Bool
    public let isParameter: Bool
    public let functionName: String?
    public let scopeDepth: Int
    public let lowPC: UInt32
    public let highPC: UInt32
    public let declLine: Int?
    public let location: DebugVariableLocation
    public let frameBase: DebugFrameBaseRule

    public init(id: String, name: String, typeID: Int, typeName: String,
                isGlobal: Bool, isParameter: Bool = false, functionName: String? = nil,
                scopeDepth: Int = 0, lowPC: UInt32 = 0, highPC: UInt32 = 0,
                declLine: Int? = nil, location: DebugVariableLocation,
                frameBase: DebugFrameBaseRule = .none) {
        self.id = id
        self.name = name
        self.typeID = typeID
        self.typeName = typeName
        self.isGlobal = isGlobal
        self.isParameter = isParameter
        self.functionName = functionName
        self.scopeDepth = scopeDepth
        self.lowPC = lowPC
        self.highPC = highPC
        self.declLine = declLine
        self.location = location
        self.frameBase = frameBase
    }
}

/// 单次变量求值的安全上限，防止自引用链表、大数组或非法指针引发无限递归或总线风暴。
public struct DebugEvaluationLimits: Equatable, Sendable {
    public let maxTotalBytes: Int
    public let maxDepth: Int
    public let maxArrayElements: Int
    public let maxPointerHops: Int

    public init(maxTotalBytes: Int = 512, maxDepth: Int = 3,
                maxArrayElements: Int = 16, maxPointerHops: Int = 3) {
        self.maxTotalBytes = max(16, min(maxTotalBytes, 4096))
        self.maxDepth = max(1, min(maxDepth, 8))
        self.maxArrayElements = max(1, min(maxArrayElements, 64))
        self.maxPointerHops = max(0, min(maxPointerHops, 6))
    }
}

/// 变量求值结果状态：无法恢复时必须显式返回 `.unavailable(reason:)`，严禁以零值填充。
public enum DebugValueState: Equatable, Sendable {
    case scalarSigned(Int64, raw: UInt64, bits: Int)
    case scalarUnsigned(UInt64, bits: Int)
    case boolean(Bool)
    case float32(Float, raw: UInt32)
    case pointer(address: UInt32, isNull: Bool, cycleDetected: Bool, depthTruncated: Bool)
    case aggregate(summary: String)
    case unavailable(reason: String)

    public var displayText: String {
        switch self {
        case .scalarSigned(let value, let raw, let bits):
            let width = max(2, bits / 4)
            return "\(value) (0x\(String(format: "%0\(width)llX", raw)))"
        case .scalarUnsigned(let value, let bits):
            let width = max(2, bits / 4)
            return "\(value) (0x\(String(format: "%0\(width)llX", value)))"
        case .boolean(let flag):
            return flag ? "true (1)" : "false (0)"
        case .float32(let value, let raw):
            return String(format: "%.4g (0x%08X)", value, raw)
        case .pointer(let address, let isNull, let cycle, let truncated):
            if isNull { return "NULL (0x00000000)" }
            if cycle { return "\(hex(address)) [循环引用已停止展开]" }
            if truncated { return "\(hex(address)) [已达最大展开深度]" }
            return hex(address)
        case .aggregate(let summary):
            return summary
        case .unavailable(let reason):
            return "不可用（\(reason)）"
        }
    }

    public var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }

    public var editableUInt32: UInt32? {
        switch self {
        case .scalarSigned(_, let raw, let bits) where bits == 32: return UInt32(truncatingIfNeeded: raw)
        case .scalarUnsigned(let value, let bits) where bits == 32: return UInt32(truncatingIfNeeded: value)
        case .float32(_, let raw): return raw
        default: return nil
        }
    }
}

public struct DebugEvaluatedVariable: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let displayPath: String
    public let typeName: String
    public let address: UInt32?
    public let registerName: String?
    public let byteSize: Int
    public let state: DebugValueState
    public let children: [DebugEvaluatedVariable]
    /// 默认只读；仅当位于可写 4 字节对齐 SRAM/CCM 且为 32 位标量时允许发起二次确认写入。
    public let isReadOnly: Bool
    public let scopeLabel: String?
    public let isShadowed: Bool

    public init(id: String, name: String, displayPath: String, typeName: String,
                address: UInt32? = nil, registerName: String? = nil, byteSize: Int = 0,
                state: DebugValueState, children: [DebugEvaluatedVariable] = [],
                isReadOnly: Bool = true, scopeLabel: String? = nil, isShadowed: Bool = false) {
        self.id = id
        self.name = name
        self.displayPath = displayPath
        self.typeName = typeName
        self.address = address
        self.registerName = registerName
        self.byteSize = byteSize
        self.state = state
        self.children = children
        self.isReadOnly = isReadOnly
        self.scopeLabel = scopeLabel
        self.isShadowed = isShadowed
    }

    public var canEditWord: Bool {
        guard let addr = address, DebugWatch.valid(addr), state.editableUInt32 != nil else { return false }
        return byteSize == 4
    }
}

public struct DebugVariableEvaluationResult: Equatable, Sendable {
    public let globals: [DebugEvaluatedVariable]
    public let locals: [DebugEvaluatedVariable]
    public let bytesRead: Int
    public let byteBudget: Int
    public let budgetTruncated: Bool
    public let pauseSequence: UInt64

    public init(globals: [DebugEvaluatedVariable], locals: [DebugEvaluatedVariable],
                bytesRead: Int, byteBudget: Int, budgetTruncated: Bool, pauseSequence: UInt64) {
        self.globals = globals
        self.locals = locals
        self.bytesRead = bytesRead
        self.byteBudget = byteBudget
        self.budgetTruncated = budgetTruncated
        self.pauseSequence = pauseSequence
    }
}

/// DWARF 2–4 类型与变量位置索引器（支持结构体、数组、指针、有符号标量、词法块同名局部变量与已优化变量识别）。
public struct DebugTypeIndex: Sendable {
    public let types: [Int: DebugTypeDescriptor]
    public let globals: [DebugVariableDescriptor]
    public let locals: [DebugVariableDescriptor]
    public let hasDWARFInfo: Bool

    public init(types: [Int: DebugTypeDescriptor] = [:],
                globals: [DebugVariableDescriptor] = [],
                locals: [DebugVariableDescriptor] = [],
                hasDWARFInfo: Bool = false) {
        self.types = types
        self.globals = globals
        self.locals = locals
        self.hasDWARFInfo = hasDWARFInfo
    }

    /// 返回给定 PC 所在函数及词法块内全部可见的局部变量（由内向外排列），并将被内层遮蔽的同名外层变量标为 shadowed。
    public func localsInScope(atPC pc: UInt32) -> [(descriptor: DebugVariableDescriptor, isShadowed: Bool)] {
        let active = locals
            .filter { $0.lowPC < $0.highPC && pc >= $0.lowPC && pc < $0.highPC }
            .sorted { lhs, rhs in
                if lhs.scopeDepth != rhs.scopeDepth { return lhs.scopeDepth > rhs.scopeDepth }
                return (lhs.declLine ?? 0, lhs.name) < (rhs.declLine ?? 0, rhs.name)
            }
        var seenNames = Set<String>()
        return active.map { desc in
            let shadowed = !seenNames.insert(desc.name).inserted
            return (desc, shadowed)
        }
    }

    /// 根据结构体全局变量名与成员路径（如 `g_packet.samples[2]` 或 `g_packet.delta`）静态计算预期成员地址。
    public func memberAddress(globalName: String, memberPath: [String]) -> UInt32? {
        guard let global = globals.first(where: { $0.name == globalName }),
              case .memory(var addr) = global.location else { return nil }
        var currentTypeID = global.typeID
        for component in memberPath {
            guard let type = types[currentTypeID] else { return nil }
            if let bracket = component.firstIndex(of: "["), component.hasSuffix("]") {
                let fieldName = String(component[..<bracket])
                let idxStr = String(component[component.index(after: bracket)..<component.index(before: component.endIndex)])
                guard let idx = Int(idxStr), idx >= 0 else { return nil }
                var arrType = type
                if !fieldName.isEmpty {
                    guard case .structure(_, _, let fields) = type.kind,
                          let field = fields.first(where: { $0.name == fieldName }),
                          let next = types[field.typeID] else { return nil }
                    addr &+= UInt32(field.offset)
                    arrType = next
                }
                guard case .array(let elemID, let count) = arrType.kind,
                      idx < count,
                      let elemType = types[elemID] else { return nil }
                addr &+= UInt32(idx * max(1, elemType.byteSize))
                currentTypeID = elemID
            } else {
                guard case .structure(_, _, let fields) = type.kind,
                      let field = fields.first(where: { $0.name == component }) else { return nil }
                addr &+= UInt32(field.offset)
                currentTypeID = field.typeID
            }
        }
        return addr
    }

    // MARK: - DWARF 2–4 `.debug_info` 解析

    private struct Reader {
        let b: [UInt8]
        var i: Int
        let end: Int

        mutating func u(_ n: Int) -> Int? {
            guard n >= 0, n <= 4, i + n <= end else { return nil }
            var x = 0
            for k in 0..<n { x |= Int(b[i + k]) << (8 * k) }
            i += n
            return x
        }

        mutating func uleb() -> Int? {
            var x = 0
            for shift in stride(from: 0, to: 35, by: 7) {
                guard let v = u(1) else { return nil }
                x |= (v & 0x7F) << shift
                if v < 0x80 { return x }
            }
            return nil
        }

        mutating func sleb() -> Int? {
            var x = 0
            var shift = 0
            while shift < 35 {
                guard let v = u(1) else { return nil }
                x |= (v & 0x7F) << shift
                shift += 7
                if v < 0x80 {
                    if shift < Int.bitWidth && (v & 0x40) != 0 {
                        x |= (~0 << shift)
                    }
                    return x
                }
            }
            return nil
        }

        mutating func cString() -> String? {
            guard i < end, let z = b[i..<min(end, i + 4096)].firstIndex(of: 0) else { return nil }
            defer { i = z + 1 }
            return String(decoding: b[i..<z], as: UTF8.self)
        }
    }

    private struct Abbrev {
        let tag: Int
        let children: Bool
        var attrs: [(Int, Int)] = []
    }

    private struct RawDIE {
        let id: Int
        let tag: Int
        let parent: Int
        var name: String = ""
        var byteSize: Int = 0
        var encoding: Int = 0
        var typeRef: Int?
        var memberOffset: Int?
        var arrayCount: Int?
        var lowPC: UInt32?
        var highPCRaw: UInt32?
        var highPCIsOffset: Bool = false
        var declLine: Int?
        var locationExpr: [UInt8]?
        var hasLocationList: Bool = false
        var frameBaseExpr: [UInt8]?
    }

    public init(firmware: Firmware) {
        let b = Array(firmware.data)
        func half(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func word(_ i: Int) -> Int { half(i) | half(i + 2) << 16 }

        guard b.count >= 52 else {
            self.init()
            return
        }
        let shoff = word(32), shsize = half(46), shnum = half(48), shstrndx = half(50)
        guard shsize >= 40, shstrndx < shnum, shoff + shnum * shsize <= b.count else {
            self.init()
            return
        }

        func sectionRange(_ idx: Int) -> Range<Int>? {
            guard idx >= 0, idx < shnum else { return nil }
            let s = shoff + idx * shsize
            let lo = word(s + 16), hi = lo + word(s + 20)
            guard lo >= 0, hi <= b.count else { return nil }
            return lo..<hi
        }

        guard let shstrRange = sectionRange(shstrndx) else {
            self.init()
            return
        }

        func sectionName(_ nameOff: Int) -> String? {
            var r = Reader(b: b, i: shstrRange.lowerBound + nameOff, end: shstrRange.upperBound)
            return r.cString()
        }

        var sections: [String: Range<Int>] = [:]
        for idx in 0..<shnum {
            let s = shoff + idx * shsize
            guard let nm = sectionName(word(s)) else { continue }
            if [".debug_info", ".debug_abbrev", ".debug_str"].contains(nm),
               let range = sectionRange(idx) {
                sections[nm] = range
            }
        }

        guard let infoRange = sections[".debug_info"],
              let abbrevRange = sections[".debug_abbrev"] else {
            self.init()
            return
        }
        let strPool = sections[".debug_str"] ?? (0..<0)

        var allTypes: [Int: DebugTypeDescriptor] = [:]
        var allGlobals: [DebugVariableDescriptor] = []
        var allLocals: [DebugVariableDescriptor] = []

        var pos = infoRange.lowerBound
        var workBudget = 1_500_000
        var cuIndex = 0

        while pos + 4 <= infoRange.upperBound && workBudget > 0 {
            let unitLen = word(pos)
            let cuEnd = pos + 4 + unitLen
            guard unitLen >= 7, cuEnd <= infoRange.upperBound else { break }
            defer { pos = cuEnd; cuIndex += 1 }
            workBudget -= 10
            let version = half(pos + 4)
            let abbrevOff = word(pos + 6)
            let addrSize = b[pos + 10]
            guard (2...4).contains(version), addrSize == 4 else { continue }

            // Parse abbreviation table for this CU
            var aReader = Reader(b: b, i: abbrevRange.lowerBound + abbrevOff, end: abbrevRange.upperBound)
            var abbrevs: [Int: Abbrev] = [:]
            while workBudget > 0 {
                guard let code = aReader.uleb() else { break }
                if code == 0 { break }
                guard let tag = aReader.uleb(), let hasChildren = aReader.u(1) else { break }
                var ab = Abbrev(tag: tag, children: hasChildren != 0)
                while workBudget > 0 && ab.attrs.count < 128 {
                    workBudget -= 1
                    guard let attr = aReader.uleb(), let form = aReader.uleb() else { break }
                    if attr == 0 && form == 0 { break }
                    ab.attrs.append((attr, form))
                }
                abbrevs[code] = ab
            }

            // Parse DIEs in this CU
            var r = Reader(b: b, i: pos + 11, end: cuEnd)
            let cuBaseID = (pos - infoRange.lowerBound)
            var dies: [Int: RawDIE] = [:]
            var dieOrder: [Int] = []
            var parentStack: [Int] = []

            while r.i < cuEnd && workBudget > 0 {
                workBudget -= 1
                guard parentStack.count < 128, dies.count < 100_000 else { break }
                let dieOffsetInCU = r.i - pos
                let globalID = cuBaseID + dieOffsetInCU
                guard let code = r.uleb() else { break }
                if code == 0 {
                    _ = parentStack.popLast()
                    continue
                }
                guard let ab = abbrevs[code] else { break }
                var die = RawDIE(id: globalID, tag: ab.tag, parent: parentStack.last ?? -1)

                var parseFailed = false
                for (attr, rawForm) in ab.attrs {
                    workBudget -= 1
                    let form = rawForm == 0x16 ? (r.uleb() ?? -1) : rawForm
                    var numVal: Int?
                    var exprBytes: [UInt8]?
                    var strVal: String?

                    switch form {
                    case 0x01: // DW_FORM_addr
                        numVal = r.u(4)
                    case 0x03: // DW_FORM_block2
                        guard let len = r.u(2), r.i + len <= cuEnd else { parseFailed = true; break }
                        exprBytes = Array(b[r.i..<(r.i + len)]); r.i += len
                    case 0x04: // DW_FORM_block4
                        guard let len = r.u(4), r.i + len <= cuEnd else { parseFailed = true; break }
                        exprBytes = Array(b[r.i..<(r.i + len)]); r.i += len
                    case 0x05: // DW_FORM_data2
                        numVal = r.u(2)
                    case 0x06: // DW_FORM_data4
                        numVal = r.u(4)
                    case 0x07: // DW_FORM_data8
                        guard r.i + 8 <= cuEnd else { parseFailed = true; break }
                        r.i += 8
                    case 0x08: // DW_FORM_string
                        strVal = r.cString()
                    case 0x09: // DW_FORM_block
                        guard let len = r.uleb(), r.i + len <= cuEnd else { parseFailed = true; break }
                        exprBytes = Array(b[r.i..<(r.i + len)]); r.i += len
                    case 0x0a: // DW_FORM_block1
                        guard let len = r.u(1), r.i + len <= cuEnd else { parseFailed = true; break }
                        exprBytes = Array(b[r.i..<(r.i + len)]); r.i += len
                    case 0x0b: // DW_FORM_data1
                        numVal = r.u(1)
                    case 0x0c: // DW_FORM_flag
                        numVal = r.u(1)
                    case 0x0d: // DW_FORM_sdata
                        numVal = r.sleb()
                    case 0x0e: // DW_FORM_strp
                        if let off = r.u(4), strPool.lowerBound + off < strPool.upperBound {
                            var sr = Reader(b: b, i: strPool.lowerBound + off, end: strPool.upperBound)
                            strVal = sr.cString()
                        }
                    case 0x0f: // DW_FORM_udata
                        numVal = r.uleb()
                    case 0x10: // DW_FORM_ref_addr
                        numVal = r.u(4)
                    case 0x11: // DW_FORM_ref1
                        numVal = r.u(1).map { cuBaseID + $0 }
                    case 0x12: // DW_FORM_ref2
                        numVal = r.u(2).map { cuBaseID + $0 }
                    case 0x13: // DW_FORM_ref4
                        numVal = r.u(4).map { cuBaseID + $0 }
                    case 0x14: // DW_FORM_ref8
                        guard r.i + 8 <= cuEnd else { parseFailed = true; break }
                        r.i += 8
                    case 0x15: // DW_FORM_ref_udata
                        numVal = r.uleb().map { cuBaseID + $0 }
                    case 0x17: // DW_FORM_sec_offset
                        numVal = r.u(4)
                    case 0x18: // DW_FORM_exprloc
                        guard let len = r.uleb(), r.i + len <= cuEnd else { parseFailed = true; break }
                        exprBytes = Array(b[r.i..<(r.i + len)]); r.i += len
                    case 0x19: // DW_FORM_flag_present
                        numVal = 1
                    case 0x20: // DW_FORM_ref_sig8
                        guard r.i + 8 <= cuEnd else { parseFailed = true; break }
                        r.i += 8
                    default:
                        parseFailed = true
                    }
                    if parseFailed || r.i > cuEnd { break }

                    switch attr {
                    case 0x02: // DW_AT_location
                        if let exprBytes { die.locationExpr = exprBytes }
                        else if form == 0x17 || form == 0x06 { die.hasLocationList = true }
                    case 0x03: // DW_AT_name
                        if let strVal { die.name = strVal }
                    case 0x0b: // DW_AT_byte_size
                        if let numVal { die.byteSize = numVal }
                    case 0x11: // DW_AT_low_pc
                        if let numVal { die.lowPC = UInt32(truncatingIfNeeded: numVal) }
                    case 0x12: // DW_AT_high_pc
                        if let numVal {
                            die.highPCRaw = UInt32(truncatingIfNeeded: numVal)
                            die.highPCIsOffset = (form != 0x01)
                        }
                    case 0x2f: // DW_AT_upper_bound
                        if let numVal { die.arrayCount = numVal + 1 }
                    case 0x37: // DW_AT_count
                        if let numVal { die.arrayCount = numVal }
                    case 0x38: // DW_AT_data_member_location
                        if let numVal {
                            die.memberOffset = numVal
                        } else if let exprBytes, exprBytes.count >= 2, exprBytes[0] == 0x23 {
                            var er = Reader(b: exprBytes, i: 1, end: exprBytes.count)
                            die.memberOffset = er.uleb()
                        }
                    case 0x3b: // DW_AT_decl_line
                        if let numVal { die.declLine = numVal }
                    case 0x3e: // DW_AT_encoding
                        if let numVal { die.encoding = numVal }
                    case 0x40: // DW_AT_frame_base
                        if let exprBytes { die.frameBaseExpr = exprBytes }
                    case 0x49: // DW_AT_type
                        if let numVal { die.typeRef = numVal }
                    default:
                        break
                    }
                }
                if parseFailed { break }
                dies[globalID] = die
                dieOrder.append(globalID)
                if ab.children { parentStack.append(globalID) }
            }

            Self.extractUnit(dies: dies, order: dieOrder, types: &allTypes,
                             globals: &allGlobals, locals: &allLocals)
        }

        self.init(
            types: allTypes,
            globals: allGlobals.sorted { ($0.name, $0.id) < ($1.name, $1.id) },
            locals: allLocals,
            hasDWARFInfo: !allTypes.isEmpty || !allGlobals.isEmpty || !allLocals.isEmpty
        )
    }

    private static func extractUnit(
        dies: [Int: RawDIE],
        order: [Int],
        types: inout [Int: DebugTypeDescriptor],
        globals: inout [DebugVariableDescriptor],
        locals: inout [DebugVariableDescriptor]
    ) {
        // Group children by parent DIE ID
        var childrenOf: [Int: [RawDIE]] = [:]
        for id in order {
            guard let die = dies[id] else { continue }
            childrenOf[die.parent, default: []].append(die)
        }

        // Unwrap typedef/const/volatile/restrict while preserving preferred display name
        func unwrap(_ rawID: Int?) -> (targetID: Int?, preferredName: String?) {
            var current = rawID
            var preferred: String?
            for _ in 0..<12 {
                guard let id = current, let die = dies[id] else { break }
                if [0x16, 0x26, 0x35, 0x37].contains(die.tag) {
                    if preferred == nil && die.tag == 0x16 && !die.name.isEmpty {
                        preferred = die.name
                    }
                    current = die.typeRef
                } else {
                    break
                }
            }
            return (current, preferred)
        }

        func typeName(for rawID: Int?, depth: Int = 0) -> String {
            guard depth < 6 else { return "..." }
            let (id, pref) = unwrap(rawID)
            if let pref { return pref }
            guard let id, let die = dies[id] else { return "void" }
            switch die.tag {
            case 0x24: // base_type
                return die.name.isEmpty ? "int\(die.byteSize * 8)" : die.name
            case 0x0f: // pointer_type
                let target = typeName(for: die.typeRef, depth: depth + 1)
                return target == "void" ? "void *" : "\(target) *"
            case 0x01: // array_type
                let elem = typeName(for: die.typeRef, depth: depth + 1)
                let cnt = childrenOf[id]?.first(where: { $0.tag == 0x21 })?.arrayCount
                return cnt.map { "\(elem)[\($0)]" } ?? "\(elem)[]"
            case 0x13: // structure_type
                return die.name.isEmpty ? "struct" : "struct \(die.name)"
            case 0x17: // union_type
                return die.name.isEmpty ? "union" : "union \(die.name)"
            case 0x04: // enumeration_type
                return die.name.isEmpty ? "enum" : "enum \(die.name)"
            default:
                return die.name.isEmpty ? "unknown" : die.name
            }
        }

        func byteSize(for rawID: Int?, depth: Int = 0) -> Int {
            guard depth < 6 else { return 0 }
            let (id, _) = unwrap(rawID)
            guard let id, let die = dies[id] else { return 0 }
            switch die.tag {
            case 0x24, 0x13, 0x17, 0x04:
                return die.byteSize
            case 0x0f:
                return 4
            case 0x01:
                let elemSize = byteSize(for: die.typeRef, depth: depth + 1)
                let cnt = childrenOf[id]?.first(where: { $0.tag == 0x21 })?.arrayCount ?? 0
                return elemSize * cnt
            default:
                return die.byteSize
            }
        }

        // First pass: register all concrete types
        for id in order {
            guard let die = dies[id] else { continue }
            switch die.tag {
            case 0x24: // DW_TAG_base_type
                let bits = max(8, die.byteSize * 8)
                let kind: DebugTypeKind
                switch die.encoding {
                case 2: kind = .boolean
                case 4: kind = .float32
                case 5, 6: kind = .signedInt(bits: bits)
                case 7, 8: kind = .unsignedInt(bits: bits)
                default: kind = .unsignedInt(bits: bits)
                }
                types[id] = DebugTypeDescriptor(id: id, name: typeName(for: id), kind: kind, byteSize: die.byteSize)
            case 0x04: // DW_TAG_enumeration_type
                let sz = max(1, die.byteSize)
                types[id] = DebugTypeDescriptor(id: id, name: typeName(for: id), kind: .signedInt(bits: sz * 8), byteSize: sz)
            case 0x0f: // DW_TAG_pointer_type
                let (targetID, _) = unwrap(die.typeRef)
                let tName = typeName(for: die.typeRef)
                types[id] = DebugTypeDescriptor(id: id, name: typeName(for: id),
                                                kind: .pointer(targetTypeID: targetID, targetName: tName),
                                                byteSize: 4)
            case 0x01: // DW_TAG_array_type
                let (elemID, _) = unwrap(die.typeRef)
                let count = childrenOf[id]?.first(where: { $0.tag == 0x21 })?.arrayCount ?? 0
                let elemSize = byteSize(for: elemID)
                types[id] = DebugTypeDescriptor(id: id, name: typeName(for: id),
                                                kind: .array(elementTypeID: elemID ?? -1, count: count),
                                                byteSize: elemSize * count)
            case 0x13, 0x17: // DW_TAG_structure_type / DW_TAG_union_type
                let members = (childrenOf[id] ?? []).filter { $0.tag == 0x0d }
                let fields: [DebugStructField] = members.map { m in
                    let (mTypeID, _) = unwrap(m.typeRef)
                    let mSize = byteSize(for: m.typeRef)
                    return DebugStructField(name: m.name.isEmpty ? "<anon>" : m.name,
                                            typeID: mTypeID ?? -1,
                                            typeName: typeName(for: m.typeRef),
                                            offset: m.memberOffset ?? 0,
                                            byteSize: mSize)
                }
                let nm = die.name.isEmpty ? (die.tag == 0x13 ? "struct" : "union") : die.name
                let kind: DebugTypeKind = die.tag == 0x13
                    ? .structure(name: nm, byteSize: die.byteSize, fields: fields)
                    : .union(name: nm, byteSize: die.byteSize, fields: fields)
                types[id] = DebugTypeDescriptor(id: id, name: typeName(for: id), kind: kind, byteSize: die.byteSize)
            default:
                break
            }
        }

        // Map typedef/const/volatile DIE IDs to their resolved concrete type descriptor
        for id in order {
            guard let die = dies[id], [0x16, 0x26, 0x35, 0x37].contains(die.tag) else { continue }
            let (targetID, pref) = unwrap(id)
            if let targetID, let concrete = types[targetID] {
                types[id] = DebugTypeDescriptor(id: id, name: pref ?? concrete.name,
                                                kind: concrete.kind, byteSize: concrete.byteSize)
            }
        }

        // Helper to resolve scope PC range and enclosing subprogram/frameBase
        func pcRange(of die: RawDIE) -> (UInt32, UInt32)? {
            guard let lo = die.lowPC, let hiRaw = die.highPCRaw else { return nil }
            let hi = die.highPCIsOffset ? (lo &+ hiRaw) : hiRaw
            return hi > lo ? (lo, hi) : nil
        }

        func decodeFrameBase(_ expr: [UInt8]?) -> DebugFrameBaseRule {
            guard let expr, !expr.isEmpty else { return .none }
            let op = expr[0]
            if (0x50...0x6f).contains(op) {
                return .register(Int(op - 0x50))
            }
            if (0x70...0x8f).contains(op) {
                var er = Reader(b: expr, i: 1, end: expr.count)
                return .registerOffset(reg: Int(op - 0x70), offset: er.sleb() ?? 0)
            }
            if op == 0x9c { // DW_OP_call_frame_cfa
                return .cfa
            }
            return .none
        }

        func decodeLocation(_ die: RawDIE) -> DebugVariableLocation {
            if let expr = die.locationExpr, !expr.isEmpty {
                let op = expr[0]
                if op == 0x03 && expr.count >= 5 { // DW_OP_addr
                    let addr = UInt32(expr[1])
                        | (UInt32(expr[2]) << 8)
                        | (UInt32(expr[3]) << 16)
                        | (UInt32(expr[4]) << 24)
                    return .memory(addr)
                }
                if (0x50...0x6f).contains(op) { // DW_OP_reg0..31
                    return .register(Int(op - 0x50))
                }
                if op == 0x90 { // DW_OP_regx
                    var er = Reader(b: expr, i: 1, end: expr.count)
                    if let reg = er.uleb() { return .register(reg) }
                }
                if op == 0x91 { // DW_OP_fbreg
                    var er = Reader(b: expr, i: 1, end: expr.count)
                    if let off = er.sleb() { return .frameBaseOffset(off) }
                }
                if (0x70...0x8f).contains(op) { // DW_OP_breg0..31
                    var er = Reader(b: expr, i: 1, end: expr.count)
                    if let off = er.sleb() { return .registerOffset(reg: Int(op - 0x70), offset: off) }
                }
                return .unsupported(reason: "暂不支持该 DWARF 位置表达式（op=0x\(String(format: "%02X", op))）")
            }
            if die.hasLocationList {
                return .optimizedOut(reason: "变量仅在部分优化区间有效（位置列表不可恢复）")
            }
            return .optimizedOut(reason: "变量已被编译器优化，无可用寄存器或内存位置")
        }

        // Second pass: extract globals and locals (including shadowed lexical-block variables)
        for id in order {
            guard let die = dies[id], (die.tag == 0x34 || die.tag == 0x05), !die.name.isEmpty else { continue }
            let (concreteTypeID, _) = unwrap(die.typeRef)
            let resolvedTypeID = concreteTypeID ?? -1
            let tName = typeName(for: die.typeRef)
            let location = decodeLocation(die)

            // Walk ancestor chain to determine if global or local inside subprogram/lexical_block
            var enclosingFunc: RawDIE?
            var enclosingBlockRange: (UInt32, UInt32)?
            var blockDepth = 0
            var cur = die.parent
            while cur >= 0, let anc = dies[cur] {
                if anc.tag == 0x0b { // DW_TAG_lexical_block
                    blockDepth += 1
                    if enclosingBlockRange == nil { enclosingBlockRange = pcRange(of: anc) }
                } else if anc.tag == 0x2e { // DW_TAG_subprogram
                    enclosingFunc = anc
                    if enclosingBlockRange == nil { enclosingBlockRange = pcRange(of: anc) }
                    break
                }
                cur = anc.parent
            }

            if let fn = enclosingFunc {
                let range = enclosingBlockRange ?? pcRange(of: fn) ?? (0, 0)
                let fb = decodeFrameBase(fn.frameBaseExpr)
                let desc = DebugVariableDescriptor(
                    id: "local:\(fn.name):\(blockDepth):\(die.id):\(die.name)",
                    name: die.name,
                    typeID: resolvedTypeID,
                    typeName: tName,
                    isGlobal: false,
                    isParameter: die.tag == 0x05,
                    functionName: fn.name,
                    scopeDepth: blockDepth,
                    lowPC: range.0,
                    highPC: range.1,
                    declLine: die.declLine,
                    location: location,
                    frameBase: fb
                )
                locals.append(desc)
            } else {
                let desc = DebugVariableDescriptor(
                    id: "global:\(die.id):\(die.name)",
                    name: die.name,
                    typeID: resolvedTypeID,
                    typeName: tName,
                    isGlobal: true,
                    isParameter: false,
                    functionName: nil,
                    scopeDepth: 0,
                    lowPC: 0,
                    highPC: 0,
                    declLine: die.declLine,
                    location: location,
                    frameBase: .none
                )
                globals.append(desc)
            }
        }
    }
}

/// 按当前暂停点 PC、寄存器与安全内存读取回调，求值全部变量、结构体、数组与有限层指针。
public enum DebugVariableEvaluator {
    public typealias MemoryReader = (_ address: UInt32, _ count: Int) throws -> Data

    private enum ReadOutcome {
        case success(Data)
        case failure(String)
    }

    private final class ReadBudget {
        var bytesRead = 0
        let limit: Int
        var truncated = false

        init(limit: Int) { self.limit = limit }

        func read(_ address: UInt32, count: Int, reader: MemoryReader) -> ReadOutcome {
            guard count > 0 else { return .success(Data()) }
            guard isSafeByteRange(address, count: count) else {
                if (0x4000_0000...0x5FFF_FFFF).contains(address) || address >= 0xE000_0000 {
                    return .failure("地址 \(hex(address)) 位于外设/内核寄存器空间，禁止自动读取")
                }
                return .failure("地址 \(hex(address))（\(count) B）超出安全可读内存范围")
            }
            if bytesRead + count > limit {
                truncated = true
                return .failure("已达单次调试读取字节上限（\(limit) B）")
            }
            do {
                let data = try reader(address, count)
                guard data.count == count else {
                    return .failure("读取字节长度不足（期望 \(count) B，实际 \(data.count) B）")
                }
                bytesRead += count
                return .success(data)
            } catch {
                return .failure("内存读取失败（\(hex(address))）：\(error.localizedDescription)")
            }
        }
    }

    public static func isSafeByteRange(_ address: UInt32, count: Int) -> Bool {
        guard count > 0, count <= 1024 else { return false }
        let end64 = UInt64(address) + UInt64(count)
        return [Board.sram, Board.ccm, Board.flash].contains {
            UInt64(address) >= UInt64($0.lowerBound) && end64 <= UInt64($0.upperBound)
        }
    }

    public static func registerName(_ dwarfReg: Int) -> String? {
        switch dwarfReg {
        case 0...12: return "R\(dwarfReg)"
        case 13: return "SP"
        case 14: return "LR"
        case 15: return "PC"
        default: return nil
        }
    }

    private static func registerValue(_ dwarfReg: Int, registers: [String: UInt32]) -> UInt32? {
        guard let name = registerName(dwarfReg) else { return nil }
        return registers[name]
    }

    private static func resolveFrameBase(_ rule: DebugFrameBaseRule, registers: [String: UInt32]) -> UInt32? {
        switch rule {
        case .none:
            return nil
        case .register(let reg):
            return registerValue(reg, registers: registers)
        case .registerOffset(let reg, let off):
            guard let base = registerValue(reg, registers: registers) else { return nil }
            return UInt32(truncatingIfNeeded: Int64(base) + Int64(off))
        case .cfa:
            return registers["SP"]
        }
    }

    public static func evaluateAll(
        index: DebugTypeIndex,
        pc: UInt32,
        registers: [String: UInt32],
        pauseSequence: UInt64 = 0,
        limits: DebugEvaluationLimits = .init(),
        extraVariables: [DebugVariableDescriptor] = [],
        readBytes: MemoryReader
    ) -> DebugVariableEvaluationResult {
        let budget = ReadBudget(limit: limits.maxTotalBytes)
        let scopedLocals = index.localsInScope(atPC: pc)
        let evalLocals = scopedLocals.map { item in
            evaluateVariable(item.descriptor, index: index, registers: registers,
                             limits: limits, budget: budget,
                             scopeLabel: item.descriptor.scopeDepth > 0 ? "块层级 \(item.descriptor.scopeDepth)" : "函数局部",
                             isShadowed: item.isShadowed, readBytes: readBytes)
        } + extraVariables.filter { !$0.isGlobal }.map { desc in
            evaluateVariable(desc, index: index, registers: registers,
                             limits: limits, budget: budget,
                             scopeLabel: desc.scopeDepth > 0 ? "块层级 \(desc.scopeDepth)" : "函数局部",
                             isShadowed: false, readBytes: readBytes)
        }
        let evalGlobals = (index.globals + extraVariables.filter(\.isGlobal)).map { desc in
            evaluateVariable(desc, index: index, registers: registers,
                             limits: limits, budget: budget,
                             scopeLabel: "全局", isShadowed: false, readBytes: readBytes)
        }
        return DebugVariableEvaluationResult(
            globals: evalGlobals,
            locals: evalLocals,
            bytesRead: budget.bytesRead,
            byteBudget: limits.maxTotalBytes,
            budgetTruncated: budget.truncated,
            pauseSequence: pauseSequence
        )
    }

    /// 显式按数组下标读取单个元素；越界时返回 `.unavailable`（严禁返回零值）。
    public static func evaluateArrayElement(
        name: String,
        baseAddress: UInt32,
        elementTypeID: Int,
        declaredCount: Int,
        index elementIndex: Int,
        typeIndex: DebugTypeIndex,
        limits: DebugEvaluationLimits = .init(),
        readBytes: MemoryReader
    ) -> DebugEvaluatedVariable {
        let elemType = typeIndex.types[elementTypeID]
        let elemTypeName = elemType?.name ?? "uint32_t"
        guard elementIndex >= 0 && elementIndex < declaredCount else {
            return DebugEvaluatedVariable(
                id: "\(name)[\(elementIndex)]",
                name: "\(name)[\(elementIndex)]",
                displayPath: "\(name)[\(elementIndex)]",
                typeName: elemTypeName,
                address: nil,
                byteSize: elemType?.byteSize ?? 0,
                state: .unavailable(reason: "数组下标越界（index=\(elementIndex)，有效范围 0..<\(declaredCount)）"),
                isReadOnly: true
            )
        }
        let elemSize = max(1, elemType?.byteSize ?? 4)
        let elemAddr = baseAddress &+ UInt32(elementIndex * elemSize)
        let budget = ReadBudget(limit: limits.maxTotalBytes)
        return evaluateAtAddress(
            id: "\(name)[\(elementIndex)]",
            name: "\(name)[\(elementIndex)]",
            displayPath: "\(name)[\(elementIndex)]",
            address: elemAddr,
            typeID: elementTypeID,
            fallbackTypeName: elemTypeName,
            index: typeIndex,
            depth: 0,
            pointerHops: 0,
            visitedPointers: [],
            limits: limits,
            budget: budget,
            scopeLabel: nil,
            isShadowed: false,
            readBytes: readBytes
        )
    }

    private static func evaluateVariable(
        _ desc: DebugVariableDescriptor,
        index: DebugTypeIndex,
        registers: [String: UInt32],
        limits: DebugEvaluationLimits,
        budget: ReadBudget,
        scopeLabel: String?,
        isShadowed: Bool,
        readBytes: MemoryReader
    ) -> DebugEvaluatedVariable {
        switch desc.location {
        case .memory(let addr):
            return evaluateAtAddress(
                id: desc.id, name: desc.name, displayPath: desc.name,
                address: addr, typeID: desc.typeID, fallbackTypeName: desc.typeName,
                index: index, depth: 0, pointerHops: 0, visitedPointers: [],
                limits: limits, budget: budget, scopeLabel: scopeLabel,
                isShadowed: isShadowed, readBytes: readBytes
            )
        case .frameBaseOffset(let offset):
            guard let fb = resolveFrameBase(desc.frameBase, registers: registers) else {
                return DebugEvaluatedVariable(
                    id: desc.id, name: desc.name, displayPath: desc.name,
                    typeName: desc.typeName, address: nil, byteSize: 0,
                    state: .unavailable(reason: "无法恢复栈帧基址（缺少帧寄存器）"),
                    isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                )
            }
            let addr = UInt32(truncatingIfNeeded: Int64(fb) + Int64(offset))
            return evaluateAtAddress(
                id: desc.id, name: desc.name, displayPath: desc.name,
                address: addr, typeID: desc.typeID, fallbackTypeName: desc.typeName,
                index: index, depth: 0, pointerHops: 0, visitedPointers: [],
                limits: limits, budget: budget, scopeLabel: scopeLabel,
                isShadowed: isShadowed, readBytes: readBytes
            )
        case .registerOffset(let reg, let offset):
            guard let base = registerValue(reg, registers: registers) else {
                return DebugEvaluatedVariable(
                    id: desc.id, name: desc.name, displayPath: desc.name,
                    typeName: desc.typeName, address: nil, byteSize: 0,
                    state: .unavailable(reason: "无法读取基址寄存器 R\(reg)"),
                    isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                )
            }
            let addr = UInt32(truncatingIfNeeded: Int64(base) + Int64(offset))
            return evaluateAtAddress(
                id: desc.id, name: desc.name, displayPath: desc.name,
                address: addr, typeID: desc.typeID, fallbackTypeName: desc.typeName,
                index: index, depth: 0, pointerHops: 0, visitedPointers: [],
                limits: limits, budget: budget, scopeLabel: scopeLabel,
                isShadowed: isShadowed, readBytes: readBytes
            )
        case .register(let reg):
            guard let regName = registerName(reg), let rawVal = registers[regName] else {
                return DebugEvaluatedVariable(
                    id: desc.id, name: desc.name, displayPath: desc.name,
                    typeName: desc.typeName, address: nil, byteSize: 0,
                    state: .unavailable(reason: "寄存器 R\(reg) 不可用"),
                    isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                )
            }
            let state = decodeScalarFromUInt32(rawVal, type: index.types[desc.typeID])
            return DebugEvaluatedVariable(
                id: desc.id, name: desc.name, displayPath: desc.name,
                typeName: desc.typeName, address: nil, registerName: regName,
                byteSize: index.types[desc.typeID]?.byteSize ?? 4,
                state: state, isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
            )
        case .optimizedOut(let reason), .unsupported(let reason):
            return DebugEvaluatedVariable(
                id: desc.id, name: desc.name, displayPath: desc.name,
                typeName: desc.typeName, address: nil, byteSize: 0,
                state: .unavailable(reason: reason),
                isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
            )
        }
    }

    private static func evaluateAtAddress(
        id: String,
        name: String,
        displayPath: String,
        address: UInt32,
        typeID: Int,
        fallbackTypeName: String,
        index: DebugTypeIndex,
        depth: Int,
        pointerHops: Int,
        visitedPointers: Set<UInt32>,
        limits: DebugEvaluationLimits,
        budget: ReadBudget,
        scopeLabel: String?,
        isShadowed: Bool,
        readBytes: MemoryReader
    ) -> DebugEvaluatedVariable {
        guard let type = index.types[typeID] else {
            return DebugEvaluatedVariable(
                id: id, name: name, displayPath: displayPath, typeName: fallbackTypeName,
                address: address, byteSize: 0,
                state: .unavailable(reason: "缺少 DWARF 类型定义"),
                isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
            )
        }

        switch type.kind {
        case .signedInt(let bits):
            let n = max(1, min(8, bits / 8))
            switch budget.read(address, count: n, reader: readBytes) {
            case .failure(let reason):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: n, state: .unavailable(reason: reason),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            case .success(let data):
                let raw = decodeUnsignedLE(data)
                let signed = signExtend(raw, bits: bits)
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: n,
                                              state: .scalarSigned(signed, raw: raw, bits: bits),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }

        case .unsignedInt(let bits):
            let n = max(1, min(8, bits / 8))
            switch budget.read(address, count: n, reader: readBytes) {
            case .failure(let reason):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: n, state: .unavailable(reason: reason),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            case .success(let data):
                let raw = decodeUnsignedLE(data)
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: n,
                                              state: .scalarUnsigned(raw, bits: bits),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }

        case .boolean:
            switch budget.read(address, count: 1, reader: readBytes) {
            case .failure(let reason):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 1, state: .unavailable(reason: reason),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            case .success(let data):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 1, state: .boolean(data[0] != 0),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }

        case .float32:
            switch budget.read(address, count: 4, reader: readBytes) {
            case .failure(let reason):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 4, state: .unavailable(reason: reason),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            case .success(let data):
                let raw = UInt32(truncatingIfNeeded: decodeUnsignedLE(data))
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 4,
                                              state: .float32(Float(bitPattern: raw), raw: raw),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }

        case .pointer(let targetTypeID, let targetName):
            switch budget.read(address, count: 4, reader: readBytes) {
            case .failure(let reason):
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 4, state: .unavailable(reason: reason),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            case .success(let data):
                let targetAddr = UInt32(truncatingIfNeeded: decodeUnsignedLE(data))
                if targetAddr == 0 {
                    return DebugEvaluatedVariable(
                        id: id, name: name, displayPath: displayPath, typeName: type.name,
                        address: address, byteSize: 4,
                        state: .pointer(address: 0, isNull: true, cycleDetected: false, depthTruncated: false),
                        children: [], isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                    )
                }
                if visitedPointers.contains(targetAddr) {
                    return DebugEvaluatedVariable(
                        id: id, name: name, displayPath: displayPath, typeName: type.name,
                        address: address, byteSize: 4,
                        state: .pointer(address: targetAddr, isNull: false, cycleDetected: true, depthTruncated: false),
                        children: [], isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                    )
                }
                if pointerHops >= limits.maxPointerHops || depth >= limits.maxDepth {
                    return DebugEvaluatedVariable(
                        id: id, name: name, displayPath: displayPath, typeName: type.name,
                        address: address, byteSize: 4,
                        state: .pointer(address: targetAddr, isNull: false, cycleDetected: false, depthTruncated: true),
                        children: [], isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                    )
                }
                var nextVisited = visitedPointers
                nextVisited.insert(targetAddr)
                let derefChildren: [DebugEvaluatedVariable]
                if let targetTypeID {
                    let deref = evaluateAtAddress(
                        id: "\(id)->*",
                        name: "*\(name)",
                        displayPath: "*(\(displayPath))",
                        address: targetAddr,
                        typeID: targetTypeID,
                        fallbackTypeName: targetName,
                        index: index,
                        depth: depth + 1,
                        pointerHops: pointerHops + 1,
                        visitedPointers: nextVisited,
                        limits: limits,
                        budget: budget,
                        scopeLabel: nil,
                        isShadowed: false,
                        readBytes: readBytes
                    )
                    derefChildren = [deref]
                } else {
                    derefChildren = []
                }
                return DebugEvaluatedVariable(
                    id: id, name: name, displayPath: displayPath, typeName: type.name,
                    address: address, byteSize: 4,
                    state: .pointer(address: targetAddr, isNull: false, cycleDetected: false, depthTruncated: false),
                    children: derefChildren, isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed
                )
            }

        case .array(let elementTypeID, let count):
            guard count > 0 else {
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: 0,
                                              state: .unavailable(reason: "数组长度未知"),
                                              isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }
            if depth >= limits.maxDepth {
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: type.byteSize,
                                              state: .aggregate(summary: "[\(count) 项 · 已达最大展开深度]"),
                                              children: [], isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }
            let elemSize = max(1, index.types[elementTypeID]?.byteSize ?? 4)
            let visibleCount = min(count, limits.maxArrayElements)
            var children: [DebugEvaluatedVariable] = []
            for idx in 0..<visibleCount {
                let elemAddr = address &+ UInt32(idx * elemSize)
                let child = evaluateAtAddress(
                    id: "\(id)[\(idx)]",
                    name: "[\(idx)]",
                    displayPath: "\(displayPath)[\(idx)]",
                    address: elemAddr,
                    typeID: elementTypeID,
                    fallbackTypeName: index.types[elementTypeID]?.name ?? "elem",
                    index: index,
                    depth: depth + 1,
                    pointerHops: pointerHops,
                    visitedPointers: visitedPointers,
                    limits: limits,
                    budget: budget,
                    scopeLabel: nil,
                    isShadowed: false,
                    readBytes: readBytes
                )
                children.append(child)
            }
            let summary = visibleCount < count ? "[\(visibleCount)/\(count) 项]" : "[\(count) 项]"
            return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                          address: address, byteSize: type.byteSize,
                                          state: .aggregate(summary: summary),
                                          children: children, isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)

        case .structure(let sName, let sSize, let fields), .union(let sName, let sSize, let fields):
            if depth >= limits.maxDepth {
                return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                              address: address, byteSize: sSize,
                                              state: .aggregate(summary: "{\(fields.count) 成员 · 已达最大展开深度}"),
                                              children: [], isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
            }
            var nextVisited = visitedPointers
            nextVisited.insert(address)
            let children = fields.map { field in
                let memberAddr = address &+ UInt32(field.offset)
                return evaluateAtAddress(
                    id: "\(id).\(field.name)",
                    name: field.name,
                    displayPath: "\(displayPath).\(field.name)",
                    address: memberAddr,
                    typeID: field.typeID,
                    fallbackTypeName: field.typeName,
                    index: index,
                    depth: depth + 1,
                    pointerHops: pointerHops,
                    visitedPointers: nextVisited,
                    limits: limits,
                    budget: budget,
                    scopeLabel: nil,
                    isShadowed: false,
                    readBytes: readBytes
                )
            }
            return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                          address: address, byteSize: sSize,
                                          state: .aggregate(summary: "\(sName) {\(fields.count) 成员 · \(sSize) B}"),
                                          children: children, isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)

        case .void, .unknown:
            return DebugEvaluatedVariable(id: id, name: name, displayPath: displayPath, typeName: type.name,
                                          address: address, byteSize: type.byteSize,
                                          state: .unavailable(reason: "不支持的类型布局"),
                                          isReadOnly: true, scopeLabel: scopeLabel, isShadowed: isShadowed)
        }
    }

    private static func decodeUnsignedLE(_ data: Data) -> UInt64 {
        var value: UInt64 = 0
        for (i, byte) in data.enumerated() where i < 8 {
            value |= UInt64(byte) << (8 * i)
        }
        return value
    }

    private static func signExtend(_ raw: UInt64, bits: Int) -> Int64 {
        let clamped = max(1, min(64, bits))
        if clamped == 64 { return Int64(bitPattern: raw) }
        let mask = UInt64(1) << (clamped - 1)
        let masked = raw & ((UInt64(1) << clamped) - 1)
        if (masked & mask) != 0 {
            return Int64(bitPattern: masked | (~UInt64(0) << clamped))
        }
        return Int64(bitPattern: masked)
    }

    private static func decodeScalarFromUInt32(_ raw: UInt32, type: DebugTypeDescriptor?) -> DebugValueState {
        guard let type else { return .scalarUnsigned(UInt64(raw), bits: 32) }
        switch type.kind {
        case .signedInt(let bits):
            return .scalarSigned(signExtend(UInt64(raw), bits: min(bits, 32)), raw: UInt64(raw), bits: min(bits, 32))
        case .unsignedInt(let bits):
            return .scalarUnsigned(UInt64(raw), bits: min(bits, 32))
        case .boolean:
            return .boolean(raw != 0)
        case .float32:
            return .float32(Float(bitPattern: raw), raw: raw)
        case .pointer:
            return .pointer(address: raw, isNull: raw == 0, cycleDetected: false, depthTruncated: false)
        default:
            return .scalarUnsigned(UInt64(raw), bits: 32)
        }
    }
}

public extension LabSession {
    /// 按当前暂停点安全读取给定字节段（支持非 4 字节对齐的 1/2 字节结构体成员，底层自动对齐字读并切片，严禁访问外设 MMIO）。
    func debugReadSafeBytes(_ address: UInt32, count: Int) throws -> Data {
        guard !running else { throw LabFailure("请先暂停固件。") }
        guard DebugVariableEvaluator.isSafeByteRange(address, count: count) else {
            throw LabFailure("地址 \(hex(address))（\(count) B）不在安全可读的 Flash / SRAM / CCM 范围内。")
        }
        let alignedStart = address & ~3
        let end = address &+ UInt32(count)
        let alignedEnd = (end &+ 3) & ~3
        let totalWords = Int((alignedEnd - alignedStart) / 4)
        let wordAddrs = (0..<totalWords).map { alignedStart &+ UInt32($0 * 4) }
        let words = try readWords(wordAddrs)
        var raw = Data(capacity: totalWords * 4)
        for word in words {
            withUnsafeBytes(of: word.littleEndian) { raw.append(contentsOf: $0) }
        }
        let dropHead = Int(address - alignedStart)
        return raw.subdata(in: dropHead..<(dropHead + count))
    }

    /// 按当前暂停点 PC 与寄存器求值 DWARF 类型索引中的局部变量、全局变量、结构体、数组与有限层指针。
    func evaluateDebugVariables(
        typeIndex: DebugTypeIndex,
        pc: UInt32,
        registers: [String: UInt32],
        limits: DebugEvaluationLimits = .init(),
        extraVariables: [DebugVariableDescriptor] = []
    ) throws -> DebugVariableEvaluationResult {
        guard !running else { throw LabFailure("请先暂停固件。") }
        return DebugVariableEvaluator.evaluateAll(
            index: typeIndex,
            pc: pc,
            registers: registers,
            pauseSequence: pauseSequence,
            limits: limits,
            extraVariables: extraVariables
        ) { addr, count in
            try self.debugReadSafeBytes(addr, count: count)
        }
    }
}
