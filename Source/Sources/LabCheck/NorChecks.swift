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
