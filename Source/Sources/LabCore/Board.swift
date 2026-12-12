import CoreFoundation
import Foundation

public struct Pin: Hashable, Identifiable, Sendable, CustomStringConvertible {
    public let port: String
    public let number: Int
    public var id: String { description }
    public var description: String { "P\(port)\(number)" }
    public var gpioBase: UInt32 { 0x40020000 + UInt32(port.utf8.first! - 65) * 0x400 }
    public init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard value.first == "P", value.count >= 3,
              value.count <= 4, value.dropFirst().first.map({ "ABCDEH".contains($0) }) == true,
              let index = Int(value.dropFirst(2)), (0...15).contains(index) else { return nil }
        let port = String(value.dropFirst().prefix(1))
        guard value == "P\(port)\(index)", port != "H" || index <= 1 else { return nil }
        self.port = port
        self.number = index
    }
}

public struct Device: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let pin: Pin
    public let activeHigh: Bool

    init(_ name: String, _ pin: String, activeHigh: Bool) {
        self.name = name
        self.pin = Pin(pin)!
        self.activeHigh = activeHigh
    }
}

public enum Board {
    public static let name = "信盈达 STM32F407 V3.2.1"
    public static let flash: Range<UInt32> = 0x08000000..<0x08100000
    public static let sram: Range<UInt32> = 0x20000000..<0x20020000
    public static let ccm: Range<UInt32> = 0x10000000..<0x10010000
    public static let leds = (0..<4).map { Device("LED\($0 + 1)", "PC\($0 + 4)", activeHigh: false) }
    public static let keys = [
        Device("KEY1", "PA0", activeHigh: true), Device("KEY2", "PE2", activeHigh: false),
        Device("KEY3", "PE3", activeHigh: false), Device("KEY4", "PE4", activeHigh: false),
    ]
    public static let buzzer = Device("蜂鸣器", "PE0", activeHigh: true)
    public static let encoder = [Pin("PE10")!, Pin("PE11")!, Pin("PE12")!]
    public static let uartPins = [Pin("PA9")!, Pin("PA10")!, Pin("PA2")!, Pin("PA3")!]
    public static let reserved = Set(leds.map(\.pin) + keys.map(\.pin) + [buzzer.pin] + uartPins
                                     + ["PA13", "PA14", "PH0", "PH1", "PC14", "PC15"].map { Pin($0)! })
    public static func asset(_ name: String, _ type: String) -> URL? {
        let executable = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0]).resolvingSymlinksInPath()
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let packaged = contents.appendingPathComponent("Resources", isDirectory: true)
        for directory in [Bundle.main.resourceURL, packaged].compactMap({ $0 }) {
            let bundled = directory.appendingPathComponent("STM32VirtualLab_LabCore.bundle")
            if let bundle = Bundle(url: bundled), let asset = bundle.url(forResource: name, withExtension: type) {
                return asset
            }
        }
        return Bundle.module.url(forResource: name, withExtension: type)
    }
}

public struct Register: Identifiable, Sendable {
    public let name: String
    public let address: UInt32
    public let description: String
    public var id: UInt32 { address }

