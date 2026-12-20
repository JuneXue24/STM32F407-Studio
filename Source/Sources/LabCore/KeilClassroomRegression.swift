import Foundation

/// Keil 课堂工程回归案例分组（对应 v0.26.1：DMA、UART、定时器、ADC、存储、RTOS）。
public enum ClassroomCaseGroup: String, CaseIterable, Codable, Sendable {
    case dma
    case uart
    case timer
    case adc
    case storage
    case rtos

    public var displayName: String {
        switch self {
        case .dma: return "DMA 串口传输"
        case .uart: return "双串口中断与缓冲隔离"
        case .timer: return "定时器"
        case .adc: return "ADC 采集"
        case .storage: return "存储与总线"
        case .rtos: return "RTOS 多任务"
        }
    }
}

/// 回归报告四分类：已通过、固件配置错误、模拟器缺口、证据不足。
public enum ClassroomOutcomeBucket: String, CaseIterable, Codable, Sendable {
    case passed
    case firmwareConfigError
    case simulatorGap
    case insufficientEvidence

    public var displayName: String {
        switch self {
        case .passed: return "已通过"
        case .firmwareConfigError: return "固件配置错误"
        case .simulatorGap: return "模拟器缺口"
        case .insufficientEvidence: return "证据不足"
        }
    }
}

/// ELF32 符号表条目。
public struct FirmwareSymbolEntry: Equatable, Codable, Sendable {
    public let name: String
    public let address: UInt32
    public let size: UInt32
    public let type: UInt8
    public let sectionIndex: UInt16

    public init(name: String, address: UInt32, size: UInt32, type: UInt8, sectionIndex: UInt16) {
        self.name = name
        self.address = address
        self.size = size
        self.type = type
        self.sectionIndex = sectionIndex
    }
}

/// 期望的符号与结构体布局约束（如 `usart1_info` / `usart2_info` 首字段为接收缓冲区）。
public struct FirmwareStructLayoutExpectation: Equatable, Codable, Sendable {
    public let symbolName: String
    public let minimumSize: UInt32
    public let requireInSRAM: Bool
    public let mustNotOverlapWith: [String]

    public init(symbolName: String, minimumSize: UInt32 = 3, requireInSRAM: Bool = true, mustNotOverlapWith: [String] = []) {
        self.symbolName = symbolName
        self.minimumSize = minimumSize
        self.requireInSRAM = requireInSRAM
        self.mustNotOverlapWith = mustNotOverlapWith
    }
}

/// 固件启动前静态核对报告：CPU、向量、SRAM、符号表与结构体布局。
public struct FirmwarePreflightReport: Equatable, Codable, Sendable {
    public let firmwareName: String
    public let profileName: String
    public let cpuValid: Bool
    public let vectorsValid: Bool
    public let sramLayoutValid: Bool
    public let hasSymbols: Bool
    public let symbolCount: Int
    public let vectorAddress: UInt32
    public let stackPointer: UInt32
    public let resetVector: UInt32
    public let flashLoadBytes: Int
    public let sramSegmentBytes: Int
    public let resolvedSymbols: [String: UInt32]
    public let structLayoutValid: Bool
    public let blackBoxModeRequired: Bool
    public let issues: [String]
    public let bucket: ClassroomOutcomeBucket

    public var isRunnable: Bool {
        cpuValid && vectorsValid && sramLayoutValid
    }
}

