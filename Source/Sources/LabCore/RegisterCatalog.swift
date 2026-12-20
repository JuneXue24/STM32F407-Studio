import Foundation

/// 寄存器总线宽度（位）。
public enum RegisterWidth: Int, Codable, Hashable, Sendable {
    case bits8 = 8
    case bits16 = 16
    case bits32 = 32

    public var byteCount: Int { rawValue / 8 }
    public var mask: UInt32 {
        switch self {
        case .bits8: return 0x0000_00FF
        case .bits16: return 0x0000_FFFF
        case .bits32: return 0xFFFF_FFFF
        }
    }
    public var label: String { "\(rawValue) 位" }
}

/// 寄存器访问属性（对应 ST 参考手册 RM0090 / RM0008 访问权限标注）。
public enum RegisterAccess: String, Codable, Hashable, Sendable {
    case readWrite = "RW"
    case readOnly = "RO"
    case writeOnly = "WO"
    case readClearWrite0 = "RC_W0"
    case readClearWrite1 = "RC_W1"
    case readSet = "RS"

    public var isReadable: Bool { self != .writeOnly }

    public var chineseLabel: String {
        switch self {
        case .readWrite: return "读写 (RW)"
        case .readOnly: return "只读 (RO)"
        case .writeOnly: return "只写 (WO)"
        case .readClearWrite0: return "读/写0清 (RC_W0)"
        case .readClearWrite1: return "读/写1清 (RC_W1)"
        case .readSet: return "读/置位 (RS)"
        }
    }
}

/// 寄存器总线读副作用分类。
public enum RegisterReadSideEffect: Equatable, Hashable, Sendable {
    /// 安全只读，总线读取不会改变硬件标志、FIFO 或外设状态机。
    case none
    /// 读取（或组合读取序列）会清除硬件状态标志。
    case clearsFlags(String)
    /// 读取会消费数据寄存器或弹出 FIFO，改变收发队列深度。
    case consumesData(String)
    /// 只写寄存器，发起总线读取无意义或返回未定义/零值。
    case writeOnly

    public var isHazardous: Bool {
        if case .none = self { return false }
        return true
    }

    public var badgeTitle: String {
        switch self {
        case .none: return "安全"
        case .clearsFlags: return "读清标志"
        case .consumesData: return "读耗数据/FIFO"
        case .writeOnly: return "只写"
        }
    }

    public var summary: String {
        switch self {
        case .none:
            return "无读副作用，可安全批量采样"
        case .clearsFlags(let detail):
            return "危险读（清标志）：\(detail)，仅显示历史镜像"
        case .consumesData(let detail):
            return "危险读（耗数据/FIFO）：\(detail)，仅显示历史镜像"
        case .writeOnly:
            return "只写寄存器：不发起总线读取，仅显示历史镜像"
        }
    }
}

/// 按芯片、外设、寄存器三层索引的单个寄存器完整描述。
public struct RegisterDescriptor: Identifiable, Hashable, Sendable {
    public let chip: BoardProfile
    public let peripheral: String
    public let name: String
    public let shortName: String
    public let address: UInt32
    public let width: RegisterWidth
    public let access: RegisterAccess
    public let readSideEffect: RegisterReadSideEffect
    public let description: String

    public var id: String { "\(chip.rawValue):\(name)" }
    public var isHazardousRead: Bool { readSideEffect.isHazardous || !access.isReadable }
    public var legacyRegister: Register { Register(name: name, address: address, description: description) }

    public init(
        chip: BoardProfile,
        peripheral: String,
        shortName: String,
        address: UInt32,
        width: RegisterWidth = .bits32,
        access: RegisterAccess = .readWrite,
        readSideEffect: RegisterReadSideEffect = .none,
        description: String
    ) {
        self.chip = chip
        self.peripheral = peripheral
        self.shortName = shortName
        self.name = "\(peripheral)_\(shortName)"
        self.address = address
        self.width = width
        self.access = access
        self.readSideEffect = readSideEffect
        self.description = description
    }
}

/// 单个外设分组及其下属寄存器列表。
public struct PeripheralGroup: Identifiable, Hashable, Sendable {
    public let chip: BoardProfile
    public let name: String
    public let category: String
    public let baseAddress: UInt32
    public let registers: [RegisterDescriptor]

    public var id: String { "\(chip.rawValue):\(name)" }
    public var safeRegisters: [RegisterDescriptor] { registers.filter { !$0.isHazardousRead } }
    public var hazardousRegisters: [RegisterDescriptor] { registers.filter(\.isHazardousRead) }
    public var safeCount: Int { safeRegisters.count }
    public var hazardousCount: Int { hazardousRegisters.count }
}

