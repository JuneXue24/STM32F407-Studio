import Foundation

public enum TimerCategory: String, Equatable, Sendable {
    case basic = "基本定时器"
    case general16 = "16位通用定时器"
    case general32 = "32位通用定时器"
    case advanced = "高级控制定时器"
}

public enum TimerBus: String, Equatable, Sendable {
    case apb1 = "APB1"
    case apb2 = "APB2"
}

/// STM32F407 逐实例定时器能力表项（依据 RM0090 Table 1 与各章节特性表）。
public struct TimerInstanceCapability: Identifiable, Equatable, Sendable {
    public let id: Int
    public let baseAddress: UInt32
    public let category: TimerCategory
    public let bus: TimerBus
    public let counterBits: Int
    public let supportsDownCount: Bool
    public let supportsCenterAligned: Bool
    public let supportsRepetitionCounter: Bool
    public let channelCount: Int
    public let updateIRQ: Int

    public var name: String { "TIM\(id)" }
    public var maxCounterMask: UInt32 { counterBits == 32 ? 0xFFFF_FFFF : 0x0000_FFFF }
    public var isBasic: Bool { category == .basic }
    public var isAdvanced: Bool { category == .advanced }
}

/// 中心对齐单向边界与完整周期预测结果。
public struct CenterAlignedBoundaryPrediction: Equatable, Sendable {
    public let arr: UInt32
    public let topBoundary: UInt32
    public let bottomBoundary: UInt32
    public let halfPeriodTicks: UInt64
    public let fullCycleTicks: UInt64
    public let halfPeriodUS: Double
    public let updateEventPeriodUS: Double
    public let fullCycleUS: Double
}

/// 定时器时基理论计算模型（依赖 v0.23.0 实际计数时钟 `fTIM`）。
public enum TimerTimebaseModel {
    /// 边沿计数模式（向上或向下）：`T_uev = (PSC + 1) * (ARR + 1) * (RCR + 1) / fTIM`（单位 µs）。
    public static func edgeUpdatePeriodUS(
        timerClockHz: UInt32,
        psc: UInt32,
        arr: UInt32,
        rcr: UInt32 = 0,
        counterBits: Int = 16
    ) -> Double? {
        let mask: UInt32 = counterBits == 32 ? 0xFFFF_FFFF : 0x0000_FFFF
        let effectiveArr = arr & mask
        guard timerClockHz > 0, effectiveArr > 0 else { return nil }
        let pscFactor = Double((psc & 0xFFFF) + 1)
        let arrFactor = Double(UInt64(effectiveArr) + 1)
        let rcrFactor = Double((rcr & 0xFF) + 1)
        return pscFactor * arrFactor * rcrFactor / Double(timerClockHz) * 1_000_000.0
    }

    /// 中心对齐模式（CMS = 1/2/3）：向上 `0 → ARR` 经 `ARR` 步，向下 `ARR → 0` 经 `ARR` 步。
    /// 每次到达上边界 `ARR` 或下边界 `0` 时，重复计数器递减，每 `(RCR + 1)` 个半周期产生一次更新事件 UEV。
    public static func centerAlignedPrediction(
        timerClockHz: UInt32,
        psc: UInt32,
        arr: UInt32,
        rcr: UInt32 = 0,
        counterBits: Int = 16
    ) -> CenterAlignedBoundaryPrediction? {
        let mask: UInt32 = counterBits == 32 ? 0xFFFF_FFFF : 0x0000_FFFF
        let effectiveArr = arr & mask
        guard timerClockHz > 0, effectiveArr > 0 else { return nil }
        let tickUS = Double((psc & 0xFFFF) + 1) / Double(timerClockHz) * 1_000_000.0
        let halfTicks = UInt64(effectiveArr)
        let fullTicks = halfTicks * 2
        let halfUS = Double(halfTicks) * tickUS
        let fullUS = Double(fullTicks) * tickUS
        let uevUS = halfUS * Double((rcr & 0xFF) + 1)
        return CenterAlignedBoundaryPrediction(
            arr: effectiveArr,
            topBoundary: effectiveArr,
            bottomBoundary: 0,
            halfPeriodTicks: halfTicks,
            fullCycleTicks: fullTicks,
            halfPeriodUS: halfUS,
            updateEventPeriodUS: uevUS,
            fullCycleUS: fullUS
        )
    }
}

