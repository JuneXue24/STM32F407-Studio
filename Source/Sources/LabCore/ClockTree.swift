import Foundation

/// STM32F407 系统时钟源编码（对应 RCC_CFGR.SW / SWS 与 RCC_PLLCFGR.PLLSRC）。
public enum ClockSource: UInt32, CaseIterable, Codable, Sendable {
    case hsi = 0
    case hse = 1
    case pll = 2
    case reserved = 3

    public var label: String {
        switch self {
        case .hsi: return "HSI (16 MHz)"
        case .hse: return "HSE"
        case .pll: return "PLL"
        case .reserved: return "保留编码"
        }
    }
}

/// 振荡器或锁相环的请求与就绪状态（区分“已请求开启”与“已锁定就绪”）。
public enum OscillatorState: String, Codable, Sendable {
    case off = "关闭"
    case stabilizing = "起振/锁定中"
    case ready = "已就绪"
    case stopping = "关闭中"

    public init(enabled: Bool, ready: Bool) {
        switch (enabled, ready) {
        case (false, false): self = .off
        case (true, false): self = .stabilizing
        case (true, true): self = .ready
        case (false, true): self = .stopping
        }
    }
}

/// STM32F407 主 PLL 分频与倍频配置（RCC_PLLCFGR）。
public struct PLLConfig: Equatable, Codable, Sendable {
    public let source: ClockSource
    public let m: UInt32
    public let n: UInt32
    public let p: UInt32
    public let q: UInt32

    public init(pllcfgr: UInt32) {
        source = (pllcfgr & (1 << 22)) == 0 ? .hsi : .hse
        m = pllcfgr & 0x3F
        n = (pllcfgr >> 6) & 0x1FF
        p = (((pllcfgr >> 16) & 0x3) + 1) * 2
        q = (pllcfgr >> 24) & 0xF
    }

