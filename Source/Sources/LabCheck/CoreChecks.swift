import Foundation
import LabCore

func checkCore(fixture: URL) throws {
    try check(Board.keys.map(\.activeHigh) == [true, false, false, false], "板载按键极性")
    try check(Board.leds.map(\.activeHigh) == [false, false, false, false], "板载 LED 极性")
    try check(Pin("pe12")?.gpioBase == 0x40021000 && Pin("PH12") == nil && Pin("PF1") == nil
              && Pin("PA-1") == nil, "GPIO 地址及 LQFP100 引脚约束")
    try check(Set(Register.all.map(\.address)).count == Register.all.count, "寄存器索引无重复地址")
    try check(Board.asset("STM32F407_XYD_V32", "repl") != nil
              && Board.asset("XYDSyscfg", "cs") != nil, "虚拟平台配置和外设扩展资源")

    try check(try LineEnding.none.encode("LED1 ON", hexMode: false) == Data("LED1 ON".utf8), "串口默认无换行")
    try check(try LineEnding.crlf.encode("00 7f FF", hexMode: true) == Data([0, 127, 255, 13, 10]), "串口 HEX 与 CRLF")
    try check((try? LineEnding.none.encode("ABC", hexMode: true)) == nil
              && (try? LineEnding.none.encode("ZZ", hexMode: true)) == nil, "拒绝无效 HEX")
    try check(decodeSerialText(Data([0xD1, 0xD3, 0xCA, 0xB1])) == "延时", "Keil 字符串的 GB18030 解码")

    let cfgr: UInt32 = (2 << 2) | (5 << 10) | (4 << 13)
    let pll: UInt32 = (1 << 22) | (336 << 6) | 25
    let tree = ClockTree(configuration: cfgr, pll: pll)
    try check(tree.system == 168_000_000 && tree.apb1 == 42_000_000 && tree.apb2 == 84_000_000, "RCC 理论时钟计算")

    let image = try Firmware(url: fixture)
    try check(image.vectorAddress == 0x08000000 && image.stackPointer == 0x20020000
              && image.entry == image.resetVector && image.loadBytes > 400, "解析可复现的 Cortex-M4 ELF 和启动向量")
}
