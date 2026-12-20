import Foundation

// MARK: - v0.29.1 内存越界与栈溢出检测

/// 内存区域分类
public enum MemoryRegionKind: String, Sendable, Codable, Equatable, CaseIterable {
    case flashText = "flash_text"
    case flashRodata = "flash_rodata"
    case sramData = "sram_data"
    case sramBss = "sram_bss"
    case sramObject = "sram_object"
    case mainStack = "main_stack"
    case taskStack = "task_stack"
    case heap = "heap"
    case reservedSentinel = "reserved_sentinel"
    case userWatched = "user_watched"
    case chipBank = "chip_bank"

    public var label: String {
        switch self {
        case .flashText: return "Flash 代码段"
        case .flashRodata: return "Flash 只读数据"
        case .sramData: return "SRAM .data"
        case .sramBss: return "SRAM .bss"
        case .sramObject: return "全局变量/缓冲区"
        case .mainStack: return "主栈 (MSP)"
        case .taskStack: return "任务栈 (PSP)"
        case .heap: return "动态堆区 (Heap)"
        case .reservedSentinel: return "预留哨兵测试区"
        case .userWatched: return "用户监视区间"
        case .chipBank: return "芯片物理内存区"
        }
    }
}

/// 内存区域定义来源
public enum MemoryRegionSource: String, Sendable, Codable, Equatable {
    case elfSection = "elf_section"
    case linkerSymbol = "linker_symbol"
    case taskStack = "task_stack"
    case userDefined = "user_defined"
    case chipProfile = "chip_profile"

    public var label: String {
        switch self {
        case .elfSection: return "ELF 段"
        case .linkerSymbol: return "链接符号"
        case .taskStack: return "任务栈"
        case .userDefined: return "用户设定"
        case .chipProfile: return "板型映射"
        }
    }
}

/// 内存地图条目
public struct MemoryRegion: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let kind: MemoryRegionKind
    public let source: MemoryRegionSource
    public let base: UInt32
    public let byteLength: Int
    public let writable: Bool
    /// 是否明确预留为哨兵测试区；非预留区严禁写入哨兵以免污染用户内存
    public let isReservedSentinelZone: Bool

    public init(
        id: String? = nil,
        name: String,
        kind: MemoryRegionKind,
        source: MemoryRegionSource,
        base: UInt32,
        byteLength: Int,
        writable: Bool = true,
        isReservedSentinelZone: Bool = false
    ) {
        self.id = id ?? "\(source.rawValue):\(name):\(hex(base))"
        self.name = name
        self.kind = kind
        self.source = source
        self.base = base
        self.byteLength = max(0, byteLength)
        self.writable = writable
        self.isReservedSentinelZone = isReservedSentinelZone
    }

    public var endExclusive: UInt64 { UInt64(base) + UInt64(byteLength) }
    public var lastByte: UInt32 {
        guard byteLength > 0 else { return base }
        return UInt32(min(UInt64(UInt32.max), endExclusive - 1))
    }

    public func contains(address: UInt32) -> Bool {
        guard byteLength > 0 else { return false }
        let addr = UInt64(address)
        return addr >= UInt64(base) && addr < endExclusive
    }

    public func containsRange(address: UInt32, length: Int) -> Bool {
        guard byteLength > 0, length > 0 else { return false }
        let start = UInt64(address)
        let end = start + UInt64(length)
        return start >= UInt64(base) && end <= endExclusive
    }

    public func overlaps(address: UInt32, length: Int) -> Bool {
        guard byteLength > 0, length > 0 else { return false }
        let start = UInt64(address)
        let end = start + UInt64(length)
        return start < endExclusive && end > UInt64(base)
    }
}

/// 用户自定义的监视或预留哨兵区间
public struct UserMemoryRegionSpec: Sendable, Codable, Equatable {
    public let name: String
    public let base: UInt32
    public let byteLength: Int
    public let writable: Bool
    public let isReservedSentinelZone: Bool
    public let sentinelPattern: UInt32?

    public init(
        name: String,
        base: UInt32,
        byteLength: Int,
        writable: Bool = true,
        isReservedSentinelZone: Bool = false,
        sentinelPattern: UInt32? = nil
    ) {
        self.name = name
        self.base = base
        self.byteLength = max(0, byteLength)
        self.writable = writable
        self.isReservedSentinelZone = isReservedSentinelZone
        self.sentinelPattern = sentinelPattern
    }
}

/// 任务栈描述符（兼容 FreeRTOS RTOSStack 或独立模拟任务栈）
public struct TaskStackDescriptor: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let base: UInt32
    public let initialTop: UInt32
    public let capacityBytes: Int
    public let currentSP: UInt32?
    public let fillByte: UInt8
    /// 已测得的低端连续空闲字节数（高水位扫描结果，nil 表示未扫描）
    public let scannedFreeBytes: Int?
    /// 告警阈值（剩余比例 <= thresholdPercent 时标记为「接近上限」，默认 20%）
    public let warningRemainingPercent: Int
    /// 可选关联的预留哨兵区（仅明确预留时配置）
    public let guardSentinelBase: UInt32?
    public let guardSentinelWords: Int

    public init(
        id: String? = nil,
        name: String,
        base: UInt32,
        initialTop: UInt32? = nil,
        capacityBytes: Int,
        currentSP: UInt32? = nil,
        fillByte: UInt8 = 0xA5,
        scannedFreeBytes: Int? = nil,
        warningRemainingPercent: Int = 20,
        guardSentinelBase: UInt32? = nil,
        guardSentinelWords: Int = 0
    ) {
        self.id = id ?? "\(name):\(hex(base))"
        self.name = name
        self.base = base
        let cap = max(0, capacityBytes)
        self.capacityBytes = cap
        self.initialTop = initialTop ?? (cap >= 4 ? base &+ UInt32(cap) : base)
        self.currentSP = currentSP
        self.fillByte = fillByte
        self.scannedFreeBytes = scannedFreeBytes
        self.warningRemainingPercent = max(1, min(95, warningRemainingPercent))
        self.guardSentinelBase = guardSentinelBase
        self.guardSentinelWords = max(0, guardSentinelWords)
    }

    public init(rtosStack: RTOSStack, warningRemainingPercent: Int = 20) {
        self.init(
            id: "rtos:\(hex(rtosStack.id))",
            name: rtosStack.task.name,
            base: rtosStack.start,
            initialTop: rtosStack.initialTop,
            capacityBytes: rtosStack.capacity,
            currentSP: rtosStack.pointer,
            fillByte: 0xA5,
            scannedFreeBytes: rtosStack.freeBytes,
            warningRemainingPercent: warningRemainingPercent
        )
    }
}

/// 统一内存地图
public struct MemoryMap: Sendable, Codable, Equatable {
    public let profileName: String
    public let flashRange: ClosedRange<UInt32>
    public let sramRanges: [ClosedRange<UInt32>]
    public let regions: [MemoryRegion]

    public init(
        profileName: String,
        flashRange: ClosedRange<UInt32>,
        sramRanges: [ClosedRange<UInt32>],
        regions: [MemoryRegion]
    ) {
        self.profileName = profileName
        self.flashRange = flashRange
        self.sramRanges = sramRanges
        self.regions = regions.sorted {
            if $0.base != $1.base { return $0.base < $1.base }
            return $0.byteLength < $1.byteLength
        }
    }

    public func isWithinPhysicalRAM(_ address: UInt32, length: Int = 1) -> Bool {
        guard length > 0 else { return false }
        let start = UInt64(address)
        let end = start + UInt64(length) - 1
        return sramRanges.contains { bank in
            start >= UInt64(bank.lowerBound) && end <= UInt64(bank.upperBound)
        }
    }

    /// 查找覆盖起始地址的最精细对象/用户区/栈区（优先窄区域）
    public func mostSpecificRegion(at address: UInt32) -> MemoryRegion? {
        let candidates = regions.filter { $0.contains(address: address) && $0.kind != .chipBank }
        return candidates.min { lhs, rhs in
            if lhs.byteLength != rhs.byteLength { return lhs.byteLength < rhs.byteLength }
            return priority(lhs.kind) < priority(rhs.kind)
        }
    }

    /// 查找按名称匹配的区域
    public func region(named name: String) -> MemoryRegion? {
        regions.first { $0.name == name }
    }

    /// 查找堆区
    public var heapRegions: [MemoryRegion] {
        regions.filter { $0.kind == .heap }
    }