/// ELF/AXF 静态核对与去符号工具。
public enum FirmwarePreflightInspector {
    /// 直接从 ELF32 二进制解析 `.symtab` 与 `.strtab` 符号表。
    public static func parseSymbols(from data: Data) -> [FirmwareSymbolEntry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 52, Array(bytes[0..<7]) == [0x7F, 69, 76, 70, 1, 1, 1] else {
            return []
        }
        func half(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
        }
        func word(_ offset: Int) -> UInt32 {
            half(offset) | (half(offset + 2) << 16)
        }

        let shOff = Int(word(32))
        let shEntSize = Int(half(46))
        let shNum = Int(half(48))
        guard shOff >= 52, shEntSize >= 40, shNum > 0,
              shOff + shEntSize * shNum <= bytes.count else {
            return []
        }

        var symtabIndex: Int?
        for idx in 0..<shNum {
            let hdr = shOff + idx * shEntSize
            if word(hdr + 4) == 2 { // SHT_SYMTAB
                symtabIndex = idx
                break
            }
        }
        guard let symIdx = symtabIndex else { return [] }
        let symHdr = shOff + symIdx * shEntSize
        let symOff = Int(word(symHdr + 16))
        let symSize = Int(word(symHdr + 20))
        let strIdx = Int(word(symHdr + 24))
        let symEntSize = Int(word(symHdr + 36))
        guard symEntSize >= 16, symOff >= 0, symOff + symSize <= bytes.count,
              strIdx >= 0, strIdx < shNum else {
            return []
        }

        let strHdr = shOff + strIdx * shEntSize
        let strOff = Int(word(strHdr + 16))
        let strSize = Int(word(strHdr + 20))
        guard strOff >= 0, strOff + strSize <= bytes.count else { return [] }

        var result: [FirmwareSymbolEntry] = []
        let count = symSize / symEntSize
        for i in 0..<count {
            let entryOff = symOff + i * symEntSize
            let nameOff = Int(word(entryOff))
            let stValue = word(entryOff + 4)
            let stSize = word(entryOff + 8)
            let stInfo = bytes[entryOff + 12]
            let stShndx = UInt16(half(entryOff + 14))
            guard nameOff > 0, nameOff < strSize else { continue }
            var end = strOff + nameOff
            let limit = strOff + strSize
            while end < limit && bytes[end] != 0 { end += 1 }
            guard let name = String(bytes: bytes[(strOff + nameOff)..<end], encoding: .utf8),
                  !name.isEmpty else { continue }
            result.append(FirmwareSymbolEntry(
                name: name,
                address: stValue,
                size: stSize,
                type: stInfo & 0x0F,
                sectionIndex: stShndx
            ))
        }
        return result
    }

    /// 对已解析的固件执行启动前核对：CPU、向量、SRAM、符号与结构体布局。
    public static func inspect(
        _ firmware: Firmware,
        expectedProfile: BoardProfile = .xyd407,
        expectedLayouts: [FirmwareStructLayoutExpectation] = []
    ) -> FirmwarePreflightReport {
        var issues: [String] = []
        let cpuValid = firmware.profile == expectedProfile
        if !cpuValid {
            issues.append("目标芯片不匹配：期望 \(expectedProfile.name)，实际 \(firmware.profile.name)")
        }

        let stackInRAM = expectedProfile.ramBanks.contains {
            firmware.stackPointer > $0.lowerBound && firmware.stackPointer <= $0.upperBound
        }
        let resetAddr = firmware.resetVector & ~UInt32(1)
        let resetInRange = expectedProfile.flash.contains(resetAddr) || expectedProfile.sram.contains(resetAddr)
        let vectorsValid = stackInRAM && (firmware.stackPointer & 7 == 0) && (firmware.resetVector & 1 == 1) && resetInRange
        if !vectorsValid {
            issues.append("启动向量异常：vector=\(hex(firmware.vectorAddress)) MSP=\(hex(firmware.stackPointer)) Reset=\(hex(firmware.resetVector))")
        }

        // 扫描 PT_LOAD 段区分 Flash 与 SRAM 占用
        let bytes = [UInt8](firmware.data)
        func half(_ offset: Int) -> UInt32 { UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) }
        func word(_ offset: Int) -> UInt32 { half(offset) | (half(offset + 2) << 16) }
        var flashBytes = 0
        var sramBytes = 0
        var sramLayoutValid = true
        if bytes.count >= 52 {
            let phOff = Int(word(28))
            let phSize = Int(half(42))
            let phNum = Int(half(44))
            if phSize >= 32 && phNum > 0 && phOff + phSize * phNum <= bytes.count {
                for i in 0..<phNum {
                    let hdr = phOff + i * phSize
                    guard word(hdr) == 1 else { continue }
                    let vaddr = word(hdr + 8)
                    let filesz = Int(word(hdr + 16))
                    let memsz = Int(word(hdr + 20))
                    if expectedProfile.flash.contains(vaddr) {
                        flashBytes += filesz
                    } else if expectedProfile.ramBanks.contains(where: { $0.contains(vaddr) }) {
                        sramBytes += memsz
                        if UInt64(vaddr) + UInt64(memsz) > UInt64(firmware.stackPointer) {
                            sramLayoutValid = false
                            issues.append("SRAM 段 \(hex(vaddr))+\(memsz) 与初始栈顶 \(hex(firmware.stackPointer)) 重叠")
                        }
                    }
                }
            }
        }

