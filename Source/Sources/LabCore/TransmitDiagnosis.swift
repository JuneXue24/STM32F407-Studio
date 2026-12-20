import Foundation

/// 同一次暂停内取得的 TX 引脚与时钟。两个候选引脚有一个可用即可。
public struct TransmitRoute: Sendable {
    public let ahb, apb, modeA, afA, modeAlt, afAlt: UInt32

    public init(ahb: UInt32, apb: UInt32, modeA: UInt32, afA: UInt32, modeAlt: UInt32, afAlt: UInt32) {
        self.ahb = ahb
        self.apb = apb
        self.modeA = modeA
        self.afA = afA
        self.modeAlt = modeAlt
        self.afAlt = afAlt
    }
}

/// 每次从快照重算首个未满足的前置条件，避免一个上游问题触发多条推断。
public struct TransmitDiagnosis: Sendable {
    public enum Status: String, Sendable {
        case unconfigured = "未配置"
        case mismatch = "配置不匹配"
        case waiting = "等待请求"
        case completed = "已完成"
        case unsupported = "模型限制"
        case uncertain = "证据不足"
        case moving = "已观察到搬运"
        case stopped = "已停止"
        case failed = "传输出错"
    }

    public let status: Status
    public let rule, detail, evidence, action: String
    public let timeUS: UInt64
    public var warning: Bool { status == .mismatch || status == .failed || status == .unsupported }

    public static func evaluate(_ tx: SerialTransmit, route: TransmitRoute, divider: UInt16,
                                timeUS: UInt64) -> Self {
        func hex(_ value: UInt32) -> String { String(format: "0x%08X", value) }
        func result(_ status: Status, _ rule: String, _ detail: String,
                    _ raw: String, _ action: String) -> Self {
            Self(status: status, rule: rule, detail: detail, evidence: raw, action: action, timeUS: timeUS)
        }
        let first = tx.uart == 1
        let stream = tx.stream.name
        let cr = "SxCR=\(hex(tx.control))"
        let count = "NDTR=\(tx.remaining) · 已搬运 \(tx.moved)/\(tx.total) B"
        // 完成中断可以清标志、关闭 DMAT 和外设时钟。历史完成不能掩盖已重装的 NDTR。
        if tx.phase == .done && !tx.enabled && tx.remaining == 0 {
            return result(.completed, "TC", "最近一次已全部写入 DR。", "\(cr) · \(count)",
                          "在发送历史核对字节，线路发送结束还需查看 USART 的 TC。")
        }
        if tx.unconfigured {
            return result(.unconfigured, "DMA", "\(stream) 暂无发送配置或启动记录。", "\(cr) · \(count)",
                          "确认固件已执行 DMA 初始化。CPU 直接写 DR 请查看串口助手。")
        }
        if tx.phase == .stopped && !tx.enabled {
            return result(.stopped, "EN", "最近一次搬运已停止。", "\(cr) · \(count)", "核对固件停止时机和剩余长度。")
        }

        let dmaBit = first ? 22 : 21
        let apbBit = first ? 4 : 17
        if route.ahb & (1 << dmaBit) == 0 {
            return result(.mismatch, "RCC.DMA", "\(stream) 控制器未开时钟。", "AHB1ENR=\(hex(route.ahb))",
                          "核对 AHB1ENR 第 \(dmaBit) 位。")
        }
        if route.apb & (1 << apbBit) == 0 {
            let bus = first ? "APB2ENR" : "APB1ENR"
            return result(.mismatch, "RCC.USART", "USART\(tx.uart) 未开时钟。", "\(bus)=\(hex(route.apb))",
                          "核对 \(bus) 第 \(apbBit) 位。")
        }
        let altClock: UInt32 = first ? 2 : 8
        let pins = first ? "PA9 或 PB6" : "PA2 或 PD5"
        if route.ahb & (1 | altClock) == 0 {
            return result(.mismatch, "RCC.GPIO", "两个 TX 候选端口都未开时钟。", "AHB1ENR=\(hex(route.ahb))",
                          "检查 \(pins) 所用端口的时钟使能位。")
        }
        func configured(_ clock: UInt32, _ pin: Int, _ mode: UInt32, _ af: UInt32) -> Bool {
            route.ahb & clock != 0 && (mode >> (pin * 2)) & 3 == 2 && (af >> ((pin % 8) * 4)) & 15 == 7
        }
        if !configured(1, first ? 9 : 2, route.modeA, route.afA) &&
           !configured(altClock, first ? 6 : 5, route.modeAlt, route.afAlt) {
            let raw = "AHB1ENR=\(hex(route.ahb)) · GPIOA MODER=\(hex(route.modeA)) AFR\(first ? "H" : "L")=\(hex(route.afA))"
            return result(.mismatch, "GPIO.AF", "未观察到可用的 TX 复用引脚。",
                          raw + " · GPIO\(first ? "B" : "D") MODER=\(hex(route.modeAlt)) AFRL=\(hex(route.afAlt))",
                          "核对 \(pins) 的 MODER=10b 和 AF7。引脚与内部 DR 搬运分开验证。")
        }
        if tx.cr1 & 0x2008 != 0x2008 {
            let bit = tx.cr1 & 0x2000 == 0 ? "UE" : "TE"
            return result(.mismatch, "CR1." + bit, "串口发送未开启。", "CR1=\(hex(tx.cr1))",
                          "检查 USART\(tx.uart) 初始化后的 \(bit) 位。")
        }
        if divider < 16 {
            return result(.mismatch, "BRR", "串口分频值无效。", "BRR=\(hex(UInt32(divider)))",
                          "按外设时钟和过采样方式核对波特率。")
        }
        if !tx.dmat {
            return result(.waiting, "CR3.DMAT", "发送请求开关关闭。", "CR3.DMAT=0 · \(cr) · \(count)",
                          "核对 CR3 第 7 位。实验固件按 K1 后再次暂停，观察 NDTR 是否下降。")
        }
        // 模型拒绝启动后会自动清 EN，此时优先解释启动记录。
        if !tx.enabled && tx.phase != .error {
            return result(.waiting, "SxCR.EN", "\(stream) 尚未使能。", "\(cr) · \(count)",
                          "检查装载顺序及使能时机，再推进固件。")
        }
        if tx.phase == .error && (tx.initialControl >> 25) & 7 != 4 {
            return result(.failed, "SxCR.CHSEL", "最近一次启动使用了 CH\((tx.initialControl >> 25) & 7)。",
                          "启动 SxCR=\(hex(tx.initialControl)) · 当前 \(cr)", "使用 CH4 重新启动，核对新发送记录。")
        }
        if tx.channel != 4 {
            return result(.mismatch, "SxCR.CHSEL", "\(stream) 选择了 CH\(tx.channel)。", cr, "核对 CHSEL 是否为 CH4。")
        }
        if tx.control & 0xc0 != 0x40 {
            return result(.mismatch, "SxCR.DIR", "方向与串口发送不符。", cr, "检查 DIR 是否为内存到外设。")
        }
        if tx.control & 0x47b00 != 0 {
            return result(.unsupported, "SxCR.MODE", "当前模式超出发送模型支持范围。", cr,
                          "用字节宽度、固定外设地址和普通单缓冲模式复测。")
        }
        if tx.peripheral != tx.dataRegister {
            return result(.mismatch, "PAR", "外设地址未指向 DR。", "PAR=\(hex(tx.peripheral))",
                          "核对 USART\(tx.uart)_DR 地址 \(hex(tx.dataRegister))。")
        }
        let span = tx.control & 0x400 == 0 ? 1 : max(1, tx.remaining)
        if !Board.sram.contains(tx.memory) || span > Int(Board.sram.upperBound - tx.memory) {
            return result(.mismatch, "M0AR", "源地址或搬运范围超出模型 SRAM。",
                          "M0AR=\(hex(tx.memory)) · \(cr) · \(count)", "检查缓冲区起点、长度和 MINC，排除 CCM。")
        }
        if tx.remaining == 0 {
            return result(.mismatch, "NDTR", "未装载有效长度。", count, "在使能数据流前核对 NDTR。")
        }
        if tx.phase == .error || tx.flags & 8 != 0 {
            return result(.failed, "TEIF", "模型记录了传输错误。", "流标志=\(hex(tx.flags)) · \(count)",
                          "在发送历史检查启动配置和错误时刻。")
        }
        if tx.phase == .active && tx.compatibilityIssue == nil && tx.moved > 0 {
            return result(.moving, "DR", "已有数据写入 DR。", count, "继续推进并复查剩余计数。")
        }
        return result(.uncertain, "REQUEST", tx.compatibilityIssue ?? "当前快照不足以确认请求进度。",
                      "\(cr) · \(count)", "推进至少一个字符时间，再检查时间轴的 REQUEST 和 NDTR。")
    }
}