    /// 查找所有明确预留的哨兵测试区
    public var reservedSentinelRegions: [MemoryRegion] {
        regions.filter { $0.isReservedSentinelZone }
    }

    private func priority(_ kind: MemoryRegionKind) -> Int {
        switch kind {
        case .reservedSentinel: return 0
        case .userWatched: return 1
        case .sramObject: return 2
        case .taskStack: return 3
        case .mainStack: return 4
        case .heap: return 5
        case .sramData, .sramBss: return 6
        case .flashText, .flashRodata: return 7
        case .chipBank: return 8
        }
    }
}

/// 内存地图构建器：从 ELF 段、链接符号、任务栈与用户设定区间合成完整地图
public enum MemoryMapBuilder {
    private static let stackTopSymbols = ["_estack", "__StackTop", "__initial_sp", "__stack"]
    private static let stackLimitSymbols = ["__StackLimit", "_sstack", "__stack_limit"]
    private static let heapBaseSymbols = ["__HeapBase", "_sheap", "__heap_base", "_end", "end"]
    private static let heapLimitSymbols = ["__HeapLimit", "_eheap", "__heap_limit"]

    public static func build(
        firmware: Firmware,
        taskStacks: [TaskStackDescriptor] = [],
        userRegions: [UserMemoryRegionSpec] = [],
        defaultMainStackBytes: Int = 4096
    ) -> MemoryMap {
        let profile = firmware.profile
        let flashRange = profile.flash.lowerBound...(profile.flash.upperBound - 1)
        let sramRanges = profile.ramBanks.map { $0.lowerBound...($0.upperBound - 1) }

        var regions: [MemoryRegion] = []
        regions.append(MemoryRegion(
            name: "Flash",
            kind: .chipBank,
            source: .chipProfile,
            base: profile.flash.lowerBound,
            byteLength: Int(profile.flash.upperBound - profile.flash.lowerBound),
            writable: false
        ))
        for (idx, bank) in profile.ramBanks.enumerated() {
            let label = idx == 0 ? "SRAM" : (bank.lowerBound == 0x1000_0000 ? "CCMRAM" : "RAM\(idx)")
            regions.append(MemoryRegion(
                name: label,
                kind: .chipBank,
                source: .chipProfile,
                base: bank.lowerBound,
                byteLength: Int(bank.upperBound - bank.lowerBound),
                writable: true
            ))
        }

        // 1. 解析 ELF 段头与符号表
        let parsed = parseELFSectionsAndSymbols(data: firmware.data)
        for sec in parsed.sections where sec.size > 0 && sec.addr != 0 {
            let kind: MemoryRegionKind
            let writable: Bool
            if sec.name == ".text" || sec.name.hasPrefix(".text.") || sec.name == ".isr_vector" {
                kind = .flashText; writable = false
            } else if sec.name == ".rodata" || sec.name.hasPrefix(".rodata.") {
                kind = .flashRodata; writable = false
            } else if sec.name == ".data" || sec.name.hasPrefix(".data.") {
                kind = .sramData; writable = true
            } else if sec.name == ".bss" || sec.name.hasPrefix(".bss.") || sec.name == ".ccmram" {
                kind = .sramBss; writable = true
            } else if (sec.flags & 0x2) != 0 { // SHF_ALLOC
                let isWrite = (sec.flags & 0x1) != 0
                kind = isWrite ? .sramBss : .flashRodata
                writable = isWrite
            } else {
                continue
            }
            regions.append(MemoryRegion(
                name: sec.name,
                kind: kind,
                source: .elfSection,
                base: sec.addr,
                byteLength: Int(sec.size),
                writable: writable
            ))
        }

        // 2. 链接符号：对象符号 + 栈/堆边界符号
        var symAddrByName: [String: UInt32] = [:]
        let hasDemoRecord = parsed.symbols.contains { $0.name == "g_memguard_record" && $0.isObject && $0.size == 64 }
        for sym in parsed.symbols {
            symAddrByName[sym.name] = sym.address
            if sym.isObject, sym.size > 0, profile.ramBanks.contains(where: {
                $0.contains(sym.address) && UInt64(sym.address) + UInt64(sym.size) <= UInt64($0.upperBound)
            }) {
                let lowerName = sym.name.lowercased()
                // 名字包含 sentinel 并不能证明是预留区，仅识别示例明确声明的保护字。
                let isReservedSentinel = ["g_sentinel_head", "g_sentinel_tail", "g_task_stack_guard"].contains(sym.name)
                    && sym.size == 16 && hasDemoRecord
                let isHeapPool = lowerName.contains("heap_pool") || lowerName == "ucHeap".lowercased()
                let kind: MemoryRegionKind = isReservedSentinel
                    ? .reservedSentinel
                    : (isHeapPool ? .heap : .sramObject)
                regions.append(MemoryRegion(
                    name: sym.name,
                    kind: kind,
                    source: .linkerSymbol,
                    base: sym.address,
                    byteLength: Int(sym.size),
                    writable: true,
                    isReservedSentinelZone: isReservedSentinel
                ))
            }
        }

        // 2a. 主栈区间（优先链接符号，回退至向量表初始 MSP）
        let candidate = firstSymbol(in: symAddrByName, candidates: stackTopSymbols) ?? firmware.stackPointer
        let bank = profile.ramBanks.first { candidate > $0.lowerBound && candidate <= $0.upperBound }
        let stackTop = bank == nil ? firmware.stackPointer : candidate
        let stackBank = bank ?? profile.ramBanks.first { stackTop > $0.lowerBound && stackTop <= $0.upperBound }
        let stackLimitSym = firstSymbol(in: symAddrByName, candidates: stackLimitSymbols).flatMap {
            stackBank?.contains($0) == true && $0 < stackTop ? $0 : nil
        }
        let mainStackBase: UInt32
        let mainStackLen: Int
        if let limit = stackLimitSym, limit < stackTop {
            mainStackBase = limit
            mainStackLen = Int(stackTop - limit)
        } else {
            let cap = UInt32(clamping: max(256, defaultMainStackBytes))
            mainStackBase = max(stackBank?.lowerBound ?? stackTop, stackTop > cap ? stackTop - cap : 0)
            mainStackLen = Int(stackTop - mainStackBase)
        }
        if mainStackLen > 0 {
            regions.append(MemoryRegion(
                name: "MSP 主栈",
                kind: .mainStack,
                source: stackLimitSym != nil ? .linkerSymbol : .chipProfile,
                base: mainStackBase,
                byteLength: mainStackLen,
                writable: true
            ))
        }

        // 2b. 动态堆区间（若链接符号给出 __HeapBase/__HeapLimit 或 _end..__StackLimit）
        if let heapBase = firstSymbol(in: symAddrByName, candidates: heapBaseSymbols) {
            let heapLimit = firstSymbol(in: symAddrByName, candidates: heapLimitSymbols) ?? mainStackBase
            if heapLimit > heapBase {
                let alreadyHasExactHeap = regions.contains { $0.kind == .heap && $0.base == heapBase && $0.byteLength == Int(heapLimit - heapBase) }
                if !alreadyHasExactHeap {
                    regions.append(MemoryRegion(
                        name: "Heap 动态堆区",
                        kind: .heap,
                        source: .linkerSymbol,
                        base: heapBase,
                        byteLength: Int(heapLimit - heapBase),
                        writable: true
                    ))
                }
            }
        }

        // 3. 任务栈
        for stack in taskStacks where stack.capacityBytes > 0 {
            regions.append(MemoryRegion(
                id: "task_stack:\(stack.id)",
                name: stack.name,
                kind: .taskStack,
                source: .taskStack,
                base: stack.base,
                byteLength: stack.capacityBytes,
                writable: true
            ))
            if let guardBase = stack.guardSentinelBase, stack.guardSentinelWords > 0 {
                regions.append(MemoryRegion(
                    id: "task_stack_guard:\(stack.id)",
                    name: "\(stack.name) 哨兵",
                    kind: .reservedSentinel,
                    source: .taskStack,
                    base: guardBase,
                    byteLength: stack.guardSentinelWords * 4,
                    writable: true,
                    isReservedSentinelZone: true
                ))
            }
        }

        // 4. 用户设定区间
        for user in userRegions where user.byteLength > 0 {
            regions.append(MemoryRegion(
                name: user.name,
                kind: user.isReservedSentinelZone ? .reservedSentinel : .userWatched,
                source: .userDefined,
                base: user.base,
                byteLength: user.byteLength,
                writable: user.writable,
                isReservedSentinelZone: user.isReservedSentinelZone
            ))
        }

        return MemoryMap(
            profileName: profile.name,
            flashRange: flashRange,
            sramRanges: sramRanges,
            regions: regions
        )
    }

