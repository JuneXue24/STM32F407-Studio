import Foundation

/// 寄存器位域访问规则（严格对应 ST RM0090 / RM0008 位域访问标记）。
public enum BitfieldAccessRule: String, Codable, Hashable, Sendable {
    case rw = "rw"
    case r = "r"
    case w = "w"
    case rc_w0 = "rc_w0"
    case rc_w1 = "rc_w1"
    case rc_r = "rc_r"
    case rs = "rs"

    public var chineseLabel: String {
        switch self {
        case .rw: return "读写 (rw)"
        case .r: return "只读 (r)"
        case .w: return "只写 (w)"
        case .rc_w0: return "读/写 0 清零 (rc_w0)"
        case .rc_w1: return "读/写 1 清零 (rc_w1)"
        case .rc_r: return "读后自动清零 (rc_r)"
        case .rs: return "读/写 1 置位 (rs)"
        }
    }

    public var ruleNote: String {
        switch self {
        case .rw:
            return "软件可自由读取与改写。"
        case .r:
            return "硬件更新，软件仅可读，写入无效。"
        case .w:
            return "只写位域：仅写入生效，总线读取恒返回 0 或未定义值，不可凭读回值判断状态。"
        case .rc_w0:
            return "写零清零（rc_w0）：硬件置位，软件写 0 清除、写 1 保持不变。"
        case .rc_w1:
            return "写一清零（rc_w1）：硬件置位，软件向该位写 1 清除、写 0 保持不变；应直接写掩码，避免读-改-写误清其他标志。"
        case .rc_r:
            return "读清（rc_r）：软件读取该寄存器（或按手册序列读取）会触发硬件自动清零。"
        case .rs:
            return "置位（rs）：软件仅可写 1 置位，硬件在操作完成后自动清零。"
        }
    }
}

/// 位域适用的芯片范围。
public enum BitfieldChipScope: String, Codable, Hashable, Sendable {
    case f407Only = "STM32F407"
    case f103Only = "STM32F103"
    case bothF407AndF103 = "STM32F407 / STM32F103"

    public func applies(to chip: BoardProfile) -> Bool {
        switch self {
        case .f407Only: return chip == .xyd407
        case .f103Only: return chip == .mini103
        case .bothF407AndF103: return true
        }
    }
}

/// 位域单个枚举编码说明（显式区分合法编码与保留编码）。
public struct BitfieldEnumValue: Equatable, Hashable, Sendable {
    public let value: UInt32
    public let label: String
    public let isReserved: Bool

    public init(_ value: UInt32, _ label: String, reserved: Bool = false) {
        self.value = value
        self.label = label
        self.isReserved = reserved
    }
}

/// 位域核实状态：未核实字段只展示原始值与未核实标记，禁止猜测含义。
public enum BitfieldVerificationStatus: String, Codable, Hashable, Sendable {
    case verified = "已核实"
    case unverified = "未核实"
}

/// 单个寄存器位域的权威中文说明元信息。
public struct BitfieldDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public let name: String
    public let chineseName: String
    public let lowBit: Int
    public let highBit: Int
    public let resetValue: UInt32
    public let access: BitfieldAccessRule
    public let chipScope: BitfieldChipScope
    public let reference: String
    public let enums: [BitfieldEnumValue]
    public let minLegalValue: UInt32?
    public let maxLegalValue: UInt32?
    public let reservedValues: Set<UInt32>
    public let verification: BitfieldVerificationStatus
    public let summary: String

    public var id: String { "\(name)[\(highBit):\(lowBit)]" }
    public var bitWidth: Int { highBit - lowBit + 1 }
    public var bitRangeLabel: String { lowBit == highBit ? "[\(lowBit)]" : "[\(highBit):\(lowBit)]" }

    /// 跨位掩码（支持任意 1–32 位宽）。
    public var mask: UInt32 {
        if bitWidth >= 32 { return 0xFFFF_FFFF }
        return ((UInt32(1) << bitWidth) &- 1) << lowBit
    }

    /// 最大可编码无符号值（`2^bitWidth - 1`）。
    public var maxEncodableValue: UInt32 {
        if bitWidth >= 32 { return 0xFFFF_FFFF }
        return (UInt32(1) << bitWidth) &- 1
    }

    /// 跨字节/跨半字节精准位段提取。
    public func extract(from word: UInt32) -> UInt32 {
        if bitWidth >= 32 { return word }
        return (word >> lowBit) & ((UInt32(1) << bitWidth) &- 1)
    }

    public init(
        name: String,
        chineseName: String,
        lowBit: Int,
        highBit: Int? = nil,
        resetValue: UInt32 = 0,
        access: BitfieldAccessRule = .rw,
        chipScope: BitfieldChipScope,
        reference: String,
        enums: [BitfieldEnumValue] = [],
        minLegalValue: UInt32? = nil,
        maxLegalValue: UInt32? = nil,
        reservedValues: Set<UInt32> = [],
        verification: BitfieldVerificationStatus = .verified,
        summary: String = ""
    ) {
        self.name = name
        self.chineseName = chineseName
        self.lowBit = lowBit
        self.highBit = highBit ?? lowBit
        self.resetValue = resetValue
        self.access = access
        self.chipScope = chipScope
        self.reference = reference
        self.enums = enums
        self.minLegalValue = minLegalValue
        self.maxLegalValue = maxLegalValue
        self.reservedValues = reservedValues
        self.verification = verification
        self.summary = summary
    }
}

/// 位域解码后的合法性分类。
public enum BitfieldDecodedState: Equatable, Hashable, Sendable {
    case valid
    case reserved
    case unverified
}

/// 单个位域结合当前寄存器值的解码结果（始终保留原始十六进制值）。
public struct DecodedBitfield: Identifiable, Equatable, Sendable {
    public let descriptor: BitfieldDescriptor
    public let rawValue: UInt32
    public let rawHex: String
    public let resetHex: String
    public let isAtResetValue: Bool
    public let state: BitfieldDecodedState
    public let decodedText: String

    public var id: String { descriptor.id }
    public var isReserved: Bool { state == .reserved }
    public var isUnverified: Bool { state == .unverified }
}

/// 与当前时钟树联动计算出的外设物理参数摘要。
public struct RegisterClockLinkage: Equatable, Sendable {
    public let category: String
    public let summary: String
    public let details: [String]
    public let clockSourceNote: String
}

/// 单个寄存器的完整中文位域解码报告。
public struct RegisterBitfieldReport: Equatable, Sendable {
    public let chip: BoardProfile
    public let registerName: String
    public let address: UInt32
    public let width: RegisterWidth
    public let rawValue: UInt32
    public let rawHex: String
    public let resetValue: UInt32?
    public let reference: String?
    public let fields: [DecodedBitfield]
    public let unverifiedRegions: [DecodedBitfield]
    public let linkage: RegisterClockLinkage?

    public var isFullyVerified: Bool {
        !fields.isEmpty && unverifiedRegions.isEmpty && fields.allSatisfy { !$0.isUnverified }
    }

    public func field(named name: String) -> DecodedBitfield? {
        fields.first { $0.descriptor.name == name }
    }
}

/// 芯片级中文位域说明词典与时钟树联动引擎（严格区分 STM32F407 / STM32F103）。
public enum RegisterBitfieldCatalog {

    /// 默认 F103 典型时钟树（72 MHz SYSCLK / HCLK，APB1 36 MHz / TIM 72 MHz，APB2 72 MHz）。
    public static func defaultClockTree(for chip: BoardProfile) -> ClockTree {
        switch chip {
        case .xyd407:
            // HSE 25 MHz -> M=25, N=336, P=2, Q=7 => 168 MHz, AHB/1, APB1/4 (42M), APB2/2 (84M)
            let pllcfgr: UInt32 = (1 << 22) | 25 | (336 << 6) | (0 << 16) | (7 << 24)
            let cfgr: UInt32 = 2 | (2 << 2) | (0 << 4) | (5 << 10) | (4 << 13)
            let cr: UInt32 = ClockTree.resetCR | (1 << 16) | (1 << 17) | (1 << 24) | (1 << 25)
            return ClockTree(cr: cr, pllcfgr: pllcfgr, cfgr: cfgr, hseHz: 25_000_000)
        case .mini103:
            // 等效 F103 72 MHz：HSI/HSE 8 MHz × 9 = 72 MHz, APB1 = 36 MHz (TIM 72 MHz), APB2 = 72 MHz
            let pllcfgr: UInt32 = (1 << 22) | 8 | (144 << 6) | (0 << 16) | (3 << 24)
            let cfgr: UInt32 = 2 | (2 << 2) | (0 << 4) | (4 << 10) | (0 << 13)
            let cr: UInt32 = ClockTree.resetCR | (1 << 16) | (1 << 17) | (1 << 24) | (1 << 25)
            return ClockTree(cr: cr, pllcfgr: pllcfgr, cfgr: cfgr, hseHz: 8_000_000)
        }
    }

