import Foundation

/// STM32F103C8T6 系统时钟源（RM0008 7.3.2 RCC_CFGR SW/SWS）。
public enum F103ClockSource: UInt32, Codable, Equatable, Sendable {
    case hsi = 0
    case hse = 1
    case pll = 2
    case reserved = 3

    public var label: String {
        switch self {
        case .hsi: return "HSI (8 MHz)"
        case .hse: return "HSE"
        case .pll: return "PLL"
        case .reserved: return "保留"
        }
    }
}

/// STM32F103C8T6 RM0008 时钟树解码与手册规格校验（SYSCLK ≤ 72 MHz, PCLK1 ≤ 36 MHz, ADCCLK ≤ 14 MHz）。
public struct F103ClockTree: Equatable, Sendable {
    public static let hsiHz: UInt32 = 8_000_000
    public static let maxSysclkHz: UInt32 = 72_000_000
    public static let maxApb1Hz: UInt32 = 36_000_000
    public static let maxApb2Hz: UInt32 = 72_000_000
    public static let maxAdcClkHz: UInt32 = 14_000_000

    public let cr: UInt32
    public let cfgr: UInt32
    public let hseHz: UInt32

    public init(cr: UInt32 = 0x0000_0083, cfgr: UInt32 = 0, hseHz: UInt32 = 8_000_000) {
        self.cr = cr
        self.cfgr = cfgr
        self.hseHz = hseHz > 0 ? hseHz : 8_000_000
    }

    public var hsiReady: Bool { (cr & (1 << 1)) != 0 }
    public var hseOn: Bool { (cr & (1 << 16)) != 0 }
    public var hseReady: Bool { (cr & (1 << 17)) != 0 }
    public var pllOn: Bool { (cr & (1 << 24)) != 0 }
    public var pllReady: Bool { (cr & (1 << 25)) != 0 }

    public var requestedSource: F103ClockSource { F103ClockSource(rawValue: cfgr & 0x3) ?? .reserved }
    public var effectiveSource: F103ClockSource { F103ClockSource(rawValue: (cfgr >> 2) & 0x3) ?? .reserved }
    public var pllSourceIsHSE: Bool { (cfgr & (1 << 16)) != 0 }
    public var pllHseDividedBy2: Bool { (cfgr & (1 << 17)) != 0 }
    public var pllMultiplier: UInt32 { min(((cfgr >> 18) & 0xF) + 2, 16) }

    public var pllInputHz: UInt32 {
        if pllSourceIsHSE { return pllHseDividedBy2 ? hseHz / 2 : hseHz }
        return Self.hsiHz / 2
    }

    public var pllOutputHz: UInt32 { pllInputHz &* pllMultiplier }

    public var ahbPrescaler: UInt32 {
        let table: [UInt32] = [1, 1, 1, 1, 1, 1, 1, 1, 2, 4, 8, 16, 64, 128, 256, 512]
        return table[Int((cfgr >> 4) & 0xF)]
    }

    public var apb1Prescaler: UInt32 {
        let table: [UInt32] = [1, 1, 1, 1, 2, 4, 8, 16]
        return table[Int((cfgr >> 8) & 0x7)]
    }

    public var apb2Prescaler: UInt32 {
        let table: [UInt32] = [1, 1, 1, 1, 2, 4, 8, 16]
        return table[Int((cfgr >> 11) & 0x7)]
    }

    public var adcPrescaler: UInt32 { (((cfgr >> 14) & 0x3) + 1) * 2 }

    public var sysclkHz: UInt32 {
        switch effectiveSource {
        case .hsi: return Self.hsiHz
        case .hse: return hseHz
        case .pll: return pllOutputHz
        case .reserved: return Self.hsiHz
        }
    }

