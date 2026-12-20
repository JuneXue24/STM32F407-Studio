import Foundation
import LabCore

func checkRAMWrites(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 3)
    let regions = [UserMemoryRegionSpec(name: "logic", base: 0x20000200, byteLength: 67),
                   UserMemoryRegionSpec(name: "neighbor", base: 0x20000243, byteLength: 1)]
    let first = try lab.analyzeMemoryGuard(firmware: firmware, userRegions: regions)
    let again = try lab.analyzeMemoryGuard(firmware: firmware, userRegions: regions)
    let rows = first.writeObservations
    try checkCase("writes.copy_ring", source: .mixed,
                  try lab.readRAMWord(0x20000240) == 0x5a5a5a5a && rows.count == 64 &&
                  rows.first?.event.sequence == 4 && first.droppedDMAWrites == 4 &&
                  rows == again.writeObservations && first.virtualTimeUS == again.virtualTimeUS,
                  "68 次实际写入仅保留最后 64 次，刷新不推进、不重复")
    try checkCase("writes.neighbor", source: .mixed,
                  rows.dropLast().last?.verdict == .legalLastByte &&
                  rows.last?.event.source == .dma(controller: 2, stream: 1) &&
                  rows.last?.firstOverflowAddress == 0x20000243 &&
                  rows.last?.verdict == .dmaOutOfBounds && rows.last?.matchedRegionName == "logic",
                  "第 67 字节合法，第 68 字节越过逻辑边界，即使相邻对象有效也保留原目标")
    // 只有这个专用实验主动修改预留字。诊断本身始终只读。
    try lab.editDebugWord(0x20000300, expected: 0, value: 42)
    var rejected = false
    do { try lab.editDebugWord(0x20000300, expected: 0, value: 99) }
    catch { rejected = true }
    let edited = try lab.analyzeMemoryGuard(firmware: firmware, userRegions: regions)
    let debug = edited.writeObservations.filter { $0.event.source == .debugger }
    try checkCase("writes.debug_verified", source: .mixed,
                  try lab.readRAMWord(0x20000300) == 42 && rejected && debug.count == 1 &&
                  debug.first?.event.address == 0x20000300 && debug.first?.event.byteLength == 4,
                  "只记录读回验证成功的调试写入，拒绝过期修改")
}