/// 芯片级分层寄存器目录（STM32F407VET6 与 STM32F103C8T6 各自独立描述）。
public struct ChipRegisterCatalog: Sendable {
    public let chip: BoardProfile
    public let referenceManual: String
    public let peripherals: [PeripheralGroup]
    public let allRegisters: [RegisterDescriptor]
    public let byAddress: [UInt32: RegisterDescriptor]
    public let byName: [String: RegisterDescriptor]
    public let mappedRanges: [Range<UInt32>]

    public init(chip: BoardProfile, referenceManual: String, peripherals: [PeripheralGroup]) {
        self.chip = chip
        self.referenceManual = referenceManual
        self.peripherals = peripherals
        let all = peripherals.flatMap(\.registers)
        self.allRegisters = all
        var addrMap: [UInt32: RegisterDescriptor] = [:]
        var nameMap: [String: RegisterDescriptor] = [:]
        for reg in all {
            addrMap[reg.address] = reg
            nameMap[reg.name] = reg
        }
        self.byAddress = addrMap
        self.byName = nameMap
        self.mappedRanges = peripherals.compactMap { group in
            guard let minAddr = group.registers.map(\.address).min(),
                  let maxReg = group.registers.max(by: { $0.address < $1.address }) else { return nil }
            return minAddr..<(maxReg.address &+ UInt32(max(4, maxReg.width.byteCount)))
        }
    }

    public func peripheral(named name: String) -> PeripheralGroup? {
        peripherals.first { $0.name == name }
    }

    public func register(at address: UInt32) -> RegisterDescriptor? {
        byAddress[address]
    }

    public func register(named name: String) -> RegisterDescriptor? {
        byName[name]
    }

    /// 仅当地址精确落在当前芯片已建模寄存器表中时视为已映射，未映射区域一律不发起总线访问。
    public func isMapped(_ address: UInt32) -> Bool {
        byAddress[address] != nil
    }

    public func search(_ query: String, peripheral: String? = nil) -> [RegisterDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool: [RegisterDescriptor]
        if let peripheral, trimmed.isEmpty {
            pool = self.peripheral(named: peripheral)?.registers ?? []
        } else {
            pool = allRegisters
        }
        guard !trimmed.isEmpty else { return pool }
        return pool.filter { reg in
            reg.name.localizedCaseInsensitiveContains(trimmed)
                || reg.peripheral.localizedCaseInsensitiveContains(trimmed)
                || reg.description.localizedCaseInsensitiveContains(trimmed)
                || hex(reg.address).localizedCaseInsensitiveContains(trimmed)
        }
    }
}

/// 单个观察窗口或面板提交的寄存器刷新请求。
public struct RegisterRefreshRequest: Equatable, Sendable {
    public let windowID: String
    public let addresses: [UInt32]

    public init(windowID: String, addresses: [UInt32]) {
        self.windowID = windowID
        self.addresses = addresses
    }

    public init(windowID: String, registers: [RegisterDescriptor]) {
        self.windowID = windowID
        self.addresses = registers.map(\.address)
    }
}

/// 一次刷新周期经过去重、危险项分流和未映射过滤后的执行计划。
public struct RegisterRefreshPlan: Equatable, Sendable {
    public let chip: BoardProfile
    public let windowCount: Int
    public let totalRequestedCount: Int
    /// 去重后允许发起真实总线读取的安全已映射寄存器地址（保序）。
    public let safeReadAddresses: [UInt32]
    /// 跨窗口或同窗口内合并消除的重复地址次数。
    public let deduplicatedCount: Int
    /// 有读副作用或只写的寄存器地址：禁止总线读取，仅展示历史镜像。
    public let hazardousMirrorAddresses: [UInt32]
    /// 不在当前芯片映射表中的地址：禁止发起任何总线访问。
    public let unmappedSkippedAddresses: [UInt32]
}

/// 一次批量刷新周期的结果与统计。
public struct RegisterRefreshResult: Equatable, Sendable {
    public let plan: RegisterRefreshPlan
    /// 本次真实总线批量读取到的安全寄存器最新值。
    public let freshValues: [UInt32: UInt32]
    /// 为危险寄存器提供的历史镜像值（不触发总线读）。
    public let mirrorValues: [UInt32: UInt32]
    /// 本次实际向仿真总线发起读取的地址个数（恒等于 `plan.safeReadAddresses.count`）。
    public let busReadCount: Int

    /// 合并后的只读展示视图（安全项取最新值，危险项取历史镜像）。
    public var combinedDisplayValues: [UInt32: UInt32] {
        var merged = mirrorValues
        for (addr, value) in freshValues {
            merged[addr] = value
        }
        return merged
    }
}