    public var hclkHz: UInt32 { sysclkHz / ahbPrescaler }
    public var pclk1Hz: UInt32 { hclkHz / apb1Prescaler }
    public var pclk2Hz: UInt32 { hclkHz / apb2Prescaler }
    public var adcClkHz: UInt32 { pclk2Hz / adcPrescaler }
    public var timApb1Hz: UInt32 { apb1Prescaler == 1 ? pclk1Hz : pclk1Hz * 2 }
    public var timApb2Hz: UInt32 { apb2Prescaler == 1 ? pclk2Hz : pclk2Hz * 2 }

    /// 按 RM0008 表检查频率上限违规。
    public func validationIssues() -> [String] {
        var issues: [String] = []
        if effectiveSource == .reserved || requestedSource == .reserved {
            issues.append("RCC_CFGR 使用了手册保留时钟源编码 (SW/SWS=3)")
        }
        if sysclkHz > Self.maxSysclkHz {
            issues.append("SYSCLK \(sysclkHz / 1_000_000) MHz 超出 STM32F103C8T6 72 MHz 上限")
        }
        if pclk1Hz > Self.maxApb1Hz {
            issues.append("PCLK1 \(pclk1Hz / 1_000_000) MHz 超出 APB1 36 MHz 上限")
        }
        if pclk2Hz > Self.maxApb2Hz {
            issues.append("PCLK2 \(pclk2Hz / 1_000_000) MHz 超出 APB2 72 MHz 上限")
        }
        if adcClkHz > Self.maxAdcClkHz {
            issues.append("ADCCLK \(adcClkHz / 1_000_000) MHz 超出 14 MHz 上限")
        }
        return issues
    }
}

/// STM32F103C8T6 AFIO 重映射与 EXTI 端口选择解码（RM0008 9.4）。
public struct F103AFIOConfig: Equatable, Sendable {
    public let evcr: UInt32
    public let mapr: UInt32
    public let exticr: [UInt32]
    public let mapr2: UInt32

    public init(evcr: UInt32 = 0, mapr: UInt32 = 0, exticr: [UInt32] = [0, 0, 0, 0], mapr2: UInt32 = 0) {
        self.evcr = evcr
        self.mapr = mapr
        self.exticr = exticr.count == 4 ? exticr : [0, 0, 0, 0]
        self.mapr2 = mapr2
    }

    public var spi1Remapped: Bool { (mapr & (1 << 0)) != 0 }
    public var i2c1Remapped: Bool { (mapr & (1 << 1)) != 0 }
    public var usart1Remapped: Bool { (mapr & (1 << 2)) != 0 }
    public var usart2Remapped: Bool { (mapr & (1 << 3)) != 0 }
    public var usart3RemapCode: UInt32 { (mapr >> 4) & 0x3 }
    public var tim1RemapCode: UInt32 { (mapr >> 6) & 0x3 }
    public var tim2RemapCode: UInt32 { (mapr >> 8) & 0x3 }
    public var tim3RemapCode: UInt32 { (mapr >> 10) & 0x3 }
    public var tim4Remapped: Bool { (mapr & (1 << 12)) != 0 }
    public var swjConfigCode: UInt32 { (mapr >> 24) & 0x7 }

    /// 返回 EXTI0–EXTI15 绑定的 GPIO 端口字母（"PA" / "PB" / "PC" / "PD"）。
    public func extiPortName(forLine line: Int) -> String {
        guard (0...15).contains(line) else { return "?" }
        let code = Int((exticr[line / 4] >> ((line % 4) * 4)) & 0xF)
        let ports = ["PA", "PB", "PC", "PD", "PE", "PF", "PG"]
        return code < ports.count ? ports[code] : "P?"
    }
}

// MARK: - Renode 运行时外设快照解析

public struct F103RCCSnapshot: Equatable, Sendable {
    public let cr: UInt32
    public let cfgr: UInt32
    public let ahbenr: UInt32
    public let apb2enr: UInt32
    public let apb1enr: UInt32
    public let hseHz: UInt32
    public let sysclkHz: UInt32
    public let hclkHz: UInt32
    public let pclk1Hz: UInt32
    public let pclk2Hz: UInt32
    public let adcClkHz: UInt32
    public let timApb1Hz: UInt32
    public let timApb2Hz: UInt32
    public let switchCount: Int
    public let hseReadyEvents: Int
    public let pllReadyEvents: Int