    private static func firstSymbol(in map: [String: UInt32], candidates: [String]) -> UInt32? {
        for name in candidates {
            if let value = map[name] { return value }
        }
        return nil
    }

    private struct ELFSectionEntry {
        let name: String
        let type: UInt32
        let flags: UInt32
        let addr: UInt32
        let size: UInt32
    }

    private struct ELFSymbolEntry {
        let name: String
        let address: UInt32
        let size: UInt32
        let isObject: Bool
    }

    private static func parseELFSectionsAndSymbols(data: Data) -> (sections: [ELFSectionEntry], symbols: [ELFSymbolEntry]) {
        let bytes = [UInt8](data)
        guard bytes.count >= 52 else { return ([], []) }
        func half(_ o: Int) -> UInt32 { UInt32(bytes[o]) | (UInt32(bytes[o + 1]) << 8) }
        func word(_ o: Int) -> UInt32 { half(o) | (half(o + 2) << 16) }

        let shoff = Int(word(32))
        let shentsize = Int(half(46))
        let shnum = Int(half(48))
        let shstrndx = Int(half(50))
        guard shoff >= 52, shentsize >= 40, shnum > 0, shstrndx < shnum,
              shoff + shentsize * shnum <= bytes.count else {
            return ([], [])
        }

        func cString(in tableStart: Int, tableSize: Int, offset: Int) -> String {
            guard offset >= 0, offset < tableSize, tableStart + tableSize <= bytes.count else { return "" }
            let start = tableStart + offset
            var end = start
            while end < tableStart + tableSize && bytes[end] != 0 { end += 1 }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }

        let shstrHeader = shoff + shstrndx * shentsize
        let shstrOff = Int(word(shstrHeader + 16))
        let shstrSize = Int(word(shstrHeader + 20))

        var sections: [ELFSectionEntry] = []
        var symbols: [ELFSymbolEntry] = []

        for idx in 0..<shnum {
            let h = shoff + idx * shentsize
            let nameOff = Int(word(h))
            let shType = word(h + 4)
            let shFlags = word(h + 8)
            let shAddr = word(h + 12)
            let shOffset = Int(word(h + 16))
            let shSize = word(h + 20)
            let shLink = Int(word(h + 24))
            let shEntSize = Int(word(h + 36))
            let name = cString(in: shstrOff, tableSize: shstrSize, offset: nameOff)
            sections.append(ELFSectionEntry(name: name, type: shType, flags: shFlags, addr: shAddr, size: shSize))

            // SHT_SYMTAB == 2
            if shType == 2, shEntSize >= 16, shLink < shnum, shOffset + Int(shSize) <= bytes.count {
                let strHeader = shoff + shLink * shentsize
                let strOff = Int(word(strHeader + 16))
                let strSize = Int(word(strHeader + 20))
                let symCount = Int(shSize) / shEntSize
                for s in 0..<symCount {
                    let e = shOffset + s * shEntSize
                    let sNameOff = Int(word(e))
                    let sVal = word(e + 4)
                    let sSize = word(e + 8)
                    let sInfo = bytes[e + 12]
                    let sType = sInfo & 0x0F
                    let sName = cString(in: strOff, tableSize: strSize, offset: sNameOff)
                    guard !sName.isEmpty else { continue }
                    // STT_OBJECT == 1, STT_NOTYPE == 0 (linker boundary symbols)
                    if sType == 1 || sType == 0 {
                        symbols.append(ELFSymbolEntry(
                            name: sName,
                            address: sVal,
                            size: sSize,
                            isObject: sType == 1
                        ))
                    }
                }
            }
        }
        return (sections, symbols)
    }
}

// MARK: - 写入来源、观察模式与哨兵校验

/// 内存写入触发来源
public enum MemoryWriteSource: Sendable, Codable, Equatable {
    case cpu
    case dma(controller: Int, stream: Int)
    case debugger
    case unknown

    public var label: String {
        switch self {
        case .cpu: return "CPU"
        case .dma(let c, let s): return "DMA\(c) Stream\(s)"
        case .debugger: return "调试器"
        case .unknown: return "来源未确认"
        }
    }
}

/// 内存监测模式：严格区分只读观察与预留测试区哨兵
public enum MemoryObservationMode: String, Sendable, Codable, Equatable {
    /// 只读观察模式：绝对不修改任何用户内存
    case observeOnly = "observe_only"
    /// 预留测试区哨兵模式：仅允许对明确标记 isReservedSentinelZone == true 的区域校验/部署哨兵
    case reservedSentinel = "reserved_sentinel"

    public var label: String {
        switch self {
        case .observeOnly: return "仅观察（不修改用户内存）"
        case .reservedSentinel: return "预留区哨兵 + 写观察"
        }
    }
}

/// 哨兵区域定义
public struct MemorySentinelZone: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let base: UInt32
    public let wordCount: Int
    public let expectedPattern: UInt32
    /// 仅当 true 时允许哨兵写入/监控；false 时必须拒绝以防污染用户数据
    public let isReservedSentinelZone: Bool

    public init(
        id: String? = nil,
        name: String,
        base: UInt32,
        wordCount: Int,
        expectedPattern: UInt32,
        isReservedSentinelZone: Bool
    ) {
        self.id = id ?? "\(name):\(hex(base))"
        self.name = name
        self.base = base
        self.wordCount = max(0, wordCount)
        self.expectedPattern = expectedPattern
        self.isReservedSentinelZone = isReservedSentinelZone
    }

    public var byteLength: Int { wordCount * 4 }
}

/// 哨兵状态结果
public enum MemorySentinelStatus: Sendable, Codable, Equatable {
    case intact
    case corrupted(corruptedAddress: UInt32, wordIndex: Int, expected: UInt32, actual: UInt32)
    case rejectedNonReservedRegion(reason: String)
    case unreadable(reason: String)

    public var isCorrupted: Bool {
        if case .corrupted = self { return true }
        return false
    }

    public var isRejected: Bool {
        if case .rejectedNonReservedRegion = self { return true }
        return false
    }
}

/// 哨兵检查记录
public struct MemorySentinelReport: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let zone: MemorySentinelZone
    public let status: MemorySentinelStatus
    public let firstSeenVirtualTimeUS: UInt64?

    public init(zone: MemorySentinelZone, status: MemorySentinelStatus, firstSeenVirtualTimeUS: UInt64? = nil) {
        self.id = zone.id
        self.zone = zone
        self.status = status
        self.firstSeenVirtualTimeUS = firstSeenVirtualTimeUS
    }
}

/// 单次写入事件输入（由 CPU 观测、DMA 事务或调试器改写提供）
public struct MemoryWriteEvent: Sendable, Codable, Equatable {
    public let address: UInt32
    public let byteLength: Int
    public let source: MemoryWriteSource
    public let virtualTimeUS: UInt64
    public let pc: UInt32?
    /// 可选：已知预期目标区域名称（如精确对象名或 DMA 目标缓冲区名）
    public let expectedRegionName: String?
    /// 序号只在同一来源的会话内有效，可区分同一微秒的多次写入。
    public let sequence: Int?
    public let dmaOrigin: UInt32?
    var sequenceSuffix: String { sequence.map { "#" + String($0) } ?? "" }
    var historyKey: String { "\(source.label):\(hex(address)):\(byteLength):\(expectedRegionName ?? "")" + sequenceSuffix }

    public init(
        address: UInt32,
        byteLength: Int,
        source: MemoryWriteSource,
        virtualTimeUS: UInt64,
        pc: UInt32? = nil,
        expectedRegionName: String? = nil,
        sequence: Int? = nil,
        dmaOrigin: UInt32? = nil
    ) {
        self.sequence = sequence
        self.dmaOrigin = dmaOrigin
        self.address = address
        self.byteLength = max(1, byteLength)
        self.source = source
        self.virtualTimeUS = virtualTimeUS
        self.pc = pc
        self.expectedRegionName = expectedRegionName
    }
}

