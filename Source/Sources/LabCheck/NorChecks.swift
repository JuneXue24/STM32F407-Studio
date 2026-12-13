import Foundation
import LabCore

func checkNOR(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 100)
    let snap = try lab.storageSnapshot(.nor)
    print("NOR", snap.state, snap.events)
    try check(try lab.readRAMWord(0x20000018) == 0x407e, "W25Q64 状态轮询正常退出")
    try check(try lab.readRAMWord(0x20000000) == 2, "06h 设置 WEL")
    try check(try lab.readRAMWord(0x20000004) == 0x24 && lab.readRAMWord(0x20000008) == 0x40, "01h 与 31h 配置底部保护和 CMP")
    try check(try lab.readRAMWord(0x2000000c) & 1 == 1 && lab.readRAMWord(0x20000010) == 0x24, "页编程 BUSY 置位、完成后 BUSY 和 WEL 清零")
    try check(try lab.readRAMWord(0x20000014) == 0xa5 && snap.bytes[0x30] == 0xa5, "NOR SPI 读回与落盘内容一致")
    try check(snap.state == "24 40 READY 020000-7FFFFF", "CMP 反转后的保护范围")
    for reason in ["NO_WEL", "PROTECTED", "BUSY"] {
        try check(snap.events.contains { $0.hasSuffix(" " + reason) }, "拒绝非法页编程 " + reason)
    }
}

func checkProtection(install: RenodeInstallation, firmware: Firmware) throws {
    for locked in [false, true] {
        var options = BoardOptions()
        options.norWPLow = locked
        options.eepromWPHigh = locked
        let lab = try LabSession(install: install, firmware: firmware, options: options)
        try lab.advance(milliseconds: 100)
        let nor = try lab.storageSnapshot(.nor)
        let ee = try lab.storageSnapshot(.eeprom)
        print("WP", locked, nor.state, nor.events, ee.events)
        try check(try lab.readRAMWord(0x20000014) == 0x407e, "写保护对照实验完成")
        try check(try lab.readRAMWord(0x20000000) == 2 && lab.readRAMWord(0x20000004) == 0, "QE 置位时 /WP 不锁定 SR")
        let expected: UInt32 = locked ? 0 : 1
        try check(try lab.readRAMWord(0x20000008) == (locked ? 0x80 : 0) &&
                  lab.readRAMWord(0x2000000c) == expected && lab.readRAMWord(0x20000010) == expected,
                  "状态锁拦截 31h，SR2 读回未改变")
        let reason = locked ? "SRP_LOCK" : "SRL_LOCK"
        try check(nor.events.contains { $0.hasSuffix(reason) } && nor.bytes[0x30] == 0xa5,
                  reason + " 不影响未保护区域的页编程")
        if locked {
            try check(ee.events.contains { $0.hasSuffix("WP_HIGH") } && ee.bytes.allSatisfy { $0 == 255 },
                      "AT24C02 WP 高电平拒绝整页写入")
        } else {
            try check(ee.events.contains { $0.hasSuffix("WRAP") } && ee.bytes[7] == 0x5a &&
                      ee.bytes[0] == 0xc3 && ee.bytes[8] == 255, "AT24C02 从 07 回绕至 00")
        }
    }
}