    public var clockTree: F103ClockTree { F103ClockTree(cr: cr, cfgr: cfgr, hseHz: hseHz) }

    public static func parse(_ raw: String) throws -> F103RCCSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103RCC_") else { throw LabFailure("无效的 F103 RCC 快照") }
        let parts = trimmed.dropFirst("F103RCC_".count).split(separator: " ")
        guard parts.count == 16,
              let cr = UInt32(parts[0], radix: 16),
              let cfgr = UInt32(parts[1], radix: 16),
              let ahb = UInt32(parts[2], radix: 16),
              let apb2 = UInt32(parts[3], radix: 16),
              let apb1 = UInt32(parts[4], radix: 16),
              let hse = UInt32(parts[5]),
              let sys = UInt32(parts[6]),
              let hclk = UInt32(parts[7]),
              let p1 = UInt32(parts[8]),
              let p2 = UInt32(parts[9]),
              let adc = UInt32(parts[10]),
              let t1 = UInt32(parts[11]),
              let t2 = UInt32(parts[12]),
              let sw = Int(parts[13]),
              let hseEv = Int(parts[14]),
              let pllEv = Int(parts[15]) else {
            throw LabFailure("F103 RCC 快照字段不完整")
        }
        return F103RCCSnapshot(cr: cr, cfgr: cfgr, ahbenr: ahb, apb2enr: apb2, apb1enr: apb1,
                               hseHz: hse, sysclkHz: sys, hclkHz: hclk, pclk1Hz: p1, pclk2Hz: p2,
                               adcClkHz: adc, timApb1Hz: t1, timApb2Hz: t2,
                               switchCount: sw, hseReadyEvents: hseEv, pllReadyEvents: pllEv)
    }
}

public struct F103AFIOSnapshot: Equatable, Sendable {
    public let config: F103AFIOConfig

    public static func parse(_ raw: String) throws -> F103AFIOSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103AFIO_") else { throw LabFailure("无效的 F103 AFIO 快照") }
        let parts = trimmed.dropFirst("F103AFIO_".count).split(separator: " ")
        guard parts.count == 7,
              let evcr = UInt32(parts[0], radix: 16),
              let mapr = UInt32(parts[1], radix: 16),
              let e1 = UInt32(parts[2], radix: 16),
              let e2 = UInt32(parts[3], radix: 16),
              let e3 = UInt32(parts[4], radix: 16),
              let e4 = UInt32(parts[5], radix: 16),
              let mapr2 = UInt32(parts[6], radix: 16) else {
            throw LabFailure("F103 AFIO 快照字段不完整")
        }
        return F103AFIOSnapshot(config: F103AFIOConfig(evcr: evcr, mapr: mapr, exticr: [e1, e2, e3, e4], mapr2: mapr2))
    }
}

public struct F103DMAChannelRecord: Equatable, Sendable {
    public let channel: Int
    public let enabled: Bool
    public let mem2mem: Bool
    public let dirMemToPeriph: Bool
    public let remaining: UInt32
    public let cpar: UInt32
    public let cmar: UInt32
    public let transfers: Int
}

public struct F103DMASnapshot: Equatable, Sendable {
    public let isr: UInt32
    public let totalTransfers: Int
    public let tcEvents: Int
    public let teEvents: Int
    public let channels: [F103DMAChannelRecord]

    public func channel(_ ch: Int) -> F103DMAChannelRecord? {
        channels.first { $0.channel == ch }
    }

