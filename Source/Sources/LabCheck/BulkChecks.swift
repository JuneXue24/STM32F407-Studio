import Foundation
import LabCore

func checkBulk(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 500)
    let ram: UInt32 = 0x20000000
    let start = 254, size = 30000
    let view = try lab.snapshot()
    let wire = view.uart[0]
    print("USART1 RX", wire.count, "lost", view.uartLost, "CRC32", hex(SerialBytes.crc32(wire)))
    try check(wire.count == size && view.uartLost == [0,0] && view.uart[1].isEmpty,
              "USART1 单批接收 30,000 B 无截断，USART2 独立")
    let rx = try SerialReference(uart: 1, data: wire, received: wire.count, offset: 0, count: size)
    let (snap, comparison) = try lab.compareRAM(flash: start, ram: ram, count: size, serial: rx)
    let changes = try lab.norChanges().reversed()
    let writes = Array(changes)
    let expected = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 ^ ($0 >> 8)) })
    try check(wire == expected && SerialBytes.crc32(wire) == 0xbb944127 && comparison.mismatches == 0,
              "Flash、RAM、USART1 三方一致，CRC32 BB944127")
    try check(try lab.snapshot().uart[0].isEmpty, "重复读取不会重放已消费的串口数据")
    print("Bulk", writes.count, snap.state, comparison.mismatches, snap.events.first?.prefix(32) ?? "")
    try check(try lab.readRAMWord(ram + UInt32(size) + 4) == 0x407e &&
              lab.readRAMWord(ram + UInt32(size)) == 0, "30,000 B 固件校验完成且零差异")
    guard let plan = NORWritePlan(address: start, count: size) else { throw LabFailure("错误的实验范围") }
    try check(writes.count == 119 && writes.count == plan.pages && writes.indices.allSatisfy { i in
        let chunk = plan.chunk(i)
        return !writes[i].erase && !writes[i].wraps && chunk?.lowerBound == writes[i].address &&
            chunk?.count == writes[i].count
    }, "119 笔实际提交依次匹配 2 B、117 个整页和 46 B")
    try check(writes.map(\.changed).reduce(0,+) == expected.filter { $0 != 255 }.count &&
              snap.bytes.subdata(in: plan.range) == expected &&
              snap.bytes[start-1] == 255 && snap.bytes[start+size] == 255, "逐页变化数、全量数据及两侧边界正确")
    guard let event = snap.events.first, let read = NORTransaction(event) else { throw LabFailure("没有连续读记录") }
    try check(read.opcode == 3 && read.address == start && read.payloadCount == size &&
              read.payload.count == 512 && comparison.mismatches == 0, "单次片选连续读回 30,000 B，RAM 与 Flash 全量一致")
    let word = try lab.readRAMWord(ram + 29000)
    try lab.editDebugWord(ram + 29000, expected: word, value: word ^ 0x100)
    let (_, mismatch) = try lab.compareRAM(flash: start+1, ram: ram+1, count: size-1)
    try check(mismatch.mismatches == 1 && mismatch.first == start + 29001 && mismatch.firstRAM == ram + 29001,
              "非对齐 RAM 对比精确定位偏移 29,001 的注入差异")
    let (_, injected) = try lab.compareRAM(flash: start, ram: ram, count: size, serial: rx)
    try check(injected.mismatches == 1 && injected.flashReferenceDifferences == 1 &&
              injected.ramSerialDifferences == 1 && injected.flashSerialDifferences == 0,
              "三方对比定位 RAM 单点错误，原串口数据和 Flash 一致")
    try check(comparison.mismatches == 0 && mismatch.actual == expected[29001],
              "RAM 对比保留原始快照且未改写 Flash")
}