/// 从 `XYDTimer.Snapshot()` 解析的运行时定时器时基快照。
public struct TimerBaseSnapshot: Equatable, Sendable {
    public let instance: Int
    public let counterBits: Int
    public let clockHz: UInt32
    public let enabled: Bool
    public let arpe: Bool
    public let urs: Bool
    public let udis: Bool
    public let opm: Bool
    public let cms: Int
    public let dirDown: Bool
    public let effectiveDirectionDown: Bool
    public let cnt: UInt32
    public let psc: UInt32
    public let pscShadow: UInt32
    public let arr: UInt32
    public let arrShadow: UInt32
    public let rcr: UInt32
    public let rcrShadow: UInt32
    public let sr: UInt32
    public let dier: UInt32
    public let updateEvents: Int
    public let irqRaised: Int
    public let centerTopHits: Int
    public let centerBottomHits: Int
    public let ugEvents: Int

    public var uif: Bool { (sr & 1) != 0 }
    public var uie: Bool { (dier & 1) != 0 }
    public var isCenterAligned: Bool { cms != 0 }

    /// 解析 `TIM_<inst> <bits> <clk> <en> <arpe> <urs> <udis> <opm> <cms> <dir> <effDir> <cntHex> <pscHex> <pscShHex> <arrHex> <arrShHex> <rcrHex> <rcrShHex> <srHex> <dierHex> <uev> <irq> <top> <bot> <ug>`
    public static func parse(_ raw: String) throws -> TimerBaseSnapshot {
        let cleaned = raw.hasPrefix("TIM_") ? String(raw.dropFirst(4)) : raw
        let parts = cleaned.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 25,
              let inst = Int(parts[0]), (1...14).contains(inst),
              let bits = Int(parts[1]), bits == 16 || bits == 32,
              let clk = UInt32(parts[2]),
              let en = Int(parts[3]), let arpe = Int(parts[4]), let urs = Int(parts[5]),
              let udis = Int(parts[6]), let opm = Int(parts[7]),
              let cms = Int(parts[8]), (0...3).contains(cms),
              let dir = Int(parts[9]), let effDir = Int(parts[10]),
              let cnt = UInt32(parts[11], radix: 16),
              let psc = UInt32(parts[12], radix: 16),
              let pscSh = UInt32(parts[13], radix: 16),
              let arr = UInt32(parts[14], radix: 16),
              let arrSh = UInt32(parts[15], radix: 16),
              let rcr = UInt32(parts[16], radix: 16),
              let rcrSh = UInt32(parts[17], radix: 16),
              let sr = UInt32(parts[18], radix: 16),
              let dier = UInt32(parts[19], radix: 16),
              let uev = Int(parts[20]), let irq = Int(parts[21]),
              let top = Int(parts[22]), let bot = Int(parts[23]), let ug = Int(parts[24]) else {
            throw LabFailure("定时器时基快照格式无效")
        }
        return TimerBaseSnapshot(
            instance: inst,
            counterBits: bits,
            clockHz: clk,
            enabled: en != 0,
            arpe: arpe != 0,
            urs: urs != 0,
            udis: udis != 0,
            opm: opm != 0,
            cms: cms,
            dirDown: dir != 0,
            effectiveDirectionDown: effDir != 0,
            cnt: cnt,
            psc: psc,
            pscShadow: pscSh,
            arr: arr,
            arrShadow: arrSh,
            rcr: rcr,
            rcrShadow: rcrSh,
            sr: sr,
            dier: dier,
            updateEvents: uev,
            irqRaised: irq,
            centerTopHits: top,
            centerBottomHits: bot,
            ugEvents: ug
        )
    }
}

public enum TimerRegisters {
    public static let bases: [UInt32] = [0x40010000, 0x40000000, 0x40000400, 0x40000800,
                                        0x40000C00, 0x40001000, 0x40001400, 0x40010400]

