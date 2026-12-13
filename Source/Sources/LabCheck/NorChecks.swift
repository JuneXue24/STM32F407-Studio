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

func checkPages(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let initial = try lab.storageSnapshot(.nor)
    try check(try lab.lastNORProgram() == nil, "运行前没有已完成的页编程")
    try lab.advance(milliseconds: 100)
    let snap = try lab.storageSnapshot(.nor)
    let records = snap.events.compactMap(NORTransaction.init)
    print("SPI1", snap.state, snap.events.count, records.map { "\($0.title) \($0.payloadCount) B \($0.result)" })
    let expected = Data((0..<256).map { UInt8($0) })
    try check(snap.bytes.prefix(256) == expected && lab.debugMemory(0x20000000, count: 256) == expected,
              "W25Q64 整页 256 B 读回与 RAM 一致")
    try check(records.contains { $0.opcode == 2 && $0.length == 260 && !$0.wraps && $0.payload == expected },
              "SPI 页编程保留完整 256 B MOSI")
    try check(records.contains { $0.opcode == 3 && $0.payload == expected }, "SPI 整页读保留完整 MISO")
    try check(records.contains { $0.opcode == 11 && $0.payload == Data([0xcc]) } &&
              lab.readRAMWord(0x20000100) == 0xcc, "快速读取排除 dummy 字节")
    try check(records.contains { $0.wraps && $0.destination(2) == 0x100 && $0.destination(3) == 0x101 },
              "SPI 事务识别页内回绕")
    guard let program = try lab.lastNORProgram() else { throw LabFailure("FAIL missing completed program") }
    try check(program.address == 0x1fe && program.count == 4 && program.wraps &&
              program.before.allSatisfy { $0 == 255 } && program.changed == [0,1,254,255],
              "页编程完成前后只改变 4 B")
    try check(program.after == snap.bytes.subdata(in: 256..<512) && program.after[0] == 0xcc &&
              program.after[1] == 0xdd && program.after[254] == 0xaa && program.after[255] == 0xbb &&
              snap.bytes[512] == 255, "历史页与介质一致，回绕未触及下一页")
    let diff = NORPageDiff(baseline: initial.bytes, current: snap.bytes)
    try check(diff?.pages == [0,1] && diff?.byteCount == 259, "整片对比 2 页 259 B，排除未改变的 FF")
}