public extension LabSession {
    /// 仅在暂停的同一会话读取配置。避开会消费接收数据或清标志的 SR、DR。
    func transmitDiagnosis(_ uart: Int) throws -> TransmitDiagnosis {
        guard !running else { throw LabFailure("请暂停后诊断发送配置。") }
        let tx = try serialTransmit(uart)
        let timing = try serialTiming(uart)
        return try diagnosePausedTransmit(tx, timing: timing)
    }

    /// 供工作台复用同一个串行任务内刚刚读取的寄存器，避免每次刷新重复访问 Monitor。
    package func diagnosePausedTransmit(_ tx: SerialTransmit, timing: SerialTiming) throws -> TransmitDiagnosis {
        guard !running else { throw LabFailure("请暂停后诊断发送配置。") }
        let first = tx.uart == 1
        let alt: UInt32 = first ? 0x40020400 : 0x40020c00
        let values = try readWords([0x40023830, first ? 0x40023844 : 0x40023840,
                                    0x40020000, first ? 0x40020024 : 0x40020020, alt, alt + 0x20])
        guard values.count == 6, let time = UInt64(try tagged("sysbus.trace ObservationTime", "OBS_US_")) else {
            throw LabFailure("暂停时刻或时钟与引脚证据不完整。")
        }
        let route = TransmitRoute(ahb: values[0], apb: values[1], modeA: values[2],
                                  afA: values[3], modeAlt: values[4], afAlt: values[5])
        let finding = TransmitDiagnosis.evaluate(tx, route: route, divider: timing.divider, timeUS: time)
        if timing.baud == nil && (finding.rule == "REQUEST" || finding.rule == "DR") {
            return TransmitDiagnosis(status: .uncertain, rule: "BAUD", detail: "模型尚未给出有效波特率。",
                evidence: String(format: "BRR=0x%04X", UInt32(timing.divider)),
                action: "核对时钟树和过采样方式，再检查发送时间轴。", timeUS: time)
        }
        return finding
    }
}