    /// STM32F407VET6 全部 14 个定时器逐实例能力表（TIM1–TIM14）。
    public static let capabilities: [TimerInstanceCapability] = [
        TimerInstanceCapability(id: 1,  baseAddress: 0x4001_0000, category: .advanced,  bus: .apb2, counterBits: 16, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: true,  channelCount: 4, updateIRQ: 25),
        TimerInstanceCapability(id: 2,  baseAddress: 0x4000_0000, category: .general32, bus: .apb1, counterBits: 32, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: false, channelCount: 4, updateIRQ: 28),
        TimerInstanceCapability(id: 3,  baseAddress: 0x4000_0400, category: .general16, bus: .apb1, counterBits: 16, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: false, channelCount: 4, updateIRQ: 29),
        TimerInstanceCapability(id: 4,  baseAddress: 0x4000_0800, category: .general16, bus: .apb1, counterBits: 16, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: false, channelCount: 4, updateIRQ: 30),
        TimerInstanceCapability(id: 5,  baseAddress: 0x4000_0C00, category: .general32, bus: .apb1, counterBits: 32, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: false, channelCount: 4, updateIRQ: 50),
        TimerInstanceCapability(id: 6,  baseAddress: 0x4000_1000, category: .basic,     bus: .apb1, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 0, updateIRQ: 54),
        TimerInstanceCapability(id: 7,  baseAddress: 0x4000_1400, category: .basic,     bus: .apb1, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 0, updateIRQ: 55),
        TimerInstanceCapability(id: 8,  baseAddress: 0x4001_0400, category: .advanced,  bus: .apb2, counterBits: 16, supportsDownCount: true,  supportsCenterAligned: true,  supportsRepetitionCounter: true,  channelCount: 4, updateIRQ: 44),
        TimerInstanceCapability(id: 9,  baseAddress: 0x4001_4000, category: .general16, bus: .apb2, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 2, updateIRQ: 24),
        TimerInstanceCapability(id: 10, baseAddress: 0x4001_4400, category: .general16, bus: .apb2, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 1, updateIRQ: 25),
        TimerInstanceCapability(id: 11, baseAddress: 0x4001_4800, category: .general16, bus: .apb2, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 1, updateIRQ: 26),
        TimerInstanceCapability(id: 12, baseAddress: 0x4000_1800, category: .general16, bus: .apb1, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 2, updateIRQ: 43),
        TimerInstanceCapability(id: 13, baseAddress: 0x4000_1C00, category: .general16, bus: .apb1, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 1, updateIRQ: 44),
        TimerInstanceCapability(id: 14, baseAddress: 0x4000_2000, category: .general16, bus: .apb1, counterBits: 16, supportsDownCount: false, supportsCenterAligned: false, supportsRepetitionCounter: false, channelCount: 1, updateIRQ: 45)
    ]

    public static func capability(forTimer n: Int) -> TimerInstanceCapability? {
        capabilities.first { $0.id == n }
    }

    // Do not include CCRx in bulk reads. Reading CCRx in capture mode may acknowledge CCxIF.
    static func make() -> [Register] {
        var rows: [Register] = []
        for (index, base) in bases.enumerated() {
            let n = index + 1
            func add(_ offset: UInt32, _ name: String, _ note: String) {
                rows.append(Register(name: "TIM\(n)_\(name)", address: base + offset, description: note))
            }
            add(0, "CR1", "控制、计数方向与预装载")
            add(4, "CR2", "主模式控制")
            add(12, "DIER", "中断与 DMA 请求使能")
            add(16, "SR", "更新与捕获比较状态")
            add(36, "CNT", "当前计数值")
            add(40, "PSC", "预分频器，分频系数为 PSC + 1")
            add(44, "ARR", "自动重装值")
            if n != 6 && n != 7 {
                add(8, "SMCR", "从模式与外部时钟")
                add(24, "CCMR1", "通道 1 / 2 捕获比较模式")
                add(28, "CCMR2", "通道 3 / 4 捕获比较模式")
                add(32, "CCER", "通道使能及输出极性")
            }
            if n == 1 || n == 8 {
                add(48, "RCR", "重复计数器")
                add(68, "BDTR", "刹车、死区和主输出使能 MOE")
            }
        }
        return rows
    }

    public static func fields(_ register: Register, value: UInt32) -> [String] {
        let name = register.name
        let descriptions: [(String, Int, UInt32)]
        if name.hasPrefix("TIM") && name.hasSuffix("_CR1") {
            descriptions = [("CKD 时钟分频",8,3), ("ARPE 预装载",7,1), ("CMS 对齐模式",5,3),
                            ("DIR 向下计数",4,1), ("OPM 单脉冲",3,1), ("URS 更新源",2,1),
                            ("UDIS 禁止更新",1,1), ("CEN 计数使能",0,1)]
        } else if name.hasSuffix("_BDTR") {
            descriptions = [("MOE 主输出使能",15,1), ("AOE 自动输出使能",14,1), ("BKP 刹车极性",13,1),
                            ("BKE 刹车使能",12,1), ("OSSR 运行关闭状态",11,1), ("OSSI 空闲关闭状态",10,1),
                            ("LOCK 锁定",8,3), ("DTG 死区编码",0,0xFF)]
        }
        else if name.hasSuffix("_DIER") { descriptions = [("UIE 更新中断",0,1), ("UDE 更新 DMA",8,1)] }
        else if name.hasPrefix("TIM") && name.hasSuffix("_SR") { descriptions = [("UIF 更新标志",0,1)] }
        else if name == "ADC1_CR1" { descriptions = [("RES 分辨率编码",24,3), ("SCAN 扫描",8,1), ("EOCIE 转换完成中断",5,1)] }
        else if name == "ADC1_CR2" {
            descriptions = [("ADON 使能",0,1), ("CONT 连续转换",1,1), ("DMA 请求",8,1),
                            ("DDS 持续请求",9,1), ("EOCS 每次转换置位",10,1)]
        }
        else if name == "ADC1_SQR1" { return ["常规序列长度  \(((value >> 20) & 15) + 1)"] }
        else if name == "ADC1_SR" { descriptions = [("EOC 转换完成",1,1), ("OVR 溢出",5,1)] }
        else { return [] }
        return descriptions.map { label, start, mask in
            let range: String
            if mask == 0xFF { range = "\(start+7):\(start)" }
            else if mask == 3 { range = "\(start+1):\(start)" }
            else { range = "\(start)" }
            return "\(label) [\(range)]  \((value >> start) & mask)"
        }
    }