/// 写边界判定结论
public enum MemoryBoundaryVerdict: String, Sendable, Codable, Equatable {
    case withinBounds = "within_bounds"
    case legalLastByte = "legal_last_byte"
    case crossBoundaryWrite = "cross_boundary_write"
    case outOfBounds = "out_of_bounds"
    case dmaOutOfBounds = "dma_out_of_bounds"
    case unknownHeapBoundary = "unknown_heap_boundary"

    public var label: String {
        switch self {
        case .withinBounds: return "合法范围内"
        case .legalLastByte: return "最后一个合法字节（合法）"
        case .crossBoundaryWrite: return "跨边界写越界"
        case .outOfBounds: return "越界写入"
        case .dmaOutOfBounds: return "DMA 越界写入"
        case .unknownHeapBoundary: return "无法判断（对象边界未知）"
        }
    }

    public var isViolation: Bool {
        switch self {
        case .crossBoundaryWrite, .outOfBounds, .dmaOutOfBounds: return true
        case .withinBounds, .legalLastByte, .unknownHeapBoundary: return false
        }
    }
}

/// 单次写入评估结果
public struct MemoryWriteObservation: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let event: MemoryWriteEvent
    public let verdict: MemoryBoundaryVerdict
    public let canDetermineBounds: Bool
    public let matchedRegionName: String?
    public let firstOverflowAddress: UInt32?
    public let overflowBytes: Int
    public let firstSeenVirtualTimeUS: UInt64
    public let explanation: String

    public init(
        event: MemoryWriteEvent,
        verdict: MemoryBoundaryVerdict,
        canDetermineBounds: Bool,
        matchedRegionName: String?,
        firstOverflowAddress: UInt32?,
        overflowBytes: Int,
        firstSeenVirtualTimeUS: UInt64,
        explanation: String
    ) {
        self.id = "\(event.source.label):\(hex(event.address)):\(event.byteLength):\(event.virtualTimeUS)" + event.sequenceSuffix
        self.event = event
        self.verdict = verdict
        self.canDetermineBounds = canDetermineBounds
        self.matchedRegionName = matchedRegionName
        self.firstOverflowAddress = firstOverflowAddress
        self.overflowBytes = overflowBytes
        self.firstSeenVirtualTimeUS = firstSeenVirtualTimeUS
        self.explanation = explanation
    }
}

// MARK: - 栈水位与溢出检测

public enum StackHealthState: String, Sendable, Codable, Equatable {
    case healthy = "healthy"
    case nearLimit = "near_limit"
    case overflowed = "overflowed"
    case corruptedSP = "corrupted_sp"

    public var label: String {
        switch self {
        case .healthy: return "正常"
        case .nearLimit: return "接近上限"
        case .overflowed: return "已溢出"
        case .corruptedSP: return "栈指针损坏"
        }
    }
}

public struct StackWaterlineReport: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let name: String
    public let base: UInt32
    public let initialTop: UInt32
    public let capacityBytes: Int
    public let currentSP: UInt32?
    public let usedBySPBytes: Int?
    public let peakUsedBytes: Int?
    public let remainingBytes: Int?
    public let remainingPercent: Double?
    public let warningRemainingPercent: Int
    public let state: StackHealthState
    public let firstSeenVirtualTimeUS: UInt64?
    public let detail: String

    public init(
        id: String,
        name: String,
        base: UInt32,
        initialTop: UInt32,
        capacityBytes: Int,
        currentSP: UInt32?,
        usedBySPBytes: Int?,
        peakUsedBytes: Int?,
        remainingBytes: Int?,
        remainingPercent: Double?,
        warningRemainingPercent: Int,
        state: StackHealthState,
        firstSeenVirtualTimeUS: UInt64?,
        detail: String
    ) {
        self.id = id
        self.name = name
        self.base = base
        self.initialTop = initialTop
        self.capacityBytes = capacityBytes
        self.currentSP = currentSP
        self.usedBySPBytes = usedBySPBytes
        self.peakUsedBytes = peakUsedBytes
        self.remainingBytes = remainingBytes
        self.remainingPercent = remainingPercent
        self.warningRemainingPercent = warningRemainingPercent
        self.state = state
        self.firstSeenVirtualTimeUS = firstSeenVirtualTimeUS
        self.detail = detail
    }
}

// MARK: - 违规汇总、固件记录与综合报告

public enum MemoryGuardViolationKind: String, Sendable, Codable, Equatable {
    case crossBoundaryWrite = "cross_boundary_write"
    case outOfBoundsWrite = "out_of_bounds_write"
    case dmaOutOfBounds = "dma_out_of_bounds"
    case sentinelCorrupted = "sentinel_corrupted"
    case stackNearLimit = "stack_near_limit"
    case stackOverflow = "stack_overflow"
    case stackCorruptedSP = "stack_corrupted_sp"

    public var label: String {
        switch self {
        case .crossBoundaryWrite: return "跨边界写"
        case .outOfBoundsWrite: return "越界写入"
        case .dmaOutOfBounds: return "DMA 越界"
        case .sentinelCorrupted: return "预留哨兵被破坏"
        case .stackNearLimit: return "任务栈接近上限"
        case .stackOverflow: return "栈溢出"
        case .stackCorruptedSP: return "栈指针损坏"
        }
    }
}

public enum MemoryGuardSeverity: String, Sendable, Codable, Equatable {
    case info
    case warning
    case critical
}

public struct MemoryGuardViolation: Identifiable, Sendable, Codable, Equatable {
    public let id: String
    public let kind: MemoryGuardViolationKind
    public let severity: MemoryGuardSeverity
    public let writeAddress: UInt32
    public let byteLength: Int
    public let source: MemoryWriteSource
    public let firstSeenVirtualTimeUS: UInt64
    public let regionName: String?
    public let summary: String
    public let detail: String

    public init(
        id: String? = nil,
        kind: MemoryGuardViolationKind,
        severity: MemoryGuardSeverity,
        writeAddress: UInt32,
        byteLength: Int,
        source: MemoryWriteSource,
        firstSeenVirtualTimeUS: UInt64,
        regionName: String?,
        summary: String,
        detail: String
    ) {
        self.id = id ?? "\(kind.rawValue):\(hex(writeAddress)):\(source.label)"
        self.kind = kind
        self.severity = severity
        self.writeAddress = writeAddress
        self.byteLength = byteLength
        self.source = source
        self.firstSeenVirtualTimeUS = firstSeenVirtualTimeUS
        self.regionName = regionName
        self.summary = summary
        self.detail = detail
    }
}

/// 固件演示记录 g_memguard_record（16 字，magic = 0x4D475244 "MGRD"）
public struct MemoryGuardFirmwareRecord: Sendable, Codable, Equatable {
    public static let expectedMagic: UInt32 = 0x4D47_5244
    public static let wordCount: Int = 16

    public let magic: UInt32
    public let scenario: UInt32
    public let guardedBufBase: UInt32
    public let guardedBufBytes: Int
    public let sentinelHeadBase: UInt32
    public let sentinelTailBase: UInt32
    public let taskStackBase: UInt32
    public let taskStackBytes: Int
    public let taskStackGuardBase: UInt32
    public let heapPoolBase: UInt32
    public let heapPoolBytes: Int
    public let lastWriteAddress: UInt32
    public let lastWriteLength: Int
    public let simulatedTaskSP: UInt32
    public let doneMarker: UInt32

    public var isValid: Bool {
        magic == Self.expectedMagic && (1...3).contains(scenario) && doneMarker == scenario
            && guardedBufBytes == 16 && taskStackBytes == 256 && heapPoolBytes == 256
    }

    public init?(words: [UInt32]) {
        guard words.count >= Self.wordCount, words[0] == Self.expectedMagic else { return nil }
        self.magic = words[0]
        self.scenario = words[1]
        self.guardedBufBase = words[2]
        self.guardedBufBytes = Int(words[3])
        self.sentinelHeadBase = words[4]
        self.sentinelTailBase = words[5]
        self.taskStackBase = words[6]
        self.taskStackBytes = Int(words[7])
        self.taskStackGuardBase = words[8]
        self.heapPoolBase = words[9]
        self.heapPoolBytes = Int(words[10])
        self.lastWriteAddress = words[11]
        self.lastWriteLength = Int(words[12])
        self.simulatedTaskSP = words[13]
        self.doneMarker = words[14]
    }
}