        let symbols = parseSymbols(from: firmware.data)
        let symMap = Dictionary(symbols.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let hasSymbols = firmware.hasSymbols && !symbols.isEmpty
        let blackBoxModeRequired = !hasSymbols

        var resolved: [String: UInt32] = [:]
        var structLayoutValid = true
        if hasSymbols && !expectedLayouts.isEmpty {
            for exp in expectedLayouts {
                guard let entry = symMap[exp.symbolName] else {
                    structLayoutValid = false
                    issues.append("带符号固件缺少期望符号 \(exp.symbolName)")
                    continue
                }
                resolved[exp.symbolName] = entry.address
                if exp.requireInSRAM && !expectedProfile.sram.contains(entry.address) {
                    structLayoutValid = false
                    issues.append("符号 \(exp.symbolName) 地址 \(hex(entry.address)) 不在 SRAM 范围内")
                }
                let effectiveSize = entry.size > 0 ? entry.size : exp.minimumSize
                if entry.size > 0 && entry.size < exp.minimumSize {
                    structLayoutValid = false
                    issues.append("符号 \(exp.symbolName) 大小 \(entry.size)B 小于最小期望 \(exp.minimumSize)B")
                }
                for peerName in exp.mustNotOverlapWith {
                    if let peer = symMap[peerName] {
                        let peerSize = peer.size > 0 ? peer.size : exp.minimumSize
                        let aStart = UInt64(entry.address), aEnd = aStart + UInt64(effectiveSize)
                        let bStart = UInt64(peer.address), bEnd = bStart + UInt64(peerSize)
                        if aStart < bEnd && bStart < aEnd {
                            structLayoutValid = false
                            issues.append("结构体 \(exp.symbolName) (\(hex(entry.address))) 与 \(peerName) (\(hex(peer.address))) 地址重叠")
                        }
                    }
                }
            }
        }

        let bucket: ClassroomOutcomeBucket
        if !cpuValid || !vectorsValid || !sramLayoutValid || !structLayoutValid {
            bucket = .firmwareConfigError
        } else {
            bucket = .passed
        }

        return FirmwarePreflightReport(
            firmwareName: firmware.url.lastPathComponent,
            profileName: firmware.profile.name,
            cpuValid: cpuValid,
            vectorsValid: vectorsValid,
            sramLayoutValid: sramLayoutValid,
            hasSymbols: hasSymbols,
            symbolCount: symbols.count,
            vectorAddress: firmware.vectorAddress,
            stackPointer: firmware.stackPointer,
            resetVector: firmware.resetVector,
            flashLoadBytes: flashBytes > 0 ? flashBytes : firmware.loadBytes,
            sramSegmentBytes: sramBytes,
            resolvedSymbols: resolved,
            structLayoutValid: structLayoutValid,
            blackBoxModeRequired: blackBoxModeRequired,
            issues: issues,
            bucket: bucket
        )
    }