    public static func summary(_ name: String, values: [UInt32: UInt32], clock: LessonClock) -> String? {
        guard name.hasPrefix("TIM"), let n = Int(name.dropFirst(3).prefix(1)), (1...8).contains(n) else { return nil }
        let base = bases[n-1]
        guard let cr = values[base], let psc = values[base+40], let arr = values[base+44], arr != 0 else { return nil }
        if let smcr = values[base+8], smcr & 0x4007 != 0 { return "使用外部或从模式时钟，未推算周期。" }
        let advanced = n == 1 || n == 8
        let hz = Double(advanced ? clock.highMHz : clock.lowMHz) * 1e6 / (Double(psc)+1)
        let center = (cr & 0x60) != 0
        let ticks = center ? 2 * Double(arr) : Double(arr) + 1
        let update = ticks / hz * (Double(values[base+48] ?? 0) + 1) / (center ? 2 : 1)
        let text = String(format: "预设时钟推算 · 计数 %.5g Hz · 更新间隔 %.5g µs", hz, update * 1e6)
        return n == 6 || n == 7 ? text : text + String(format: " · PWM 基频 %.5g Hz", hz / ticks)
    }

    public static func summary(_ name: String, values: [UInt32: UInt32], clockTree: ClockTree) -> String? {
        guard name.hasPrefix("TIM"), let n = Int(name.dropFirst(3).prefix(1)), (1...8).contains(n) else { return nil }
        let cap = capability(forTimer: n)
        let base = bases[n-1]
        guard let cr = values[base], let psc = values[base+40], let arr = values[base+44], arr != 0,
              let inputHz = clockTree.timerClockHz(forTimer: n) else { return nil }
        if let smcr = values[base+8], smcr & 0x4007 != 0 { return "使用外部或从模式时钟，未推算周期。" }
        let center = (cap?.supportsCenterAligned ?? true) && ((cr & 0x60) != 0)
        let rcr = (cap?.supportsRepetitionCounter ?? false) ? (values[base+48] ?? 0) : 0
        let bits = cap?.counterBits ?? 16
        let updateUS: Double
        if center {
            guard let pred = TimerTimebaseModel.centerAlignedPrediction(timerClockHz: inputHz, psc: psc, arr: arr, rcr: rcr, counterBits: bits) else { return nil }
            updateUS = pred.updateEventPeriodUS
        } else {
            guard let edge = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: inputHz, psc: psc, arr: arr, rcr: rcr, counterBits: bits) else { return nil }
            updateUS = edge
        }
        let hz = Double(inputHz) / Double((psc & 0xFFFF) + 1)
        let ticks = center ? 2.0 * Double(arr & (cap?.maxCounterMask ?? 0xFFFF)) : Double(UInt64(arr & (cap?.maxCounterMask ?? 0xFFFF)) + 1)
        let prefix = cap.map { "\($0.category.rawValue) · \($0.counterBits)位" } ?? "RCC 时钟树推算"
        let text = String(format: "%@ · 计数 %.5g Hz · 更新间隔 %.5g µs", prefix, hz, updateUS)
        return n == 6 || n == 7 ? text : text + String(format: " · PWM 基频 %.5g Hz", hz / ticks)
    }
}