    public static let all: [Register] = {
        func block(_ prefix: String, _ base: UInt32, _ values: [(UInt32, String, String)]) -> [Register] {
            values.map { Register(name: "\(prefix)_\($0.1)", address: base + $0.0, description: $0.2) }
        }
        let gpio: [(UInt32, String, String)] = [
            (0, "MODER", "引脚模式，每两位对应一个引脚"), (4, "OTYPER", "输出类型"),
            (8, "OSPEEDR", "输出速度"), (12, "PUPDR", "上拉和下拉"),
            (16, "IDR", "输入电平"), (20, "ODR", "输出锁存"),
            (32, "AFRL", "引脚 0–7 复用"), (36, "AFRH", "引脚 8–15 复用"),
        ]
        let uart: [(UInt32, String, String)] = [
            (8, "BRR", "波特率分频"), (12, "CR1", "收发使能、数据位和中断开关"),
            (16, "CR2", "停止位及其他配置"), (20, "CR3", "错误中断、DMA 和硬件流控"),
        ]
        var primary: [Register] = ["A", "B", "C", "D", "E", "H"].flatMap { block("GPIO\($0)", Pin("P\($0)0")!.gpioBase, gpio) }
        primary += block("RCC", 0x40023800, [(0, "CR", "振荡器与 PLL 状态"), (4, "PLLCFGR", "PLL 分频和倍频"),
                                      (8, "CFGR", "时钟选择和总线分频"), (48, "AHB1ENR", "GPIO 外设时钟"),
                                      (64, "APB1ENR", "APB1 外设时钟"), (68, "APB2ENR", "APB2 外设时钟")])
        primary += block("SYSCFG", 0x40013800, (0..<4).map { (8 + UInt32($0 * 4), "EXTICR\($0 + 1)", "每四位选择一条 EXTI 线的 GPIO 端口") })
        primary += block("EXTI", 0x40013C00, [(0, "IMR", "中断屏蔽"), (8, "RTSR", "上升沿"),
                                       (12, "FTSR", "下降沿"), (20, "PR", "挂起状态，写 1 清除")])
        primary += block("USART1", 0x40011000, uart)
        primary += block("USART2", 0x40004400, uart)
        primary += block("SysTick", 0xE000E010, [(4, "LOAD", "24 位重装值"), (8, "VAL", "当前计数值")])
        var extra: [Register] = []
        for (name,base): (String,UInt32) in [("SPI1",0x40013000),("SPI2",0x40003800)] {
            extra += block(name,base,[(0,"CR1","SPI 模式和时钟"),(4,"CR2","DMA/中断使能")])
        }
        for (name,base): (String,UInt32) in [("I2C1",0x40005400),("I2C2",0x40005800)] {
            extra += block(name,base,[(0,"CR1","I²C 控制"),(4,"CR2","频率和中断"),(28,"CCR","时钟控制")])
        }
        extra += block("SDIO",0x40012C00,[(0,"POWER","供电状态"),(4,"CLKCR","SD 时钟配置"),(12,"CMD","最近命令"),(20,"RESP1","卡响应"),(48,"DCOUNT","剩余字节"),(52,"STA","中断和 FIFO 状态")])
        extra += block("RTC",0x40002800,[(0,"TR","BCD 时间"),(4,"DR","BCD 日期"),(8,"CR","时钟控制"),(16,"PRER","预分频"),(80,"BKP0R","备份寄存器 0")])
        extra += block("USBFS",0x50000000,[(8,"GAHBCFG","AHB 总线设置"),(12,"GUSBCFG","USB 模式"),(20,"GINTSTS","全局中断状态"),(24,"GINTMSK","中断屏蔽")])
        extra += block("ADC1", 0x40012000, [
            (0,"SR","ADC 状态，包括 EOC"), (4,"CR1","扫描和中断配置"), (8,"CR2","启动与 EOC 方式"),
            (12,"SMPR1","通道 10–18 采样时间设置"), (16,"SMPR2","通道 0–9 采样时间设置"),
            (44,"SQR1","常规组长度及第 13–16 项"), (48,"SQR2","常规组第 7–12 项"),
            (52,"SQR3","常规组第 1–6 项")
        ])
        extra += block("ADC_COMMON", 0x40012300, [(4,"CCR","ADC 公共配置")])
        return primary + extra + TimerRegisters.make()
    }()
}

public struct ClockTree {
    public let system: UInt32?
    public let ahb: UInt32?
    public let apb1: UInt32?
    public let apb2: UInt32?
    public init(configuration: UInt32, pll: UInt32) {
        let source = (configuration >> 2) & 3
        let divider = pll & 63
        let multiplier = (pll >> 6) & 511
        let outputDivider = ((pll >> 16) & 3) * 2 + 2
        let pllInput: UInt64 = (pll & (1 << 22)) == 0 ? 16_000_000 : 25_000_000
        switch source {
        case 0: system = 16_000_000
        case 1: system = 25_000_000
        case 2 where divider != 0:
            system = UInt32(exactly: pllInput * UInt64(multiplier) / UInt64(divider * outputDivider))
        default: system = nil
        }
        let ahbDividers: [UInt32] = [1, 1, 1, 1, 1, 1, 1, 1, 2, 4, 8, 16, 64, 128, 256, 512]
        let apbDividers: [UInt32] = [1, 1, 1, 1, 2, 4, 8, 16]
        ahb = system.map { $0 / ahbDividers[Int((configuration >> 4) & 15)] }
        apb1 = ahb.map { $0 / apbDividers[Int((configuration >> 10) & 7)] }
        apb2 = ahb.map { $0 / apbDividers[Int((configuration >> 13) & 7)] }
    }
}

/// Keil ARM Compiler 5 can retain GB18030 literals from a Chinese source file.
public func decodeSerialText(_ bytes: Data) -> String {
    if let utf8 = String(data: bytes, encoding: .utf8) { return utf8 }
    let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    return String(data: bytes, encoding: String.Encoding(rawValue: gb)) ?? String(decoding: bytes, as: UTF8.self)
}