    public static func parse(_ raw: String) throws -> F103DMASnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103DMA1_") else { throw LabFailure("无效的 F103 DMA1 快照") }
        let sections = trimmed.dropFirst("F103DMA1_".count).split(separator: "|", maxSplits: 1)
        guard sections.count == 2 else { throw LabFailure("F103 DMA1 快照格式错误") }
        let hdr = sections[0].split(separator: " ")
        guard hdr.count == 4,
              let isr = UInt32(hdr[0], radix: 16),
              let total = Int(hdr[1]),
              let tc = Int(hdr[2]),
              let te = Int(hdr[3]) else {
            throw LabFailure("F103 DMA1 快照头部字段错误")
        }
        let rows = sections[1].split(separator: ";")
        guard rows.count == 7 else { throw LabFailure("F103 DMA1 通道数量应为 7") }
        var list: [F103DMAChannelRecord] = []
        for row in rows {
            let f = row.split(separator: ",")
            guard f.count == 8,
                  let ch = Int(f[0]),
                  let en = Int(f[1]),
                  let m2m = Int(f[2]),
                  let dir = Int(f[3]),
                  let rem = UInt32(f[4]),
                  let cpar = UInt32(f[5], radix: 16),
                  let cmar = UInt32(f[6], radix: 16),
                  let xfers = Int(f[7]) else {
                throw LabFailure("F103 DMA1 通道字段解析失败")
            }
            list.append(F103DMAChannelRecord(channel: ch, enabled: en != 0, mem2mem: m2m != 0,
                                             dirMemToPeriph: dir != 0, remaining: rem,
                                             cpar: cpar, cmar: cmar, transfers: xfers))
        }
        return F103DMASnapshot(isr: isr, totalTransfers: total, tcEvents: tc, teEvents: te, channels: list)
    }
}

public struct F103ADCSnapshot: Equatable, Sendable {
    public let sr: UInt32
    public let cr1: UInt32
    public let cr2: UInt32
    public let sqr1: UInt32
    public let sqr3: UInt32
    public let dr: UInt16
    public let conversions: Int
    public let calibrated: Bool
    public let lastChannel: Int

    public static func parse(_ raw: String) throws -> F103ADCSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103ADC1_") else { throw LabFailure("无效的 F103 ADC1 快照") }
        let p = trimmed.dropFirst("F103ADC1_".count).split(separator: " ")
        guard p.count == 9,
              let sr = UInt32(p[0], radix: 16),
              let cr1 = UInt32(p[1], radix: 16),
              let cr2 = UInt32(p[2], radix: 16),
              let sqr1 = UInt32(p[3], radix: 16),
              let sqr3 = UInt32(p[4], radix: 16),
              let dr = UInt16(p[5], radix: 16),
              let conv = Int(p[6]),
              let cal = Int(p[7]),
              let lastCh = Int(p[8]) else {
            throw LabFailure("F103 ADC1 快照字段不完整")
        }
        return F103ADCSnapshot(sr: sr, cr1: cr1, cr2: cr2, sqr1: sqr1, sqr3: sqr3,
                               dr: dr, conversions: conv, calibrated: cal != 0, lastChannel: lastCh)
    }
}

public struct F103SPISnapshot: Equatable, Sendable {
    public let cr1: UInt16
    public let cr2: UInt16
    public let sr: UInt16
    public let txCount: Int
    public let rxCount: Int
    public let lastTx: UInt8
    public let lastRx: UInt8
    public let loopback: Bool

    public static func parse(_ raw: String) throws -> F103SPISnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103SPI1_") else { throw LabFailure("无效的 F103 SPI1 快照") }
        let p = trimmed.dropFirst("F103SPI1_".count).split(separator: " ")
        guard p.count == 8,
              let cr1 = UInt16(p[0], radix: 16),
              let cr2 = UInt16(p[1], radix: 16),
              let sr = UInt16(p[2], radix: 16),
              let tx = Int(p[3]),
              let rx = Int(p[4]),
              let ltx = UInt8(p[5], radix: 16),
              let lrx = UInt8(p[6], radix: 16),
              let lb = Int(p[7]) else {
            throw LabFailure("F103 SPI1 快照字段不完整")
        }
        return F103SPISnapshot(cr1: cr1, cr2: cr2, sr: sr, txCount: tx, rxCount: rx,
                               lastTx: ltx, lastRx: lrx, loopback: lb != 0)
    }
}