/// PWM 占空比、舵机脉宽与 RGB 通道理论模型。
public enum TimerPWMModel {
    /// 计算边沿计数 PWM1/PWM2 理论占空比（0.0–1.0），精确覆盖 0%、50%、100% 满占空比与极性反转。
    public static func dutyCycle(
        ccr: UInt32,
        arr: UInt32,
        pwmMode2: Bool = false,
        invertedPolarity: Bool = false
    ) -> Double {
        guard arr > 0 else { return 0 }
        let period = Double(UInt64(arr) + 1)
        let raw = min(1.0, max(0.0, Double(ccr) / period))
        let flip = pwmMode2 != invertedPolarity
        return flip ? (1.0 - raw) : raw
    }

    /// 计算 PWM 高电平脉宽（µs）。
    public static func pulseWidthUS(
        timerClockHz: UInt32,
        psc: UInt32,
        arr: UInt32,
        ccr: UInt32,
        pwmMode2: Bool = false,
        invertedPolarity: Bool = false
    ) -> Double? {
        guard let periodUS = TimerTimebaseModel.edgeUpdatePeriodUS(timerClockHz: timerClockHz, psc: psc, arr: arr) else {
            return nil
        }
        return periodUS * dutyCycle(ccr: ccr, arr: arr, pwmMode2: pwmMode2, invertedPolarity: invertedPolarity)
    }

    /// 舵机脉宽（0.5 ms – 2.5 ms）换算角度（0° – 180°）。
    public static func servoAngleDegrees(pulseWidthUS: Double) -> Double {
        let clamped = min(2500.0, max(500.0, pulseWidthUS))
        return (clamped - 500.0) / 2000.0 * 180.0
    }
}

/// 输入捕获与外部注入的误差预算模型（以输入边沿为基准，显式计入计数分辨率与注入量化）。
public struct TimerCaptureErrorBudget: Equatable, Sendable {
    public let tickResolutionUS: Double
    public let injectionQuantizationUS: Double
    public var totalBudgetUS: Double { tickResolutionUS + injectionQuantizationUS }

    public init(timerClockHz: UInt32, psc: UInt32, injectionQuantizationUS: Double = 1.0) {
        if timerClockHz > 0 {
            self.tickResolutionUS = Double((psc & 0xFFFF) + 1) / Double(timerClockHz) * 1_000_000.0
        } else {
            self.tickResolutionUS = 0
        }
        self.injectionQuantizationUS = max(0, injectionQuantizationUS)
    }

    /// 计算跨 ARR 回绕后的精确计数差值（支持 16/32 位）。
    public static func elapsedTicks(
        start: UInt32,
        end: UInt32,
        arr: UInt32,
        wrapCount: Int,
        counterBits: Int = 32
    ) -> UInt64 {
        let mask: UInt32 = counterBits == 32 ? 0xFFFF_FFFF : 0x0000_FFFF
        let s = UInt64(start & mask)
        let e = UInt64(end & mask)
        let period = UInt64(arr & mask) + 1
        if wrapCount <= 0 {
            return e >= s ? (e - s) : (period - s + e)
        }
        return UInt64(wrapCount) * period + e - s
    }

    /// 校验实测脉宽相对理论输入边沿是否在误差预算内。
    public func withinBudget(measuredUS: Double, expectedUS: Double) -> Bool {
        abs(measuredUS - expectedUS) <= totalBudgetUS + 1e-6
    }

    /// 超声波回波脉宽（µs）与声速（m/s，默认 340）换算距离（cm）。
    public static func ultrasonicDistanceCM(echoPulseUS: Double, speedMPerS: Double = 340.0) -> Double {
        echoPulseUS * speedMPerS / 20_000.0
    }
}

/// 编码器 A/B 正交相位解码校验（合法格雷码步进与非法双跳拒绝）。
public enum TimerEncoderDecoder {
    public static func step(from prevA: Bool, _ prevB: Bool, to nextA: Bool, _ nextB: Bool) -> Int {
        let prev = (prevA ? 2 : 0) | (prevB ? 1 : 0)
        let next = (nextA ? 2 : 0) | (nextB ? 1 : 0)
        switch (prev << 2) | next {
        case (0 << 2) | 2, (2 << 2) | 3, (3 << 2) | 1, (1 << 2) | 0:
            return +1
        case (0 << 2) | 1, (1 << 2) | 3, (3 << 2) | 2, (2 << 2) | 0:
            return -1
        default:
            return 0
        }
    }
}

/// 定时器单通道快照项（来自 `XYDTimer.ChannelSnapshot()`）。
public struct TimerChannelState: Identifiable, Equatable, Sendable {
    public let id: Int
    public let ccxs: Int
    public let ocm: Int
    public let enabled: Bool
    public let outputLevel: Bool
    public let ccr: UInt32
    public let ccrShadow: UInt32
    public let captures: Int
    public let overcaptures: Int
    public let filterRejects: Int
    public let compareMatches: Int

