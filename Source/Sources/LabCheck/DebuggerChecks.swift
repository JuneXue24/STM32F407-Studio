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
    try lab.advance(milliseconds: 1)
    let bytes = try lab.debugMemory(0x20000000, count: 12)
    try check(bytes == Data([7,0,0,0,12,0,0,0,24,0,0,0]), "C 示例 SRAM 写入 7、12、24")
}
