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

/// v0.27.0 C 源码定位验收：样例对照符号和行表、两个同名 C 文件分别定位、Windows/中文根目录重映射、异常诊断保留地址视图及摘要隔离缓存。
func checkSourceLocation(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let cache = SourceIndexCache()
    let lines = cache.index(for: firmware)
    let entry = firmware.resetVector & ~1
    let symbols = DebugWatch.symbols(firmware)
    let symbolNames = Set(symbols.map(\.name))

    // 1. 对照 build-debug-demo.py 生成样例的符号、编译单元、地址区间、行表与暂停点边界快照
    let snap1 = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let stepRes = try lab.debugRun(.instruction, lines: lines, targets: [], limit: 4)
    let snap2 = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines,
                                      previousLocation: snap1.sourceResolution?.location, previousPC: snap1.pc)
    let demoOK = !lines.compilationUnits.isEmpty
        && !lines.addressRanges.isEmpty
        && lines.lookup(entry)?.basename == "debug-demo.c"
        && symbolNames.isSuperset(of: ["input_value", "sum", "doubled"])
        && snap2.pauseSequence > snap1.pauseSequence
        && stepRes.pauseSequence == snap2.pauseSequence
        && snap2.readableRanges.count == 3
    try checkCase("sourceloc.demo.symbols_and_lines", source: .firmware, demoOK,
                  "debug-demo.elf 符号表、DWARF 编译单元/行表与暂停点序号快照核对")

    // 2. 合成多 CU DWARF 样例验证：两个同名 C 文件分别定位、Windows 盘符与中文路径重映射
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stm32-sourceloc-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let dirA = tmp.appendingPathComponent("工程/模块A", isDirectory: true)
    let dirB = tmp.appendingPathComponent("工程/模块B", isDirectory: true)
    let dirCN = tmp.appendingPathComponent("工程/传感器", isDirectory: true)
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirCN, withIntermediateDirectories: true)
    let fileA = dirA.appendingPathComponent("utils.c")
    let fileB = dirB.appendingPathComponent("utils.c")
    let fileCN = dirCN.appendingPathComponent("采样.c")
    try "int a(void) { return 1; }\n".write(to: fileA, atomically: true, encoding: .utf8)
    try "int b(void) { return 2; }\n".write(to: fileB, atomically: true, encoding: .utf8)
    try "int sample(void) { return 3; }\n".write(to: fileCN, atomically: true, encoding: .utf8)

    let synUnits = [
        SyntheticDWARFUnit(
            includeDirectories: ["C:\\Work\\工程\\模块A"],
            files: [.init(name: "utils.c", directoryIndex: 1)],
            rows: [
                .init(address: 0x0800_0200, fileIndex: 1, line: 10),
                .init(address: 0x0800_0204, fileIndex: 1, line: 20),
                .init(address: 0x0800_0208, fileIndex: 1, line: 12)
            ],
            endAddress: 0x0800_020C
        ),
        SyntheticDWARFUnit(
            includeDirectories: ["D:\\Repo\\工程\\模块B", "C:\\Work\\工程\\传感器"],
            files: [
                .init(name: "utils.c", directoryIndex: 1),
                .init(name: "采样.c", directoryIndex: 2),
                .init(name: "missing.c", directoryIndex: 2)
            ],
            rows: [
                .init(address: 0x0800_0220, fileIndex: 1, line: 10),
                .init(address: 0x0800_0224, fileIndex: 2, line: 15),
                .init(address: 0x0800_0228, fileIndex: 3, line: 30)
            ],
            endAddress: 0x0800_022C
        )
    ]
    guard let synData = SourceLines.buildSyntheticDebugLineELF(baseFirmware: firmware, units: synUnits) else {
        throw LabFailure("FAIL 无法构建合成 DWARF 测试 ELF")
    }
    let synURL = tmp.appendingPathComponent("synthetic-debug.elf")
    try synData.write(to: synURL)
    let synFW = try Firmware(url: synURL)
    let synLines = cache.index(for: synFW)
    let remapper = SourcePathRemapper(projectRoot: tmp)

    let locA = synLines.lookup(0x0800_0200)
    let locB = synLines.lookup(0x0800_0220)
    let resA = synLines.resolve(0x0800_0200, remapper: remapper)
    let resB = synLines.resolve(0x0800_0220, remapper: remapper)
    let bpA = locA.map { synLines.breakpoints(fileID: $0.fileID) } ?? [:]
    let bpB = locB.map { synLines.breakpoints(fileID: $0.fileID) } ?? [:]
    let sameNameOK = locA != nil && locB != nil
        && locA?.fileID != locB?.fileID
        && resA.fileDescriptor?.hasSameNameCollision == true
        && resB.fileDescriptor?.hasSameNameCollision == true
        && resA.localURL?.standardizedFileURL == fileA.standardizedFileURL
        && resB.localURL?.standardizedFileURL == fileB.standardizedFileURL
        && bpA[10] == [0x0800_0200] && bpB[10] == [0x0800_0220]
    try checkCase("sourceloc.dual_same_name.disambiguation", source: .derived, sameNameOK,
                  "两个同名 utils.c 按目录分别定位且断点互不串扰")

    let resCN = synLines.resolve(0x0800_0224, remapper: remapper)
    let remapOK = resCN.fileDescriptor?.windowsDrive == "C:"
        && resCN.localURL?.standardizedFileURL == fileCN.standardizedFileURL
        && resCN.reason == nil
    try checkCase("sourceloc.remap.windows_and_chinese", source: .derived, remapOK,
                  "工程根目录重映射正确处理 Windows 盘符、反斜杠与中文 UTF-8 路径")

    let resMissing = synLines.resolve(0x0800_0228, remapper: remapper)
    let resUncovered = synLines.resolve(0x0800_0214, remapper: remapper)
    let diagOK: Bool
    if case .sourceFileMissing = resMissing.status,
       case .noLineCoverage = resUncovered.status {
        diagOK = resMissing.preservesAddressView && resMissing.reason != nil
            && resUncovered.preservesAddressView && resUncovered.reason != nil
    } else {
        diagOK = false
    }
    try checkCase("sourceloc.diagnostics.missing_and_uncovered", source: .derived, diagOK,
                  "源文件丢失与无行号表覆盖时明确显示原因并保留地址视图")

    let prevLoc = synLines.lookup(0x0800_0204)
    let resJump = synLines.resolve(0x0800_0208, remapper: remapper, previous: prevLoc, previousPC: 0x0800_0204)
    let jumps = synLines.detectOptimizedLineJumps()
    let jumpOK = resJump.isOptimizedJump && resJump.preservesAddressView && resJump.reason != nil
        && jumps.contains { $0.fromLine == 20 && $0.toLine == 12 }
    try checkCase("sourceloc.diagnostics.optimized_line_jump", source: .derived, jumpOK,
                  "优化后行号非单调跳跃检出原因并保留地址视图")

    cache.setRemapper(remapper, for: synFW.sha256)
    let readOnlySnap = snap1.markedReadOnly()
    let cacheOK = firmware.sha256 != synFW.sha256
        && cache.cached(sha256: firmware.sha256)?.compilationUnits.count == lines.compilationUnits.count
        && cache.cached(sha256: synFW.sha256)?.compilationUnits.count == 2
        && cache.remapper(for: firmware.sha256).projectRoot == nil
        && cache.remapper(for: synFW.sha256).projectRoot == tmp
        && readOnlySnap.isReadOnly && !snap1.isReadOnly
    try checkCase("sourceloc.cache.sha256_isolation_and_readonly", source: .derived, cacheOK,
                  "按固件 SHA-256 隔离行表/路径映射缓存，恢复执行后旧快照只读")
}