    public var isInputCapture: Bool { ccxs == 1 || ccxs == 2 }
    public var isPWM: Bool { ccxs == 0 && (ocm == 6 || ocm == 7) }
}

/// 定时器四通道与编码器运行时快照（解析 `TIMCH_...`）。
public struct TimerChannelSnapshot: Equatable, Sendable {
    public let instance: Int
    public let encoderSms: Int
    public let encoderDirDown: Bool
    public let encoderSteps: Int
    public let encoderWraps: Int
    public let encoderIllegalTransitions: Int
    public let channels: [TimerChannelState]

    public var isEncoderMode: Bool { (1...3).contains(encoderSms) }

    public static func parse(_ raw: String) throws -> TimerChannelSnapshot {
        let cleaned = raw.hasPrefix("TIMCH_") ? String(raw.dropFirst(6)) : raw
        let sections = cleaned.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 2 else { throw LabFailure("定时器通道快照格式无效") }
        let head = sections[0].split(separator: " ", omittingEmptySubsequences: true)
        guard head.count == 6,
              let inst = Int(head[0]), (1...14).contains(inst),
              let sms = Int(head[1]), (0...7).contains(sms),
              let dir = Int(head[2]),
              let steps = Int(head[3]),
              let wraps = Int(head[4]),
              let illegal = Int(head[5]) else {
            throw LabFailure("定时器通道快照头部无效")
        }
        let chItems = sections[1].split(separator: ";", omittingEmptySubsequences: true)
        guard chItems.count == 4 else { throw LabFailure("定时器通道快照通道数无效") }
        var parsed: [TimerChannelState] = []
        for item in chItems {
            let f = item.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 11,
                  let ch = Int(f[0]), (1...4).contains(ch),
                  let ccxs = Int(f[1]), let ocm = Int(f[2]),
                  let en = Int(f[3]), let lvl = Int(f[4]),
                  let ccr = UInt32(f[5], radix: 16),
                  let ccrSh = UInt32(f[6], radix: 16),
                  let cap = Int(f[7]), let ovf = Int(f[8]),
                  let rej = Int(f[9]), let cmp = Int(f[10]) else {
                throw LabFailure("定时器通道快照通道项无效")
            }
            parsed.append(TimerChannelState(
                id: ch, ccxs: ccxs, ocm: ocm,
                enabled: en != 0, outputLevel: lvl != 0,
                ccr: ccr, ccrShadow: ccrSh,
                captures: cap, overcaptures: ovf,
                filterRejects: rej, compareMatches: cmp
            ))
        }
        return TimerChannelSnapshot(
            instance: inst,
            encoderSms: sms,
            encoderDirDown: dir != 0,
            encoderSteps: steps,
            encoderWraps: wraps,
            encoderIllegalTransitions: illegal,
            channels: parsed
        )
    }
}

extension LabSession {
    public func timerSnapshot(_ instance: Int) throws -> TimerBaseSnapshot {
        let raw = try tagged("sysbus.timer\(instance) Snapshot", "TIM_")
        return try TimerBaseSnapshot.parse(raw)
    }

    public func timerChannelSnapshot(_ instance: Int) throws -> TimerChannelSnapshot {
        let raw = try tagged("sysbus.timer\(instance) ChannelSnapshot", "TIMCH_")
        return try TimerChannelSnapshot.parse(raw)
    }

    public func resetTimer(_ instance: Int) throws {
        try command("sysbus.timer\(instance) Reset")
    }

    public func injectTimerEdge(_ instance: Int, channel: Int, high: Bool) throws {
        try command("sysbus.timer\(instance) InjectCaptureEdge \(channel) \(high ? "true" : "false")")
    }

    public func injectTimerPulseUS(_ instance: Int, channel: Int, widthUS: Int) throws {
        try command("sysbus.timer\(instance) InjectCapturePulseUS \(channel) \(widthUS)")
    }

    public func injectTimerEncoder(_ instance: Int, a: Bool, b: Bool) throws {
        try command("sysbus.timer\(instance) InjectEncoderState \(a ? "true" : "false") \(b ? "true" : "false")")
    }

    public func timerBreakDeadTimeSnapshot(_ instance: Int) throws -> TimerBreakDeadTimeSnapshot {
        let raw = try tagged("sysbus.timer\(instance) BreakDeadTimeSnapshot", "TIMBDTR_")
        return try TimerBreakDeadTimeSnapshot.parse(raw)
    }

