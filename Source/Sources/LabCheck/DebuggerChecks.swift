import Foundation
import LabCore

func checkDebugger(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let lines = SourceLines(firmware: firmware)
    let entry = firmware.resetVector & ~1
    try check(lines.lookup(entry)?.file.hasSuffix("debug-demo.c") == true, "DWARF 入口定位到 debug-demo.c")
    try lab.step()
    let cpu = try lab.debugSnapshot(base: 0x20000000)
    print("PC " + hex(cpu.pc))
    try check(cpu.registers.count == 16 && cpu.instructions.count >= 2, "读取内核寄存器与指令")
    let next = cpu.instructions[1].address
    let hit = try lab.debugSteps(until: [cpu.pc, next], limit: 4)
    try check(hit.pc == next && hit.steps == 1, "跳过当前断点并命中下一条指令")
    try check(lines.lookup(next) != nil, "单步后可定位源码")
    let file = lines.lookup(entry)!.file
    let points = lines.breakpoints(file: file)
    print("Executable lines: \(points.keys.sorted())")
    guard let calls = points[7] else { throw LabFailure("FAIL missing C call line") }
    let lineHit = try lab.debugRun(.breakpoint, lines: lines, targets: calls, limit: 24)
    try check(lineHit.stop == .breakpoint && lines.lookup(lineHit.pc)?.line == 7, "命中第 7 行源码断点")
    let entered = try lab.debugRun(.into, lines: lines, targets: [], limit: 12)
    let inside = try lab.debugSnapshot(base: 0x20000000)
    print("Inside: \(hex(inside.pc)) frames \(inside.frames.count) line \(String(describing: lines.lookup(inside.pc)))")
    try check(entered.stop == .completed && inside.frames.count == 1, "源码单步进入 add_five")
    let exited = try lab.debugRun(.out, lines: lines, targets: [], limit: 12)
    try check(exited.stop == .completed && exited.pc == inside.frames.first?.resume, "源码跳出并核对返回地址")
    try lab.advance(milliseconds: 1)
    let bytes = try lab.debugMemory(0x20000000, count: 12)
    try check(bytes == Data([7,0,0,0,12,0,0,0,24,0,0,0]), "C 示例 SRAM 写入 7、12、24")
    let symbols = DebugWatch.symbols(firmware)
    let after = try lab.debugSnapshot(base: 0x20000000, watches: symbols)
    try check(after.frames.isEmpty && symbols.count == 3 && after.watched[0x20000004] == 12, "ELF 全局符号监视")
    try lab.editDebugWord(0x20000004, expected: 12, value: 19)
    var stale = false, flash = false
    do { try lab.editDebugWord(0x20000004, expected: 12, value: 9) } catch { stale = true }
    do { try lab.editDebugWord(0x08000000, expected: firmware.stackPointer, value: 0) } catch { flash = true }
    try check(stale && flash, "拒绝过期值与 Flash 写入")
    try lab.advance(milliseconds: 1)
    let changed = try lab.debugSnapshot(base: 0x20000000, watches: symbols)
    try check(changed.watched[0x20000008] == 38, "RAM 修改后固件计算 19 × 2 = 38")

    guard let array = DebugArray(address: 0x20000000, count: 3, width: 4),
          let page = DebugArray(address: 0x20000001, count: 256, width: 1),
          let sum = symbols.first(where: { $0.name == "sum" }) else { throw LabFailure("FAIL debug array or symbol") }
    let words = try lab.debugSnapshot(base: 0x20000000, array: array)
    let data = try lab.debugSnapshot(base: 0x20000000, array: page)
    try check(words.elements == [7,19,38], "数组监视读取 u32[3]")
    try check(data.elements.count == 256 && data.elements[3] == 19 && data.elements[7] == 38, "数组监视读取非对齐 u8[256]")
    let condition = DebugCondition(watch: sum, comparison: .equal, threshold: 12)
    let loop = changed.pc
    let skipped = try lab.debugRun(.breakpoint, lines: lines, targets: [loop], conditions: [loop: condition], limit: 12)
    try check(skipped.stop == .limit, "条件不满足时跳过循环断点")
    try lab.editDebugWord(sum.address, expected: 19, value: 12)
    let matched = try lab.debugRun(.breakpoint, lines: lines, targets: [loop], conditions: [loop: condition], limit: 12)
    try check(matched.stop == .breakpoint && matched.pc == loop, "条件成立后命中同一断点")

    let other = try LabSession(install: install, firmware: firmware)
    _ = try other.debugRun(.breakpoint, lines: lines, targets: calls, limit: 24)
    let over = try other.debugRun(.over, lines: lines, targets: [], limit: 16)
    try check(over.stop == .completed && lines.lookup(over.pc)?.line == 8, "源码跳过调用停在第 8 行")
    let limited = try other.debugRun(.breakpoint, lines: lines, targets: [entry], limit: 2)
    try check(limited.stop == .limit && limited.steps == 2, "未命中时按指令预算暂停")
}