/// 多窗口寄存器批量刷新协调器：先跨窗口去重，再过滤未映射与危险项，最后单次批量读取安全寄存器。
public enum RegisterRefreshCoordinator {
    public static func plan(
        requests: [RegisterRefreshRequest],
        catalog: ChipRegisterCatalog
    ) -> RegisterRefreshPlan {
        var seen = Set<UInt32>()
        var safe: [UInt32] = []
        var hazardous: [UInt32] = []
        var unmapped: [UInt32] = []
        var totalRequested = 0
        var deduplicated = 0

        for req in requests {
            for address in req.addresses {
                totalRequested += 1
                guard seen.insert(address).inserted else {
                    deduplicated += 1
                    continue
                }
                guard let descriptor = catalog.register(at: address) else {
                    unmapped.append(address)
                    continue
                }
                if descriptor.isHazardousRead {
                    hazardous.append(address)
                } else {
                    safe.append(address)
                }
            }
        }

        return RegisterRefreshPlan(
            chip: catalog.chip,
            windowCount: Set(requests.map(\.windowID)).count,
            totalRequestedCount: totalRequested,
            safeReadAddresses: safe,
            deduplicatedCount: deduplicated,
            hazardousMirrorAddresses: hazardous,
            unmappedSkippedAddresses: unmapped
        )
    }

    public static func execute(
        requests: [RegisterRefreshRequest],
        catalog: ChipRegisterCatalog,
        mirror: [UInt32: UInt32] = [:],
        readWords: ([UInt32]) throws -> [UInt32]
    ) throws -> RegisterRefreshResult {
        let plan = self.plan(requests: requests, catalog: catalog)
        var fresh: [UInt32: UInt32] = [:]
        if !plan.safeReadAddresses.isEmpty {
            let words = try readWords(plan.safeReadAddresses)
            guard words.count == plan.safeReadAddresses.count else {
                throw LabFailure("批量寄存器读取返回数量不一致（期望 \(plan.safeReadAddresses.count)，实际 \(words.count)）。")
            }
            for (addr, raw) in zip(plan.safeReadAddresses, words) {
                let mask = catalog.register(at: addr)?.width.mask ?? 0xFFFF_FFFF
                fresh[addr] = raw & mask
            }
        }
        var mirrored: [UInt32: UInt32] = [:]
        for addr in plan.hazardousMirrorAddresses {
            if let cached = mirror[addr] {
                mirrored[addr] = cached
            }
        }
        return RegisterRefreshResult(
            plan: plan,
            freshValues: fresh,
            mirrorValues: mirrored,
            busReadCount: plan.safeReadAddresses.count
        )
    }
}

/// 按芯片维护的权威寄存器分层索引（F407 与 F103 完全独立）。
public enum RegisterCatalogIndex {
    public static let f407: ChipRegisterCatalog = buildF407Catalog()
    public static let f103: ChipRegisterCatalog = buildF103Catalog()

    public static func catalog(for chip: BoardProfile) -> ChipRegisterCatalog {
        switch chip {
        case .xyd407: return f407
        case .mini103: return f103
        }
    }

    // MARK: - STM32F407VET6 (RM0090)