    public func injectTimerBreak(_ instance: Int, active: Bool) throws {
        try command("sysbus.timer\(instance) InjectBreak \(active ? "true" : "false")")
    }
}

/// RM0090 17.4.18 高级定时器（TIM1 / TIM8）死区编码解码模型（仅数字波形仿真范围）。
public enum TimerDeadTimeModel {
    public static let digitalSimulationScopeNote = "仅数字波形仿真范围：严格建模死区计数、极性与刹车边沿取消，不含功率器件开关瞬态与模拟压降。"

    /// 返回 DTG[7:0] 所属分段（0..3）：
    /// 0: 0x00..0x7F (×1), 1: 0x80..0xBF ((64+x)×2), 2: 0xC0..0xDF ((32+x)×8), 3: 0xE0..0xFF ((32+x)×16)
    public static func segmentIndex(dtg: UInt8) -> Int {
        if (dtg & 0x80) == 0 { return 0 }
        if (dtg & 0xC0) == 0x80 { return 1 }
        if (dtg & 0xE0) == 0xC0 { return 2 }
        return 3
    }

    /// 返回死区对应的 t_DTS 周期数。
    public static func dtsTicks(dtg: UInt8) -> UInt64 {
        let v = UInt64(dtg)
        if (dtg & 0x80) == 0 { return v & 0x7F }
        if (dtg & 0xC0) == 0x80 { return (64 + (v & 0x3F)) * 2 }
        if (dtg & 0xE0) == 0xC0 { return (32 + (v & 0x1F)) * 8 }
        return (32 + (v & 0x1F)) * 16
    }

    /// 结合 CR1.CKD[1:0]（0→×1, 1→×2, 2→×4）返回死区对应的内核时钟周期数。
    public static func coreTicks(dtg: UInt8, ckd: Int = 0) -> UInt64 {
        let factor: UInt64 = ckd == 1 ? 2 : (ckd == 2 ? 4 : 1)
        return dtsTicks(dtg: dtg) * factor
    }

    /// 返回死区时长（ns）。
    public static func deadTimeNS(timerClockHz: UInt32, dtg: UInt8, ckd: Int = 0) -> Double {
        guard timerClockHz > 0 else { return 0 }
        return Double(coreTicks(dtg: dtg, ckd: ckd)) / Double(timerClockHz) * 1_000_000_000.0
    }
}

/// 互补波形数字分析结果（按有效极性判断是否发生直通重叠并测量死区间隔）。
public struct TimerComplementaryWaveReport: Equatable, Sendable {
    public let overlapCount: Int
    public let transitionCount: Int
    public let minDeadTimeNS: Int64?
    public let maxDeadTimeNS: Int64?
    public let lastDeadTimeNS: Int64?
}

/// 按有效极性对主输出与互补输出两路数字事件流进行重叠检测与死区测量。
public enum TimerComplementaryAnalyzer {
    public static func analyze(
        mainSeries: TraceSeries,
        compSeries: TraceSeries,
        mainActiveLow: Bool = false,
        compActiveLow: Bool = false
    ) -> TimerComplementaryWaveReport {
        func isActive(_ raw: Int32, activeLow: Bool) -> Bool {
            guard raw != Int32.min else { return false }
            return activeLow ? (raw == 0) : (raw != 0)
        }
        let times = Array(Set(mainSeries.events.map(\.time) + compSeries.events.map(\.time))).sorted()
        var mainAct = isActive(mainSeries.initial, activeLow: mainActiveLow)
        var compAct = isActive(compSeries.initial, activeLow: compActiveLow)
        var overlaps = (mainAct && compAct) ? 1 : 0
        var transitions = 0
        var deadStart: Int64? = (!mainAct && !compAct) ? mainSeries.start : nil
        var lastActiveSide: Int = mainAct ? 1 : (compAct ? 2 : 0)
        var minDT: Int64?
        var maxDT: Int64?
        var lastDT: Int64?

        var mi = 0
        var ci = 0
        for t in times {
            while mi < mainSeries.events.count && mainSeries.events[mi].time == t {
                mainAct = isActive(mainSeries.events[mi].value, activeLow: mainActiveLow)
                mi += 1
            }
            while ci < compSeries.events.count && compSeries.events[ci].time == t {
                compAct = isActive(compSeries.events[ci].value, activeLow: compActiveLow)
                ci += 1
            }
            if mainAct && compAct {
                overlaps += 1
                deadStart = nil
                continue
            }
            if !mainAct && !compAct {
                if deadStart == nil { deadStart = t }
                continue
            }
            let currentSide = mainAct ? 1 : 2
            if lastActiveSide != 0 && currentSide != lastActiveSide {
                let dt = deadStart.map { max(0, t - $0) } ?? 0
                transitions += 1
                lastDT = dt
                minDT = minDT.map { min($0, dt) } ?? dt
                maxDT = maxDT.map { max($0, dt) } ?? dt
            }
            lastActiveSide = currentSide
            deadStart = nil
        }
        return TimerComplementaryWaveReport(
            overlapCount: overlaps,
            transitionCount: transitions,
            minDeadTimeNS: minDT,
            maxDeadTimeNS: maxDT,
            lastDeadTimeNS: lastDT
        )
    }
}