    /// 按芯片与寄存器名查询已核实的位域表、复位值与手册依据。
    public static func spec(
        for registerName: String,
        chip: BoardProfile
    ) -> (fields: [BitfieldDescriptor], resetValue: UInt32?, reference: String)? {
        let (periph, short) = splitName(registerName)

        // 1. RCC
        if periph == "RCC" {
            if chip == .xyd407 {
                switch short {
                case "CR": return (f407RccCR(), 0x0000_0083, "RM0090 7.3.1 RCC_CR")
                case "PLLCFGR": return (f407RccPLLCFGR(), 0x2400_3010, "RM0090 7.3.2 RCC_PLLCFGR")
                case "CFGR": return (f407RccCFGR(), 0x0000_0000, "RM0090 7.3.3 RCC_CFGR")
                default: return nil
                }
            } else {
                switch short {
                case "CR": return (f103RccCR(), 0x0000_0083, "RM0008 7.3.1 RCC_CR")
                case "CFGR": return (f103RccCFGR(), 0x0000_0000, "RM0008 7.3.2 RCC_CFGR")
                default: return nil
                }
            }
        }

        // 2. GPIO
        if periph.hasPrefix("GPIO") {
            if chip == .xyd407 {
                switch short {
                case "MODER":
                    let reset: UInt32 = periph == "GPIOA" ? 0xA800_0000 : (periph == "GPIOB" ? 0x0000_0280 : 0)
                    return (f407GpioModer(reset: reset), reset, "RM0090 8.4.1 GPIOx_MODER")
                case "OTYPER":
                    return (f407GpioOtyper(), 0x0000_0000, "RM0090 8.4.2 GPIOx_OTYPER")
                case "PUPDR":
                    let reset: UInt32 = periph == "GPIOA" ? 0x6400_0000 : (periph == "GPIOB" ? 0x0000_0100 : 0)
                    return (f407GpioPupdr(reset: reset), reset, "RM0090 8.4.4 GPIOx_PUPDR")
                case "BSRR":
                    return (gpioBsrr(chip: chip), 0x0000_0000, "RM0090 8.4.7 GPIOx_BSRR")
                default: return nil
                }
            } else {
                switch short {
                case "CRL":
                    return (f103GpioCr(high: false), 0x4444_4444, "RM0008 9.2.1 GPIOx_CRL")
                case "CRH":
                    return (f103GpioCr(high: true), 0x4444_4444, "RM0008 9.2.2 GPIOx_CRH")
                case "BSRR":
                    return (gpioBsrr(chip: chip), 0x0000_0000, "RM0008 9.2.5 GPIOx_BSRR")
                case "BRR":
                    return (f103GpioBrr(), 0x0000_0000, "RM0008 9.2.6 GPIOx_BRR")
                default: return nil
                }
            }
        }

        // 3. EXTI
        if periph == "EXTI" && short == "PR" {
            let ref = chip == .xyd407 ? "RM0090 12.3.6 EXTI_PR" : "RM0008 10.3.6 EXTI_PR"
            return (extiPR(reference: ref), 0x0000_0000, ref)
        }

        // 4. USART
        if periph.hasPrefix("USART") {
            let refBase = chip == .xyd407 ? "RM0090 30.6" : "RM0008 27.6"
            switch short {
            case "SR": return (usartSR(chip: chip, reference: "\(refBase).1 USART_SR"), 0x00C0, "\(refBase).1 USART_SR")
            case "BRR": return (usartBRR(reference: "\(refBase).3 USART_BRR"), 0x0000, "\(refBase).3 USART_BRR")
            case "CR1": return (usartCR1(chip: chip, reference: "\(refBase).4 USART_CR1"), 0x0000, "\(refBase).4 USART_CR1")
            case "CR3": return (usartCR3(chip: chip, reference: "\(refBase).6 USART_CR3"), 0x0000, "\(refBase).6 USART_CR3")
            default: return nil
            }
        }

        // 5. TIM
        if periph.hasPrefix("TIM"), let num = Int(periph.dropFirst(3)) {
            let is32Bit = chip == .xyd407 && (num == 2 || num == 5)
            let refPrefix = chip == .xyd407 ? "RM0090" : "RM0008"
            switch short {
            case "CR1": return (timCR1(reference: "\(refPrefix) TIMx_CR1"), 0x0000, "\(refPrefix) TIMx_CR1")
            case "SR": return (timSR(reference: "\(refPrefix) TIMx_SR"), 0x0000, "\(refPrefix) TIMx_SR")
            case "PSC": return (timPSC(reference: "\(refPrefix) TIMx_PSC"), 0x0000, "\(refPrefix) TIMx_PSC")
            case "ARR": return (timARR(is32Bit: is32Bit, chip: chip, reference: "\(refPrefix) TIMx_ARR"), is32Bit ? 0xFFFF_FFFF : 0xFFFF, "\(refPrefix) TIMx_ARR")
            case "BDTR": return (timBDTR(reference: "\(refPrefix) TIM1/8_BDTR"), 0x0000, "\(refPrefix) TIM1/8_BDTR")
            default: return nil
            }
        }

        // 6. ADC
        if periph == "ADC1" {
            let refPrefix = chip == .xyd407 ? "RM0090 13.13" : "RM0008 11.12"
            switch short {
            case "SR": return (adcSR(chip: chip, reference: "\(refPrefix).1 ADC_SR"), 0x0000_0000, "\(refPrefix).1 ADC_SR")
            case "CR1": return (adcCR1(chip: chip, reference: "\(refPrefix).2 ADC_CR1"), 0x0000_0000, "\(refPrefix).2 ADC_CR1")
            case "CR2": return (adcCR2(chip: chip, reference: "\(refPrefix).3 ADC_CR2"), 0x0000_0000, "\(refPrefix).3 ADC_CR2")
            case "SQR1": return (adcSQR1(chip: chip, reference: "\(refPrefix).9 ADC_SQR1"), 0x0000_0000, "\(refPrefix).9 ADC_SQR1")
            case "SQR2": return (adcSQR2(chip: chip, reference: "\(refPrefix).10 ADC_SQR2"), 0x0000_0000, "\(refPrefix).10 ADC_SQR2")
            case "SQR3": return (adcSQR3(chip: chip, reference: "\(refPrefix).11 ADC_SQR3"), 0x0000_0000, "\(refPrefix).11 ADC_SQR3")
            default: return nil
            }
        }
        if periph == "ADC_COMMON" && short == "CCR" && chip == .xyd407 {
            return (f407AdcCommonCCR(), 0x0000_0000, "RM0090 13.13.17 ADC_CCR")
        }

        // 7. DMA
        if periph == "DMA1" || periph == "DMA2" {
            if chip == .xyd407 {
                if short == "LIFCR" || short == "HIFCR" {
                    return (f407DmaIFCR(high: short == "HIFCR"), 0x0000_0000, "RM0090 10.5.3 DMA_\(short)")
                }
                if short.hasPrefix("S") && short.hasSuffix("CR") {
                    return (f407DmaStreamCR(), 0x0000_0000, "RM0090 10.5.5 DMA_SxCR")
                }
            } else {
                if short == "IFCR" {
                    return (f103DmaIFCR(), 0x0000_0000, "RM0008 13.4.2 DMA_IFCR")
                }
                if short.hasPrefix("CCR") {
                    return (f103DmaCCR(), 0x0000_0000, "RM0008 13.4.3 DMA_CCRx")
                }
            }
        }

        // 8. CAN1_MSR / USBFS_GINTSTS (rc_w1 代表)
        if periph == "CAN1" && short == "MSR" && chip == .xyd407 {
            return (f407CanMSR(), 0x0000_0C02, "RM0090 32.9.2 CAN_MSR")
        }

        return nil
    }

    /// 对单个寄存器值进行完整中文位域解码，并与当前时钟树联动。
    /// - 永远保留原始十六进制值。
    /// - 未确认或未建模的位域/寄存器严格标为「未核实」并仅展示原始值，绝不猜测含义。
    public static func decode(
        descriptor: RegisterDescriptor,
        value: UInt32,
        allValues: [UInt32: UInt32] = [:],
        clockTree: ClockTree? = nil
    ) -> RegisterBitfieldReport {
        let masked = value & descriptor.width.mask
        let digits = descriptor.width.rawValue / 4
        let rawHex = String(format: "0x%0*X", digits, masked)
        let activeClock = clockTree ?? defaultClockTree(for: descriptor.chip)

        guard let spec = spec(for: descriptor.name, chip: descriptor.chip) else {
            let unverifiedField = BitfieldDescriptor(
                name: "RAW",
                chineseName: "未核实寄存器字段",
                lowBit: 0,
                highBit: descriptor.width.rawValue - 1,
                resetValue: 0,
                access: mapRegisterAccess(descriptor.access),
                chipScope: descriptor.chip == .xyd407 ? .f407Only : .f103Only,
                reference: "待核实（无已确认位域表）",
                verification: .unverified,
                summary: "该寄存器尚未建立核实位域定义，仅展示原始十六进制值，不猜测字段含义。"
            )
            let decoded = DecodedBitfield(
                descriptor: unverifiedField,
                rawValue: masked,
                rawHex: rawHex,
                resetHex: "—",
                isAtResetValue: false,
                state: .unverified,
                decodedText: "未核实（原始值 \(rawHex)，不猜测含义）"
            )
            return RegisterBitfieldReport(
                chip: descriptor.chip,
                registerName: descriptor.name,
                address: descriptor.address,
                width: descriptor.width,
                rawValue: masked,
                rawHex: rawHex,
                resetValue: nil,
                reference: nil,
                fields: [],
                unverifiedRegions: [decoded],
                linkage: nil
            )
        }

        var decodedFields: [DecodedBitfield] = []
        var coveredMask: UInt32 = 0
        for field in spec.fields {
            guard field.chipScope.applies(to: descriptor.chip) else { continue }
            coveredMask |= field.mask
            decodedFields.append(decodeField(field, in: masked))
        }

        // 检查寄存器宽度内未被已核实位域覆盖的非零位：绝不猜测，明确标为「未核实」并展示原始值
        var unverifiedRegions: [DecodedBitfield] = []
        let uncoveredMask = descriptor.width.mask & ~coveredMask
        let uncoveredNonZero = masked & uncoveredMask
        if uncoveredNonZero != 0 {
            let unverifiedDesc = BitfieldDescriptor(
                name: "UNVERIFIED_BITS",
                chineseName: "未核实/未定义位段",
                lowBit: 0,
                highBit: descriptor.width.rawValue - 1,
                resetValue: 0,
                access: mapRegisterAccess(descriptor.access),
                chipScope: descriptor.chip == .xyd407 ? .f407Only : .f103Only,
                reference: spec.reference,
                verification: .unverified,
                summary: "包含尚未核实或手册保留位的非零值，仅展示原始掩码值，不猜测含义。"
            )
            let regionHex = String(format: "0x%0*X", digits, uncoveredNonZero)
            unverifiedRegions.append(DecodedBitfield(
                descriptor: unverifiedDesc,
                rawValue: uncoveredNonZero,
                rawHex: regionHex,
                resetHex: "0x0",
                isAtResetValue: false,
                state: .unverified,
                decodedText: "未核实（未覆盖位原始值 \(regionHex)，不猜测含义）"
            ))
        }

        let linkage = computeClockLinkage(
            descriptor: descriptor,
            value: masked,
            allValues: allValues,
            clockTree: activeClock
        )

        return RegisterBitfieldReport(
            chip: descriptor.chip,
            registerName: descriptor.name,
            address: descriptor.address,
            width: descriptor.width,
            rawValue: masked,
            rawHex: rawHex,
            resetValue: spec.resetValue,
            reference: spec.reference,
            fields: decodedFields,
            unverifiedRegions: unverifiedRegions,
            linkage: linkage
        )
    }