/// 内存越界与栈溢出综合诊断报告
public struct MemoryGuardReport: Sendable, Codable, Equatable {
    public let observationMode: MemoryObservationMode
    /// 观察模式下恒为 false，保证绝不修改用户内存
    public let mutatesUserMemory: Bool
    public let virtualTimeUS: UInt64
    public let memoryMap: MemoryMap
    public let sentinelReports: [MemorySentinelReport]
    public let stackReports: [StackWaterlineReport]
    public internal(set) var droppedDMAWrites: Int?
    public internal(set) var droppedDebugWrites: Int?
    public var writeCoverage: String {
        "近期写入记录 · DMA 丢弃旧记录 \(droppedDMAWrites ?? 0) 条，调试器丢弃 \(droppedDebugWrites ?? 0) 条。CPU 仅含固件主动报告的事件。"
    }
    public let writeObservations: [MemoryWriteObservation]
    public let violations: [MemoryGuardViolation]
    public let firmwareRecord: MemoryGuardFirmwareRecord?

    public init(
        observationMode: MemoryObservationMode,
        mutatesUserMemory: Bool,
        virtualTimeUS: UInt64,
        memoryMap: MemoryMap,
        sentinelReports: [MemorySentinelReport],
        stackReports: [StackWaterlineReport],
        writeObservations: [MemoryWriteObservation],
        violations: [MemoryGuardViolation],
        firmwareRecord: MemoryGuardFirmwareRecord? = nil
    ) {
        self.observationMode = observationMode
        self.mutatesUserMemory = mutatesUserMemory
        self.virtualTimeUS = virtualTimeUS
        self.memoryMap = memoryMap
        self.sentinelReports = sentinelReports
        self.stackReports = stackReports
        self.writeObservations = writeObservations
        self.violations = violations
        self.firmwareRecord = firmwareRecord
    }

    public var unknownHeapObservations: [MemoryWriteObservation] {
        writeObservations.filter { $0.verdict == .unknownHeapBoundary }
    }

    public var firstViolationTimeUS: UInt64? {
        violations.map(\.firstSeenVirtualTimeUS).min()
    }