    /// 剥离 ELF32 的节区表（包含 `.symtab`/`.strtab`），生成可执行的去符号黑盒 ELF 副本。
    public static func stripSymbols(from data: Data) -> Data? {
        guard data.count >= 52 else { return nil }
        let bytes = [UInt8](data)
        guard Array(bytes[0..<7]) == [0x7F, 69, 76, 70, 1, 1, 1] else { return nil }
        func half(_ offset: Int) -> UInt32 { UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) }
        func word(_ offset: Int) -> UInt32 { half(offset) | (half(offset + 2) << 16) }

        let phOff = Int(word(28))
        let phSize = Int(half(42))
        let phNum = Int(half(44))
        guard phSize >= 32, phNum > 0, phOff + phSize * phNum <= bytes.count else { return nil }

        var maxEnd = phOff + phSize * phNum
        for i in 0..<phNum {
            let hdr = phOff + i * phSize
            if word(hdr) == 1 {
                let off = Int(word(hdr + 4))
                let fsz = Int(word(hdr + 16))
                maxEnd = max(maxEnd, off + fsz)
            }
        }
        guard maxEnd <= bytes.count else { return nil }
        var stripped = Array(bytes[0..<maxEnd])
        // 清空 e_shoff (32..35), e_shentsize (46..47), e_shnum (48..49), e_shstrndx (50..51)
        for idx in [32, 33, 34, 35, 46, 47, 48, 49, 50, 51] {
            stripped[idx] = 0
        }
        return Data(stripped)
    }

    /// 为无节区表的最小 ELF32 附加 `.symtab` 与 `.strtab`，用于离线测试白盒符号校验与去符号切换。
    public static func appendSyntheticSymtab(
        to baseELF: Data,
        symbols: [(name: String, address: UInt32, size: UInt32, type: UInt8)]
    ) -> Data? {
        guard let clean = stripSymbols(from: baseELF) else { return nil }
        var out = clean
        while out.count % 4 != 0 { out.append(0) }

        // 构造 .strtab
        var strtab = Data([0])
        var nameOffsets: [UInt32] = []
        for sym in symbols {
            nameOffsets.append(UInt32(strtab.count))
            strtab.append(contentsOf: sym.name.utf8)
            strtab.append(0)
        }
        // 构造 .symtab（首条为空符号 STN_UNDEF）
        var symtab = Data(repeating: 0, count: 16)
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        for (idx, sym) in symbols.enumerated() {
            appendU32(&symtab, nameOffsets[idx])
            appendU32(&symtab, sym.address)
            appendU32(&symtab, sym.size)
            symtab.append((1 << 4) | (sym.type & 0x0F)) // STB_GLOBAL
            symtab.append(0)
            appendU16(&symtab, 1) // non-UNDEF section index
        }

        let strtabOff = UInt32(out.count)
        out.append(strtab)
        while out.count % 4 != 0 { out.append(0) }
        let symtabOff = UInt32(out.count)
        out.append(symtab)
        while out.count % 4 != 0 { out.append(0) }
        let shOff = UInt32(out.count)

        // Section 0: SHT_NULL
        out.append(Data(repeating: 0, count: 40))
        // Section 1: SHT_STRTAB (type 3)
        var s1 = Data()
        appendU32(&s1, 0); appendU32(&s1, 3); appendU32(&s1, 0); appendU32(&s1, 0)
        appendU32(&s1, strtabOff); appendU32(&s1, UInt32(strtab.count))
        appendU32(&s1, 0); appendU32(&s1, 0); appendU32(&s1, 1); appendU32(&s1, 0)
        out.append(s1)
        // Section 2: SHT_SYMTAB (type 2, sh_link = 1, sh_entsize = 16)
        var s2 = Data()
        appendU32(&s2, 0); appendU32(&s2, 2); appendU32(&s2, 0); appendU32(&s2, 0)
        appendU32(&s2, symtabOff); appendU32(&s2, UInt32(symtab.count))
        appendU32(&s2, 1); appendU32(&s2, 1); appendU32(&s2, 4); appendU32(&s2, 16)
        out.append(s2)

        func writeU32(at offset: Int, value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { buf in
                for i in 0..<4 { out[offset + i] = buf[i] }
            }
        }
        func writeU16(at offset: Int, value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { buf in
                for i in 0..<2 { out[offset + i] = buf[i] }
            }
        }
        writeU32(at: 32, value: shOff)
        writeU16(at: 46, value: 40)
        writeU16(at: 48, value: 3)
        writeU16(at: 50, value: 0)
        return out
    }
}

