import Foundation
import LabCore

func checkACK(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.eepromDelay = true
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    try lab.advance(milliseconds: 100)
    let snap = try lab.storageSnapshot(.eeprom)
    let events = try lab.eepromEvents()
    let value = try lab.readRAMWord(0x20000000)
    let replies = try [0x20000008, 0x2000000c, 0x20000010].map { try lab.readRAMWord(UInt32($0)) }
    print("I2C GPIO", hex(value), replies, snap.state, snap.events, events.map { $0.phase.rawValue + "/" + $0.reply.rawValue })
    try check(try lab.readRAMWord(0x20000004) == 0x407e, "AT24C02 应答实验完成")
    try check(events.contains { $0.phase == .address && $0.reply == .miss && $0.value == 0xa2 } &&
              events.contains { $0.phase == .address && $0.reply == .busy && $0.value == 0xa0 },
              "区分地址不匹配与写忙 NACK")
    try check(events.contains { $0.phase == .write && $0.reply == .wrap && $0.address == 0 } &&
              snap.bytes[7] == 0x5a && snap.bytes[0] == 0xc3 && snap.bytes[8] == 0xff, "AT24C02 页内回绕与镜像一致")
    let reads = events.filter { $0.phase == .read }
    try check(events.filter { $0.phase == .restart }.count == 2 &&
              reads.compactMap(\.value) == [0xc3,0xff,0x5a] && reads.compactMap(\.address) == [0,1,7],
              "重复起始、顺序读与随机读")
    try check(reads.map(\.reply) == [.ack,.end,.end] && !reads.contains(where: \.hasIssue),
              "主机 ACK 续读和 NACK 结束")
    try check(events.allSatisfy { $0.gpio && ($0.value == nil || ($0.samples.count == 9 && $0.samples[8] > $0.time)) },
              "每个字节都有九个上升沿时间")
    try check(replies == [1,0x100,0], "PB7 地址错误、写忙读到高电平，正常应答读到低电平")
    try check(value & 0x00ffffff == 0x005affc3, "固件从 PB7 实际读回 C3 FF 5A")
}