    private static func buildF407Catalog() -> ChipRegisterCatalog {
        let chip = BoardProfile.xyd407

        // 从现有 Register.all 吸收所有既有安全寄存器，确保 100% 向后兼容。
        var grouped: [String: [RegisterDescriptor]] = [:]
        var order: [String] = []
        var seenAddresses = Set<UInt32>()

        func append(_ desc: RegisterDescriptor) {
            guard seenAddresses.insert(desc.address).inserted else { return }
            if grouped[desc.peripheral] == nil {
                order.append(desc.peripheral)
                grouped[desc.peripheral] = []
            }
            grouped[desc.peripheral]?.append(desc)
        }

        for legacy in Register.all {
            let (periph, short) = splitRegisterName(legacy.name)
            let meta = inferF407Metadata(peripheral: periph, shortName: short)
            append(RegisterDescriptor(
                chip: chip,
                peripheral: periph,
                shortName: short,
                address: legacy.address,
                width: meta.width,
                access: meta.access,
                readSideEffect: meta.sideEffect,
                description: legacy.description
            ))
        }

        // 补充只写与读副作用危险寄存器，使其在寄存器浏览器中可见但严格只显示历史镜像。
        for port in ["A", "B", "C", "D", "E", "H"] {
            let base = Pin("P\(port)0")!.gpioBase
            append(RegisterDescriptor(
                chip: chip, peripheral: "GPIO\(port)", shortName: "BSRR",
                address: base + 0x18, width: .bits32, access: .writeOnly,
                readSideEffect: .writeOnly,
                description: "端口置位/复位寄存器（高 16 位复位，低 16 位置位）"
            ))
        }

        for (uart, base): (String, UInt32) in [("USART1", 0x4001_1000), ("USART2", 0x4000_4400)] {
            append(RegisterDescriptor(
                chip: chip, peripheral: uart, shortName: "SR",
                address: base + 0x00, width: .bits16, access: .readClearWrite0,
                readSideEffect: .clearsFlags("连续读取 SR 与 DR 会清除 ORE/NE/FE/PE 错误标志"),
                description: "串口状态寄存器（TXE/TC/RXNE/IDLE/ORE）"
            ))
            append(RegisterDescriptor(
                chip: chip, peripheral: uart, shortName: "DR",
                address: base + 0x04, width: .bits16, access: .readWrite,
                readSideEffect: .consumesData("读取 DR 会弹出接收字节并清除 RXNE 标志，破坏固件收包"),
                description: "串口收发数据寄存器"
            ))
        }

        append(RegisterDescriptor(
            chip: chip, peripheral: "SysTick", shortName: "CTRL",
            address: 0xE000_E010, width: .bits32, access: .readWrite,
            readSideEffect: .clearsFlags("读取 CTRL 会清除第 16 位 COUNTFLAG 计数到达标志"),
            description: "SysTick 控制与状态寄存器"
        ))

        for (spi, base): (String, UInt32) in [("SPI1", 0x4001_3000), ("SPI2", 0x4000_3800)] {
            append(RegisterDescriptor(
                chip: chip, peripheral: spi, shortName: "SR",
                address: base + 0x08, width: .bits16, access: .readOnly,
                readSideEffect: .none,
                description: "SPI 状态寄存器（RXNE/TXE/BSY/OVR）"
            ))
            append(RegisterDescriptor(
                chip: chip, peripheral: spi, shortName: "DR",
                address: base + 0x0C, width: .bits16, access: .readWrite,
                readSideEffect: .consumesData("读取 SPI_DR 会弹出接收缓冲并清除 RXNE 标志"),
                description: "SPI 数据寄存器"
            ))
        }

        for (i2c, base): (String, UInt32) in [("I2C1", 0x4000_5400), ("I2C2", 0x4000_5800)] {
            append(RegisterDescriptor(
                chip: chip, peripheral: i2c, shortName: "DR",
                address: base + 0x10, width: .bits8, access: .readWrite,
                readSideEffect: .consumesData("读取 I2C_DR 会弹出接收字节并清除 RxNE"),
                description: "I²C 数据寄存器"
            ))
            append(RegisterDescriptor(
                chip: chip, peripheral: i2c, shortName: "SR1",
                address: base + 0x14, width: .bits16, access: .readClearWrite0,
                readSideEffect: .clearsFlags("读 SR1 后读 SR2 会清除 ADDR 标志并推进硬件状态机"),
                description: "I²C 状态寄存器 1"
            ))
            append(RegisterDescriptor(
                chip: chip, peripheral: i2c, shortName: "SR2",
                address: base + 0x18, width: .bits16, access: .readOnly,
                readSideEffect: .clearsFlags("紧随 SR1 读取 SR2 会清除 ADDR 标志"),
                description: "I²C 状态寄存器 2"
            ))
        }

        append(RegisterDescriptor(
            chip: chip, peripheral: "ADC1", shortName: "DR",
            address: 0x4001_204C, width: .bits32, access: .readOnly,
            readSideEffect: .consumesData("读取 ADC1_DR 会硬件清除 ADC1_SR.EOC 转换完成标志"),
            description: "常规通道转换数据寄存器"
        ))

        append(RegisterDescriptor(
            chip: chip, peripheral: "SDIO", shortName: "FIFO",
            address: 0x4001_2C80, width: .bits32, access: .readWrite,
            readSideEffect: .consumesData("读取 SDIO_FIFO 会弹出 32 位接收字并减少 FIFO 深度"),
            description: "SDIO 数据 FIFO（32×32 位）"
        ))

        // 定时器 CCR1–4 标为危险读（输入捕获模式下读 CCRx 会清除 CCxIF）
        for (index, base) in TimerRegisters.bases.enumerated() {
            let n = index + 1
            guard n != 6 && n != 7 else { continue }
            let width: RegisterWidth = (n == 2 || n == 5) ? .bits32 : .bits16
            for ch in 1...4 {
                append(RegisterDescriptor(
                    chip: chip, peripheral: "TIM\(n)", shortName: "CCR\(ch)",
                    address: base + 0x34 + UInt32((ch - 1) * 4),
                    width: width, access: .readWrite,
                    readSideEffect: .clearsFlags("输入捕获模式下读取 CCR\(ch) 会确认并清除 CC\(ch)IF 标志"),
                    description: "通道 \(ch) 捕获/比较寄存器"
                ))
            }
        }

        // DMA1 / DMA2 控制器安全状态寄存器、只写清标志寄存器及全部 8 路流控制/计数寄存器
        for (dma, base): (String, UInt32) in [("DMA1", 0x4002_6000), ("DMA2", 0x4002_6400)] {
            append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "LISR", address: base + 0x00, width: .bits32, access: .readOnly, description: "低位流 (0–3) 中断状态寄存器"))
            append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "HISR", address: base + 0x04, width: .bits32, access: .readOnly, description: "高位流 (4–7) 中断状态寄存器"))
            append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "LIFCR", address: base + 0x08, width: .bits32, access: .writeOnly, readSideEffect: .writeOnly, description: "低位流中断标志清除寄存器"))
            append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "HIFCR", address: base + 0x0C, width: .bits32, access: .writeOnly, readSideEffect: .writeOnly, description: "高位流中断标志清除寄存器"))
            for s in 0..<8 {
                let streamOffset = 0x10 + UInt32(s * 0x18)
                append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "S\(s)CR", address: base + streamOffset, width: .bits32, access: .readWrite, description: "流 \(s) 配置寄存器"))
                append(RegisterDescriptor(chip: chip, peripheral: dma, shortName: "S\(s)NDTR", address: base + streamOffset + 0x04, width: .bits16, access: .readWrite, description: "流 \(s) 剩余传输计数"))
            }
        }

        // CAN1 控制/状态与 FIFO 寄存器
        let canBase: UInt32 = 0x4000_6400
        append(RegisterDescriptor(chip: chip, peripheral: "CAN1", shortName: "MCR", address: canBase + 0x00, width: .bits32, access: .readWrite, description: "bxCAN 主控制寄存器"))
        append(RegisterDescriptor(chip: chip, peripheral: "CAN1", shortName: "MSR", address: canBase + 0x04, width: .bits32, access: .readClearWrite1, description: "bxCAN 主状态寄存器"))
        append(RegisterDescriptor(chip: chip, peripheral: "CAN1", shortName: "RF0R", address: canBase + 0x0C, width: .bits32, access: .readWrite, description: "接收 FIFO 0 挂起报文深度与控制"))
        append(RegisterDescriptor(chip: chip, peripheral: "CAN1", shortName: "ESR", address: canBase + 0x18, width: .bits32, access: .readOnly, description: "错误状态寄存器（TEC/REC/BOFF）"))

        let preferredOrder = [
            "GPIOA", "GPIOB", "GPIOC", "GPIOD", "GPIOE", "GPIOH",
            "RCC", "SYSCFG", "EXTI", "SysTick",
            "USART1", "USART2", "SPI1", "SPI2", "I2C1", "I2C2", "CAN1",
            "ADC1", "ADC_COMMON", "DMA1", "DMA2",
            "TIM1", "TIM2", "TIM3", "TIM4", "TIM5", "TIM6", "TIM7", "TIM8",
            "SDIO", "RTC", "USBFS"
        ]
        var finalOrder: [String] = preferredOrder.filter { grouped[$0] != nil }
        for name in order where !finalOrder.contains(name) { finalOrder.append(name) }

        let groups: [PeripheralGroup] = finalOrder.compactMap { name in
            guard let regs = grouped[name], !regs.isEmpty else { return nil }
            let sorted = regs.sorted { $0.address < $1.address }
            return PeripheralGroup(
                chip: chip,
                name: name,
                category: categoryForPeripheral(name),
                baseAddress: sorted.first!.address,
                registers: sorted
            )
        }
        return ChipRegisterCatalog(chip: chip, referenceManual: "RM0090 (STM32F407VET6)", peripherals: groups)
    }

    // MARK: - STM32F103C8T6 (RM0008) — 完全独立描述

    private static func buildF103Catalog() -> ChipRegisterCatalog {
        let chip = BoardProfile.mini103
        var groups: [PeripheralGroup] = []

        func makeGroup(_ name: String, base: UInt32, defs: [(UInt32, String, RegisterWidth, RegisterAccess, RegisterReadSideEffect, String)]) {
            let regs = defs.map { offset, short, width, access, effect, desc in
                RegisterDescriptor(
                    chip: chip, peripheral: name, shortName: short,
                    address: base + offset, width: width, access: access,
                    readSideEffect: effect, description: desc
                )
            }.sorted { $0.address < $1.address }
            groups.append(PeripheralGroup(chip: chip, name: name, category: categoryForPeripheral(name), baseAddress: base, registers: regs))
        }

        // F103 GPIOA–D 位于 APB2 (0x40010800 起)，使用 CRL/CRH 而非 F407 的 MODER/AFRL/AFRH
        for (port, base): (String, UInt32) in [
            ("GPIOA", 0x4001_0800), ("GPIOB", 0x4001_0C00),
            ("GPIOC", 0x4001_1000), ("GPIOD", 0x4001_1400)
        ] {
            makeGroup(port, base: base, defs: [
                (0x00, "CRL",  .bits32, .readWrite, .none, "引脚 0–7 模式与配置寄存器（每 4 位对应 1 引脚）"),
                (0x04, "CRH",  .bits32, .readWrite, .none, "引脚 8–15 模式与配置寄存器（每 4 位对应 1 引脚）"),
                (0x08, "IDR",  .bits16, .readOnly,  .none, "端口输入数据寄存器"),
                (0x0C, "ODR",  .bits16, .readWrite, .none, "端口输出数据寄存器"),
                (0x10, "BSRR", .bits32, .writeOnly, .writeOnly, "端口位设置/清除寄存器"),
                (0x14, "BRR",  .bits16, .writeOnly, .writeOnly, "端口位清除寄存器（F103 专用）"),
                (0x18, "LCKR", .bits32, .readWrite, .none, "端口配置锁定寄存器")
            ])
        }

        // F103 使用 AFIO (0x40010000) 进行重映射与 EXTI 选择，而非 F407 的 SYSCFG
        makeGroup("AFIO", base: 0x4001_0000, defs: [
            (0x00, "EVCR",    .bits32, .readWrite, .none, "事件控制寄存器"),
            (0x04, "MAPR",    .bits32, .readWrite, .none, "复用重映射与调试 I/O 配置寄存器"),
            (0x08, "EXTICR1", .bits16, .readWrite, .none, "外部中断配置寄存器 1（EXTI0–3）"),
            (0x0C, "EXTICR2", .bits16, .readWrite, .none, "外部中断配置寄存器 2（EXTI4–7）"),
            (0x10, "EXTICR3", .bits16, .readWrite, .none, "外部中断配置寄存器 3（EXTI8–11）"),
            (0x14, "EXTICR4", .bits16, .readWrite, .none, "外部中断配置寄存器 4（EXTI12–15）")
        ])

        // F103 RCC 位于 0x40021000（区别于 F407 0x40023800）
        makeGroup("RCC", base: 0x4002_1000, defs: [
            (0x00, "CR",       .bits32, .readWrite, .none, "时钟控制寄存器（HSI/HSE/PLL）"),
            (0x04, "CFGR",     .bits32, .readWrite, .none, "时钟配置寄存器（PLL 倍频与总线分频）"),
            (0x08, "CIR",      .bits32, .readWrite, .none, "时钟中断寄存器"),
            (0x14, "AHBENR",   .bits32, .readWrite, .none, "AHB 外设时钟使能寄存器"),
            (0x18, "APB2ENR",  .bits32, .readWrite, .none, "APB2 外设时钟使能寄存器（GPIO/AFIO/USART1/ADC1）"),
            (0x1C, "APB1ENR",  .bits32, .readWrite, .none, "APB1 外设时钟使能寄存器（TIM2–4/USART2–3/I2C1）"),
            (0x20, "BDCR",     .bits32, .readWrite, .none, "备份域控制寄存器"),
            (0x24, "CSR",      .bits32, .readWrite, .none, "控制/状态寄存器（复位标志）")
        ])

        // F103 EXTI 位于 0x40010400（区别于 F407 0x40013C00）
        makeGroup("EXTI", base: 0x4001_0400, defs: [
            (0x00, "IMR",  .bits32, .readWrite,       .none, "中断屏蔽寄存器"),
            (0x08, "RTSR", .bits32, .readWrite,       .none, "上升沿触发选择寄存器"),
            (0x0C, "FTSR", .bits32, .readWrite,       .none, "下降沿触发选择寄存器"),
            (0x14, "PR",   .bits32, .readClearWrite1, .none, "挂起寄存器（写 1 清除）")
        ])

        makeGroup("SysTick", base: 0xE000_E010, defs: [
            (0x00, "CTRL", .bits32, .readWrite, .clearsFlags("读取 CTRL 会清除 COUNTFLAG 标志"), "SysTick 控制与状态寄存器"),
            (0x04, "LOAD", .bits32, .readWrite, .none, "24 位重装值"),
            (0x08, "VAL",  .bits32, .readWrite, .none, "当前计数值")
        ])

        // F103 USART1 位于 0x40013800（区别于 F407 0x40011000）
        for (uart, base): (String, UInt32) in [
            ("USART1", 0x4001_3800), ("USART2", 0x4000_4400), ("USART3", 0x4000_4800)
        ] {
            makeGroup(uart, base: base, defs: [
                (0x00, "SR",  .bits16, .readClearWrite0, .clearsFlags("连续读取 SR 与 DR 会清除 ORE/NE/FE/PE 错误标志"), "状态寄存器"),
                (0x04, "DR",  .bits16, .readWrite,       .consumesData("读取 DR 会弹出接收字节并清除 RXNE 标志"), "数据寄存器"),
                (0x08, "BRR", .bits16, .readWrite,       .none, "波特率分频寄存器"),
                (0x0C, "CR1", .bits16, .readWrite,       .none, "控制寄存器 1"),
                (0x10, "CR2", .bits16, .readWrite,       .none, "控制寄存器 2"),
                (0x14, "CR3", .bits16, .readWrite,       .none, "控制寄存器 3")
            ])
        }

        // F103 ADC1 位于 0x40012400（区别于 F407 0x40012000）
        makeGroup("ADC1", base: 0x4001_2400, defs: [
            (0x00, "SR",    .bits32, .readClearWrite0, .none, "ADC 状态寄存器（EOC/STRT）"),
            (0x04, "CR1",   .bits32, .readWrite,       .none, "ADC 控制寄存器 1"),
            (0x08, "CR2",   .bits32, .readWrite,       .none, "ADC 控制寄存器 2（含校准 CAL）"),
            (0x0C, "SMPR1", .bits32, .readWrite,       .none, "通道 10–17 采样时间寄存器"),
            (0x10, "SMPR2", .bits32, .readWrite,       .none, "通道 0–9 采样时间寄存器"),
            (0x2C, "SQR1",  .bits32, .readWrite,       .none, "常规序列寄存器 1"),
            (0x34, "SQR3",  .bits32, .readWrite,       .none, "常规序列寄存器 3"),
            (0x4C, "DR",    .bits32, .readOnly,        .consumesData("读取 ADC1_DR 会清除 ADC1_SR.EOC 标志"), "常规通道数据寄存器")
        ])

        // F103 SPI1 / I2C1 / DMA1
        makeGroup("SPI1", base: 0x4001_3000, defs: [
            (0x00, "CR1", .bits16, .readWrite, .none, "SPI 控制寄存器 1"),
            (0x04, "CR2", .bits16, .readWrite, .none, "SPI 控制寄存器 2"),
            (0x08, "SR",  .bits16, .readOnly,  .none, "SPI 状态寄存器"),
            (0x0C, "DR",  .bits16, .readWrite, .consumesData("读取 SPI1_DR 会清除 RXNE 并弹出缓冲"), "SPI 数据寄存器")
        ])

        makeGroup("I2C1", base: 0x4000_5400, defs: [
            (0x00, "CR1", .bits16, .readWrite,       .none, "I²C 控制寄存器 1"),
            (0x04, "CR2", .bits16, .readWrite,       .none, "I²C 控制寄存器 2"),
            (0x10, "DR",  .bits8,  .readWrite,       .consumesData("读取 I2C1_DR 会弹出接收字节并清除 RxNE"), "I²C 数据寄存器"),
            (0x14, "SR1", .bits16, .readClearWrite0, .clearsFlags("读 SR1 后读 SR2 会清除 ADDR 标志"), "I²C 状态寄存器 1"),
            (0x18, "SR2", .bits16, .readOnly,        .clearsFlags("紧随 SR1 读取 SR2 会清除 ADDR 标志"), "I²C 状态寄存器 2"),
            (0x1C, "CCR", .bits16, .readWrite,       .none, "I²C 时钟控制寄存器")
        ])

        var f103DmaDefs: [(UInt32, String, RegisterWidth, RegisterAccess, RegisterReadSideEffect, String)] = [
            (0x00, "ISR",  .bits32, .readOnly,  .none, "通道 1–7 中断状态寄存器"),
            (0x04, "IFCR", .bits32, .writeOnly, .writeOnly, "中断标志清除寄存器")
        ]
        for ch in 1...7 {
            let chOffset = 0x08 + UInt32((ch - 1) * 0x14)
            f103DmaDefs.append((chOffset, "CCR\(ch)", .bits32, .readWrite, .none, "通道 \(ch) 配置寄存器"))
            f103DmaDefs.append((chOffset + 0x04, "CNDTR\(ch)", .bits16, .readWrite, .none, "通道 \(ch) 传输数量寄存器"))
        }
        makeGroup("DMA1", base: 0x4002_0000, defs: f103DmaDefs)

        // F103 TIM1 (0x40012C00) 与 TIM2–TIM4 (0x40000000–0x40000800)，全部为 16 位计数器
        for (tim, base): (String, UInt32) in [
            ("TIM1", 0x4001_2C00), ("TIM2", 0x4000_0000),
            ("TIM3", 0x4000_0400), ("TIM4", 0x4000_0800)
        ] {
            var defs: [(UInt32, String, RegisterWidth, RegisterAccess, RegisterReadSideEffect, String)] = [
                (0x00, "CR1",  .bits16, .readWrite,       .none, "控制寄存器 1"),
                (0x0C, "DIER", .bits16, .readWrite,       .none, "DMA/中断使能寄存器"),
                (0x10, "SR",   .bits16, .readClearWrite0, .none, "状态寄存器"),
                (0x24, "CNT",  .bits16, .readWrite,       .none, "16 位当前计数值"),
                (0x28, "PSC",  .bits16, .readWrite,       .none, "预分频器"),
                (0x2C, "ARR",  .bits16, .readWrite,       .none, "自动重装寄存器"),
                (0x34, "CCR1", .bits16, .readWrite,       .clearsFlags("输入捕获模式下读取 CCR1 会清除 CC1IF 标志"), "通道 1 捕获/比较寄存器")
            ]
            if tim == "TIM1" {
                defs.append((0x30, "RCR",  .bits16, .readWrite, .none, "重复计数器"))
                defs.append((0x44, "BDTR", .bits16, .readWrite, .none, "刹车和死区寄存器"))
            }
            makeGroup(tim, base: base, defs: defs)
        }

        return ChipRegisterCatalog(chip: chip, referenceManual: "RM0008 (STM32F103C8T6)", peripherals: groups)
    }

    // MARK: - Helpers

    private static func splitRegisterName(_ fullName: String) -> (String, String) {
        if fullName.hasPrefix("ADC_COMMON_") {
            return ("ADC_COMMON", String(fullName.dropFirst("ADC_COMMON_".count)))
        }
        guard let idx = fullName.firstIndex(of: "_") else { return (fullName, fullName) }
        return (String(fullName[..<idx]), String(fullName[fullName.index(after: idx)...]))
    }

    private static func inferF407Metadata(
        peripheral: String,
        shortName: String
    ) -> (width: RegisterWidth, access: RegisterAccess, sideEffect: RegisterReadSideEffect) {
        if peripheral.hasPrefix("GPIO") {
            switch shortName {
            case "IDR": return (.bits16, .readOnly, .none)
            case "OTYPER", "ODR": return (.bits16, .readWrite, .none)
            case "BSRR": return (.bits32, .writeOnly, .writeOnly)
            default: return (.bits32, .readWrite, .none)
            }
        }
        if peripheral == "EXTI", shortName == "PR" {
            return (.bits32, .readClearWrite1, .none)
        }
        if peripheral.hasPrefix("USART") {
            return (.bits16, .readWrite, .none)
        }
        if peripheral.hasPrefix("SPI") || peripheral.hasPrefix("I2C") {
            return (.bits16, .readWrite, .none)
        }
        if peripheral == "ADC1" && shortName == "SR" {
            return (.bits32, .readClearWrite0, .none)
        }
        if peripheral == "SDIO" {
            if shortName == "STA" || shortName == "RESP1" || shortName == "DCOUNT" {
                return (.bits32, .readOnly, .none)
            }
            return (.bits32, .readWrite, .none)
        }
        if peripheral == "USBFS" && shortName == "GINTSTS" {
            return (.bits32, .readClearWrite1, .none)
        }
        if peripheral.hasPrefix("TIM") {
            let is32BitCounter = (peripheral == "TIM2" || peripheral == "TIM5") && (shortName == "CNT" || shortName == "ARR")
            let width: RegisterWidth = is32BitCounter ? .bits32 : .bits16
            let access: RegisterAccess = shortName == "SR" ? .readClearWrite0 : .readWrite
            return (width, access, .none)
        }
        return (.bits32, .readWrite, .none)
    }

    private static func categoryForPeripheral(_ name: String) -> String {
        if name.hasPrefix("GPIO") { return "GPIO" }
        if name.hasPrefix("TIM") { return "定时器" }
        if name.hasPrefix("USART") || name.hasPrefix("SPI") || name.hasPrefix("I2C") || name.hasPrefix("CAN") || name == "USBFS" {
            return "通信"
        }
        if name.hasPrefix("ADC") { return "模拟" }
        if name.hasPrefix("DMA") { return "DMA" }
        if name == "RCC" || name == "SYSCFG" || name == "AFIO" || name == "EXTI" || name == "SysTick" || name == "RTC" {
            return "系统与时钟"
        }
        return "存储与其他"
    }
}

extension LabSession {
    /// 按芯片分层索引执行跨窗口去重批量读取：安全已映射寄存器仅采一次，危险项走历史镜像，未映射区域不发起总线访问。
    public func readRegisterBatch(
        requests: [RegisterRefreshRequest],
        chip: BoardProfile = .xyd407,
        mirror: [UInt32: UInt32] = [:]
    ) throws -> RegisterRefreshResult {
        let catalog = RegisterCatalogIndex.catalog(for: chip)
        return try RegisterRefreshCoordinator.execute(
            requests: requests,
            catalog: catalog,
            mirror: mirror,
            readWords: readWords
        )
    }
}