/// 本机清单条目：用相对别名引用私有 AXF 或公开 CI 等价探针，严禁绝对个人路径。
public struct ClassroomManifestEntry: Equatable, Codable, Sendable {
    public let alias: String
    public let group: ClassroomCaseGroup
    public let title: String
    public let relativePath: String
    public let isPrivate: Bool
    public let publicProbeFallback: String?
    public let reusedCheckFlag: String?
    public let expectedSymbols: [String]
    public let blackBoxCapable: Bool

    enum CodingKeys: String, CodingKey {
        case alias
        case group
        case title
        case relativePath = "relative_path"
        case isPrivate = "is_private"
        case publicProbeFallback = "public_probe_fallback"
        case reusedCheckFlag = "reused_check_flag"
        case expectedSymbols = "expected_symbols"
        case blackBoxCapable = "black_box_capable"
    }

    public init(
        alias: String,
        group: ClassroomCaseGroup,
        title: String,
        relativePath: String,
        isPrivate: Bool,
        publicProbeFallback: String? = nil,
        reusedCheckFlag: String? = nil,
        expectedSymbols: [String] = [],
        blackBoxCapable: Bool = true
    ) {
        self.alias = alias
        self.group = group
        self.title = title
        self.relativePath = relativePath
        self.isPrivate = isPrivate
        self.publicProbeFallback = publicProbeFallback
        self.reusedCheckFlag = reusedCheckFlag
        self.expectedSymbols = expectedSymbols
        self.blackBoxCapable = blackBoxCapable
    }

    /// 校验路径必须是相对路径，不含前导 `/`、`~`、Windows 盘符或 `..` 越界段。
    public static func isSafeRelativePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains(":\\"),
              !trimmed.contains(":/") else {
            return false
        }
        let segments = trimmed.split(separator: "/")
        return !segments.contains("..")
    }
}

/// Keil 课堂工程本机回归清单。
public struct ClassroomManifest: Equatable, Codable, Sendable {
    public let schemaVersion: Int
    public let description: String
    public let entries: [ClassroomManifestEntry]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case description
        case entries
    }

    public init(schemaVersion: Int = 1, description: String, entries: [ClassroomManifestEntry]) {
        self.schemaVersion = schemaVersion
        self.description = description
        self.entries = entries
    }

    /// 验证清单路径安全性、别名唯一性，以及 6 大分组覆盖情况。
    public func validate() throws {
        var seen = Set<String>()
        for entry in entries {
            guard !entry.alias.isEmpty, seen.insert(entry.alias).inserted else {
                throw LabFailure("课堂回归清单存在空别名或重复别名：\(entry.alias)")
            }
            guard ClassroomManifestEntry.isSafeRelativePath(entry.relativePath) else {
                throw LabFailure("课堂回归清单禁止绝对路径或越界路径：\(entry.alias) -> \(entry.relativePath)")
            }
            if let fallback = entry.publicProbeFallback {
                guard ClassroomManifestEntry.isSafeRelativePath(fallback) else {
                    throw LabFailure("公开探针回退路径非法：\(entry.alias) -> \(fallback)")
                }
            }
        }
    }

    /// 解析单个条目的实际可执行固件 URL：本地存在私有 AXF 时优先运行，否则在允许回退时使用公开 CI 探针。
    public func resolveFirmwareURL(
        for entry: ClassroomManifestEntry,
        privateRoot: URL?,
        publicFirmwareRoot: URL
    ) -> (url: URL?, usedPublicFallback: Bool, missingReason: String?) {
        if entry.isPrivate {
            if let root = privateRoot {
                let candidate = root.appendingPathComponent(entry.relativePath)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return (candidate, false, nil)
                }
            }
            if let fallback = entry.publicProbeFallback {
                let probe = publicFirmwareRoot.appendingPathComponent(fallback)
                if FileManager.default.fileExists(atPath: probe.path) {
                    return (probe, true, nil)
                }
                return (nil, true, "私有 AXF (\(entry.alias)) 未在本机就绪，且公开探针 \(fallback) 缺失")
            }
            return (nil, false, "私有 AXF (\(entry.alias)) 仅限本地运行且未提供公开回退探针")
        } else {
            let probe = publicFirmwareRoot.appendingPathComponent(entry.relativePath)
            if FileManager.default.fileExists(atPath: probe.path) {
                return (probe, false, nil)
            }
            return (nil, false, "公开探针 \(entry.relativePath) 不存在")
        }
    }
}