    public func inputHz(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> UInt32 {
        source == .hse ? hseHz : hsiHz
    }

    /// VCO 输入频率 = f_in / PLLM（RM0090 建议 1–2 MHz）。
    public func vcoInputHz(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> UInt32? {
        guard m >= 2 else { return nil }
        return inputHz(hsiHz: hsiHz, hseHz: hseHz) / m
    }

    /// VCO 输出频率 = f_in * PLLN / PLLM（RM0090 要求 100–432 MHz）。
    public func vcoOutputHz(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> UInt64? {
        guard m >= 2, n >= 50 else { return nil }
        return UInt64(inputHz(hsiHz: hsiHz, hseHz: hseHz)) * UInt64(n) / UInt64(m)
    }

    /// PLL 主输出频率 = VCO / PLLP（STM32F407 最大 168 MHz）。
    public func sysclkHz(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> UInt32? {
        guard let vco = vcoOutputHz(hsiHz: hsiHz, hseHz: hseHz), p > 0 else { return nil }
        return UInt32(exactly: vco / UInt64(p))
    }

    /// USB OTG FS / SDIO / RNG 48 MHz 支路 = VCO / PLLQ。
    public func pll48ClkHz(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> UInt32? {
        guard let vco = vcoOutputHz(hsiHz: hsiHz, hseHz: hseHz), q >= 2 else { return nil }
        return UInt32(exactly: vco / UInt64(q))
    }

    /// 按 STM32F407 数据手册与 RM0090 核查 PLL 参数边界。
    public func validationIssues(hsiHz: UInt32 = ClockTree.hsiHz, hseHz: UInt32 = ClockTree.defaultHSEHz) -> [String] {
        var issues: [String] = []
        if m < 2 || m > 63 { issues.append("PLLM=\(m) 超出合法范围 (2–63)") }
        if n < 50 || n > 432 { issues.append("PLLN=\(n) 超出合法范围 (50–432)") }
        if q < 2 || q > 15 { issues.append("PLLQ=\(q) 超出合法范围 (2–15)") }
        if let vcoIn = vcoInputHz(hsiHz: hsiHz, hseHz: hseHz), !(950_000...2_100_000).contains(vcoIn) {
            issues.append("VCO 输入 \(vcoIn / 1000) kHz 超出建议范围 (1–2 MHz)")
        }
        if let vcoOut = vcoOutputHz(hsiHz: hsiHz, hseHz: hseHz), !(100_000_000...432_000_000).contains(vcoOut) {
            issues.append("VCO 输出 \(vcoOut / 1_000_000) MHz 超出合法范围 (100–432 MHz)")
        }
        if let sys = sysclkHz(hsiHz: hsiHz, hseHz: hseHz), sys > 168_000_000 {
            issues.append("PLL SYSCLK \(sys / 1_000_000) MHz 超过 STM32F407 上限 168 MHz")
        }
        return issues
    }
}

/// 外设端点在当前仿真底层中的改频能力分类。
public enum ClockEndpointReclockMode: String, Codable, Sendable {
    case dynamic = "dynamic"
    case staticOnly = "static_only"
    case unavailable = "unavailable"

    public var label: String {
        switch self {
        case .dynamic: return "动态改频"
        case .staticOnly: return "仅启动静态生效"
        case .unavailable: return "未挂载"
        }
    }
}

/// 单个外设时钟端点的理论值、实际生效值及改频限制。
public struct ClockEndpointStatus: Equatable, Codable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let targetHz: UInt32?
    public let effectiveHz: UInt32?
    public let reclockMode: ClockEndpointReclockMode
    public let limitation: String?

    public init(id: String, label: String, targetHz: UInt32?, effectiveHz: UInt32?,
                reclockMode: ClockEndpointReclockMode, limitation: String? = nil) {
        self.id = id
        self.label = label
        self.targetHz = targetHz
        self.effectiveHz = effectiveHz
        self.reclockMode = reclockMode
        self.limitation = limitation
    }

    public var isSynchronized: Bool {
        guard let targetHz, let effectiveHz else { return false }
        return targetHz == effectiveHz
    }
}

/// STM32F407 统一 RCC 时钟树模型。
/// 统一解析振荡器锁定状态、请求源 (SW) 与生效源 (SWS)、AHB/APB 分频、定时器倍频输入及外设改频限制。
public struct ClockTree: Equatable, Sendable {
    public static let hsiHz: UInt32 = 16_000_000
    public static let defaultHSEHz: UInt32 = 25_000_000
    public static let lseHz: UInt32 = 32_768
    public static let resetCR: UInt32 = 0x0000_0083
    public static let resetPLLCFGR: UInt32 = 0x2400_3010
    public static let resetCFGR: UInt32 = 0x0000_0000

    public let cr: UInt32
    public let pllcfgr: UInt32
    public let cfgr: UInt32
    public let hseHz: UInt32

    public let hsiState: OscillatorState
    public let hseState: OscillatorState
    public let pllState: OscillatorState
    public let hseBypass: Bool
    public let cssEnabled: Bool

    public let requestedSource: ClockSource
    public let effectiveSource: ClockSource
    public var isSwitching: Bool { requestedSource != effectiveSource }

    public let pll: PLLConfig
    public let ahbPrescaler: UInt32
    public let apb1Prescaler: UInt32
    public let apb2Prescaler: UInt32

    /// 实际生效的系统时钟 SYSCLK（依据 SWS）。
    public let system: UInt32?
    /// 请求切换的目标系统时钟（依据 SW）。
    public let requestedSystem: UInt32?
    public let ahb: UInt32?
    public let apb1: UInt32?
    public let apb2: UInt32?
    /// APB1 定时器输入时钟（TIM2–7, TIM12–14）：PPRE1 == 1 时等于 PCLK1，否则为 2 × PCLK1。
    public let timAPB1: UInt32?
    /// APB2 定时器输入时钟（TIM1, TIM8–11）：PPRE2 == 1 时等于 PCLK2，否则为 2 × PCLK2。
    public let timAPB2: UInt32?
    public let systick: UInt32?
    public let systickDiv8: UInt32?
    public let pll48: UInt32?

    /// 兼容旧签名（仅提供 CFGR 与 PLLCFGR，假定被选中的时钟源已就绪）。
    public init(configuration: UInt32, pll: UInt32, hseHz: UInt32 = ClockTree.defaultHSEHz) {
        let sws = (configuration >> 2) & 0x3
        var inferredCR: UInt32 = Self.resetCR
        if sws == 1 || (pll & (1 << 22)) != 0 { inferredCR |= (1 << 16) | (1 << 17) }
        if sws == 2 { inferredCR |= (1 << 24) | (1 << 25) }
        self.init(cr: inferredCR, pllcfgr: pll, cfgr: configuration, hseHz: hseHz)
    }

    public init(cr: UInt32 = ClockTree.resetCR, pllcfgr: UInt32 = ClockTree.resetPLLCFGR,
                cfgr: UInt32 = ClockTree.resetCFGR, hseHz: UInt32 = ClockTree.defaultHSEHz) {
        self.cr = cr
        self.pllcfgr = pllcfgr
        self.cfgr = cfgr
        self.hseHz = hseHz

        self.hsiState = OscillatorState(enabled: (cr & (1 << 0)) != 0, ready: (cr & (1 << 1)) != 0)
        self.hseState = OscillatorState(enabled: (cr & (1 << 16)) != 0, ready: (cr & (1 << 17)) != 0)
        self.hseBypass = (cr & (1 << 18)) != 0
        self.cssEnabled = (cr & (1 << 19)) != 0
        self.pllState = OscillatorState(enabled: (cr & (1 << 24)) != 0, ready: (cr & (1 << 25)) != 0)

        let requested = ClockSource(rawValue: cfgr & 0x3) ?? .reserved
        let effective = ClockSource(rawValue: (cfgr >> 2) & 0x3) ?? .reserved
        let pllConfig = PLLConfig(pllcfgr: pllcfgr)
        let pllOsc = OscillatorState(enabled: (cr & (1 << 24)) != 0, ready: (cr & (1 << 25)) != 0)

        self.requestedSource = requested
        self.effectiveSource = effective
        self.pll = pllConfig

        let ahbTable: [UInt32] = [1, 1, 1, 1, 1, 1, 1, 1, 2, 4, 8, 16, 64, 128, 256, 512]
        let apbTable: [UInt32] = [1, 1, 1, 1, 2, 4, 8, 16]
        let ahbDiv = ahbTable[Int((cfgr >> 4) & 0xF)]
        let apb1Div = apbTable[Int((cfgr >> 10) & 0x7)]
        let apb2Div = apbTable[Int((cfgr >> 13) & 0x7)]
        self.ahbPrescaler = ahbDiv
        self.apb1Prescaler = apb1Div
        self.apb2Prescaler = apb2Div

        func freq(for source: ClockSource) -> UInt32? {
            switch source {
            case .hsi: return Self.hsiHz
            case .hse: return hseHz
            case .pll: return pllConfig.sysclkHz(hsiHz: Self.hsiHz, hseHz: hseHz)
            case .reserved: return nil
            }
        }

        let sys = freq(for: effective)
        let ahbVal = sys.map { $0 / ahbDiv }
        let p1 = ahbVal.map { $0 / apb1Div }
        let p2 = ahbVal.map { $0 / apb2Div }
        self.system = sys
        self.requestedSystem = freq(for: requested)
        self.ahb = ahbVal
        self.apb1 = p1
        self.apb2 = p2
        self.timAPB1 = p1.map { apb1Div == 1 ? $0 : $0 &* 2 }
        self.timAPB2 = p2.map { apb2Div == 1 ? $0 : $0 &* 2 }
        self.systick = ahbVal
        self.systickDiv8 = ahbVal.map { $0 / 8 }
        self.pll48 = pllOsc == .ready ? pllConfig.pll48ClkHz(hsiHz: Self.hsiHz, hseHz: hseHz) : nil
    }

    /// 返回指定编号定时器（TIM1–TIM14）的计数输入时钟频率。
    public func timerClockHz(forTimer number: Int) -> UInt32? {
        switch number {
        case 1, 8, 9, 10, 11: return timAPB2
        case 2, 3, 4, 5, 6, 7, 12, 13, 14: return timAPB1
        default: return nil
        }
    }

    /// 返回指定编号 USART/UART（1–6）的外设输入时钟频率。
    public func uartClockHz(forUART port: Int) -> UInt32? {
        switch port {
        case 1, 6: return apb2
        case 2, 3, 4, 5: return apb1
        default: return nil
        }
    }

    /// 预测定时器更新事件周期（微秒）。
    public static func expectedTimerPeriodUS(timerClockHz: UInt32, psc: UInt32, arr: UInt32,
                                             centerAligned: Bool = false, rcr: UInt32 = 0) -> Double? {
        guard timerClockHz > 0, arr > 0 else { return nil }
        let counterHz = Double(timerClockHz) / Double(psc + 1)
        let ticks = centerAligned ? 2.0 * Double(arr) : Double(arr) + 1.0
        let updateSec = ticks / counterHz * Double(rcr + 1) / (centerAligned ? 2.0 : 1.0)
        return updateSec * 1_000_000.0
    }

    /// 按 STM32F407 USART_BRR 计算理论波特率（bps）。
    public static func expectedUARTBaud(pclkHz: UInt32, brr: UInt32, over8: Bool = false) -> Double? {
        guard pclkHz > 0 else { return nil }
        let mantissa = (brr >> 4) & 0xFFF
        let fraction = brr & (over8 ? 0x7 : 0xF)
        let divider = Double(mantissa) + Double(fraction) / (over8 ? 8.0 : 16.0)
        guard divider > 0 else { return nil }
        return Double(pclkHz) / ((over8 ? 8.0 : 16.0) * divider)
    }

    /// 预测单个 UART 字节传输耗时（微秒，默认 8N1 = 10 bit）。
    public static func expectedUARTByteIntervalUS(pclkHz: UInt32, brr: UInt32, over8: Bool = false,
                                                  frameBits: Int = 10) -> Double? {
        guard frameBits > 0, let baud = expectedUARTBaud(pclkHz: pclkHz, brr: brr, over8: over8), baud > 0 else { return nil }
        return Double(frameBits) * 1_000_000.0 / baud
    }

    /// 汇总各端点的目标频率、实际生效频率与改频限制。
    public func endpoints(live: ClockTreeSnapshot? = nil) -> [ClockEndpointStatus] {
        if let live, !live.endpoints.isEmpty { return live.endpoints }
        return [
            ClockEndpointStatus(id: "usart1", label: "USART1 (APB2)", targetHz: apb2, effectiveHz: nil,
                                reclockMode: .dynamic, limitation: nil),
            ClockEndpointStatus(id: "usart2", label: "USART2 (APB1)", targetHz: apb1, effectiveHz: nil,
                                reclockMode: .dynamic, limitation: nil),
            ClockEndpointStatus(id: "tim_apb1", label: "TIM2–7 (APB1 定时器)", targetHz: timAPB1, effectiveHz: nil,
                                reclockMode: .dynamic, limitation: nil),
            ClockEndpointStatus(id: "tim_apb2", label: "TIM1 / TIM8 (APB2 定时器)", targetHz: timAPB2, effectiveHz: nil,
                                reclockMode: .dynamic, limitation: nil),
            ClockEndpointStatus(id: "systick", label: "SysTick (HCLK)", targetHz: systick, effectiveHz: nil,
                                reclockMode: .staticOnly,
                                limitation: "Renode NVIC SysTick 频率在平台加载时固定，运行中切频不会自动改写")
        ]
    }
}

/// 从 `XYDRCC.Snapshot()` 解析的运行时时钟树与动态改频证据快照。
public struct ClockTreeSnapshot: Equatable, Sendable {
    public let cr: UInt32
    public let pllcfgr: UInt32
    public let cfgr: UInt32
    public let hseHz: UInt32
    public let hseAvailable: Bool
    public let dynamicEnabled: Bool
    public let switchCount: Int
    public let hseReadyEvents: Int
    public let pllReadyEvents: Int
    public let reclockEvents: Int
    public let spuriousTimerUpdates: Int
    public let endpoints: [ClockEndpointStatus]
    public let tree: ClockTree

    public static func parse(_ raw: String) throws -> ClockTreeSnapshot {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("RCC_") ? String(trimmed.dropFirst(4)) : trimmed
        let sections = body.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count >= 1 else { throw LabFailure("RCC 时钟树快照格式无效。") }
        let header = sections[0].split(separator: " ")
        guard header.count == 11,
              let cr = UInt32(header[0], radix: 16),
              let pllcfgr = UInt32(header[1], radix: 16),
              let cfgr = UInt32(header[2], radix: 16),
              let hseHz = UInt32(header[3]),
              let hseAvail = Int(header[4]),
              let dyn = Int(header[5]),
              let switches = Int(header[6]),
              let hseRdy = Int(header[7]),
              let pllRdy = Int(header[8]),
              let reclocks = Int(header[9]),
              let spurious = Int(header[10]) else {
            throw LabFailure("RCC 时钟树快照头部字段解析失败。")
        }
        let tree = ClockTree(cr: cr, pllcfgr: pllcfgr, cfgr: cfgr, hseHz: hseHz)
        var parsedEndpoints: [ClockEndpointStatus] = []
        if sections.count >= 2, !sections[1].isEmpty, sections[1] != "-" {
            for entry in sections[1].split(separator: ";") {
                let fields = entry.split(separator: ",", omittingEmptySubsequences: false)
                guard fields.count >= 5 else { continue }
                let id = String(fields[0])
                let mode = ClockEndpointReclockMode(rawValue: String(fields[1])) ?? .unavailable
                let target = UInt32(fields[2])
                let effective = UInt32(fields[3])
                let note = String(fields[4])
                let label: String
                switch id {
                case "usart1": label = "USART1 (APB2)"
                case "usart2": label = "USART2 (APB1)"
                case "tim_apb1": label = "TIM2–7 (APB1 定时器)"
                case "tim_apb2": label = "TIM1 / TIM8 (APB2 定时器)"
                case "systick": label = "SysTick (HCLK)"
                default: label = id.uppercased()
                }
                parsedEndpoints.append(ClockEndpointStatus(
                    id: id,
                    label: label,
                    targetHz: target,
                    effectiveHz: effective,
                    reclockMode: mode,
                    limitation: note == "-" || note.isEmpty ? nil : note
                ))
            }
        }
        return ClockTreeSnapshot(
            cr: cr, pllcfgr: pllcfgr, cfgr: cfgr, hseHz: hseHz,
            hseAvailable: hseAvail != 0,
            dynamicEnabled: dyn != 0,
            switchCount: switches,
            hseReadyEvents: hseRdy,
            pllReadyEvents: pllRdy,
            reclockEvents: reclocks,
            spuriousTimerUpdates: spurious,
            endpoints: parsedEndpoints,
            tree: tree
        )
    }
}

public extension LabSession {
    /// 读取 `XYDRCC.Snapshot()` 实时时钟树与外设动态改频快照。
    func clockTreeSnapshot() throws -> ClockTreeSnapshot {
        let raw = try tagged("sysbus.rcc Snapshot", "RCC_")
        return try ClockTreeSnapshot.parse(raw)
    }

    /// 注入外部高速晶振 HSE 就绪或失效故障（模拟外部时钟起振失败以测试超时回退路径）。
    func setHSEAvailable(_ available: Bool) throws {
        try command("sysbus.rcc SetHseAvailable \(available ? "true" : "false")")
    }

    /// 开关运行时外设动态改频（USART1/2 与 TIM1–TIM14）。
    func setDynamicClock(_ enabled: Bool) throws {
        try command("sysbus.rcc SetDynamicClock \(enabled ? "true" : "false")")
    }

    /// 将 RCC 恢复至上电复位默认态（HSI 16 MHz、PLL 关闭、分频清零）。
    func resetRCC() throws {
        try command("sysbus.rcc Reset")
    }
}