public struct F103I2CSnapshot: Equatable, Sendable {
    public let cr1: UInt16
    public let cr2: UInt16
    public let sr1: UInt16
    public let sr2: UInt16
    public let ccr: UInt16
    public let txBytes: Int
    public let rxBytes: Int
    public let nackCount: Int
    public let lastAddress: UInt8

    public static func parse(_ raw: String) throws -> F103I2CSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("F103I2C1_") else { throw LabFailure("无效的 F103 I2C1 快照") }
        let p = trimmed.dropFirst("F103I2C1_".count).split(separator: " ")
        guard p.count == 9,
              let cr1 = UInt16(p[0], radix: 16),
              let cr2 = UInt16(p[1], radix: 16),
              let sr1 = UInt16(p[2], radix: 16),
              let sr2 = UInt16(p[3], radix: 16),
              let ccr = UInt16(p[4], radix: 16),
              let tx = Int(p[5]),
              let rx = Int(p[6]),
              let nack = Int(p[7]),
              let addr = UInt8(p[8], radix: 16) else {
            throw LabFailure("F103 I2C1 快照字段不完整")
        }
        return F103I2CSnapshot(cr1: cr1, cr2: cr2, sr1: sr1, sr2: sr2, ccr: ccr,
                               txBytes: tx, rxBytes: rx, nackCount: nack, lastAddress: addr)
    }
}

// MARK: - 固件 SRAM 遥测与硬件交叉审计

/// `f103-peripherals.elf` 写入 `0x2000_0000` 的 24 字遥测区。
public struct F103PeripheralTelemetry: Equatable, Sendable {
    public static let baseAddress: UInt32 = 0x2000_0000
    public static let wordCount: Int = 24
    public static let expectedMagic: UInt32 = 0xF103_7201

    public let magic: UInt32
    public let phaseMask: UInt32
    public let rccCR: UInt32
    public let rccCFGR: UInt32
    public let afioMAPR: UInt32
    public let afioEXTICR1: UInt32
    public let extiIrqCount: UInt32
    public let tim2IrqCount: UInt32
    public let tim2CCR1: UInt32
    public let adcCalibrated: UInt32
    public let adcSampleRaw: UInt32
    public let adcIrqCount: UInt32
    public let spiTxRxMatch: UInt32
    public let spiLastRx: UInt32
    public let spiIrqCount: UInt32
    public let i2cWriteOk: UInt32
    public let i2cReadByte0: UInt32
    public let i2cReadByte1: UInt32
    public let i2cNackDetected: UInt32
    public let usartMask: UInt32
    public let dmaCopyMatches: UInt32
    public let dmaIrqCount: UInt32
    public let pc13LedLit: UInt32
    public let errorCode: UInt32

    public static func decode(words: [UInt32]) throws -> F103PeripheralTelemetry {
        guard words.count >= wordCount else { throw LabFailure("F103 遥测字数不足（需要 \(wordCount) 字）") }
        guard words[0] == expectedMagic else {
            throw LabFailure("F103 遥测魔数不匹配：期望 \(hex(expectedMagic))，实际 \(hex(words[0]))")
        }
        return F103PeripheralTelemetry(
            magic: words[0], phaseMask: words[1], rccCR: words[2], rccCFGR: words[3],
            afioMAPR: words[4], afioEXTICR1: words[5], extiIrqCount: words[6],
            tim2IrqCount: words[7], tim2CCR1: words[8],
            adcCalibrated: words[9], adcSampleRaw: words[10], adcIrqCount: words[11],
            spiTxRxMatch: words[12], spiLastRx: words[13], spiIrqCount: words[14],
            i2cWriteOk: words[15], i2cReadByte0: words[16], i2cReadByte1: words[17], i2cNackDetected: words[18],
            usartMask: words[19], dmaCopyMatches: words[20], dmaIrqCount: words[21],
            pc13LedLit: words[22], errorCode: words[23]
        )
    }
}