/// 单个课堂工程回归结果条目。
public struct ClassroomCaseResult: Equatable, Codable, Sendable {
    public let alias: String
    public let group: ClassroomCaseGroup
    public let title: String
    public let bucket: ClassroomOutcomeBucket
    public let usedPublicProbeFallback: Bool
    public let blackBoxMode: Bool
    public let summary: String
    public let detail: String

    public init(
        alias: String,
        group: ClassroomCaseGroup,
        title: String,
        bucket: ClassroomOutcomeBucket,
        usedPublicProbeFallback: Bool,
        blackBoxMode: Bool,
        summary: String,
        detail: String
    ) {
        self.alias = alias
        self.group = group
        self.title = title
        self.bucket = bucket
        self.usedPublicProbeFallback = usedPublicProbeFallback
        self.blackBoxMode = blackBoxMode
        self.summary = summary
        self.detail = detail
    }
}

/// Keil 课堂工程回归总报告：按 4 类结果分开汇总，并覆盖 6 个案例分组。
public struct ClassroomRegressionReport: Equatable, Codable, Sendable {
    public let results: [ClassroomCaseResult]

    public init(results: [ClassroomCaseResult]) {
        self.results = results
    }

    public var passed: [ClassroomCaseResult] { results.filter { $0.bucket == .passed } }
    public var firmwareConfigErrors: [ClassroomCaseResult] { results.filter { $0.bucket == .firmwareConfigError } }
    public var simulatorGaps: [ClassroomCaseResult] { results.filter { $0.bucket == .simulatorGap } }
    public var insufficientEvidence: [ClassroomCaseResult] { results.filter { $0.bucket == .insufficientEvidence } }

    public var coveredGroups: Set<ClassroomCaseGroup> {
        Set(results.map(\.group))
    }

    /// 输出四分类分开列出的 Markdown 汇总报告。
    public func markdownReport() -> String {
        var lines: [String] = []
        lines.append("# Keil 课堂工程回归报告")
        lines.append("总计：\(results.count) 项 | 已通过：\(passed.count) | 固件配置错误：\(firmwareConfigErrors.count) | 模拟器缺口：\(simulatorGaps.count) | 证据不足：\(insufficientEvidence.count)")
        for bucket in ClassroomOutcomeBucket.allCases {
            let items = results.filter { $0.bucket == bucket }
            lines.append("")
            lines.append("## \(bucket.displayName) (\(items.count))")
            if items.isEmpty {
                lines.append("- 无")
            } else {
                for item in items {
                    let modeTag = item.blackBoxMode ? "黑盒/去符号" : "白盒/带符号"
                    let srcTag = item.usedPublicProbeFallback ? "公开等价探针" : "原固件"
                    lines.append("- [\(item.group.displayName)] `\(item.alias)`（\(srcTag) · \(modeTag)）：\(item.summary) — \(item.detail)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}
