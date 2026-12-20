import Foundation

public enum TimerRegisters {
    public static let bases: [UInt32] = [0x40010000, 0x40000000, 0x40000400, 0x40000800,
                                        0x40000C00, 0x40001000, 0x40001400, 0x40010400]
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
                            ("DIR 向下计数",4,1), ("OPM 单脉冲",3,1), ("CEN 计数使能",0,1)]
        } else if name.hasSuffix("_BDTR") { descriptions = [("MOE 主输出使能",15,1)] }
        else if name.hasSuffix("_DIER") { descriptions = [("UIE 更新中断",0,1), ("UDE 更新 DMA",8,1)] }
        else if name == "ADC1_CR1" { descriptions = [("RES 分辨率编码",24,3), ("SCAN 扫描",8,1), ("EOCIE 转换完成中断",5,1)] }
        else if name == "ADC1_CR2" {
            descriptions = [("ADON 使能",0,1), ("CONT 连续转换",1,1), ("DMA 请求",8,1),
                            ("DDS 持续请求",9,1), ("EOCS 每次转换置位",10,1)]
        }
        else if name == "ADC1_SQR1" { return ["常规序列长度  \(((value >> 20) & 15) + 1)"] }
        else if name == "ADC1_SR" { descriptions = [("EOC 转换完成",1,1), ("OVR 溢出",5,1)] }
        else { return [] }
        return descriptions.map { label, start, mask in
            let range = mask == 3 ? "\(start+1):\(start)" : "\(start)"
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
        let base = bases[n-1]
        guard let cr = values[base], let psc = values[base+40], let arr = values[base+44], arr != 0,
              let inputHz = clockTree.timerClockHz(forTimer: n) else { return nil }
        if let smcr = values[base+8], smcr & 0x4007 != 0 { return "使用外部或从模式时钟，未推算周期。" }
        let center = (cr & 0x60) != 0
        let rcr = values[base+48] ?? 0
        guard let updateUS = ClockTree.expectedTimerPeriodUS(timerClockHz: inputHz, psc: psc, arr: arr, centerAligned: center, rcr: rcr) else { return nil }
        let hz = Double(inputHz) / Double(psc + 1)
        let ticks = center ? 2.0 * Double(arr) : Double(arr) + 1.0
        let text = String(format: "RCC 时钟树推算 · 计数 %.5g Hz · 更新间隔 %.5g µs", hz, updateUS)
        return n == 6 || n == 7 ? text : text + String(format: " · PWM 基频 %.5g Hz", hz / ticks)
    }
}