    /// 对单个位域执行跨位提取与编码核验。
    public static func decodeField(_ field: BitfieldDescriptor, in word: UInt32) -> DecodedBitfield {
        let raw = field.extract(from: word)
        let rawHex = String(format: "0x%X", raw)
        let resetHex = String(format: "0x%X", field.resetValue)
        let atReset = raw == field.resetValue

        if field.verification == .unverified {
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .unverified,
                decodedText: "未核实（原始值 \(rawHex)，不猜测含义）"
            )
        }

        if let matched = field.enums.first(where: { $0.value == raw }) {
            if matched.isReserved {
                return DecodedBitfield(
                    descriptor: field,
                    rawValue: raw,
                    rawHex: rawHex,
                    resetHex: resetHex,
                    isAtResetValue: atReset,
                    state: .reserved,
                    decodedText: "保留编码（\(rawHex)：\(matched.label)）"
                )
            }
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .valid,
                decodedText: "\(matched.label)（\(rawHex)）"
            )
        }

        if field.reservedValues.contains(raw) {
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .reserved,
                decodedText: "保留编码（原始值 \(rawHex)）"
            )
        }

        if let minV = field.minLegalValue, raw < minV {
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .reserved,
                decodedText: "保留/非法编码（\(raw) < 最小合法值 \(minV)，原始值 \(rawHex)）"
            )
        }

        if let maxV = field.maxLegalValue, raw > maxV {
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .reserved,
                decodedText: "保留/非法编码（\(raw) > 最大合法值 \(maxV)，原始值 \(rawHex)）"
            )
        }

        if !field.enums.isEmpty {
            return DecodedBitfield(
                descriptor: field,
                rawValue: raw,
                rawHex: rawHex,
                resetHex: resetHex,
                isAtResetValue: atReset,
                state: .reserved,
                decodedText: "保留编码（未列入合法枚举，原始值 \(rawHex)）"
            )
        }

        return DecodedBitfield(
            descriptor: field,
            rawValue: raw,
            rawHex: rawHex,
            resetHex: resetHex,
            isAtResetValue: atReset,
            state: .valid,
            decodedText: "\(raw)（\(rawHex)）"
        )
    }

    // MARK: - 时钟树联动（USART 波特率 / TIM 分频 / ADC 序列 / DMA 请求映射）

    public static func computeClockLinkage(
        descriptor: RegisterDescriptor,
        value: UInt32,
        allValues: [UInt32: UInt32],
        clockTree: ClockTree
    ) -> RegisterClockLinkage? {
        let (periph, short) = splitName(descriptor.name)
        let sysMHz = clockTree.system.map { String(format: "%.2f MHz", Double($0) / 1e6) } ?? "未知"
        let apb1MHz = clockTree.apb1.map { String(format: "%.2f MHz", Double($0) / 1e6) } ?? "未知"
        let apb2MHz = clockTree.apb2.map { String(format: "%.2f MHz", Double($0) / 1e6) } ?? "未知"
        let clockNote = "当前时钟树：SYSCLK \(sysMHz) · APB1 \(apb1MHz) · APB2 \(apb2MHz)"

        // 1. USART 波特率联动
        if periph.hasPrefix("USART"), let port = Int(periph.dropFirst(5)),
           (short == "BRR" || short == "CR1") {
            let catalog = RegisterCatalogIndex.catalog(for: descriptor.chip)
            let brrAddr = catalog.register(named: "\(periph)_BRR")?.address
            let cr1Addr = catalog.register(named: "\(periph)_CR1")?.address
            let brr = short == "BRR" ? value : (brrAddr.flatMap { allValues[$0] } ?? 0)
            let cr1 = short == "CR1" ? value : (cr1Addr.flatMap { allValues[$0] } ?? 0)
            let over8 = descriptor.chip == .xyd407 && ((cr1 & (1 << 15)) != 0)
            guard let pclk = clockTree.uartClockHz(forUART: port) else { return nil }
            let busName = (port == 1 || port == 6) ? "APB2" : "APB1"
            let mantissa = (brr >> 4) & 0xFFF
            let fraction = brr & (over8 ? 0x7 : 0xF)
            if brr == 0 || (mantissa == 0 && fraction == 0) {
                return RegisterClockLinkage(
                    category: "USART 波特率",
                    summary: "\(periph) (\(busName) \(formatHz(pclk))) · BRR=0x0000 未配置分频",
                    details: ["过采样：\(over8 ? "8 倍 (OVER8=1)" : "16 倍 (OVER8=0)")", "原始 BRR：\(String(format: "0x%04X", brr & 0xFFFF))"],
                    clockSourceNote: clockNote
                )
            }
            if let baud = ClockTree.expectedUARTBaud(pclkHz: pclk, brr: brr, over8: over8),
               let byteUS = ClockTree.expectedUARTByteIntervalUS(pclkHz: pclk, brr: brr, over8: over8) {
                return RegisterClockLinkage(
                    category: "USART 波特率",
                    summary: String(format: "%@ (%@ %@) · %.0f bps · 8N1 单字节 %.1f µs", periph, busName, formatHz(pclk), baud, byteUS),
                    details: [
                        "Mantissa=\(mantissa), Fraction=\(fraction) · \(over8 ? "OVER8=1 (8×)" : "OVER8=0 (16×)")",
                        "原始 BRR：\(String(format: "0x%04X", brr & 0xFFFF))"
                    ],
                    clockSourceNote: clockNote
                )
            }
        }

        // 2. TIM 分频与周期联动
        if periph.hasPrefix("TIM"), let num = Int(periph.dropFirst(3)),
           (short == "PSC" || short == "ARR" || short == "CR1") {
            let catalog = RegisterCatalogIndex.catalog(for: descriptor.chip)
            let cr1Addr = catalog.register(named: "\(periph)_CR1")?.address
            let pscAddr = catalog.register(named: "\(periph)_PSC")?.address
            let arrAddr = catalog.register(named: "\(periph)_ARR")?.address
            let cr1 = short == "CR1" ? value : (cr1Addr.flatMap { allValues[$0] } ?? 0)
            let psc = (short == "PSC" ? value : (pscAddr.flatMap { allValues[$0] } ?? 0)) & 0xFFFF
            let arr = short == "ARR" ? value : (arrAddr.flatMap { allValues[$0] } ?? 0)
            guard let fTim = clockTree.timerClockHz(forTimer: num) else { return nil }
            let counterHz = Double(fTim) / Double(psc + 1)
            let tickUS = 1_000_000.0 / counterHz
            let center = ((cr1 >> 5) & 0x3) != 0
            let bits = (descriptor.chip == .xyd407 && (num == 2 || num == 5)) ? 32 : 16
            var details = [
                "定时器输入时钟 fTIM = \(formatHz(fTim))",
                String(format: "分频系数 PSC+1 = %u → 计数频率 %@（单拍 %.3f µs）", psc + 1, formatDoubleHz(counterHz), tickUS)
            ]
            var summary = String(format: "%@ · fTIM %@ / %u = %@", periph, formatHz(fTim), psc + 1, formatDoubleHz(counterHz))
            if arr > 0, let periodUS = ClockTree.expectedTimerPeriodUS(timerClockHz: fTim, psc: psc, arr: arr, centerAligned: center) {
                let freqHz = 1_000_000.0 / periodUS
                summary += String(format: " · 更新周期 %.2f µs (%.2f Hz)", periodUS, freqHz)
                details.append(String(format: "ARR=%u (%d位 · %@) → 更新周期 %.2f µs", arr, bits, center ? "中心对齐" : "边沿计数", periodUS))
            }
            return RegisterClockLinkage(
                category: "TIM 分频与周期",
                summary: summary,
                details: details,
                clockSourceNote: clockNote
            )
        }

        // 3. ADC 序列与 ADCCLK 联动
        if (periph == "ADC1" && (short == "SQR1" || short == "SQR2" || short == "SQR3"))
            || (periph == "ADC_COMMON" && short == "CCR") {
            let catalog = RegisterCatalogIndex.catalog(for: descriptor.chip)
            let sqr1 = short == "SQR1" ? value : (catalog.register(named: "ADC1_SQR1").flatMap { allValues[$0.address] } ?? 0)
            let sqr2 = short == "SQR2" ? value : (catalog.register(named: "ADC1_SQR2").flatMap { allValues[$0.address] } ?? 0)
            let sqr3 = short == "SQR3" ? value : (catalog.register(named: "ADC1_SQR3").flatMap { allValues[$0.address] } ?? 0)
            let ccr = (periph == "ADC_COMMON" && short == "CCR") ? value : (catalog.register(named: "ADC_COMMON_CCR").flatMap { allValues[$0.address] } ?? 0)
            let length = Int(((sqr1 >> 20) & 0xF) + 1)
            let prescDiv: UInt32 = descriptor.chip == .xyd407 ? [2, 4, 6, 8][Int((ccr >> 16) & 0x3)] : 6
            let apb2Hz = clockTree.apb2 ?? 0
            let adcClkHz = prescDiv > 0 ? apb2Hz / prescDiv : 0
            let maxChannel: UInt32 = descriptor.chip == .xyd407 ? 18 : 17
            var sequenceLabels: [String] = []
            for rank in 1...length {
                let ch = extractADCChannel(rank: rank, sqr1: sqr1, sqr2: sqr2, sqr3: sqr3)
                if ch <= maxChannel {
                    sequenceLabels.append("IN\(ch)")
                } else {
                    sequenceLabels.append("IN\(ch)(保留)")
                }
            }
            let limitMHz = descriptor.chip == .xyd407 ? 36 : 14
            let overSpec = adcClkHz > UInt32(limitMHz * 1_000_000)
            var details = [
                "常规序列（共 \(length) 路）：" + sequenceLabels.joined(separator: " → "),
                "ADCCLK = APB2 / \(prescDiv) = \(formatHz(adcClkHz))" + (overSpec ? "（超出 \(limitMHz) MHz 手册上限）" : "（符合 ≤ \(limitMHz) MHz 上限）")
            ]
            if adcClkHz > 0 {
                let minConvUS = Double(15) / Double(adcClkHz) * 1_000_000.0
                details.append(String(format: "12 位最小转换耗时（3+12 周期）：%.2f µs/通道", minConvUS))
            }
            return RegisterClockLinkage(
                category: "ADC 转换序列",
                summary: "ADCCLK \(formatHz(adcClkHz)) · 序列 \(length) 路：" + sequenceLabels.prefix(6).joined(separator: " → ") + (length > 6 ? " …" : ""),
                details: details,
                clockSourceNote: clockNote
            )
        }

        // 4. DMA 请求映射与 AHB 时钟联动
        if (periph == "DMA1" || periph == "DMA2") && (short.hasPrefix("S") && short.hasSuffix("CR") || short.hasPrefix("CCR")) {
            let ahbHz = clockTree.ahb ?? 0
            if descriptor.chip == .xyd407 {
                let streamNum = Int(short.dropFirst(1).dropLast(2)) ?? 0
                let chsel = Int((value >> 25) & 0x7)
                let dir = Int((value >> 6) & 0x3)
                let dirLabel = ["外设→内存 (P2M)", "内存→外设 (M2P)", "内存→内存 (M2M)", "保留方向"][dir]
                let mappedSource = f407DMARequestMapping(controller: periph, stream: streamNum, channel: chsel)
                let details = [
                    "控制器/流/通道：\(periph) Stream\(streamNum) · CHSEL=\(chsel)",
                    "硬件请求源映射：\(mappedSource)",
                    "方向：\(dirLabel) · AHB 总线时钟 \(formatHz(ahbHz))"
                ]
                return RegisterClockLinkage(
                    category: "DMA 请求映射",
                    summary: "\(periph) S\(streamNum) CH\(chsel) → \(mappedSource)（\(dirLabel)）",
                    details: details,
                    clockSourceNote: clockNote
                )
            } else {
                let chNum = Int(short.dropFirst(3)) ?? 1
                let mem2mem = (value & (1 << 14)) != 0
                let dir = (value & (1 << 4)) != 0
                let dirLabel = mem2mem ? "内存→内存 (MEM2MEM)" : (dir ? "内存→外设" : "外设→内存")
                let mappedSource = f103DMARequestMapping(channel: chNum)
                return RegisterClockLinkage(
                    category: "DMA 请求映射",
                    summary: "DMA1 CH\(chNum) → \(mappedSource)（\(dirLabel)）",
                    details: [
                        "F103 固定通道映射：\(mappedSource)",
                        "AHB 总线时钟 \(formatHz(ahbHz))"
                    ],
                    clockSourceNote: clockNote
                )
            }
        }

        return nil
    }

    /// RM0090 Table 42 / Table 43 关键外设 DMA 请求映射表（未列入的组合明确标注为未映射/其他外设，不臆测）。
    public static func f407DMARequestMapping(controller: String, stream: Int, channel: Int) -> String {
        switch (controller, stream, channel) {
        case ("DMA1", 0, 1): return "I2C1_RX"
        case ("DMA1", 2, 7): return "I2C2_RX"
        case ("DMA1", 3, 0): return "SPI2_RX"
        case ("DMA1", 3, 7): return "I2C2_RX"
        case ("DMA1", 4, 0): return "SPI2_TX"
        case ("DMA1", 5, 1): return "I2C1_RX"
        case ("DMA1", 5, 4): return "USART2_RX"
        case ("DMA1", 6, 1): return "I2C1_TX"
        case ("DMA1", 6, 4): return "USART2_TX"
        case ("DMA1", 7, 1): return "I2C1_TX"
        case ("DMA1", 7, 7): return "I2C2_TX"
        case ("DMA2", 0, 0): return "ADC1"
        case ("DMA2", 0, 3): return "SPI1_RX"
        case ("DMA2", 2, 3): return "SPI1_RX"
        case ("DMA2", 2, 4): return "USART1_RX"
        case ("DMA2", 3, 3): return "SPI1_TX"
        case ("DMA2", 3, 4): return "SDIO"
        case ("DMA2", 4, 0): return "ADC1"
        case ("DMA2", 5, 3): return "SPI1_TX"
        case ("DMA2", 5, 4): return "USART1_RX"
        case ("DMA2", 6, 4): return "SDIO"
        case ("DMA2", 7, 4): return "USART1_TX"
        default: return "未映射或未建模请求源（RM0090 Table 42/43）"
        }
    }

    /// RM0008 Table 78 STM32F103 DMA1 通道请求映射。
    public static func f103DMARequestMapping(channel: Int) -> String {
        switch channel {
        case 1: return "ADC1 / TIM2_CH3 / TIM4_CH1"
        case 2: return "SPI1_RX / USART3_TX / TIM1_CH1 / TIM2_UP / TIM3_CH3"
        case 3: return "SPI1_TX / USART3_RX / TIM1_CH2 / TIM3_CH4"
        case 4: return "USART1_TX / I2C2_TX / TIM1_CH4 / TIM4_CH2"
        case 5: return "USART1_RX / I2C2_RX / TIM1_UP / TIM2_CH1 / TIM4_CH3"
        case 6: return "USART2_RX / I2C1_TX / TIM1_CH3 / TIM3_CH1"
        case 7: return "USART2_TX / I2C1_RX / TIM2_CH2 / TIM4_UP"
        default: return "未映射通道"
        }
    }

    private static func extractADCChannel(rank: Int, sqr1: UInt32, sqr2: UInt32, sqr3: UInt32) -> UInt32 {
        switch rank {
        case 1...6: return (sqr3 >> ((rank - 1) * 5)) & 0x1F
        case 7...12: return (sqr2 >> ((rank - 7) * 5)) & 0x1F
        case 13...16: return (sqr1 >> ((rank - 13) * 5)) & 0x1F
        default: return 0
        }
    }

    // MARK: - Helpers

    private static func splitName(_ fullName: String) -> (String, String) {
        if fullName.hasPrefix("ADC_COMMON_") {
            return ("ADC_COMMON", String(fullName.dropFirst("ADC_COMMON_".count)))
        }
        guard let idx = fullName.firstIndex(of: "_") else { return (fullName, fullName) }
        return (String(fullName[..<idx]), String(fullName[fullName.index(after: idx)...]))
    }

    private static func mapRegisterAccess(_ access: RegisterAccess) -> BitfieldAccessRule {
        switch access {
        case .readWrite: return .rw
        case .readOnly: return .r
        case .writeOnly: return .w
        case .readClearWrite0: return .rc_w0
        case .readClearWrite1: return .rc_w1
        case .readSet: return .rs
        }
    }

    private static func formatHz(_ hz: UInt32) -> String {
        if hz >= 1_000_000 { return String(format: "%.2f MHz", Double(hz) / 1e6) }
        if hz >= 1_000 { return String(format: "%.2f kHz", Double(hz) / 1e3) }
        return "\(hz) Hz"
    }

    private static func formatDoubleHz(_ hz: Double) -> String {
        if hz >= 1_000_000 { return String(format: "%.3f MHz", hz / 1e6) }
        if hz >= 1_000 { return String(format: "%.3f kHz", hz / 1e3) }
        return String(format: "%.2f Hz", hz)
    }

    // MARK: - 核实位域表定义（RM0090 / RM0008）

    private static func f407RccCR() -> [BitfieldDescriptor] {
        let ref = "RM0090 7.3.1 RCC_CR"
        return [
            BitfieldDescriptor(name: "PLLRDY", chineseName: "主 PLL 锁定就绪", lowBit: 25, access: .r, chipScope: .f407Only, reference: ref, enums: [.init(0, "未锁定"), .init(1, "已锁定")]),
            BitfieldDescriptor(name: "PLLON", chineseName: "主 PLL 使能", lowBit: 24, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "CSSON", chineseName: "时钟安全系统使能", lowBit: 19, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "HSEBYP", chineseName: "HSE 旁路模式", lowBit: 18, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "无旁路（外部晶振）"), .init(1, "旁路（外部有源时钟）")]),
            BitfieldDescriptor(name: "HSERDY", chineseName: "HSE 起振就绪", lowBit: 17, access: .r, chipScope: .f407Only, reference: ref, enums: [.init(0, "未就绪"), .init(1, "已就绪")]),
            BitfieldDescriptor(name: "HSEON", chineseName: "HSE 使能", lowBit: 16, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "HSITRIM", chineseName: "HSI 校准微调", lowBit: 3, highBit: 7, resetValue: 16, access: .rw, chipScope: .f407Only, reference: ref, maxLegalValue: 31),
            BitfieldDescriptor(name: "HSIRDY", chineseName: "HSI 内部振荡器就绪", lowBit: 1, resetValue: 1, access: .r, chipScope: .f407Only, reference: ref, enums: [.init(0, "未就绪"), .init(1, "已就绪")]),
            BitfieldDescriptor(name: "HSION", chineseName: "HSI 使能", lowBit: 0, resetValue: 1, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")])
        ]
    }

    private static func f407RccPLLCFGR() -> [BitfieldDescriptor] {
        let ref = "RM0090 7.3.2 RCC_PLLCFGR"
        return [
            BitfieldDescriptor(name: "PLLQ", chineseName: "USB/SDIO 48 MHz 分频因子", lowBit: 24, highBit: 27, resetValue: 4, access: .rw, chipScope: .f407Only, reference: ref, minLegalValue: 2, maxLegalValue: 15, reservedValues: [0, 1]),
            BitfieldDescriptor(name: "PLLSRC", chineseName: "主 PLL 时钟源", lowBit: 22, resetValue: 0, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "HSI 16 MHz"), .init(1, "HSE 外部晶振")]),
            BitfieldDescriptor(name: "PLLP", chineseName: "主系统时钟分频因子", lowBit: 16, highBit: 17, resetValue: 0, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "÷2"), .init(1, "÷4"), .init(2, "÷6"), .init(3, "÷8")]),
            BitfieldDescriptor(name: "PLLN", chineseName: "VCO 倍频因子", lowBit: 6, highBit: 14, resetValue: 192, access: .rw, chipScope: .f407Only, reference: ref, minLegalValue: 50, maxLegalValue: 432),
            BitfieldDescriptor(name: "PLLM", chineseName: "VCO 输入分频因子", lowBit: 0, highBit: 5, resetValue: 16, access: .rw, chipScope: .f407Only, reference: ref, minLegalValue: 2, maxLegalValue: 63, reservedValues: [0, 1])
        ]
    }

    private static func f407RccCFGR() -> [BitfieldDescriptor] {
        let ref = "RM0090 7.3.3 RCC_CFGR"
        let apbEnums: [BitfieldEnumValue] = [
            .init(0, "不分频 (÷1)"), .init(1, "不分频 (÷1)"), .init(2, "不分频 (÷1)"), .init(3, "不分频 (÷1)"),
            .init(4, "÷2"), .init(5, "÷4"), .init(6, "÷8"), .init(7, "÷16")
        ]
        let swEnums: [BitfieldEnumValue] = [
            .init(0, "HSI 内部时钟"), .init(1, "HSE 外部晶振"), .init(2, "PLL 主锁相环"),
            .init(3, "手册保留", reserved: true)
        ]
        return [
            BitfieldDescriptor(name: "PPRE2", chineseName: "APB2 高速预分频", lowBit: 13, highBit: 15, access: .rw, chipScope: .f407Only, reference: ref, enums: apbEnums),
            BitfieldDescriptor(name: "PPRE1", chineseName: "APB1 低速预分频", lowBit: 10, highBit: 12, access: .rw, chipScope: .f407Only, reference: ref, enums: apbEnums),
            BitfieldDescriptor(name: "HPRE", chineseName: "AHB 预分频", lowBit: 4, highBit: 7, access: .rw, chipScope: .f407Only, reference: ref, enums: [
                .init(0, "÷1"), .init(8, "÷2"), .init(9, "÷4"), .init(10, "÷8"),
                .init(11, "÷16"), .init(12, "÷64"), .init(13, "÷128"), .init(14, "÷256"), .init(15, "÷512")
            ]),
            BitfieldDescriptor(name: "SWS", chineseName: "系统时钟生效源状态", lowBit: 2, highBit: 3, access: .r, chipScope: .f407Only, reference: ref, enums: swEnums),
            BitfieldDescriptor(name: "SW", chineseName: "系统时钟切换请求", lowBit: 0, highBit: 1, access: .rw, chipScope: .f407Only, reference: ref, enums: swEnums)
        ]
    }

    private static func f103RccCR() -> [BitfieldDescriptor] {
        let ref = "RM0008 7.3.1 RCC_CR"
        return [
            BitfieldDescriptor(name: "PLLRDY", chineseName: "PLL 锁定就绪", lowBit: 25, access: .r, chipScope: .f103Only, reference: ref, enums: [.init(0, "未锁定"), .init(1, "已锁定")]),
            BitfieldDescriptor(name: "PLLON", chineseName: "PLL 使能", lowBit: 24, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "HSERDY", chineseName: "HSE 就绪", lowBit: 17, access: .r, chipScope: .f103Only, reference: ref, enums: [.init(0, "未就绪"), .init(1, "已就绪")]),
            BitfieldDescriptor(name: "HSEON", chineseName: "HSE 使能", lowBit: 16, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "HSIRDY", chineseName: "HSI 8 MHz 就绪", lowBit: 1, resetValue: 1, access: .r, chipScope: .f103Only, reference: ref, enums: [.init(0, "未就绪"), .init(1, "已就绪")]),
            BitfieldDescriptor(name: "HSION", chineseName: "HSI 8 MHz 使能", lowBit: 0, resetValue: 1, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")])
        ]
    }

    private static func f103RccCFGR() -> [BitfieldDescriptor] {
        let ref = "RM0008 7.3.2 RCC_CFGR"
        let swEnums: [BitfieldEnumValue] = [
            .init(0, "HSI 8 MHz"), .init(1, "HSE 外部晶振"), .init(2, "PLL 输出"),
            .init(3, "手册保留", reserved: true)
        ]
        return [
            BitfieldDescriptor(name: "PLLMUL", chineseName: "PLL 倍频系数", lowBit: 18, highBit: 21, access: .rw, chipScope: .f103Only, reference: ref, maxLegalValue: 14, reservedValues: [15]),
            BitfieldDescriptor(name: "PLLSRC", chineseName: "PLL 输入源", lowBit: 16, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "HSI/2 (4 MHz)"), .init(1, "HSE (或 HSE/2)")]),
            BitfieldDescriptor(name: "ADCPRE", chineseName: "ADC 预分频", lowBit: 14, highBit: 15, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "PCLK2 ÷ 2"), .init(1, "PCLK2 ÷ 4"), .init(2, "PCLK2 ÷ 6"), .init(3, "PCLK2 ÷ 8")]),
            BitfieldDescriptor(name: "PPRE2", chineseName: "APB2 预分频", lowBit: 11, highBit: 13, access: .rw, chipScope: .f103Only, reference: ref, maxLegalValue: 7),
            BitfieldDescriptor(name: "PPRE1", chineseName: "APB1 预分频", lowBit: 8, highBit: 10, access: .rw, chipScope: .f103Only, reference: ref, maxLegalValue: 7),
            BitfieldDescriptor(name: "HPRE", chineseName: "AHB 预分频", lowBit: 4, highBit: 7, access: .rw, chipScope: .f103Only, reference: ref, maxLegalValue: 15),
            BitfieldDescriptor(name: "SWS", chineseName: "系统时钟生效源", lowBit: 2, highBit: 3, access: .r, chipScope: .f103Only, reference: ref, enums: swEnums),
            BitfieldDescriptor(name: "SW", chineseName: "系统时钟切换请求", lowBit: 0, highBit: 1, access: .rw, chipScope: .f103Only, reference: ref, enums: swEnums)
        ]
    }

    private static func f407GpioModer(reset: UInt32) -> [BitfieldDescriptor] {
        let ref = "RM0090 8.4.1 GPIOx_MODER"
        let enums: [BitfieldEnumValue] = [.init(0, "输入模式"), .init(1, "通用输出"), .init(2, "复用功能 (AF)"), .init(3, "模拟模式")]
        return (0..<16).reversed().map { pin in
            BitfieldDescriptor(name: "MODER\(pin)", chineseName: "引脚 \(pin) 模式", lowBit: pin * 2, highBit: pin * 2 + 1, resetValue: (reset >> (pin * 2)) & 0x3, access: .rw, chipScope: .f407Only, reference: ref, enums: enums)
        }
    }

    private static func f407GpioOtyper() -> [BitfieldDescriptor] {
        let ref = "RM0090 8.4.2 GPIOx_OTYPER"
        let enums: [BitfieldEnumValue] = [.init(0, "推挽输出"), .init(1, "开漏输出")]
        return (0..<16).reversed().map { pin in
            BitfieldDescriptor(name: "OT\(pin)", chineseName: "引脚 \(pin) 输出类型", lowBit: pin, access: .rw, chipScope: .f407Only, reference: ref, enums: enums)
        }
    }

    private static func f407GpioPupdr(reset: UInt32) -> [BitfieldDescriptor] {
        let ref = "RM0090 8.4.4 GPIOx_PUPDR"
        let enums: [BitfieldEnumValue] = [
            .init(0, "无上下拉"), .init(1, "内部上拉"), .init(2, "内部下拉"),
            .init(3, "手册保留", reserved: true)
        ]
        return (0..<16).reversed().map { pin in
            BitfieldDescriptor(name: "PUPDR\(pin)", chineseName: "引脚 \(pin) 上下拉", lowBit: pin * 2, highBit: pin * 2 + 1, resetValue: (reset >> (pin * 2)) & 0x3, access: .rw, chipScope: .f407Only, reference: ref, enums: enums)
        }
    }

    private static func gpioBsrr(chip: BoardProfile) -> [BitfieldDescriptor] {
        let ref = chip == .xyd407 ? "RM0090 8.4.7 GPIOx_BSRR" : "RM0008 9.2.5 GPIOx_BSRR"
        return [
            BitfieldDescriptor(name: "BR", chineseName: "端口位复位掩码 (Pin15–0)", lowBit: 16, highBit: 31, access: .w, chipScope: .bothF407AndF103, reference: ref, maxLegalValue: 0xFFFF, summary: "写 1 将对应 ODR 位清零，写 0 无影响。"),
            BitfieldDescriptor(name: "BS", chineseName: "端口位置位掩码 (Pin15–0)", lowBit: 0, highBit: 15, access: .w, chipScope: .bothF407AndF103, reference: ref, maxLegalValue: 0xFFFF, summary: "写 1 将对应 ODR 位置 1（同位 BS 优先于 BR）。")
        ]
    }

    private static func f103GpioBrr() -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "BR", chineseName: "端口位清除掩码 (Pin15–0)", lowBit: 0, highBit: 15, access: .w, chipScope: .f103Only, reference: "RM0008 9.2.6 GPIOx_BRR", maxLegalValue: 0xFFFF, summary: "F103 专用只写清零寄存器，写 1 清除对应 ODR 位。")
        ]
    }

    private static func f103GpioCr(high: Bool) -> [BitfieldDescriptor] {
        let ref = high ? "RM0008 9.2.2 GPIOx_CRH" : "RM0008 9.2.1 GPIOx_CRL"
        let basePin = high ? 8 : 0
        var list: [BitfieldDescriptor] = []
        for idx in (0..<8).reversed() {
            let pin = basePin + idx
            let shift = idx * 4
            list.append(BitfieldDescriptor(
                name: "CNF\(pin)", chineseName: "引脚 \(pin) 配置模式",
                lowBit: shift + 2, highBit: shift + 3, resetValue: 1,
                access: .rw, chipScope: .f103Only, reference: ref,
                enums: [.init(0, "模拟输入 / 通用推挽"), .init(1, "浮空输入 / 通用开漏"), .init(2, "上下拉输入 / 复用推挽"), .init(3, "输入模式保留 / 复用开漏", reserved: false)]
            ))
            list.append(BitfieldDescriptor(
                name: "MODE\(pin)", chineseName: "引脚 \(pin) 方向与速度",
                lowBit: shift, highBit: shift + 1, resetValue: 0,
                access: .rw, chipScope: .f103Only, reference: ref,
                enums: [.init(0, "输入模式"), .init(1, "输出 10 MHz"), .init(2, "输出 2 MHz"), .init(3, "输出 50 MHz")]
            ))
        }
        return list
    }

    private static func extiPR(reference: String) -> [BitfieldDescriptor] {
        (0..<16).reversed().map { line in
            BitfieldDescriptor(
                name: "PR\(line)", chineseName: "外部中断线 \(line) 挂起标志",
                lowBit: line, access: .rc_w1, chipScope: .bothF407AndF103,
                reference: reference,
                enums: [.init(0, "无触发挂起"), .init(1, "已触发挂起（写 1 清零）")]
            )
        }
    }

    private static func usartSR(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "TXE", chineseName: "发送数据寄存器空", lowBit: 7, resetValue: 1, access: .r, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "非空"), .init(1, "空（可写 DR）")]),
            BitfieldDescriptor(name: "TC", chineseName: "发送完成", lowBit: 6, resetValue: 1, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "发送未完成"), .init(1, "发送完成（写 0 或读 SR+写 DR 清除）")]),
            BitfieldDescriptor(name: "RXNE", chineseName: "接收数据寄存器非空", lowBit: 5, resetValue: 0, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "无新字节"), .init(1, "有待读字节（读 DR 自动清除）")]),
            BitfieldDescriptor(name: "IDLE", chineseName: "总线空闲检测", lowBit: 4, resetValue: 0, access: .rc_r, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未检测到空闲"), .init(1, "检测到空闲帧（读 SR 后读 DR 清除）")]),
            BitfieldDescriptor(name: "ORE", chineseName: "过载溢出错误", lowBit: 3, resetValue: 0, access: .rc_r, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "无溢出"), .init(1, "发生接收溢出")])
        ]
    }

    private static func usartBRR(reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "DIV_Mantissa", chineseName: "波特率分频整数部分", lowBit: 4, highBit: 15, resetValue: 0, access: .rw, chipScope: .bothF407AndF103, reference: reference, maxLegalValue: 0xFFF),
            BitfieldDescriptor(name: "DIV_Fraction", chineseName: "波特率分频小数部分", lowBit: 0, highBit: 3, resetValue: 0, access: .rw, chipScope: .bothF407AndF103, reference: reference, maxLegalValue: 0xF)
        ]
    }

    private static func usartCR1(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        var list: [BitfieldDescriptor] = []
        if chip == .xyd407 {
            list.append(BitfieldDescriptor(name: "OVER8", chineseName: "8 倍过采样模式", lowBit: 15, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "16 倍过采样"), .init(1, "8 倍过采样")]))
        }
        list.append(contentsOf: [
            BitfieldDescriptor(name: "UE", chineseName: "USART 总使能", lowBit: 13, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "M", chineseName: "字长选择", lowBit: 12, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "8 位数据"), .init(1, "9 位数据")]),
            BitfieldDescriptor(name: "TXEIE", chineseName: "TXE 中断使能", lowBit: 7, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "RXNEIE", chineseName: "RXNE 中断使能", lowBit: 5, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "IDLEIE", chineseName: "IDLE 空闲中断使能", lowBit: 4, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "TE", chineseName: "发送器使能", lowBit: 3, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭"), .init(1, "使能")]),
            BitfieldDescriptor(name: "RE", chineseName: "接收器使能", lowBit: 2, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭"), .init(1, "使能")])
        ])
        return list
    }

    private static func usartCR3(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "DMAT", chineseName: "DMA 发送请求使能", lowBit: 7, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭"), .init(1, "使能")]),
            BitfieldDescriptor(name: "DMAR", chineseName: "DMA 接收请求使能", lowBit: 6, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭"), .init(1, "使能")])
        ]
    }

    private static func timCR1(reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "CKD", chineseName: "死区与滤波时钟分频", lowBit: 8, highBit: 9, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [
                .init(0, "tDTS = tCK_INT"), .init(1, "tDTS = 2 × tCK_INT"), .init(2, "tDTS = 4 × tCK_INT"),
                .init(3, "手册保留", reserved: true)
            ]),
            BitfieldDescriptor(name: "ARPE", chineseName: "自动重装预装载使能", lowBit: 7, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "立即生效"), .init(1, "影子缓冲（UEV 生效）")]),
            BitfieldDescriptor(name: "CMS", chineseName: "中心对齐模式选择", lowBit: 5, highBit: 6, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [
                .init(0, "边沿对齐"), .init(1, "中心对齐模式 1"), .init(2, "中心对齐模式 2"), .init(3, "中心对齐模式 3")
            ]),
            BitfieldDescriptor(name: "DIR", chineseName: "计数方向", lowBit: 4, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "向上计数"), .init(1, "向下计数")]),
            BitfieldDescriptor(name: "OPM", chineseName: "单脉冲模式", lowBit: 3, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "连续计数"), .init(1, "单脉冲（下次更新停止）")]),
            BitfieldDescriptor(name: "URS", chineseName: "更新请求源", lowBit: 2, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "溢出/UG/从模式均触发"), .init(1, "仅溢出触发更新中断")]),
            BitfieldDescriptor(name: "UDIS", chineseName: "禁止更新事件", lowBit: 1, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "允许更新"), .init(1, "禁止更新")]),
            BitfieldDescriptor(name: "CEN", chineseName: "计数器使能", lowBit: 0, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "停止"), .init(1, "运行")])
        ]
    }

    private static func timSR(reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "BIF", chineseName: "刹车中断标志", lowBit: 7, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "无刹车事件"), .init(1, "已触发刹车（写 0 清零）")]),
            BitfieldDescriptor(name: "CC4IF", chineseName: "通道 4 捕获/比较标志", lowBit: 4, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未触发"), .init(1, "已触发")]),
            BitfieldDescriptor(name: "CC3IF", chineseName: "通道 3 捕获/比较标志", lowBit: 3, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未触发"), .init(1, "已触发")]),
            BitfieldDescriptor(name: "CC2IF", chineseName: "通道 2 捕获/比较标志", lowBit: 2, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未触发"), .init(1, "已触发")]),
            BitfieldDescriptor(name: "CC1IF", chineseName: "通道 1 捕获/比较标志", lowBit: 1, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未触发"), .init(1, "已触发")]),
            BitfieldDescriptor(name: "UIF", chineseName: "更新中断标志", lowBit: 0, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "无更新"), .init(1, "已发生更新（写 0 清零）")])
        ]
    }

    private static func timPSC(reference: String) -> [BitfieldDescriptor] {
        [BitfieldDescriptor(name: "PSC", chineseName: "16 位预分频器（实际分频 = PSC + 1）", lowBit: 0, highBit: 15, access: .rw, chipScope: .bothF407AndF103, reference: reference, maxLegalValue: 0xFFFF)]
    }

    private static func timARR(is32Bit: Bool, chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        [BitfieldDescriptor(name: "ARR", chineseName: is32Bit ? "32 位自动重装值" : "16 位自动重装值", lowBit: 0, highBit: is32Bit ? 31 : 15, resetValue: is32Bit ? 0xFFFF_FFFF : 0xFFFF, access: .rw, chipScope: is32Bit ? .f407Only : .bothF407AndF103, reference: reference, maxLegalValue: is32Bit ? 0xFFFF_FFFF : 0xFFFF)]
    }

    private static func timBDTR(reference: String) -> [BitfieldDescriptor] {
        [
            BitfieldDescriptor(name: "MOE", chineseName: "主输出使能", lowBit: 15, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关断输出"), .init(1, "允许输出")]),
            BitfieldDescriptor(name: "AOE", chineseName: "自动输出使能", lowBit: 14, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "仅软件置 MOE"), .init(1, "下次 UEV 自动恢复 MOE")]),
            BitfieldDescriptor(name: "BKP", chineseName: "刹车输入极性", lowBit: 13, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "低电平有效"), .init(1, "高电平有效")]),
            BitfieldDescriptor(name: "BKE", chineseName: "刹车使能", lowBit: 12, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "禁用刹车"), .init(1, "启用刹车")]),
            BitfieldDescriptor(name: "DTG", chineseName: "死区时间发生器编码", lowBit: 0, highBit: 7, access: .rw, chipScope: .bothF407AndF103, reference: reference, maxLegalValue: 0xFF)
        ]
    }

    private static func adcSR(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        var list: [BitfieldDescriptor] = []
        if chip == .xyd407 {
            list.append(BitfieldDescriptor(name: "OVR", chineseName: "数据溢出标志", lowBit: 5, access: .rc_w0, chipScope: .f407Only, reference: reference, enums: [.init(0, "无溢出"), .init(1, "已溢出（写 0 清零）")]))
        }
        list.append(contentsOf: [
            BitfieldDescriptor(name: "STRT", chineseName: "常规通道转换开始", lowBit: 4, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未开始"), .init(1, "已开始")]),
            BitfieldDescriptor(name: "EOC", chineseName: "转换完成标志", lowBit: 1, access: .rc_w0, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "未完成"), .init(1, "已完成（读 DR 或写 0 清零）")])
        ])
        return list
    }

    private static func adcCR1(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        var list: [BitfieldDescriptor] = []
        if chip == .xyd407 {
            list.append(BitfieldDescriptor(name: "RES", chineseName: "转换分辨率", lowBit: 24, highBit: 25, access: .rw, chipScope: .f407Only, reference: reference, enums: [
                .init(0, "12 位（15 ADCCLK）"), .init(1, "10 位（13 ADCCLK）"), .init(2, "8 位（11 ADCCLK）"), .init(3, "6 位（9 ADCCLK）")
            ]))
        }
        list.append(contentsOf: [
            BitfieldDescriptor(name: "SCAN", chineseName: "多通道扫描模式", lowBit: 8, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "关闭扫描"), .init(1, "开启扫描")]),
            BitfieldDescriptor(name: "EOCIE", chineseName: "EOC 转换完成中断使能", lowBit: 5, access: .rw, chipScope: .bothF407AndF103, reference: reference, enums: [.init(0, "禁止"), .init(1, "使能")])
        ])
        return list
    }

    private static func adcCR2(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        if chip == .xyd407 {
            return [
                BitfieldDescriptor(name: "SWSTART", chineseName: "软件启动常规转换", lowBit: 30, access: .rs, chipScope: .f407Only, reference: reference, enums: [.init(0, "空闲"), .init(1, "启动转换")]),
                BitfieldDescriptor(name: "EXTEN", chineseName: "外部触发边沿", lowBit: 28, highBit: 29, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "禁用"), .init(1, "上升沿"), .init(2, "下降沿"), .init(3, "双边沿")]),
                BitfieldDescriptor(name: "EOCS", chineseName: "EOC 置位时机", lowBit: 10, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "序列末置位"), .init(1, "每通道完成后置位")]),
                BitfieldDescriptor(name: "DDS", chineseName: "DMA 持续请求", lowBit: 9, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "末次后停止"), .init(1, "循环持续请求")]),
                BitfieldDescriptor(name: "DMA", chineseName: "DMA 搬运使能", lowBit: 8, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "关闭"), .init(1, "开启")]),
                BitfieldDescriptor(name: "CONT", chineseName: "连续转换模式", lowBit: 1, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "单次转换"), .init(1, "连续转换")]),
                BitfieldDescriptor(name: "ADON", chineseName: "ADC 电源使能", lowBit: 0, access: .rw, chipScope: .f407Only, reference: reference, enums: [.init(0, "断电"), .init(1, "上电就绪")])
            ]
        } else {
            return [
                BitfieldDescriptor(name: "SWSTART", chineseName: "软件启动常规转换", lowBit: 22, access: .rw, chipScope: .f103Only, reference: reference, enums: [.init(0, "复位状态"), .init(1, "开始转换")]),
                BitfieldDescriptor(name: "DMA", chineseName: "DMA 模式使能", lowBit: 8, access: .rw, chipScope: .f103Only, reference: reference, enums: [.init(0, "关闭"), .init(1, "开启")]),
                BitfieldDescriptor(name: "CAL", chineseName: "A/D 自校准", lowBit: 2, access: .rs, chipScope: .f103Only, reference: reference, enums: [.init(0, "校准完成"), .init(1, "正在校准")]),
                BitfieldDescriptor(name: "CONT", chineseName: "连续转换模式", lowBit: 1, access: .rw, chipScope: .f103Only, reference: reference, enums: [.init(0, "单次转换"), .init(1, "连续转换")]),
                BitfieldDescriptor(name: "ADON", chineseName: "ADC 电源使能", lowBit: 0, access: .rw, chipScope: .f103Only, reference: reference, enums: [.init(0, "断电"), .init(1, "上电")])
            ]
        }
    }

    private static func adcSQR1(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        let maxCh: UInt32 = chip == .xyd407 ? 18 : 17
        let scope: BitfieldChipScope = chip == .xyd407 ? .f407Only : .f103Only
        return [
            BitfieldDescriptor(name: "L", chineseName: "常规序列长度编码（通道数 = L + 1）", lowBit: 20, highBit: 23, access: .rw, chipScope: scope, reference: reference, maxLegalValue: 15),
            BitfieldDescriptor(name: "SQ16", chineseName: "第 16 次转换通道号", lowBit: 15, highBit: 19, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh),
            BitfieldDescriptor(name: "SQ15", chineseName: "第 15 次转换通道号", lowBit: 10, highBit: 14, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh),
            BitfieldDescriptor(name: "SQ14", chineseName: "第 14 次转换通道号", lowBit: 5, highBit: 9, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh),
            BitfieldDescriptor(name: "SQ13", chineseName: "第 13 次转换通道号", lowBit: 0, highBit: 4, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh)
        ]
    }

    private static func adcSQR2(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        let maxCh: UInt32 = chip == .xyd407 ? 18 : 17
        let scope: BitfieldChipScope = chip == .xyd407 ? .f407Only : .f103Only
        return (0..<6).reversed().map { i in
            BitfieldDescriptor(name: "SQ\(7 + i)", chineseName: "第 \(7 + i) 次转换通道号", lowBit: i * 5, highBit: i * 5 + 4, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh)
        }
    }

    private static func adcSQR3(chip: BoardProfile, reference: String) -> [BitfieldDescriptor] {
        let maxCh: UInt32 = chip == .xyd407 ? 18 : 17
        let scope: BitfieldChipScope = chip == .xyd407 ? .f407Only : .f103Only
        return (0..<6).reversed().map { i in
            BitfieldDescriptor(name: "SQ\(1 + i)", chineseName: "第 \(1 + i) 次转换通道号", lowBit: i * 5, highBit: i * 5 + 4, access: .rw, chipScope: scope, reference: reference, maxLegalValue: maxCh)
        }
    }

    private static func f407AdcCommonCCR() -> [BitfieldDescriptor] {
        let ref = "RM0090 13.13.17 ADC_CCR"
        return [
            BitfieldDescriptor(name: "ADCPRE", chineseName: "ADC 时钟预分频", lowBit: 16, highBit: 17, access: .rw, chipScope: .f407Only, reference: ref, enums: [
                .init(0, "PCLK2 ÷ 2"), .init(1, "PCLK2 ÷ 4"), .init(2, "PCLK2 ÷ 6"), .init(3, "PCLK2 ÷ 8")
            ])
        ]
    }

    private static func f407DmaIFCR(high: Bool) -> [BitfieldDescriptor] {
        let ref = high ? "RM0090 10.5.4 DMA_HIFCR" : "RM0090 10.5.3 DMA_LIFCR"
        let baseStream = high ? 4 : 0
        return [
            BitfieldDescriptor(name: "CTCIF\(baseStream)", chineseName: "清除流 \(baseStream) 传输完成标志", lowBit: 5, access: .w, chipScope: .f407Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除 TCIF\(baseStream)")]),
            BitfieldDescriptor(name: "CHTIF\(baseStream)", chineseName: "清除流 \(baseStream) 半传输标志", lowBit: 4, access: .w, chipScope: .f407Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除 HTIF\(baseStream)")]),
            BitfieldDescriptor(name: "CTEIF\(baseStream)", chineseName: "清除流 \(baseStream) 传输错误标志", lowBit: 3, access: .w, chipScope: .f407Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除 TEIF\(baseStream)")]),
            BitfieldDescriptor(name: "CDMEIF\(baseStream)", chineseName: "清除流 \(baseStream) 直接模式错误", lowBit: 2, access: .w, chipScope: .f407Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除 DMEIF\(baseStream)")]),
            BitfieldDescriptor(name: "CFEIF\(baseStream)", chineseName: "清除流 \(baseStream) FIFO 错误标志", lowBit: 0, access: .w, chipScope: .f407Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除 FEIF\(baseStream)")])
        ]
    }

    private static func f407DmaStreamCR() -> [BitfieldDescriptor] {
        let ref = "RM0090 10.5.5 DMA_SxCR"
        let sizeEnums: [BitfieldEnumValue] = [
            .init(0, "8 位 (Byte)"), .init(1, "16 位 (Half-word)"), .init(2, "32 位 (Word)"),
            .init(3, "手册保留", reserved: true)
        ]
        return [
            BitfieldDescriptor(name: "CHSEL", chineseName: "请求通道选择 (0–7)", lowBit: 25, highBit: 27, access: .rw, chipScope: .f407Only, reference: ref, maxLegalValue: 7),
            BitfieldDescriptor(name: "CT", chineseName: "双缓冲当前目标", lowBit: 19, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "存储器 0 (M0AR)"), .init(1, "存储器 1 (M1AR)")]),
            BitfieldDescriptor(name: "DBM", chineseName: "双缓冲模式", lowBit: 18, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "PL", chineseName: "优先级", lowBit: 16, highBit: 17, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "低"), .init(1, "中"), .init(2, "高"), .init(3, "非常高")]),
            BitfieldDescriptor(name: "MSIZE", chineseName: "存储器数据宽度", lowBit: 13, highBit: 14, access: .rw, chipScope: .f407Only, reference: ref, enums: sizeEnums),
            BitfieldDescriptor(name: "PSIZE", chineseName: "外设数据宽度", lowBit: 11, highBit: 12, access: .rw, chipScope: .f407Only, reference: ref, enums: sizeEnums),
            BitfieldDescriptor(name: "MINC", chineseName: "存储器地址递增", lowBit: 10, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "固定"), .init(1, "递增")]),
            BitfieldDescriptor(name: "PINC", chineseName: "外设地址递增", lowBit: 9, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "固定"), .init(1, "递增")]),
            BitfieldDescriptor(name: "CIRC", chineseName: "循环模式", lowBit: 8, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "普通模式"), .init(1, "循环模式")]),
            BitfieldDescriptor(name: "DIR", chineseName: "数据传输方向", lowBit: 6, highBit: 7, access: .rw, chipScope: .f407Only, reference: ref, enums: [
                .init(0, "外设 → 存储器"), .init(1, "存储器 → 外设"), .init(2, "存储器 → 存储器"),
                .init(3, "手册保留", reserved: true)
            ]),
            BitfieldDescriptor(name: "TCIE", chineseName: "传输完成中断使能", lowBit: 4, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "HTIE", chineseName: "半传输中断使能", lowBit: 3, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "TEIE", chineseName: "传输错误中断使能", lowBit: 2, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "禁止"), .init(1, "使能")]),
            BitfieldDescriptor(name: "EN", chineseName: "数据流使能", lowBit: 0, access: .rw, chipScope: .f407Only, reference: ref, enums: [.init(0, "停用"), .init(1, "启用")])
        ]
    }

    private static func f103DmaIFCR() -> [BitfieldDescriptor] {
        let ref = "RM0008 13.4.2 DMA_IFCR"
        return [
            BitfieldDescriptor(name: "CTEIF1", chineseName: "清除通道 1 传输错误标志", lowBit: 3, access: .w, chipScope: .f103Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除")]),
            BitfieldDescriptor(name: "CHTIF1", chineseName: "清除通道 1 半传输标志", lowBit: 2, access: .w, chipScope: .f103Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除")]),
            BitfieldDescriptor(name: "CTCIF1", chineseName: "清除通道 1 传输完成标志", lowBit: 1, access: .w, chipScope: .f103Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除")]),
            BitfieldDescriptor(name: "CGIF1", chineseName: "清除通道 1 全局中断标志", lowBit: 0, access: .w, chipScope: .f103Only, reference: ref, enums: [.init(0, "无操作"), .init(1, "写 1 清除")])
        ]
    }

    private static func f103DmaCCR() -> [BitfieldDescriptor] {
        let ref = "RM0008 13.4.3 DMA_CCRx"
        let sizeEnums: [BitfieldEnumValue] = [
            .init(0, "8 位"), .init(1, "16 位"), .init(2, "32 位"),
            .init(3, "手册保留", reserved: true)
        ]
        return [
            BitfieldDescriptor(name: "MEM2MEM", chineseName: "存储器到存储器模式", lowBit: 14, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")]),
            BitfieldDescriptor(name: "PL", chineseName: "通道优先级", lowBit: 12, highBit: 13, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "低"), .init(1, "中"), .init(2, "高"), .init(3, "非常高")]),
            BitfieldDescriptor(name: "MSIZE", chineseName: "存储器数据宽度", lowBit: 10, highBit: 11, access: .rw, chipScope: .f103Only, reference: ref, enums: sizeEnums),
            BitfieldDescriptor(name: "PSIZE", chineseName: "外设数据宽度", lowBit: 8, highBit: 9, access: .rw, chipScope: .f103Only, reference: ref, enums: sizeEnums),
            BitfieldDescriptor(name: "MINC", chineseName: "存储器地址递增", lowBit: 7, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "固定"), .init(1, "递增")]),
            BitfieldDescriptor(name: "PINC", chineseName: "外设地址递增", lowBit: 6, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "固定"), .init(1, "递增")]),
            BitfieldDescriptor(name: "CIRC", chineseName: "循环模式", lowBit: 5, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "普通"), .init(1, "循环")]),
            BitfieldDescriptor(name: "DIR", chineseName: "传输方向", lowBit: 4, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "从外设读"), .init(1, "从存储器读")]),
            BitfieldDescriptor(name: "EN", chineseName: "通道使能", lowBit: 0, access: .rw, chipScope: .f103Only, reference: ref, enums: [.init(0, "关闭"), .init(1, "开启")])
        ]
    }

    private static func f407CanMSR() -> [BitfieldDescriptor] {
        let ref = "RM0090 32.9.2 CAN_MSR"
        return [
            BitfieldDescriptor(name: "SLAKI", chineseName: "睡眠确认中断标志", lowBit: 4, access: .rc_w1, chipScope: .f407Only, reference: ref, enums: [.init(0, "未触发"), .init(1, "已进入睡眠（写 1 清零）")]),
            BitfieldDescriptor(name: "WKUI", chineseName: "唤醒中断标志", lowBit: 3, access: .rc_w1, chipScope: .f407Only, reference: ref, enums: [.init(0, "未触发"), .init(1, "检测到唤醒（写 1 清零）")]),
            BitfieldDescriptor(name: "ERRI", chineseName: "错误中断标志", lowBit: 2, access: .rc_w1, chipScope: .f407Only, reference: ref, enums: [.init(0, "无错误"), .init(1, "错误挂起（写 1 清零）")]),
            BitfieldDescriptor(name: "SLAK", chineseName: "睡眠模式确认", lowBit: 1, resetValue: 1, access: .r, chipScope: .f407Only, reference: ref, enums: [.init(0, "非睡眠"), .init(1, "睡眠模式")]),
            BitfieldDescriptor(name: "INAK", chineseName: "初始化模式确认", lowBit: 0, access: .r, chipScope: .f407Only, reference: ref, enums: [.init(0, "正常"), .init(1, "初始化模式")])
        ]
    }
}