public struct TimerComplementaryChannelState: Identifiable, Equatable, Sendable {
    public let id: Int
    public let ccxe: Bool
    public let ccxp: Bool
    public let ccxne: Bool
    public let ccxnp: Bool
    public let mainLevel: Bool
    public let compLevel: Bool
    public let mainActive: Bool
    public let compActive: Bool
}

public struct TimerBreakDeadTimeSnapshot: Equatable, Sendable {
    public let instance: Int
    public let bdtr: UInt32
    public let moe: Bool
    public let aoe: Bool
    public let bke: Bool
    public let bkp: Bool
    public let breakActive: Bool
    public let bif: Bool
    public let dtg: UInt8
    public let ckd: Int
    public let deadTimeNS: Int64
    public let breakEvents: Int
    public let cancelledEdges: Int
    public let overlapCount: Int
    public let lastMeasuredDeadTimeNS: Int64?
    public let pendingCount: Int
    public let channels: [TimerComplementaryChannelState]

    public static func parse(_ raw: String) throws -> TimerBreakDeadTimeSnapshot {
        let cleaned = raw.hasPrefix("TIMBDTR_") ? String(raw.dropFirst(8)) : raw
        let sections = cleaned.split(separator: "|", omittingEmptySubsequences: false)
        guard sections.count == 2 else { throw LabFailure("定时器互补死区快照格式无效") }
        let head = sections[0].split(separator: " ", omittingEmptySubsequences: true)
        guard head.count == 16,
              let inst = Int(head[0]), (1...14).contains(inst),
              let bdtr = UInt32(head[1], radix: 16),
              let moe = Int(head[2]), let aoe = Int(head[3]),
              let bke = Int(head[4]), let bkp = Int(head[5]),
              let brk = Int(head[6]), let bif = Int(head[7]),
              let dtgVal = Int(head[8]), (0...255).contains(dtgVal),
              let ckd = Int(head[9]), (0...3).contains(ckd),
              let dtNs = Int64(head[10]),
              let brkEv = Int(head[11]), let cancelled = Int(head[12]),
              let overlaps = Int(head[13]), let lastMeas = Int64(head[14]),
              let pending = Int(head[15]) else {
            throw LabFailure("定时器互补死区快照头部无效")
        }
        let chItems = sections[1].split(separator: ";", omittingEmptySubsequences: true)
        guard chItems.count == 3 else { throw LabFailure("定时器互补死区快照通道数无效") }
        var parsed: [TimerComplementaryChannelState] = []
        for item in chItems {
            let f = item.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 9,
                  let ch = Int(f[0]), (1...3).contains(ch),
                  let e = Int(f[1]), let p = Int(f[2]),
                  let ne = Int(f[3]), let np = Int(f[4]),
                  let ml = Int(f[5]), let cl = Int(f[6]),
                  let ma = Int(f[7]), let ca = Int(f[8]) else {
                throw LabFailure("定时器互补死区快照通道项无效")
            }
            parsed.append(TimerComplementaryChannelState(
                id: ch, ccxe: e != 0, ccxp: p != 0, ccxne: ne != 0, ccxnp: np != 0,
                mainLevel: ml != 0, compLevel: cl != 0, mainActive: ma != 0, compActive: ca != 0
            ))
        }
        return TimerBreakDeadTimeSnapshot(
            instance: inst, bdtr: bdtr, moe: moe != 0, aoe: aoe != 0,
            bke: bke != 0, bkp: bkp != 0, breakActive: brk != 0, bif: bif != 0,
            dtg: UInt8(dtgVal), ckd: ckd, deadTimeNS: dtNs,
            breakEvents: brkEv, cancelledEdges: cancelled, overlapCount: overlaps,
            lastMeasuredDeadTimeNS: lastMeas >= 0 ? lastMeas : nil,
            pendingCount: pending, channels: parsed
        )
    }
}