    public func markdownReport() -> String {
        var lines: [String] = []
        lines.append("# 内存越界与栈溢出诊断报告")
        lines.append("")
        lines.append("- 监测模式：\(observationMode.label)")
        lines.append("- 修改用户内存：\(mutatesUserMemory ? "是" : "否（严格只读观察）")")
        lines.append("- 虚拟时间：\(virtualTimeUS) µs")
        lines.append("- 内存地图条目：\(memoryMap.regions.count) 项（板型：\(memoryMap.profileName)）")
        lines.append("- 告警与越界总数：\(violations.count)")
        if let first = firstViolationTimeUS {
            lines.append("- 首次可见异常时刻：\(first) µs")
        }
        lines.append("")

        lines.append(writeCoverage)
        if writeObservations.isEmpty {
            lines.append("本次暂停没有写事件记录，仅凭内存快照无法排除越界。")
        } else {
            lines.append("## 写入观察")
            for obs in writeObservations {
                lines.append("- \(obs.event.source.label) · \(hex(obs.event.address)) · \(obs.event.byteLength) B · \(obs.verdict.label) · 首次可见 \(obs.firstSeenVirtualTimeUS) µs")
            }
        }
        if !violations.isEmpty {
            lines.append("## 越界与栈异常清单")
            for v in violations {
                lines.append("- [\(v.kind.label)] 写入位置 `\(hex(v.writeAddress))`（\(v.byteLength) B） · 来源：`\(v.source.label)` · 首次可见：`\(v.firstSeenVirtualTimeUS) µs` · \(v.detail)")
            }
            lines.append("")
        }

        if !unknownHeapObservations.isEmpty {
            lines.append("## 无法判断边界（未知堆对象或缺少目标信息）")
            for obs in unknownHeapObservations {
                lines.append("- `\(hex(obs.event.address))`（\(obs.event.byteLength) B，来源 \(obs.event.source.label)，时刻 \(obs.firstSeenVirtualTimeUS) µs）：\(obs.explanation)")
            }
            lines.append("")
        }

        if !stackReports.isEmpty {
            lines.append("## 栈水位状态")
            for st in stackReports {
                let remText = st.remainingBytes.map { "\($0) B" } ?? "未知"
                lines.append("- \(st.name) [`\(hex(st.base))–\(hex(st.initialTop))` / \(st.capacityBytes) B]：\(st.state.label)，剩余 \(remText)")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    public func jsonReport() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - 内存越界与栈溢出分析器

public enum MemoryGuardAnalyzer {
    /// 评估单次写入事件（精确区分最后一个合法字节、跨边界写、DMA 越界与未知堆对象边界）
    public static func evaluateWrite(
        _ event: MemoryWriteEvent,
        in memoryMap: MemoryMap,
        previousFirstSeen: [String: UInt64] = [:]
    ) -> MemoryWriteObservation {
        let start = UInt64(event.address)
        let end = start + UInt64(event.byteLength)
        let lastWritten = UInt32(min(UInt64(UInt32.max), end - 1))
        let trackingKey = event.historyKey
        let firstSeen = previousFirstSeen[trackingKey] ?? event.virtualTimeUS

        // 1. 优先检查是否超出芯片物理 RAM（例如 DMA 越界或野指针写到非 RAM）
        if !memoryMap.isWithinPhysicalRAM(event.address, length: event.byteLength) {
            let isDMA: Bool
            if case .dma = event.source { isDMA = true } else { isDMA = false }
            let verdict: MemoryBoundaryVerdict = isDMA ? .dmaOutOfBounds : .outOfBounds
            // 只统计落在 RAM 外的字节，起点在 RAM 内时以第一个越界地址定位。
            let bank = memoryMap.sramRanges.first { $0.contains(event.address) }
            let firstBad = bank.map { UInt32(clamping: UInt64($0.upperBound) + 1) } ?? event.address
            let inside = memoryMap.sramRanges.reduce(0) { sum, range in
                let lo = max(start, UInt64(range.lowerBound))
                let hi = min(end, UInt64(range.upperBound) + 1)
                return sum + (hi > lo ? Int(hi - lo) : 0)
            }
            let reason = isDMA
                ? "\(event.source.label) 写入 \(hex(event.address))（\(event.byteLength) B）超出芯片物理 SRAM 范围"
                : "\(event.source.label) 写入 \(hex(event.address))（\(event.byteLength) B）超出可写物理 SRAM 范围"
            return MemoryWriteObservation(
                event: event,
                verdict: verdict,
                canDetermineBounds: true,
                matchedRegionName: event.expectedRegionName,
                firstOverflowAddress: firstBad,
                overflowBytes: event.byteLength - inside,
                firstSeenVirtualTimeUS: firstSeen,
                explanation: reason
            )
        }

        // 2. 确定目标参考区域（优先显式指定的预期区域，其次起始地址最精细区域）
        let targetRegion: MemoryRegion?
        if event.dmaOrigin != nil && event.expectedRegionName == nil {
            // 原目标不明确时，不能把中途经过的相邻对象或整段 .bss 当作缓冲区。
            targetRegion = nil
        } else if let expected = event.expectedRegionName {
            // 指定对象不存在时，不能用更大的 .bss 段代替它判为合法。
            targetRegion = memoryMap.region(named: expected)
        } else {
            targetRegion = memoryMap.mostSpecificRegion(at: event.address)
        }

        // 3. 未知堆对象边界判断：若落在 Heap 区且无更精细的已知对象/用户边界，严格显示「无法判断」
        if let region = targetRegion, region.kind == .heap {
            return MemoryWriteObservation(
                event: event,
                verdict: .unknownHeapBoundary,
                canDetermineBounds: false,
                matchedRegionName: region.name,
                firstOverflowAddress: nil,
                overflowBytes: 0,
                firstSeenVirtualTimeUS: firstSeen,
                explanation: "无法判断：目标地址 \(hex(event.address)) 位于动态堆区「\(region.name)」，缺少单个堆对象的分配边界元数据。"
            )
        }
        if targetRegion == nil {
            if let origin = event.dmaOrigin {
                return MemoryWriteObservation(event: event, verdict: .unknownHeapBoundary,
                    canDetermineBounds: false, matchedRegionName: nil, firstOverflowAddress: nil,
                    overflowBytes: 0, firstSeenVirtualTimeUS: firstSeen,
                    explanation: "DMA 起点 \(hex(origin)) 缺少唯一对象边界。仅确认写地址在物理 RAM 内。")
            }
            // 若在物理 RAM 内但不在任何已索引段/符号/栈/用户区，同样视为未知动态对象区间
            let inHeap = memoryMap.heapRegions.first { $0.contains(address: event.address) }
            return MemoryWriteObservation(
                event: event,
                verdict: .unknownHeapBoundary,
                canDetermineBounds: false,
                matchedRegionName: inHeap?.name,
                firstOverflowAddress: nil,
                overflowBytes: 0,
                firstSeenVirtualTimeUS: firstSeen,
                explanation: "无法判断：目标地址 \(hex(event.address)) 位于未索引的动态内存区间，缺少对象边界信息。"
            )
        }

        let region = targetRegion!
        let isDMA: Bool
        if case .dma = event.source { isDMA = true } else { isDMA = false }

        // 4. 目标完全位于已知区域之内
        if region.containsRange(address: event.address, length: event.byteLength) {
            // 检查是否正好触及最后一个合法字节（不误报）
            if lastWritten == region.lastByte {
                return MemoryWriteObservation(
                    event: event,
                    verdict: .legalLastByte,
                    canDetermineBounds: true,
                    matchedRegionName: region.name,
                    firstOverflowAddress: nil,
                    overflowBytes: 0,
                    firstSeenVirtualTimeUS: firstSeen,
                    explanation: "\(event.source.label) 写入「\(region.name)」最后一个合法字节 \(hex(region.lastByte))（合法范围内，无越界）。"
                )
            }
            return MemoryWriteObservation(
                event: event,
                verdict: .withinBounds,
                canDetermineBounds: true,
                matchedRegionName: region.name,
                firstOverflowAddress: nil,
                overflowBytes: 0,
                firstSeenVirtualTimeUS: firstSeen,
                explanation: "\(event.source.label) 写入 \(hex(event.address))（\(event.byteLength) B）位于「\(region.name)」合法范围内。"
            )
        }

        // 5. 跨边界写：与目标区域重叠，但低端或高端超出边界
        if region.overlaps(address: event.address, length: event.byteLength) {
            let overflowAddr: UInt32
            let overflowCount: Int
            if start < UInt64(region.base) {
                overflowAddr = event.address
                overflowCount = event.byteLength - Int(min(end, region.endExclusive) - UInt64(region.base))
            } else {
                overflowAddr = UInt32(min(UInt64(UInt32.max), region.endExclusive))
                overflowCount = Int(end - region.endExclusive)
            }
            let verdict: MemoryBoundaryVerdict = isDMA ? .dmaOutOfBounds : .crossBoundaryWrite
            return MemoryWriteObservation(
                event: event,
                verdict: verdict,
                canDetermineBounds: true,
                matchedRegionName: region.name,
                firstOverflowAddress: overflowAddr,
                overflowBytes: max(1, overflowCount),
                firstSeenVirtualTimeUS: firstSeen,
                explanation: "\(event.source.label) 对「\(region.name)」[\(hex(region.base))–\(hex(region.lastByte))] 发生跨边界写：起始 \(hex(event.address))（\(event.byteLength) B），自 \(hex(overflowAddr)) 起越界 \(max(1, overflowCount)) B。"
            )
        }

        // 6. 完全落在指定预期区域之外（例如 DMA 指针已经越过缓冲区末尾继续搬运）
        let verdict: MemoryBoundaryVerdict = isDMA ? .dmaOutOfBounds : .outOfBounds
        return MemoryWriteObservation(
            event: event,
            verdict: verdict,
            canDetermineBounds: true,
            matchedRegionName: region.name,
            firstOverflowAddress: event.address,
            overflowBytes: event.byteLength,
            firstSeenVirtualTimeUS: firstSeen,
            explanation: "\(event.source.label) 写入 \(hex(event.address))（\(event.byteLength) B）完全超出「\(region.name)」[\(hex(region.base))–\(hex(region.lastByte))]。"
        )
    }

    /// 检查预留哨兵测试区（严格禁止对非预留区写入/启用哨兵；观察模式下不修改用户内存）
    public static func inspectSentinels(
        zones: [MemorySentinelZone],
        mode: MemoryObservationMode,
        virtualTimeUS: UInt64,
        previousFirstSeen: [String: UInt64] = [:],
        readWord: (UInt32) throws -> UInt32
    ) -> [MemorySentinelReport] {
        var reports: [MemorySentinelReport] = []
        for zone in zones {
            guard zone.isReservedSentinelZone else {
                reports.append(MemorySentinelReport(
                    zone: zone,
                    status: .rejectedNonReservedRegion(reason: "「\(zone.name)」未标记为预留哨兵测试区，已拒绝启用哨兵以防修改用户内存。"),
                    firstSeenVirtualTimeUS: nil
                ))
                continue
            }
            guard zone.wordCount > 0, zone.wordCount <= 65536, zone.base.isMultiple(of: 4),
                  UInt64(zone.base) + UInt64(zone.byteLength) <= UInt64(UInt32.max) + 1 else {
                reports.append(MemorySentinelReport(zone: zone, status: .unreadable(reason: "哨兵地址或长度无效"), firstSeenVirtualTimeUS: nil))
                continue
            }
            var foundCorruption: MemorySentinelStatus?
            var readFailure: String?
            for idx in 0..<zone.wordCount {
                let addr = zone.base &+ UInt32(idx * 4)
                do {
                    let word = try readWord(addr)
                    if word != zone.expectedPattern {
                        foundCorruption = .corrupted(
                            corruptedAddress: addr,
                            wordIndex: idx,
                            expected: zone.expectedPattern,
                            actual: word
                        )
                        break
                    }
                } catch {
                    readFailure = error.localizedDescription
                    break
                }
            }
            if let fail = readFailure {
                reports.append(MemorySentinelReport(zone: zone, status: .unreadable(reason: fail), firstSeenVirtualTimeUS: nil))
            } else if let corrupted = foundCorruption {
                let firstSeen = previousFirstSeen[zone.id] ?? virtualTimeUS
                reports.append(MemorySentinelReport(zone: zone, status: corrupted, firstSeenVirtualTimeUS: firstSeen))
            } else {
                reports.append(MemorySentinelReport(zone: zone, status: .intact, firstSeenVirtualTimeUS: nil))
            }
        }
        return reports
    }

    /// 评估单个任务栈 / 主栈的水位与溢出状态
    public static func evaluateStack(
        _ stack: TaskStackDescriptor,
        memoryMap: MemoryMap,
        virtualTimeUS: UInt64,
        sentinelReports: [MemorySentinelReport] = [],
        previousFirstSeen: [String: UInt64] = [:]
    ) -> StackWaterlineReport {
        let cap = max(1, stack.capacityBytes)
        let firstSeen = previousFirstSeen[stack.id] ?? virtualTimeUS

        // 检查关联的预留哨兵是否被破坏
        let guardCorrupted = stack.guardSentinelBase.flatMap { guardBase in
            sentinelReports.first { $0.zone.base == guardBase && $0.status.isCorrupted }
        }

        // 检查 SP 合法性
        if let sp = stack.currentSP {
            // 空的下降栈允许 SP 指向 RAM 末尾后一字节，但不允许超过本栈的上界。
            let empty = sp == stack.initialTop && sp >= 4 && memoryMap.isWithinPhysicalRAM(sp - 4, length: 4)
            if sp > stack.initialTop || (!empty && !memoryMap.isWithinPhysicalRAM(sp, length: 4)) || (sp & 3) != 0 {
                return StackWaterlineReport(
                    id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
                    capacityBytes: stack.capacityBytes, currentSP: sp, usedBySPBytes: nil,
                    peakUsedBytes: nil, remainingBytes: nil, remainingPercent: nil,
                    warningRemainingPercent: stack.warningRemainingPercent,
                    state: .corruptedSP, firstSeenVirtualTimeUS: firstSeen,
                    detail: "SP \(hex(sp)) 未对齐、超出物理 SRAM 或超过当前栈顶。"
                )
            }
            if sp < stack.base {
                let overflow = Int(stack.base - sp)
                return StackWaterlineReport(
                    id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
                    capacityBytes: stack.capacityBytes, currentSP: sp,
                    usedBySPBytes: stack.capacityBytes + overflow,
                    peakUsedBytes: stack.capacityBytes + overflow,
                    remainingBytes: 0, remainingPercent: 0,
                    warningRemainingPercent: stack.warningRemainingPercent,
                    state: .overflowed, firstSeenVirtualTimeUS: firstSeen,
                    detail: "SP \(hex(sp)) 已跌破栈底 \(hex(stack.base))（越界 \(overflow) B）。"
                )
            }
        }

        if let corrupted = guardCorrupted {
            return StackWaterlineReport(
                id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
                capacityBytes: stack.capacityBytes, currentSP: stack.currentSP,
                usedBySPBytes: stack.currentSP.map { Int(max(0, Int64(stack.initialTop) - Int64($0))) },
                peakUsedBytes: stack.capacityBytes, remainingBytes: 0, remainingPercent: 0,
                warningRemainingPercent: stack.warningRemainingPercent,
                state: .overflowed, firstSeenVirtualTimeUS: corrupted.firstSeenVirtualTimeUS ?? firstSeen,
                detail: "栈底预留哨兵（\(hex(corrupted.zone.base))）已被改写，确认发生栈溢出。"
            )
        }

        let spRemaining: Int? = stack.currentSP.flatMap { sp in
            sp >= stack.base && sp <= stack.initialTop ? Int(sp - stack.base) : nil
        }
        let spUsed: Int? = stack.currentSP.flatMap { sp in
            sp >= stack.base && sp <= stack.initialTop ? Int(stack.initialTop - sp) : nil
        }
        let effectiveRemaining: Int?
        switch (stack.scannedFreeBytes, spRemaining) {
        case let (a?, b?): effectiveRemaining = min(a, b)
        case let (a?, nil): effectiveRemaining = a
        case let (nil, b?): effectiveRemaining = b
        case (nil, nil): effectiveRemaining = nil
        }

        let peakUsed = effectiveRemaining.map { max(0, stack.capacityBytes - $0) }
        let remPct = effectiveRemaining.map { Double($0) * 100.0 / Double(cap) }

        if let rem = effectiveRemaining {
            if rem == 0 {
                return StackWaterlineReport(
                    id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
                    capacityBytes: stack.capacityBytes, currentSP: stack.currentSP,
                    usedBySPBytes: spUsed, peakUsedBytes: stack.capacityBytes,
                    remainingBytes: 0, remainingPercent: 0,
                    warningRemainingPercent: stack.warningRemainingPercent,
                    state: .nearLimit, firstSeenVirtualTimeUS: firstSeen,
                    detail: "栈底填充区已耗尽（剩余 0 B），存在栈溢出风险。"
                )
            }
            if let remPct, remPct <= Double(stack.warningRemainingPercent) {
                return StackWaterlineReport(
                    id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
                    capacityBytes: stack.capacityBytes, currentSP: stack.currentSP,
                    usedBySPBytes: spUsed, peakUsedBytes: peakUsed,
                    remainingBytes: rem, remainingPercent: remPct,
                    warningRemainingPercent: stack.warningRemainingPercent,
                    state: .nearLimit, firstSeenVirtualTimeUS: firstSeen,
                    detail: String(format: "任务栈接近上限：剩余 %d / %d B（%.1f%% <= 阈值 %d%%）。", rem, stack.capacityBytes, remPct, stack.warningRemainingPercent)
                )
            }
        }

        return StackWaterlineReport(
            id: stack.id, name: stack.name, base: stack.base, initialTop: stack.initialTop,
            capacityBytes: stack.capacityBytes, currentSP: stack.currentSP,
            usedBySPBytes: spUsed, peakUsedBytes: peakUsed,
            remainingBytes: effectiveRemaining, remainingPercent: remPct,
            warningRemainingPercent: stack.warningRemainingPercent,
            state: .healthy, firstSeenVirtualTimeUS: nil,
            detail: effectiveRemaining.map { "栈空间正常，剩余 \($0) / \(stack.capacityBytes) B。" } ?? "栈边界已知，尚未扫描填充水位。"
        )
    }

    /// 综合生成内存越界与栈溢出报告
    public static func analyze(
        memoryMap: MemoryMap,
        observationMode: MemoryObservationMode = .observeOnly,
        virtualTimeUS: UInt64,
        writeEvents: [MemoryWriteEvent] = [],
        sentinelZones: [MemorySentinelZone] = [],
        taskStacks: [TaskStackDescriptor] = [],
        firmwareRecord: MemoryGuardFirmwareRecord? = nil,
        previousFirstSeen: [String: UInt64] = [:],
        readWord: (UInt32) throws -> UInt32
    ) -> MemoryGuardReport {
        // 观察模式下恒不修改用户内存；即使在 reservedSentinel 模式下，本分析器也严格只读检测，绝不改写非预留用户区
        let sentinelReports = inspectSentinels(
            zones: sentinelZones,
            mode: observationMode,
            virtualTimeUS: virtualTimeUS,
            previousFirstSeen: previousFirstSeen,
            readWord: readWord
        )
        var firstTimes = previousFirstSeen
        for event in writeEvents {
            let key = event.historyKey
            firstTimes[key] = min(firstTimes[key] ?? event.virtualTimeUS, event.virtualTimeUS)
        }
        let writeObservations = writeEvents.map {
            evaluateWrite($0, in: memoryMap, previousFirstSeen: firstTimes)
        }
        let stackReports = taskStacks.map {
            evaluateStack($0, memoryMap: memoryMap, virtualTimeUS: virtualTimeUS, sentinelReports: sentinelReports, previousFirstSeen: previousFirstSeen)
        }

        var violations: [MemoryGuardViolation] = []
        for obs in writeObservations where obs.verdict.isViolation {
            let kind: MemoryGuardViolationKind
            switch obs.verdict {
            case .crossBoundaryWrite: kind = .crossBoundaryWrite
            case .dmaOutOfBounds: kind = .dmaOutOfBounds
            default: kind = .outOfBoundsWrite
            }
            violations.append(MemoryGuardViolation(
                id: obs.event.sequence == nil ? nil : "write:" + obs.id,
                kind: kind,
                severity: .critical,
                writeAddress: obs.firstOverflowAddress ?? obs.event.address,
                byteLength: obs.overflowBytes > 0 ? obs.overflowBytes : obs.event.byteLength,
                source: obs.event.source,
                firstSeenVirtualTimeUS: obs.firstSeenVirtualTimeUS,
                regionName: obs.matchedRegionName,
                summary: "\(obs.event.source.label) \(kind.label) @ \(hex(obs.firstOverflowAddress ?? obs.event.address))",
                detail: obs.explanation
            ))
        }
        for s in sentinelReports {
            if case let .corrupted(addr, idx, expected, actual) = s.status {
                violations.append(MemoryGuardViolation(
                    kind: .sentinelCorrupted,
                    severity: .critical,
                    writeAddress: addr,
                    byteLength: 4,
                    source: .unknown,
                    firstSeenVirtualTimeUS: s.firstSeenVirtualTimeUS ?? virtualTimeUS,
                    regionName: s.zone.name,
                    summary: "预留哨兵「\(s.zone.name)」[\(idx)] 被改写",
                    detail: "地址 \(hex(addr)) 预期 \(hex(expected))，实测 \(hex(actual))。"
                ))
            }
        }
        for st in stackReports {
            switch st.state {
            case .healthy: break
            case .nearLimit:
                violations.append(MemoryGuardViolation(
                    kind: .stackNearLimit,
                    severity: .warning,
                    writeAddress: st.currentSP ?? st.base,
                    byteLength: 4,
                    source: .cpu,
                    firstSeenVirtualTimeUS: st.firstSeenVirtualTimeUS ?? virtualTimeUS,
                    regionName: st.name,
                    summary: "\(st.name) 接近栈上限",
                    detail: st.detail
                ))
            case .overflowed:
                violations.append(MemoryGuardViolation(
                    kind: .stackOverflow,
                    severity: .critical,
                    writeAddress: st.currentSP ?? st.base,
                    byteLength: 4,
                    source: .cpu,
                    firstSeenVirtualTimeUS: st.firstSeenVirtualTimeUS ?? virtualTimeUS,
                    regionName: st.name,
                    summary: "\(st.name) 发生栈溢出",
                    detail: st.detail
                ))
            case .corruptedSP:
                violations.append(MemoryGuardViolation(
                    kind: .stackCorruptedSP,
                    severity: .critical,
                    writeAddress: st.currentSP ?? st.base,
                    byteLength: 4,
                    source: .cpu,
                    firstSeenVirtualTimeUS: st.firstSeenVirtualTimeUS ?? virtualTimeUS,
                    regionName: st.name,
                    summary: "\(st.name) 栈指针损坏",
                    detail: st.detail
                ))
            }
        }

        return MemoryGuardReport(
            observationMode: observationMode,
            mutatesUserMemory: false,
            virtualTimeUS: virtualTimeUS,
            memoryMap: memoryMap,
            sentinelReports: sentinelReports,
            stackReports: stackReports,
            writeObservations: writeObservations,
            violations: violations,
            firmwareRecord: firmwareRecord
        )
    }
}

// MARK: - LabSession 只读接入

public extension LabSession {
    /// 只读解析固件 g_memguard_record（若当前固件包含该演示符号）
    func readMemoryGuardFirmwareRecord(at address: UInt32) throws -> MemoryGuardFirmwareRecord? {
        let count = MemoryGuardFirmwareRecord.wordCount
        guard !running, address.isMultiple(of: 4), [Board.sram, Board.ccm].contains(where: {
            $0.contains(address) && UInt64(address) + UInt64(count * 4) <= UInt64($0.upperBound)
        }) else { throw LabFailure("记录必须位于暂停会话的同一 RAM 区间。") }
        let words = try readWords((0..<count).map { address + UInt32($0 * 4) })
        guard let record = MemoryGuardFirmwareRecord(words: words), record.isValid else { return nil }
        return record
    }

    /// 严格只读执行内存越界与栈溢出分析（不向用户内存写入任何字节）
    func analyzeMemoryGuard(
        firmware: Firmware,
        observationMode: MemoryObservationMode = .observeOnly,
        userRegions: [UserMemoryRegionSpec] = [],
        extraWriteEvents: [MemoryWriteEvent] = [],
        extraSentinelZones: [MemorySentinelZone] = [],
        taskStacks: [TaskStackDescriptor] = [],
        firmwareRecordAddress: UInt32? = nil,
        virtualTimeUS suppliedTime: UInt64? = nil,
        previousFirstSeen: [String: UInt64] = [:]
    ) throws -> MemoryGuardReport {
        guard !running, firmware.sha256 == firmwareSHA256 else { throw LabFailure("请暂停并使用当前会话的固件。") }
        let virtualTimeUS: UInt64
        if let suppliedTime { virtualTimeUS = suppliedTime }
        else {
            let raw = try tagged("sysbus.trace ObservationTime", "OBS_US_")
            guard let time = UInt64(raw) else { throw LabFailure("无法读取暂停时刻。") }
            virtualTimeUS = time
        }
        let recAddr = firmwareRecordAddress ?? DebugWatch.record("g_memguard_record", words: MemoryGuardFirmwareRecord.wordCount, in: firmware)?.address
        let fwRecord = try recAddr.flatMap { try readMemoryGuardFirmwareRecord(at: $0) }
        var stacks = taskStacks
        if stacks.isEmpty, (try? rtosSymbols.get().stacks) != nil,
           let rows = try rtosSnapshot(includeStacks: true).stacks?.rows {
            stacks = rows.map { TaskStackDescriptor(rtosStack: $0) }
        }
        var sentinels = extraSentinelZones
        var writes = extraWriteEvents

        // PSP 活跃时 SP 不是 MSP。缺少栈底符号时不把估计的 4 KiB 当成确定边界。
        var map = MemoryMapBuilder.build(firmware: firmware, taskStacks: stacks, userRegions: userRegions)
        if let main = map.regions.first(where: { $0.kind == .mainStack && $0.source == .linkerSymbol }),
           let msp = try? valuesFor("sysbus.cpu MSPCURR", count: 1).first {
            stacks.append(TaskStackDescriptor(id: "msp:main", name: main.name, base: main.base,
                initialTop: UInt32(clamping: main.endExclusive), capacityBytes: main.byteLength, currentSP: msp))
        }

        // 若存在可控演示固件记录，自动挂载其明确预留的哨兵区与模拟任务栈
        if let rec = fwRecord {
            // 只对固件显式导出的演示区间做只读扫描，不能信任 SRAM 内的任意长度或指针。
            let zones = [("g_guarded_buf", rec.guardedBufBase, 16), ("g_task_stack", rec.taskStackBase, 256),
                         ("g_sentinel_head", rec.sentinelHeadBase, 16), ("g_sentinel_tail", rec.sentinelTailBase, 16),
                         ("g_task_stack_guard", rec.taskStackGuardBase, 16), ("g_heap_pool", rec.heapPoolBase, 256)]
            for (name, base, length) in zones {
                guard map.isWithinPhysicalRAM(base, length: length), base.isMultiple(of: 4),
                      map.regions.contains(where: { $0.source == .linkerSymbol && $0.name == name && $0.base == base && $0.byteLength == length })
                else { throw LabFailure("演示固件记录与 ELF 对象不一致：" + name) }
            }
            sentinels.append(MemorySentinelZone(
                name: "g_sentinel_head",
                base: rec.sentinelHeadBase,
                wordCount: 4,
                expectedPattern: 0xA5A5_5A5A,
                isReservedSentinelZone: true
            ))
            sentinels.append(MemorySentinelZone(
                name: "g_sentinel_tail",
                base: rec.sentinelTailBase,
                wordCount: 4,
                expectedPattern: 0xDEAD_BEEF,
                isReservedSentinelZone: true
            ))
            sentinels.append(MemorySentinelZone(
                name: "g_task_stack_guard",
                base: rec.taskStackGuardBase,
                wordCount: 4,
                expectedPattern: 0xCAFE_BABE,
                isReservedSentinelZone: true
            ))

            // 扫描模拟任务栈低端连续 0xA5A5A5A5 填充字数
            let stackWords = try readWords((0..<(rec.taskStackBytes / 4)).map { rec.taskStackBase + UInt32($0 * 4) })
            let freeWords = stackWords.prefix { $0 == 0xA5A5_A5A5 }.count
            stacks.append(TaskStackDescriptor(
                id: "demo:task_stack",
                name: "g_task_stack",
                base: rec.taskStackBase,
                initialTop: rec.taskStackBase &+ UInt32(rec.taskStackBytes),
                capacityBytes: rec.taskStackBytes,
                currentSP: rec.simulatedTaskSP,
                fillByte: 0xA5,
                scannedFreeBytes: freeWords * 4,
                warningRemainingPercent: 20,
                guardSentinelBase: rec.taskStackGuardBase,
                guardSentinelWords: 4
            ))

            map = MemoryMapBuilder.build(firmware: firmware, taskStacks: stacks.filter { $0.id != "msp:main" }, userRegions: userRegions)
            if rec.lastWriteAddress != 0 && rec.lastWriteLength > 0 {
                writes.append(MemoryWriteEvent(
                    address: rec.lastWriteAddress,
                    byteLength: rec.lastWriteLength,
                    source: .cpu,
                    virtualTimeUS: virtualTimeUS,
                    expectedRegionName: rec.scenario <= 2 ? "g_guarded_buf" : "g_task_stack"
                ))
            }
        }

        let journal = try memoryWrites(in: map)
        writes += journal.events
        writes += debugWrites
        writes.sort { $0.virtualTimeUS < $1.virtualTimeUS }
        let history = memoryGuardHistory.merging(previousFirstSeen) { _, supplied in supplied }
        var report = MemoryGuardAnalyzer.analyze(
            memoryMap: map,
            observationMode: observationMode,
            virtualTimeUS: virtualTimeUS,
            writeEvents: writes,
            sentinelZones: sentinels,
            taskStacks: stacks,
            firmwareRecord: fwRecord,
            previousFirstSeen: history,
            readWord: { addr in try self.readRAMWord(addr) }
        )
        report.droppedDMAWrites = journal.dropped
        report.droppedDebugWrites = debugWritesLost
        // 只保留本次仍存在的事件。恢复后再次出现的异常有独立的首次可见时刻。
        memoryGuardHistory.removeAll(keepingCapacity: true)
        for obs in report.writeObservations { memoryGuardHistory[obs.event.historyKey] = obs.firstSeenVirtualTimeUS }
        for zone in report.sentinelReports { memoryGuardHistory[zone.zone.id] = zone.firstSeenVirtualTimeUS }
        for stack in report.stackReports { memoryGuardHistory[stack.id] = stack.firstSeenVirtualTimeUS }
        return report
    }
}