public struct F103PeripheralAuditResult: Equatable, Sendable {
    public let passed: Bool
    public let issues: [String]
}

public enum F103PeripheralAudit {
    public static func evaluate(
        telemetry: F103PeripheralTelemetry,
        rcc: F103RCCSnapshot,
        afio: F103AFIOSnapshot,
        dma: F103DMASnapshot,
        adc: F103ADCSnapshot,
        spi: F103SPISnapshot,
        i2c: F103I2CSnapshot,
        expectedAdcRaw: UInt16 = 2468
    ) -> F103PeripheralAuditResult {
        var issues: [String] = []

        if telemetry.errorCode != 0 {
            issues.append("固件上报非零错误码：\(telemetry.errorCode)")
        }
        if rcc.sysclkHz != 72_000_000 || rcc.pclk1Hz != 36_000_000 || rcc.pclk2Hz != 72_000_000 || rcc.adcClkHz != 12_000_000 {
            issues.append("RCC 72 MHz 时钟树未就绪（SYSCLK=\(rcc.sysclkHz), PCLK1=\(rcc.pclk1Hz), ADCCLK=\(rcc.adcClkHz)）")
        }
        issues.append(contentsOf: rcc.clockTree.validationIssues())
        if telemetry.rccCFGR != rcc.cfgr {
            issues.append("固件记录的 RCC_CFGR 与硬件快照不一致")
        }
        if afio.config.extiPortName(forLine: 1) != "PB" || !afio.config.spi1Remapped {
            issues.append("AFIO_EXTICR1(PB1) 或 AFIO_MAPR(SPI1_REMAP) 未按预期生效")
        }
        if telemetry.extiIrqCount == 0 {
            issues.append("EXTI1 中断未触发")
        }
        if telemetry.tim2IrqCount == 0 || telemetry.tim2CCR1 == 0 {
            issues.append("TIM2 更新中断或 PWM CCR1 未生效")
        }
        if !adc.calibrated || adc.conversions == 0 || adc.dr != expectedAdcRaw || telemetry.adcSampleRaw != UInt32(expectedAdcRaw) {
            issues.append("ADC1 校准或采样值不匹配（期望 \(expectedAdcRaw)，固件=\(telemetry.adcSampleRaw)，硬件=\(adc.dr)）")
        }
        if spi.txCount < 2 || spi.rxCount < 2 || telemetry.spiTxRxMatch == 0 || telemetry.spiLastRx != UInt32(spi.lastRx) {
            issues.append("SPI1 回环收发与硬件计数不一致")
        }
        if i2c.txBytes < 3 || i2c.rxBytes < 2 || i2c.nackCount < 1
            || telemetry.i2cReadByte0 != 0xA5 || telemetry.i2cReadByte1 != 0x5A || telemetry.i2cNackDetected == 0 {
            issues.append("I2C1 0x50 读写回环或未挂载地址 NACK 检出失败")
        }
        if telemetry.usartMask != 0x7 {
            issues.append("USART1/2/3 三串口初始化掩码异常（实际 \(hex(telemetry.usartMask))）")
        }
        if dma.totalTransfers < 4 || dma.tcEvents < 1 || dma.teEvents != 0 || telemetry.dmaCopyMatches != 4 || telemetry.dmaIrqCount == 0 {
            issues.append("DMA1 通道 1 MEM2MEM 搬运或完成中断校验失败")
        }
        if telemetry.pc13LedLit == 0 {
            issues.append("PC13 板载 LED 未点亮")
        }

        return F103PeripheralAuditResult(passed: issues.isEmpty, issues: issues)
    }
}
