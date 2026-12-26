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
    // 调试快照还可包含 MSP、PSP、CONTROL 和 XPSR。逐个检查核心寄存器，防止缺项被扩展项抵消。
    let required = Set((0...12).map { "R\($0)" } + ["SP", "LR", "PC"])
    let missing = required.subtracting(cpu.registers.keys).sorted()
    try check(missing.isEmpty, "读取 16 个核心寄存器" + (missing.isEmpty ? "" : "，缺少 \(missing.joined(separator: ", "))"))
    try check(cpu.instructions.count >= 2 && cpu.instructions.first?.address == cpu.pc,
              "反汇编从当前 PC 开始且包含下一条指令")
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

/// v0.27.1 断点、条件和单步验收：循环计数到 5 命中条件断点、进入/跨过/跳出函数、递归与中断插入、无法读取条件暂停提示、预算继续/取消及临时断点清理不丢失用户断点。
func checkBreakpointsAndStepping(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let lines = SourceLines(firmware: firmware)
    let entry = firmware.resetVector & ~1
    guard let entryLoc = lines.lookup(entry) else {
        throw LabFailure("FAIL debug-step-demo.elf 缺少 DWARF 入口行号")
    }
    let fileID = entryLoc.fileID
    let symbols = DebugWatch.symbols(firmware)
    guard let loopCounter = symbols.first(where: { $0.name == "loop_counter" }),
          let accumSum = symbols.first(where: { $0.name == "accum_sum" }),
          let factResult = symbols.first(where: { $0.name == "fact_result" }),
          let irqCount = symbols.first(where: { $0.name == "irq_count" }) else {
        throw LabFailure("FAIL debug-step-demo.elf 缺少预期全局符号")
    }

    // 1. 源码行解析为可执行地址集合，循环计数到 5 时命中条件断点，条件不成立自动继续
    var table = DebugBreakpointTable()
    let line23Addrs = table.toggleSourceLine(fileID: fileID, line: 23, lines: lines)
    guard !line23Addrs.isEmpty else {
        throw LabFailure("FAIL 未解析到 debug-step-demo.c 第 23 行可执行地址")
    }
    let condAt5 = DebugCondition(watch: loopCounter, comparison: .equal, threshold: 5)
    for addr in line23Addrs { table.setCondition(condAt5, at: addr) }

    let hit5 = try lab.debugRun(.breakpoint, lines: lines, targets: table.userAddresses,
                                conditions: table.userConditions, limit: 1024)
    let snap5 = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let hit5OK = hit5.stop == .breakpoint
        && hit5.hitBreakpointKind == .user
        && hit5.conditionEvaluatedCount >= 5
        && snap5.watched[loopCounter.address] == 5
        && snap5.watched[accumSum.address] == 10
        && lab.activeTemporaryBreakpoints.isEmpty
    try checkCase("stepbp.loop.condition_hit_at_5", source: .firmware, hit5OK,
                  "循环计数到 5 时命中条件断点，前 4 次条件不成立自动继续")

    // 2. 验证进入、跳出、跨过函数，单步临时断点自动清理且不丢失用户断点
    let entered = try lab.debugRun(.into, lines: lines, targets: [], limit: 32)
    let insideSnap = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let insideLine = lines.lookup(insideSnap.pc)?.line ?? 0
    let exited = try lab.debugRun(.out, lines: lines, targets: [], limit: 32)
    let afterOutSnap = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)

    // 清除第 23 行条件继续到下一次迭代 (i = 6)，验证跨过 helper_add 不进入
    for addr in line23Addrs { table.setCondition(nil, at: addr) }
    let hit6 = try lab.debugRun(.breakpoint, lines: lines, targets: table.userAddresses, limit: 256)
    let overCall = try lab.debugRun(.over, lines: lines, targets: [], limit: 64)
    let afterOverSnap = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let stepFuncsOK = entered.stop == .completed
        && insideSnap.frames.count == 1
        && (34...36).contains(insideLine)
        && exited.stop == .completed
        && afterOutSnap.frames.isEmpty
        && hit6.stop == .breakpoint
        && overCall.stop == .completed
        && afterOverSnap.frames.isEmpty
        && (afterOverSnap.watched[accumSum.address] ?? 0) >= 21
        && lab.activeTemporaryBreakpoints.isEmpty
    try checkCase("stepbp.step.into_over_out_function", source: .firmware, stepFuncsOK,
                  "源码单步进入、跳出与跨过 helper_add，临时断点已清理")

    // 3. 验证递归调用栈深度与软中断插入
    let line26Addrs = lines.breakpoints(fileID: fileID)[26] ?? []
    let line27Addrs = lines.breakpoints(fileID: fileID)[27] ?? []
    guard !line26Addrs.isEmpty, !line27Addrs.isEmpty else {
        throw LabFailure("FAIL 缺少第 26/27 行断点地址")
    }
    let atFact = try lab.debugRun(.breakpoint, lines: lines, targets: line26Addrs, limit: 512)
    var maxRecursionDepth = 0
    for _ in 0..<12 {
        _ = try lab.debugRun(.into, lines: lines, targets: [], limit: 32)
        let s = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
        maxRecursionDepth = max(maxRecursionDepth, s.frames.count)
        if maxRecursionDepth >= 2 { break }
    }
    let atIRQCall = try lab.debugRun(.breakpoint, lines: lines, targets: line27Addrs, limit: 512)
    let beforeIRQSnap = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let overIRQ = try lab.debugRun(.over, lines: lines, targets: [], limit: 128)
    let afterIRQSnap = try lab.debugSnapshot(base: 0x20000000, watches: symbols, lines: lines)
    let recAndIrqOK = atFact.stop == .breakpoint
        && maxRecursionDepth >= 2
        && atIRQCall.stop == .breakpoint
        && beforeIRQSnap.watched[factResult.address] == 6
        && overIRQ.stop == .completed
        && overIRQ.interruptedCount >= 1
        && afterIRQSnap.watched[irqCount.address] == 1
        && lab.activeTemporaryBreakpoints.isEmpty
    try checkCase("stepbp.step.recursion_and_interrupt", source: .firmware, recAndIrqOK,
                  "递归 factorial(3)=6 深度 ≥ 2 与 trigger_irq0 软中断插入均正常完成")

    // 4. 无法安全读取条件时暂停并提示，且保留已有用户断点
    let loopLineAddrs = lines.breakpoints(fileID: fileID)[30] ?? []
    guard !loopLineAddrs.isEmpty else { throw LabFailure("FAIL 缺少第 30 行断点地址") }
    var unsafeTable = DebugBreakpointTable()
    for addr in loopLineAddrs {
        unsafeTable.setUserBreakpoint(at: addr, sourceFileID: fileID, sourceLine: 30,
                                      condition: DebugCondition(watch: DebugWatch(name: "USART1_DR", address: 0x4001_1004),
                                                                comparison: .equal, threshold: 0))
    }
    let condErr = try lab.debugRun(.breakpoint, lines: lines, targets: unsafeTable.userAddresses,
                                   conditions: unsafeTable.userConditions, limit: 64)
    let condErrOK = condErr.stop == .conditionError
        && condErr.conditionNotice != nil
        && condErr.hitBreakpointKind == .user
        && unsafeTable.userAddresses == loopLineAddrs
    try checkCase("stepbp.condition.unreadable_pauses", source: .firmware, condErrOK,
                  "外设 MMIO 危险/不可读条件触发暂停并提示，未丢失用户断点")

    // 5. 达到指令预算后能继续操作，取消令牌立即中止，已有用户断点不丢失
    let preservedUserAddrs = unsafeTable.userAddresses
    let budgetHit = try lab.debugRun(.breakpoint, lines: lines, targets: [entry], limit: 2)
    let afterBudgetStep = try lab.debugRun(.instruction, lines: lines, targets: [], limit: 4)
    let cancelToken = DebugCancellationToken()
    cancelToken.cancel()
    let cancelled = try lab.debugRun(.breakpoint, lines: lines, targets: [entry], limit: 64, cancellation: cancelToken)
    let budgetCancelOK = budgetHit.stop == .limit && budgetHit.steps == 2
        && afterBudgetStep.stop == .completed && afterBudgetStep.steps == 1
        && cancelled.stop == .cancelled && cancelled.steps == 0
        && cancelled.temporaryBreakpointsCleaned
        && unsafeTable.userAddresses == preservedUserAddrs
    try checkCase("stepbp.budget.continue_and_cancel", source: .firmware, budgetCancelOK,
                  "达到指令预算后可继续单步、取消令牌立即中止，已有用户断点不丢失")

    // 6. 断点表用户项与临时项隔离及安全内存读取约束
    var checkTable = DebugBreakpointTable()
    let toggled = checkTable.toggleSourceLine(fileID: fileID, line: 23, lines: lines)
    for addr in toggled { checkTable.setCondition(condAt5, at: addr) }
    checkTable.addTemporaryBreakpoint(at: entry)
    let beforeClearTemp = checkTable.temporaryAddresses
    checkTable.clearTemporaryBreakpoints()
    let tableOK = !toggled.isEmpty
        && beforeClearTemp == [entry]
        && checkTable.temporaryAddresses.isEmpty
        && checkTable.userAddresses == toggled
        && checkTable.userConditions.count == toggled.count
        && DebugCondition.isSafeReadableAddress(0x2000_0000)
        && DebugCondition.isSafeReadableAddress(0x0800_0200)
        && DebugCondition.isSafeReadableAddress(0x1000_0000)
        && !DebugCondition.isSafeReadableAddress(0x2000_0001)
        && !DebugCondition.isSafeReadableAddress(0x4001_1004)
        && !DebugCondition.isSafeReadableAddress(0xE000_ED04)
    try checkCase("stepbp.table.user_vs_temporary_cleanup", source: .derived, tableOK,
                  "用户断点与临时断点严格隔离，清理临时项保留用户断点且条件仅允许安全可读内存")
}

/// v0.27.2 变量、结构体和指针验收：对照固件计算的成员地址与已知内容，验证同名局部变量、空指针、自引用链表、数组越界、已优化变量、读取字节上限与暂停序号编辑校验。
func checkVariablesStructsPointers(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let lines = SourceLines(firmware: firmware)
    let typeIndex = DebugTypeIndex(firmware: firmware)
    let entry = firmware.resetVector & ~1
    guard let entryLoc = lines.lookup(entry) else {
        throw LabFailure("FAIL debug-vars-demo.elf 缺少 DWARF 入口行号")
    }
    let fileID = entryLoc.fileID
    let lineAddrs = lines.breakpoints(fileID: fileID)

    // 停在内层词法块第 65 行 (sum = sum + shadow_val)，此时内外两层同名 shadow_val 与全部全局变量均已初始化
    let innerLineAddrs = lineAddrs[65] ?? []
    guard !innerLineAddrs.isEmpty else {
        throw LabFailure("FAIL 未解析到 debug-vars-demo.c 第 65 行内层词法块地址")
    }
    let hitInner = try lab.debugRun(.breakpoint, lines: lines, targets: innerLineAddrs, limit: 512)
    let innerSnap = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
    let innerEval = try lab.evaluateDebugVariables(typeIndex: typeIndex, pc: innerSnap.pc, registers: innerSnap.registers)

    // 1. 对照固件写入 g_addr_table[0..7] 的真实成员地址与 DWARF 类型索引计算的地址及有符号内容
    guard let addrTableBase = typeIndex.memberAddress(globalName: "g_addr_table", memberPath: []) else {
        throw LabFailure("FAIL DWARF 类型索引缺少 g_addr_table")
    }
    let fwAddrs = try (0..<8).map { try lab.readRAMWord(addrTableBase &+ UInt32($0 * 4)) }
    let expectedPaths: [(String, [String])] = [
        ("g_packet", []),
        ("g_packet", ["temp_c"]),
        ("g_packet", ["flags"]),
        ("g_packet", ["delta"]),
        ("g_packet", ["samples[2]"]),
        ("g_node_a", []),
        ("g_node_b", []),
        ("g_node_a", ["next"])
    ]
    var addrsMatch = true
    for (idx, item) in expectedPaths.enumerated() {
        if typeIndex.memberAddress(globalName: item.0, memberPath: item.1) != fwAddrs[idx] {
            addrsMatch = false
        }
    }
    let packetVar = innerEval.globals.first { $0.name == "g_packet" }
    let tempVar = packetVar?.children.first { $0.name == "temp_c" }
    let flagsVar = packetVar?.children.first { $0.name == "flags" }
    let deltaVar = packetVar?.children.first { $0.name == "delta" }
    let samplesVar = packetVar?.children.first { $0.name == "samples" }
    var packetValuesOK = false
    if case .scalarSigned(-25, _, 16) = tempVar?.state,
       case .scalarUnsigned(0xA501, 16) = flagsVar?.state,
       case .scalarSigned(-123456, _, 32) = deltaVar?.state,
       samplesVar?.children.count == 4,
       case .scalarUnsigned(30, 32) = samplesVar?.children[2].state {
        packetValuesOK = true
    }
    let structOK = hitInner.stop == .breakpoint
        && addrsMatch
        && packetValuesOK
        && packetVar?.isReadOnly == true
        && deltaVar?.address == fwAddrs[3]
    try checkCase("varstypes.struct.member_addresses_and_signed", source: .firmware, structOK,
                  "对照固件计算的 8 项成员地址与 SensorPacket 有符号/数组内容完全一致且默认只读")

    // 2. 验证内层词法块同名局部变量 shadow_val (内层 77、外层 -15 标为 shadowed)
    let shadowLocals = innerEval.locals.filter { $0.name == "shadow_val" }
    var shadowOK = false
    if shadowLocals.count == 2,
       !shadowLocals[0].isShadowed,
       shadowLocals[1].isShadowed,
       case .scalarSigned(77, _, 32) = shadowLocals[0].state,
       case .scalarSigned(-15, _, 32) = shadowLocals[1].state {
        shadowOK = true
    }
    try checkCase("varstypes.locals.shadowed_same_name", source: .firmware, shadowOK,
                  "按当前 PC 与栈帧区分同名局部变量 shadow_val（内层 77，外层 -15 标为遮蔽）")

    // 3. 验证空指针 g_null_ptr 与自引用环形链表 g_node_a -> g_node_b -> g_node_a（停止递归不死循环）
    let nullPtrVar = innerEval.globals.first { $0.name == "g_null_ptr" }
    let nodeAVar = innerEval.globals.first { $0.name == "g_node_a" }
    let nodeANext = nodeAVar?.children.first { $0.name == "next" }
    let derefB = nodeANext?.children.first
    let derefBId = derefB?.children.first { $0.name == "id" }
    let derefBNext = derefB?.children.first { $0.name == "next" }
    var ptrCycleOK = false
    if case .pointer(0, true, false, false) = nullPtrVar?.state,
       nullPtrVar?.children.isEmpty == true,
       case .pointer(let bAddr, false, false, false) = nodeANext?.state,
       bAddr == fwAddrs[6],
       case .scalarSigned(202, _, 32) = derefBId?.state,
       case .pointer(let backAddr, false, true, false) = derefBNext?.state,
       backAddr == fwAddrs[5],
       derefBNext?.children.isEmpty == true {
        ptrCycleOK = true
    }
    try checkCase("varstypes.pointers.null_and_self_cycle", source: .firmware, ptrCycleOK,
                  "空指针不解引用，自引用链表 g_node_a -> g_node_b -> g_node_a 检出循环并安全截断")

    // 4. 验证数组越界与已优化变量均显示不可用，严禁以零值填充
    let uint32TypeID = typeIndex.types.first(where: {
        if case .unsignedInt(32) = $0.value.kind { return true }
        return false
    })?.key ?? -1
    let oobElem = DebugVariableEvaluator.evaluateArrayElement(
        name: "g_packet.samples",
        baseAddress: fwAddrs[4] &- 8,
        elementTypeID: uint32TypeID,
        declaredCount: 4,
        index: 4,
        typeIndex: typeIndex
    ) { addr, count in try lab.debugReadSafeBytes(addr, count: count) }
    let optDesc = DebugVariableDescriptor(
        id: "local:inspect_locals:opt:temp_opt",
        name: "temp_opt",
        typeID: uint32TypeID,
        typeName: "int32_t",
        isGlobal: false,
        location: .optimizedOut(reason: "变量已被编译器优化，无可用寄存器或内存位置")
    )
    let withOpt = try lab.evaluateDebugVariables(
        typeIndex: typeIndex, pc: innerSnap.pc, registers: innerSnap.registers,
        extraVariables: [optDesc]
    )
    let optVar = withOpt.locals.first { $0.name == "temp_opt" }
    let guardsOK = oobElem.state.isUnavailable && oobElem.state.editableUInt32 == nil
        && oobElem.state.displayText.contains("不可用")
        && optVar?.state.isUnavailable == true && optVar?.state.editableUInt32 == nil
        && optVar?.state.displayText.contains("不可用") == true
    try checkCase("varstypes.guards.array_oob_and_optimized_out", source: .derived, guardsOK,
                  "数组越界与已优化变量均返回不可用状态，未用零值填充")

    // 5. 验证读取字节上限与最大递归深度限制
    let tightEval = try lab.evaluateDebugVariables(
        typeIndex: typeIndex, pc: innerSnap.pc, registers: innerSnap.registers,
        limits: DebugEvaluationLimits(maxTotalBytes: 24, maxDepth: 1, maxArrayElements: 4, maxPointerHops: 1)
    )
    let limitsOK = tightEval.bytesRead <= 24 && tightEval.budgetTruncated
        && tightEval.globals.contains(where: { $0.state.isUnavailable || $0.children.contains(where: { $0.state.isUnavailable }) })
    try checkCase("varstypes.limits.byte_budget_and_depth", source: .derived, limitsOK,
                  "单次读取严格受字节预算 (24 B) 与递归深度 (1) 约束并标记截断")

    // 6. 验证编辑变量时校验暂停序号与旧值（正确序号+旧值成功；过期序号或过期旧值均拒绝）
    guard let deltaAddr = deltaVar?.address, let deltaRaw = deltaVar?.state.editableUInt32 else {
        throw LabFailure("FAIL 缺少 g_packet.delta 可编辑字地址")
    }
    let currentSeq = innerSnap.pauseSequence
    var staleSeqRejected = false
    do {
        try lab.editDebugWord(deltaAddr, expected: deltaRaw, value: 0x0000_0042, expectedPauseSequence: currentSeq + 99)
    } catch {
        staleSeqRejected = true
    }
    var staleValRejected = false
    do {
        try lab.editDebugWord(deltaAddr, expected: deltaRaw ^ 1, value: 0x0000_0042, expectedPauseSequence: currentSeq)
    } catch {
        staleValRejected = true
    }
    try lab.editDebugWord(deltaAddr, expected: deltaRaw, value: UInt32(bitPattern: -999), expectedPauseSequence: currentSeq)
    let afterEditEval = try lab.evaluateDebugVariables(typeIndex: typeIndex, pc: innerSnap.pc, registers: innerSnap.registers)
    let editedDelta = afterEditEval.globals.first { $0.name == "g_packet" }?.children.first { $0.name == "delta" }
    var editVerified = false
    if case .scalarSigned(-999, _, 32) = editedDelta?.state { editVerified = true }
    let editOK = staleSeqRejected && staleValRejected && editVerified
    try checkCase("varstypes.edit.pause_sequence_and_stale_value", source: .firmware, editOK,
                  "编辑变量时严格校验暂停序号与旧值，过期写入被拒且合法写入成功读回 -999")
}

/// v0.27.3 调用栈与反汇编验收：三级函数调用、递归、普通中断、PSP 任务切换、损坏栈指针停止、缺元数据推测上限与防数据区误判、混合宽度无源码单步及双向定位。
func checkCallStackAndDisassembly(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let lines = SourceLines(firmware: firmware)
    let functions = DebugFunctionIndex(firmware: firmware)
    guard let fnL3 = functions.functions.first(where: { $0.name == "level3_leaf" }),
          let fnRec = functions.functions.first(where: { $0.name == "recurse_sum" }),
          let fnIrqW = functions.functions.first(where: { $0.name == "irq_worker" }),
          let fnPendSV = functions.functions.first(where: { $0.name == "pendsv_handler" }),
          let fnNoSrc = functions.functions.first(where: { $0.name == "mixed_nosource_entry" }),
          let fnL1 = functions.functions.first(where: { $0.name == "level1_top" }) else {
        throw LabFailure("FAIL debug-stack-demo.elf 缺少预期函数符号")
    }

    // 1. 三级函数调用 (reset -> level1_top -> level2_mid -> level3_leaf) 与递归调用 (recurse_sum 深度 ≥ 3)
    let l3Body = fnL3.startAddress &+ UInt32(fnL3.prologue?.prologueBytes ?? 0)
    let hitL3 = try lab.debugRun(.breakpoint, lines: lines, targets: [l3Body], limit: 256)
    let snapL3 = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
    let csL3 = try lab.unwindCallStack(registers: snapL3.registers, functionIndex: functions, lines: lines)
    let namesL3 = csL3.frames.compactMap(\.functionName)
    let threeLevelOK = hitL3.stop == .breakpoint
        && namesL3.count >= 4
        && namesL3[0] == "level3_leaf"
        && namesL3[1] == "level2_mid"
        && namesL3[2] == "level1_top"
        && namesL3[3] == "reset"
        && csL3.frames.dropFirst().allSatisfy { $0.confidence == .verified }

    // 继续运行到第 3 层递归 recurse_sum(1)
    let recBody = fnRec.startAddress &+ UInt32(fnRec.prologue?.prologueBytes ?? 0)
    var maxRecFrames = 0
    for _ in 0..<4 {
        let hitRec = try lab.debugRun(.breakpoint, lines: lines, targets: [recBody], limit: 256)
        guard hitRec.stop == .breakpoint else { break }
        let snapRec = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
        let csRec = try lab.unwindCallStack(registers: snapRec.registers, functionIndex: functions, lines: lines)
        let recCount = csRec.frames.filter { $0.functionName == "recurse_sum" }.count
        maxRecFrames = max(maxRecFrames, recCount)
        if maxRecFrames >= 3 { break }
    }
    try checkCase("callstack.three_level_and_recursion", source: .firmware,
                  threeLevelOK && maxRecFrames >= 3,
                  "三级调用链 (level3_leaf→level2_mid→level1_top→reset) 与递归 (recurse_sum 深度 \(maxRecFrames)) 帧核对通过")

    // 2. 普通中断现场：停在 irq_worker，核对经 irq0_handler 与 MSP 异常栈帧返回 reset
    let irqWBody = fnIrqW.startAddress &+ UInt32(fnIrqW.prologue?.prologueBytes ?? 0)
    let hitIrq = try lab.debugRun(.breakpoint, lines: lines, targets: [irqWBody], limit: 512)
    let snapIrq = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
    let csIrq = try lab.unwindCallStack(registers: snapIrq.registers, functionIndex: functions, lines: lines)
    let namesIrq = csIrq.frames.compactMap(\.functionName)
    let hasIrqExcFrame = csIrq.frames.contains { $0.confidence == .exceptionFrame && $0.stackKind == .msp }
    let irqOK = hitIrq.stop == .breakpoint
        && csIrq.activeStack == .msp
        && namesIrq.contains("irq_worker")
        && namesIrq.contains("irq0_handler")
        && namesIrq.contains("reset")
        && hasIrqExcFrame
    try checkCase("callstack.irq_msp_exception_frame", source: .firmware, irqOK,
                  "普通中断现场核对 irq_worker→irq0_handler→[MSP 异常栈帧]→reset")

    // 3. 混合宽度指令与无源码区域单步、已验证指令边界反汇编与双向源码定位
    let hitNoSrc = try lab.debugRun(.breakpoint, lines: lines, targets: [fnNoSrc.startAddress], limit: 512)
    let snapNoSrc1 = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
    let disNoSrc = try lab.disassembleVerifiedWindow(pc: snapNoSrc1.pc, functionIndex: functions, lines: lines)
    let has16 = disNoSrc.rows.contains { $0.width == 2 }
    let has32 = disNoSrc.rows.contains { $0.width == 4 }
    var steppedPCs: [UInt32] = [snapNoSrc1.pc]
    for _ in 0..<4 {
        let st = try lab.debugRun(.instruction, lines: lines, targets: [], limit: 4)
        if st.stop == .completed { steppedPCs.append(st.pc) }
    }
    let widthsObserved = Set(zip(steppedPCs, steppedPCs.dropFirst()).map { Int($1 &- $0) })
    let disL1 = try lab.disassembleVerifiedWindow(pc: fnL1.startAddress, functionIndex: functions, lines: lines)
    let l1FirstRow = disL1.rows.first { $0.sourceLocation != nil }
    let bidirOK: Bool
    if let row = l1FirstRow, let loc = row.sourceLocation {
        let backRows = disL1.rows(forFileID: loc.fileID, line: loc.line)
        let backLoc = disL1.sourceLocation(forAddress: row.instruction.address)
        bidirOK = backRows.contains { $0.instruction.address == row.instruction.address } && backLoc == loc
    } else {
        bidirOK = false
    }
    let disasmOK = hitNoSrc.stop == .breakpoint
        && disNoSrc.currentRow?.instruction.address == fnNoSrc.startAddress
        && !disNoSrc.hasSourceCoverage
        && has16 && has32
        && widthsObserved.contains(2) && widthsObserved.contains(4)
        && bidirOK
    try checkCase("callstack.disasm_verified_boundary_and_nosource_step", source: .firmware, disasmOK,
                  "混合 16/32 位无源码区域从已验证边界反汇编并完成单步，源码区支持双向定位")

    // 4. 任务切换现场：切换至 PSP 后触发 PendSV，停在 pendsv_handler (MSP)，经 EXC_RETURN=0xFFFFFFFD 展开至 PSP 任务栈 task_worker -> task_entry -> reset
    let pendsvBody = fnPendSV.startAddress &+ UInt32(fnPendSV.prologue?.prologueBytes ?? 0)
    let hitPendSV = try lab.debugRun(.breakpoint, lines: lines, targets: [pendsvBody], limit: 512)
    let snapPendSV = try lab.debugSnapshot(base: 0x2000_0000, lines: lines)
    let csPendSV = try lab.unwindCallStack(registers: snapPendSV.registers, functionIndex: functions, lines: lines)
    let namesPendSV = csPendSV.frames.compactMap(\.functionName)
    let hasPSPExc = csPendSV.frames.contains {
        $0.confidence == .exceptionFrame && $0.stackKind == .psp && (($0.excReturn ?? 0) & 0x4) != 0
    }
    let pendsvOK = hitPendSV.stop == .breakpoint
        && csPendSV.activeStack == .msp
        && hasPSPExc
        && namesPendSV.contains("pendsv_handler")
        && namesPendSV.contains("task_worker")
        && namesPendSV.contains("task_entry")
    try checkCase("callstack.psp_task_switch_pendsv", source: .firmware, pendsvOK,
                  "任务切换现场经 MSP/PendSV 与 EXC_RETURN 异常栈帧恢复 PSP 任务调用链")

    // 5. 损坏的栈指针立即停止展开（0、未对齐、外设 MMIO 越界）
    var corruptedStopOK = true
    for badSP: UInt32 in [0x0000_0000, 0x2001_FFF1, 0x4001_1004] {
        var regs = snapL3.registers
        regs["SP"] = badSP
        regs["MSP"] = badSP
        let csBad = DebugCallStackUnwinder.unwind(
            registers: regs, functionIndex: functions, lines: lines
        ) { _, _ in [] }
        if case .corruptedStackPointer(let addr, _) = csBad.stopReason, addr == badSP, csBad.frames.count == 1 {
            continue
        }
        corruptedStopOK = false
    }
    try checkCase("callstack.corrupted_sp_stops_unwind", source: .derived, corruptedStopOK,
                  "零值、未对齐与越界栈指针均立即停止展开并返回单帧诊断")

    // 6. 缺元数据时限制推测深度、单独标注候选帧，且严禁将数据区诱饵当作调用链
    let noMetaIndex = functions.strippingFunctionMetadata()
    let decoyRejected = !functions.isValidReturnSite(0x2000_0101)
        && !functions.isValidReturnSite(0x2000_0201)
        && !functions.isValidReturnSite(0x0800_0005)
        && !functions.isValidReturnSite(0xDEAD_BEEF)
    let validRet1 = (csL3.frames.dropFirst().first?.pc ?? 0) &+ 5
    let validRet2 = (csL3.frames.dropFirst(2).first?.pc ?? 0) &+ 5
    let validRet3 = (csL3.frames.dropFirst(3).first?.pc ?? 0) &+ 5
    let mockStack: [UInt32] = [0x2000_0101, 0x0800_0005, validRet1, 0xDEAD_BEEF, validRet2, validRet3, validRet1]
    let csSpec = DebugCallStackUnwinder.unwind(
        registers: ["PC": fnNoSrc.startAddress, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "LR": 0, "XPSR": 0],
        functionIndex: noMetaIndex,
        lines: nil,
        limits: DebugUnwindLimits(maxFrames: 16, maxSpeculativeDepth: 2, maxStackScanBytes: 64)
    ) { _, count in Array(mockStack.prefix(count)) }
    let candidates = csSpec.frames.filter { $0.confidence == .candidate }
    let specLimitOK: Bool
    if case .speculativeLimitReached(2) = csSpec.stopReason {
        specLimitOK = candidates.count == 2 && csSpec.speculativeCount == 2
            && candidates.allSatisfy { functions.isExecutableCode($0.pc) }
    } else {
        specLimitOK = false
    }
    try checkCase("callstack.speculative_limit_and_no_data_as_chain", source: .derived,
                  decoyRejected && specLimitOK,
                  "缺元数据时严格限制推测深度并单独标注候选帧，拒绝把数据区与向量表当调用链")
}

/// v0.28.0 寄存器浏览验收：F407/F103 独立分层索引、多窗口去重批量读、危险项仅历史镜像、未映射禁总线访问，及开启多窗口反复刷新前后 UART 收包、ADC 完成标志与 FIFO 深度一致。
func checkRegisterBrowser(install: RenodeInstallation, firmware: Firmware) throws {
    let f407 = RegisterCatalogIndex.f407
    let f103 = RegisterCatalogIndex.f103

    // 1. F407 与 F103 使用完全独立描述，且覆盖现有 Register.all
    let legacyCovered = Register.all.allSatisfy { f407.register(at: $0.address)?.name == $0.name }
    let independentOK = legacyCovered
        && f407.chip == .xyd407 && f103.chip == .mini103
        && f407.register(named: "GPIOA_MODER")?.address == 0x4002_0000
        && f103.register(named: "GPIOA_CRL")?.address == 0x4001_0800
        && f103.register(named: "GPIOA_MODER") == nil
        && f407.register(named: "AFIO_MAPR") == nil
        && f103.register(named: "AFIO_MAPR")?.address == 0x4001_0004
        && f407.register(named: "RCC_CR")?.address == 0x4002_3800
        && f103.register(named: "RCC_CR")?.address == 0x4002_1000
        && f407.register(named: "USART1_DR")?.address == 0x4001_1004
        && f103.register(named: "USART1_DR")?.address == 0x4001_3804
        && f407.register(named: "ADC1_DR")?.address == 0x4001_204C
        && f103.register(named: "ADC1_DR")?.address == 0x4001_244C
        && f407.register(named: "USART1_DR")?.isHazardousRead == true
        && f407.register(named: "ADC1_DR")?.isHazardousRead == true
        && f407.register(named: "SDIO_FIFO")?.isHazardousRead == true
        && f407.register(named: "SysTick_CTRL")?.isHazardousRead == true
        && f407.register(named: "GPIOC_BSRR")?.access == .writeOnly
    try checkCase("regbrowse.hierarchy.f407_and_f103_independent", source: .derived, independentOK,
                  "F407 与 F103 独立按芯片/外设/寄存器分层描述并标注宽度、访问属性与读副作用")

    // 2. 多窗口重复地址去重（只采一次）、危险项仅走历史镜像、未映射区域零总线访问
    let unmapped1: UInt32 = 0x4002_F000
    let unmapped2: UInt32 = 0x5006_0000
    let f103OnlyGPIOA: UInt32 = 0x4001_0800
    let multiReqs = [
        RegisterRefreshRequest(windowID: "win-1", addresses: [
            0x4002_0800, 0x4002_0814, 0x4001_1004, 0x4001_204C, unmapped1
        ]),
        RegisterRefreshRequest(windowID: "win-2", addresses: [
            0x4002_0800, 0x4001_1008, 0x4001_1004, 0x4001_2C80, unmapped2, f103OnlyGPIOA
        ]),
        RegisterRefreshRequest(windowID: "win-3", addresses: [
            0x4002_0814, 0x4001_1008, 0xE000_E010, 0x4002_0818, unmapped1
        ])
    ]
    var recordedBusAddrs: [UInt32] = []
    let mirrorSeed: [UInt32: UInt32] = [
        0x4001_1004: 0x0041,
        0x4001_204C: 0x0A55,
        0x4001_2C80: 0x1234_5678
    ]
    let mockRes = try RegisterRefreshCoordinator.execute(
        requests: multiReqs, catalog: f407, mirror: mirrorSeed
    ) { addrs in
        recordedBusAddrs.append(contentsOf: addrs)
        return addrs.map { $0 & 0xFFFF }
    }
    let dedupOK = mockRes.plan.windowCount == 3
        && mockRes.plan.safeReadAddresses == [0x4002_0800, 0x4002_0814, 0x4001_1008]
        && recordedBusAddrs == [0x4002_0800, 0x4002_0814, 0x4001_1008]
        && mockRes.busReadCount == 3
        && mockRes.plan.deduplicatedCount == 5
        && Set(mockRes.plan.hazardousMirrorAddresses) == Set([0x4001_1004, 0x4001_204C, 0x4001_2C80, 0xE000_E010, 0x4002_0818])
        && Set(mockRes.plan.unmappedSkippedAddresses) == Set([unmapped1, unmapped2, f103OnlyGPIOA])
        && mockRes.mirrorValues[0x4001_1004] == 0x0041
        && mockRes.mirrorValues[0x4001_204C] == 0x0A55
        && mockRes.mirrorValues[0x4001_2C80] == 0x1234_5678
        && !recordedBusAddrs.contains(0x4001_1004)
        && !recordedBusAddrs.contains(0x4001_204C)
        && !recordedBusAddrs.contains(0x4001_2C80)
        && !recordedBusAddrs.contains(unmapped1)
        && !recordedBusAddrs.contains(f103OnlyGPIOA)
    try checkCase("regbrowse.multiwindow.dedup_and_unmapped_guard", source: .derived, dedupOK,
                  "三窗口重复地址只采一次 (3 次总线读/去重 5 次)，危险项走镜像且未映射区零访问")

    // 3. 真实固件会话：开启多窗口反复刷新前后，比较 UART 收包完全一致
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 15)
    _ = try lab.snapshot() // 排空启动字节
    let probeBytes = Data([0x41, 0x42, 0x43, 0x44])
    try lab.send(probeBytes, uart: 1)
    try lab.advance(milliseconds: 20)
    let beforeUART = try lab.snapshot().uart[0]

    let uartGroup = f407.peripheral(named: "USART1")?.registers ?? []
    let uart2Group = f407.peripheral(named: "USART2")?.registers ?? []
    let multiWindowUART = [
        RegisterRefreshRequest(windowID: "win-uart-a", registers: uartGroup),
        RegisterRefreshRequest(windowID: "win-uart-b", registers: uartGroup + uart2Group),
        RegisterRefreshRequest(windowID: "win-uart-c", addresses: [0x4001_1000, 0x4001_1004, 0x4001_1008, unmapped1])
    ]
    try lab.send(probeBytes, uart: 1)
    var uartBatchSafe = true
    for _ in 0..<5 {
        let res = try lab.readRegisterBatch(requests: multiWindowUART, chip: .xyd407, mirror: mirrorSeed)
        if res.plan.safeReadAddresses.contains(0x4001_1004) || res.plan.safeReadAddresses.contains(0x4001_1000) || res.plan.safeReadAddresses.contains(unmapped1) {
            uartBatchSafe = false
        }
    }
    try lab.advance(milliseconds: 20)
    let afterUART = try lab.snapshot().uart[0]
    try checkCase("regbrowse.uart.rx_packet_preserved", source: .firmware,
                  beforeUART == probeBytes && afterUART == probeBytes && uartBatchSafe,
                  "开启多窗口反复刷新 5 轮前后，USART1 收包均为 ABCD 且零丢失")

    // 4. 开启多窗口反复刷新前后，比较 ADC1_SR 完成标志与配置寄存器完全一致且禁读 ADC1_DR
    let adcRegs = f407.peripheral(named: "ADC1")?.registers ?? []
    let adcBefore = try lab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "adc-base", addresses: [0x4001_2000, 0x4001_2004, 0x4001_2008])],
        chip: .xyd407
    )
    let multiWindowADC = [
        RegisterRefreshRequest(windowID: "win-adc-1", registers: adcRegs),
        RegisterRefreshRequest(windowID: "win-adc-2", registers: adcRegs)
    ]
    var adcLast = adcBefore
    var adcDrSkipped = true
    for _ in 0..<5 {
        adcLast = try lab.readRegisterBatch(requests: multiWindowADC, chip: .xyd407, mirror: mirrorSeed)
        if adcLast.plan.safeReadAddresses.contains(0x4001_204C) || !adcLast.plan.hazardousMirrorAddresses.contains(0x4001_204C) {
            adcDrSkipped = false
        }
    }
    let adcFlagOK = adcDrSkipped
        && adcLast.freshValues[0x4001_2000] == adcBefore.freshValues[0x4001_2000]
        && adcLast.freshValues[0x4001_2004] == adcBefore.freshValues[0x4001_2004]
        && adcLast.freshValues[0x4001_2008] == adcBefore.freshValues[0x4001_2008]
        && adcLast.mirrorValues[0x4001_204C] == 0x0A55
    try checkCase("regbrowse.adc.eoc_flag_preserved", source: .firmware, adcFlagOK,
                  "多窗口反复刷新前后 ADC1_SR (EOC) 与控制寄存器未受扰动，ADC1_DR 仅走历史镜像")

    // 5. 开启多窗口反复刷新前后，比较 SDIO FIFO 深度与状态完全一致且禁读 SDIO_FIFO
    let sdioRegs = f407.peripheral(named: "SDIO")?.registers ?? []
    let fifoBefore = try lab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "fifo-base", addresses: [0x4001_2C30, 0x4001_2C34])],
        chip: .xyd407
    )
    let multiWindowFIFO = [
        RegisterRefreshRequest(windowID: "win-sdio-1", registers: sdioRegs),
        RegisterRefreshRequest(windowID: "win-sdio-2", addresses: [0x4001_2C30, 0x4001_2C34, 0x4001_2C80, unmapped2])
    ]
    var fifoLast = fifoBefore
    var fifoGuarded = true
    for _ in 0..<5 {
        fifoLast = try lab.readRegisterBatch(requests: multiWindowFIFO, chip: .xyd407, mirror: mirrorSeed)
        if fifoLast.plan.safeReadAddresses.contains(0x4001_2C80) || !fifoLast.plan.hazardousMirrorAddresses.contains(0x4001_2C80) || !fifoLast.plan.unmappedSkippedAddresses.contains(unmapped2) {
            fifoGuarded = false
        }
    }
    let fifoOK = fifoGuarded
        && fifoLast.freshValues[0x4001_2C30] == fifoBefore.freshValues[0x4001_2C30]
        && fifoLast.freshValues[0x4001_2C34] == fifoBefore.freshValues[0x4001_2C34]
        && fifoLast.mirrorValues[0x4001_2C80] == 0x1234_5678
    try checkCase("regbrowse.fifo.depth_preserved", source: .mixed, fifoOK,
                  "多窗口反复刷新前后 SDIO_DCOUNT/STA FIFO 深度一致，SDIO_FIFO 禁止总线读取")

    // 6. F103 独立目录拒绝 F407 专有地址发起总线访问，并对 F103 危险项走镜像
    var f103BusAddrs: [UInt32] = []
    let f103Reqs = [
        RegisterRefreshRequest(windowID: "f103-w1", addresses: [
            0x4001_0800, // F103 GPIOA_CRL (安全)
            0x4001_3804, // F103 USART1_DR (危险)
            0x4001_244C, // F103 ADC1_DR (危险)
            0x4002_0000, // F407 GPIOA_MODER (F103 上是 DMA1_ISR，验证不混淆)
            0x4002_3830, // F407 RCC_AHB1ENR (F103 未映射)
            0x4001_3C00  // F407 EXTI_IMR (F103 未映射)
        ]),
        RegisterRefreshRequest(windowID: "f103-w2", addresses: [0x4001_0800, 0x4001_0004])
    ]
    let f103Res = try RegisterRefreshCoordinator.execute(
        requests: f103Reqs, catalog: f103, mirror: [0x4001_3804: 0x005A, 0x4001_244C: 0x07FF]
    ) { addrs in
        f103BusAddrs.append(contentsOf: addrs)
        return addrs.map { $0 & 0xFFFF }
    }
    let f103OK = f103.register(at: 0x4002_0000)?.name == "DMA1_ISR"
        && f407.register(at: 0x4002_0000)?.name == "GPIOA_MODER"
        && Set(f103Res.plan.unmappedSkippedAddresses) == Set([0x4002_3830, 0x4001_3C00])
        && Set(f103Res.plan.hazardousMirrorAddresses) == Set([0x4001_3804, 0x4001_244C])
        && f103Res.plan.deduplicatedCount == 1
        && f103BusAddrs == [0x4001_0800, 0x4002_0000, 0x4001_0004]
        && f103Res.mirrorValues[0x4001_3804] == 0x005A
        && f103Res.mirrorValues[0x4001_244C] == 0x07FF
    try checkCase("regbrowse.f103.unmapped_and_mirror_isolation", source: .derived, f103OK,
                  "F103 独立目录隔离 F407 专有未映射地址（0x40023830/0x40013C00）并对 F103 危险项仅显镜像")
}

/// v0.28.1 中文位域说明验收：零值/最大合法值/保留编码、跨位提取、只写与写一清零说明、USART/TIM/ADC/DMA 时钟树联动、未核实字段保留原始值不猜测及 F407/F103 芯片范围独立。
func checkRegisterBitfields(install: RenodeInstallation, firmware: Firmware) throws {
    let f407 = RegisterCatalogIndex.f407
    let f103 = RegisterCatalogIndex.f103
    let clk407 = RegisterBitfieldCatalog.defaultClockTree(for: .xyd407)
    let clk103 = RegisterBitfieldCatalog.defaultClockTree(for: .mini103)

    // 1. 零值、最大合法值与保留编码检查（同时核对始终保留原始十六进制值）
    let pllDesc = f407.register(named: "RCC_PLLCFGR")!
    let cfgrDesc = f407.register(named: "RCC_CFGR")!
    let tim1Cr1Desc = f407.register(named: "TIM1_CR1")!
    let dma2S0CrDesc = f407.register(named: "DMA2_S0CR")!
    let sqr1Desc = f407.register(named: "ADC1_SQR1")!

    let pllZero = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: 0x0000_0000, clockTree: clk407)
    let pllMaxLegal = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: (15 << 24) | (1 << 22) | (3 << 16) | (432 << 6) | 63, clockTree: clk407)
    let pllReserved = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: (1 << 24) | (500 << 6) | 1, clockTree: clk407)
    let cfgrZero = RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x0000_0000, clockTree: clk407)
    let cfgrMaxLegal = RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x0000_0002, clockTree: clk407)
    let cfgrReserved = RegisterBitfieldCatalog.decode(descriptor: cfgrDesc, value: 0x0000_0003, clockTree: clk407)
    let ckdReserved = RegisterBitfieldCatalog.decode(descriptor: tim1Cr1Desc, value: 0x0300, clockTree: clk407)
    let dmaReserved = RegisterBitfieldCatalog.decode(descriptor: dma2S0CrDesc, value: (3 << 13) | (3 << 6), clockTree: clk407)
    let sqr1Zero = RegisterBitfieldCatalog.decode(descriptor: sqr1Desc, value: 0x0000_0000, clockTree: clk407)
    let sqr1MaxLegal = RegisterBitfieldCatalog.decode(descriptor: sqr1Desc, value: (15 << 20) | 18, clockTree: clk407)
    let sqr1Reserved = RegisterBitfieldCatalog.decode(descriptor: sqr1Desc, value: 19, clockTree: clk407)

    let boundaryOK = pllZero.rawHex == "0x00000000"
        && pllZero.field(named: "PLLM")?.isReserved == true
        && pllZero.field(named: "PLLN")?.isReserved == true
        && pllZero.field(named: "PLLQ")?.isReserved == true
        && pllMaxLegal.field(named: "PLLM")?.state == .valid
        && pllMaxLegal.field(named: "PLLN")?.state == .valid
        && pllMaxLegal.field(named: "PLLQ")?.state == .valid
        && pllReserved.field(named: "PLLM")?.isReserved == true
        && pllReserved.field(named: "PLLN")?.isReserved == true
        && pllReserved.field(named: "PLLQ")?.isReserved == true
        && cfgrZero.field(named: "SW")?.state == .valid
        && cfgrMaxLegal.field(named: "SW")?.state == .valid
        && cfgrReserved.field(named: "SW")?.isReserved == true
        && ckdReserved.field(named: "CKD")?.isReserved == true
        && dmaReserved.field(named: "DIR")?.isReserved == true
        && dmaReserved.field(named: "MSIZE")?.isReserved == true
        && sqr1Zero.field(named: "SQ13")?.state == .valid
        && sqr1MaxLegal.field(named: "SQ13")?.state == .valid
        && sqr1MaxLegal.field(named: "L")?.state == .valid
        && sqr1Reserved.field(named: "SQ13")?.isReserved == true
    try checkCase("regbit.boundary.zero_max_reserved", source: .derived, boundaryOK,
                  "零值、最大合法值与保留编码均准确识别，并全程保留原始十六进制值")

    // 2. 跨字节/跨半字节位段提取核对
    let brrDesc = f407.register(named: "USART1_BRR")!
    let brrVal: UInt32 = (0x2D9 << 4) | 0xA // 0x2D9A: Mantissa=729 (跨 bit 4..15), Fraction=10
    let brrRep = RegisterBitfieldCatalog.decode(descriptor: brrDesc, value: brrVal, clockTree: clk407)
    let pllNVal: UInt32 = (7 << 24) | (1 << 22) | (336 << 6) | 25
    let pllNRep = RegisterBitfieldCatalog.decode(descriptor: pllDesc, value: pllNVal, clockTree: clk407)
    let sqr3Desc = f407.register(named: "ADC1_SQR3")!
    let sqr3Val: UInt32 = 10 | (11 << 5) | (18 << 10) | (5 << 15)
    let sqr3Rep = RegisterBitfieldCatalog.decode(descriptor: sqr3Desc, value: sqr3Val, clockTree: clk407)
    let dma2S7CrDesc = f407.register(named: "DMA2_S7CR")!
    let dma2S7Val: UInt32 = (4 << 25) | (1 << 10) | (1 << 6) | 1
    let dma2S7Rep = RegisterBitfieldCatalog.decode(descriptor: dma2S7CrDesc, value: dma2S7Val, clockTree: clk407)

    let crossBitOK = brrRep.rawHex == "0x2D9A"
        && brrRep.field(named: "DIV_Mantissa")?.rawValue == 0x2D9
        && brrRep.field(named: "DIV_Fraction")?.rawValue == 0xA
        && pllNRep.field(named: "PLLN")?.rawValue == 336
        && pllNRep.field(named: "PLLM")?.rawValue == 25
        && pllNRep.field(named: "PLLQ")?.rawValue == 7
        && sqr3Rep.field(named: "SQ1")?.rawValue == 10
        && sqr3Rep.field(named: "SQ2")?.rawValue == 11
        && sqr3Rep.field(named: "SQ3")?.rawValue == 18
        && sqr3Rep.field(named: "SQ4")?.rawValue == 5
        && dma2S7Rep.field(named: "CHSEL")?.rawValue == 4
    try checkCase("regbit.extract.cross_bit_fields", source: .derived, crossBitOK,
                  "跨字节与跨半字节位段（BRR Mantissa[15:4]、PLLN[14:6]、SQR3 SQ2/SQ3/SQ4、CHSEL[27:25]）提取精确无误")

    // 3. 只写 (w) 与写一清零 (rc_w1) 访问规则与中文说明核对
    let bsrrRep = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "GPIOC_BSRR")!, value: 0x0010_0000, clockTree: clk407)
    let lifcrRep = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "DMA2_LIFCR")!, value: 0x0000_0030, clockTree: clk407)
    let extiPrRep = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "EXTI_PR")!, value: 0x0000_0005, clockTree: clk407)
    let canMsrRep = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "CAN1_MSR")!, value: 0x0000_0004, clockTree: clk407)
    let f103BrrRep = RegisterBitfieldCatalog.decode(descriptor: f103.register(named: "GPIOA_BRR")!, value: 0x0001, clockTree: clk103)
    let f103IfcrRep = RegisterBitfieldCatalog.decode(descriptor: f103.register(named: "DMA1_IFCR")!, value: 0x0002, clockTree: clk103)

    let accessRulesOK = bsrrRep.field(named: "BR")?.descriptor.access == .w
        && bsrrRep.field(named: "BS")?.descriptor.access == .w
        && BitfieldAccessRule.w.ruleNote.contains("只写")
        && lifcrRep.field(named: "CTCIF0")?.descriptor.access == .w
        && f103BrrRep.field(named: "BR")?.descriptor.access == .w
        && f103IfcrRep.field(named: "CTCIF1")?.descriptor.access == .w
        && extiPrRep.field(named: "PR0")?.descriptor.access == .rc_w1
        && extiPrRep.field(named: "PR2")?.rawValue == 1
        && canMsrRep.field(named: "ERRI")?.descriptor.access == .rc_w1
        && BitfieldAccessRule.rc_w1.ruleNote.contains("写一清零")
        && BitfieldAccessRule.rc_w1.ruleNote.contains("避免读-改-写")
    try checkCase("regbit.access.wo_and_rc_w1_rules", source: .derived, accessRulesOK,
                  "只写 (BSRR/BRR/IFCR) 与写一清零 (EXTI_PR/CAN1_MSR) 访问规则与防误清说明完整")

    // 4. USART 波特率、TIM 分频、ADC 序列、DMA 请求映射与当前时钟树联动（含实测固件采样联动）
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 15)
    let liveBatch = try lab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "bitfield-probe", addresses: [
            0x4002_3800, 0x4002_3804, 0x4002_3808, // RCC_CR/PLLCFGR/CFGR
            0x4001_1008, 0x4001_100C               // USART1_BRR/CR1
        ])],
        chip: .xyd407
    )
    let liveClock = ClockTree(
        cr: liveBatch.freshValues[0x4002_3800] ?? ClockTree.resetCR,
        pllcfgr: liveBatch.freshValues[0x4002_3804] ?? ClockTree.resetPLLCFGR,
        cfgr: liveBatch.freshValues[0x4002_3808] ?? 0
    )
    let liveBrrVal = liveBatch.freshValues[0x4001_1008] ?? 0
    let liveUartRep = RegisterBitfieldCatalog.decode(
        descriptor: f407.register(named: "USART1_BRR")!,
        value: liveBrrVal,
        allValues: liveBatch.freshValues,
        clockTree: liveClock
    )

    // 168 MHz 时钟树下四类联动
    let uart115200 = RegisterBitfieldCatalog.decode(
        descriptor: f407.register(named: "USART1_BRR")!,
        value: 0x02D9, // 84 MHz / 729 ≈ 115226 bps
        allValues: [f407.register(named: "USART1_CR1")!.address: 0x200C],
        clockTree: clk407
    )
    let tim2Psc = RegisterBitfieldCatalog.decode(
        descriptor: f407.register(named: "TIM2_PSC")!,
        value: 83,
        allValues: [
            f407.register(named: "TIM2_ARR")!.address: 999,
            f407.register(named: "TIM2_CR1")!.address: 1
        ],
        clockTree: clk407
    )
    let adcSeq = RegisterBitfieldCatalog.decode(
        descriptor: f407.register(named: "ADC1_SQR3")!,
        value: 10 | (11 << 5),
        allValues: [
            f407.register(named: "ADC1_SQR1")!.address: 1 << 20, // L=1 => 2 路
            f407.register(named: "ADC_COMMON_CCR")!.address: 1 << 16 // ADCPRE=1 => /4 (21 MHz)
        ],
        clockTree: clk407
    )
    let dmaUsart1Tx = RegisterBitfieldCatalog.decode(
        descriptor: dma2S7CrDesc,
        value: (4 << 25) | (1 << 6) | 1,
        clockTree: clk407
    )
    let f103DmaCh4 = RegisterBitfieldCatalog.decode(
        descriptor: f103.register(named: "DMA1_CCR4")!,
        value: (1 << 4) | 1,
        clockTree: clk103
    )

    let linkageOK = liveUartRep.linkage?.category == "USART 波特率"
        && uart115200.linkage?.summary.contains("115226") == true
        && tim2Psc.linkage?.category == "TIM 分频与周期"
        && tim2Psc.linkage?.summary.contains("1000.00 µs") == true
        && adcSeq.linkage?.category == "ADC 转换序列"
        && adcSeq.linkage?.summary.contains("21.00 MHz") == true
        && adcSeq.linkage?.summary.contains("IN10 → IN11") == true
        && dmaUsart1Tx.linkage?.category == "DMA 请求映射"
        && dmaUsart1Tx.linkage?.summary.contains("USART1_TX") == true
        && f103DmaCh4.linkage?.summary.contains("USART1_TX") == true
    try checkCase("regbit.linkage.clock_tree_usart_tim_adc_dma", source: .mixed, linkageOK,
                  "USART 波特率、TIM 分频周期、ADC 序列/ADCCLK 与 DMA 请求映射均与当前时钟树联动")

    // 5. 未核实寄存器与未核实非零位段仅展示原始十六进制值与「未核实」标记，严禁猜测含义
    let unverifiedRegDesc = f407.register(named: "SDIO_STA")!
    let unverifiedRep = RegisterBitfieldCatalog.decode(descriptor: unverifiedRegDesc, value: 0x0010_0040, clockTree: clk407)
    let rccCrUncovered = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "RCC_CR")!, value: 0x8000_0083, clockTree: clk407)

    let unverifiedOK = !unverifiedRep.isFullyVerified
        && unverifiedRep.fields.isEmpty
        && unverifiedRep.rawHex == "0x00100040"
        && unverifiedRep.unverifiedRegions.count == 1
        && unverifiedRep.unverifiedRegions[0].isUnverified
        && unverifiedRep.unverifiedRegions[0].decodedText.contains("未核实")
        && unverifiedRep.unverifiedRegions[0].decodedText.contains("0x00100040")
        && !rccCrUncovered.isFullyVerified
        && rccCrUncovered.unverifiedRegions.count == 1
        && rccCrUncovered.unverifiedRegions[0].isUnverified
        && rccCrUncovered.unverifiedRegions[0].rawValue == 0x8000_0000
    try checkCase("regbit.unverified.raw_hex_no_guess", source: .derived, unverifiedOK,
                  "未确认寄存器与未覆盖非零位段均明确标为「未核实」并展示原始十六进制值，不猜测含义")

    // 6. 芯片适用范围隔离（F407 与 F103 位域及手册依据各自独立）
    let f407Cr1 = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "USART1_CR1")!, value: 0xA00C, clockTree: clk407)
    let f103Cr1 = RegisterBitfieldCatalog.decode(descriptor: f103.register(named: "USART1_CR1")!, value: 0x200C, clockTree: clk103)
    let f103Crl = RegisterBitfieldCatalog.decode(descriptor: f103.register(named: "GPIOA_CRL")!, value: 0x4444_4443, clockTree: clk103)
    let f407Moder = RegisterBitfieldCatalog.decode(descriptor: f407.register(named: "GPIOA_MODER")!, value: 0xA800_0001, clockTree: clk407)
    let f103Cfgr = RegisterBitfieldCatalog.decode(descriptor: f103.register(named: "RCC_CFGR")!, value: (7 << 18) | (1 << 16) | (2 << 14), clockTree: clk103)

    let scopeOK = f407Cr1.field(named: "OVER8")?.rawValue == 1
        && f103Cr1.field(named: "OVER8") == nil
        && f407Moder.reference?.contains("RM0090") == true
        && f103Crl.reference?.contains("RM0008") == true
        && f103Crl.field(named: "MODE0")?.rawValue == 3
        && f103Cfgr.field(named: "PLLMUL")?.rawValue == 7
        && f103Cfgr.field(named: "ADCPRE")?.rawValue == 2
        && f103Cfgr.fields.allSatisfy { $0.descriptor.chipScope.applies(to: .mini103) }
        && f407Moder.fields.allSatisfy { $0.descriptor.chipScope.applies(to: .xyd407) }
    try checkCase("regbit.chip_scope.f407_vs_f103_independent", source: .derived, scopeOK,
                  "F407 (RM0090) 与 F103 (RM0008) 位域芯片适用范围与手册依据严格独立")
}

/// v0.28.2 变化高亮与历史验收：同一位在两次刷新中间置位再清零时快照模式标明可能漏变而总线追踪模式保留两条事件、重复刷新不增加条目、复位开启新段不与上一轮做无意义差分、按位筛选与导出。
func checkRegisterHistory(install: RenodeInstallation, firmware: Firmware) throws {
    let f407 = RegisterCatalogIndex.f407
    let odrAddr: UInt32 = 0x4002_0814 // GPIOC_ODR
    let moderAddr: UInt32 = 0x4002_0800 // GPIOC_MODER

    // 1. 同一位在两次刷新中间置位再清零：快照模式标明可能漏变，总线追踪模式保留两条事件
    var snapshotHistory = RegisterHistory(sessionID: "case-transient-snap")
    snapshotHistory.record([odrAddr: 0x0000_00F0], virtualTimeUS: 1_000)
    // 模拟两次刷新间隔内 bit 8 置位 (0x1F0) 后又清零 (0x0F0)，刷新仅观测到前后均为 0x0F0
    snapshotHistory.record([odrAddr: 0x0000_00F0], virtualTimeUS: 2_000)
    // 再发生一次可见变化 (bit 4 清零) 以核对快照差分条目的漏变标记
    snapshotHistory.record([odrAddr: 0x0000_00E0], virtualTimeUS: 3_000)
    let snapChanges = snapshotHistory.filteredChanges(for: odrAddr)

    var busHistory = RegisterHistory(sessionID: "case-transient-bus")
    busHistory.record([odrAddr: 0x0000_00F0], virtualTimeUS: 1_000)
    busHistory.recordBusWrites([
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_00F0, after: 0x0000_01F0, virtualTimeUS: 1_250, note: "bit8 置位"),
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_01F0, after: 0x0000_00F0, virtualTimeUS: 1_750, note: "bit8 清零")
    ])
    // 紧接着做一次快照刷新，应看到与总线追踪末值一致而不重复记账
    busHistory.record([odrAddr: 0x0000_00F0], virtualTimeUS: 2_000)
    let busChanges = busHistory.filteredChanges(for: odrAddr)
    let transientOK = snapshotHistory.hasSnapshotCaveat(for: odrAddr)
        && snapChanges.count == 1
        && snapChanges[0].source == .snapshotDiff
        && snapChanges[0].mayMissTransient
        && snapChanges[0].mask == 0x0000_0010
        && RegisterChangeSource.snapshotDiff.caveatNote.contains("可能漏变")
        && busChanges.count == 2
        && busChanges.allSatisfy { $0.source == .busTrace && !$0.mayMissTransient }
        && busChanges[0].before == 0x0000_01F0 && busChanges[0].after == 0x0000_00F0 && busChanges[0].clearedBits == [8]
        && busChanges[1].before == 0x0000_00F0 && busChanges[1].after == 0x0000_01F0 && busChanges[1].setBits == [8]
    try checkCase("reghist.transient.snapshot_caveat_vs_bus_trace", source: .derived, transientOK,
                  "同一位置位再清零：快照模式标明可能漏变，总线追踪模式完整保留置位与清零两条事件")

    // 2. 重复刷新不增加变化条目，并清除本次变化高亮掩码
    var idempotentHist = RegisterHistory(sessionID: "case-idempotent")
    idempotentHist.record([odrAddr: 0x0000_00F0, moderAddr: 0x0000_5500], virtualTimeUS: 100)
    idempotentHist.record([odrAddr: 0x0000_00E0, moderAddr: 0x0000_5500], virtualTimeUS: 200)
    let countAfterChange = idempotentHist.filteredChanges(for: odrAddr).count
    let maskAfterChange = idempotentHist.lastChangedMask[odrAddr]
    for step in 1...5 {
        idempotentHist.record([odrAddr: 0x0000_00E0, moderAddr: 0x0000_5500], virtualTimeUS: UInt64(200 + step * 50))
    }
    let idempotentOK = countAfterChange == 1
        && maskAfterChange == 0x0000_0010
        && idempotentHist.filteredChanges(for: odrAddr).count == 1
        && idempotentHist.filteredChanges(for: moderAddr).isEmpty
        && !idempotentHist.changed.contains(odrAddr)
        && idempotentHist.lastChangedMask[odrAddr] == nil
    try checkCase("reghist.refresh.idempotent_no_duplicate_entries", source: .derived, idempotentOK,
                  "重复刷新 5 次不增加变化条目并清除上一轮变化高亮掩码")

    // 3. 复位时开启新段，复位后首次采样不与上一轮做无意义差分，并保留历史分段
    var resetHist = RegisterHistory(sessionID: "case-reset-seg")
    resetHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 1_000)
    resetHist.record([odrAddr: 0x0000_00C0], virtualTimeUS: 2_000) // 段 0 变化 1 条
    resetHist.beginResetSegment(virtualTimeUS: 2_500, reason: "芯片复位")
    resetHist.record([odrAddr: 0x0000_0000], virtualTimeUS: 2_510) // 段 1 复位基线（绝不与 0xC0 做差分）
    let countAfterResetBaseline = resetHist.filteredChanges(for: odrAddr).count
    resetHist.record([odrAddr: 0x0000_00F0], virtualTimeUS: 3_000) // 段 1 首次真实变化
    let seg0 = resetHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(segmentIndex: 0))
    let seg1 = resetHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(segmentIndex: 1))
    let resetOK = resetHist.currentSegmentIndex == 1
        && resetHist.segments.count == 2
        && countAfterResetBaseline == 1
        && seg0.count == 1 && seg0[0].before == 0x0000_00F0 && seg0[0].after == 0x0000_00C0
        && seg1.count == 1 && seg1[0].before == 0x0000_0000 && seg1[0].after == 0x0000_00F0
    try checkCase("reghist.reset.new_segment_no_cross_diff", source: .derived, resetOK,
                  "复位开启新段 #1，复位后首次基线采样不与上一轮做无意义差分且保留段 #0 历史")

    // 4. 按位索引、位掩码、观测来源与分段组合筛选
    var filterHist = RegisterHistory(sessionID: "case-filter")
    filterHist.record([odrAddr: 0x0000_0000], virtualTimeUS: 100)
    filterHist.record([odrAddr: 0x0000_0010], virtualTimeUS: 200) // bit 4 (snapshotDiff, seg 0)
    filterHist.recordBusWrites([
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_0010, after: 0x0000_0030, virtualTimeUS: 300), // bit 5 (busTrace, seg 0)
        RegisterBusWriteEvent(address: odrAddr, before: 0x0000_0030, after: 0x0000_0020, virtualTimeUS: 400)  // bit 4 (busTrace, seg 0)
    ])
    filterHist.beginResetSegment(virtualTimeUS: 500, reason: "复位")
    filterHist.record([odrAddr: 0x0000_0000], virtualTimeUS: 510)
    filterHist.record([odrAddr: 0x0000_0080], virtualTimeUS: 600) // bit 7 (snapshotDiff, seg 1)
    let bit4All = filterHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(bitIndex: 4))
    let bit4Bus = filterHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(bitIndex: 4, source: .busTrace))
    let mask57 = filterHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(bitMask: (1 << 5) | (1 << 7)))
    let seg1Only = filterHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(segmentIndex: 1))
    let filterOK = bit4All.count == 2
        && bit4Bus.count == 1 && bit4Bus[0].virtualTimeUS == 400
        && mask57.count == 2
        && seg1Only.count == 1 && seg1Only[0].changedBits == [7]
    try checkCase("reghist.filter.by_bit_source_and_segment", source: .derived, filterOK,
                  "按位索引、位掩码、观测来源与复位分段筛选全部精确匹配")

    // 5. CSV 与 JSON 导出往返校验
    let csv = filterHist.exportCSV(catalog: f407, filter: RegisterHistoryFilter(address: odrAddr))
    let jsonData = try filterHist.exportJSON(catalog: f407, filter: RegisterHistoryFilter(address: odrAddr))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let payload = try decoder.decode(RegisterHistoryExportPayload.self, from: jsonData)
    let csvLines = csv.split(separator: "\n")
    let exportOK = csvLines.count == 5 // 1 header + 4 rows
        && csv.contains("GPIOC_ODR")
        && csv.contains("snapshot_diff,true")
        && csv.contains("bus_trace,false")
        && payload.sessionID == "case-filter"
        && payload.currentSegmentIndex == 1
        && payload.segments.count == 2
        && payload.entries.count == 4
        && payload.entries.first?.registerName == "GPIOC_ODR"
        && payload.snapshotModeCaveat.contains("可能漏变")
    try checkCase("reghist.export.csv_and_json_roundtrip", source: .derived, exportOK,
                  "CSV 与 JSON 导出完整保留会话、分段、虚拟时间、前/后值、变化掩码与漏变标记")

    // 6. 真实固件会话：按键翻转 PC4 触发 GPIOC_ODR 变化、重复刷新幂等、重建会话复位开启新段不跨段差分
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 15)
    var liveHist = RegisterHistory(sessionID: "live-session")
    let baseBatch = try lab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "hist", addresses: [odrAddr, moderAddr])],
        chip: .xyd407
    )
    liveHist.record(baseBatch.freshValues, virtualTimeUS: 15_000)
    // 重复刷新 2 次，确认不增加变化条目
    for i in 1...2 {
        let rep = try lab.readRegisterBatch(
            requests: [RegisterRefreshRequest(windowID: "hist", addresses: [odrAddr, moderAddr])],
            chip: .xyd407
        )
        liveHist.record(rep.freshValues, virtualTimeUS: UInt64(15_000 + i * 100))
    }
    let beforePulseCount = liveHist.filteredChanges(for: odrAddr).count
    // 按下 K1 翻转 LED1 (PC4 -> GPIOC_ODR bit 4)
    try lab.pulse(Board.keys[0])
    let afterPulseBatch = try lab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "hist", addresses: [odrAddr, moderAddr])],
        chip: .xyd407
    )
    liveHist.record(afterPulseBatch.freshValues, virtualTimeUS: 35_000)
    let afterPulseChanges = liveHist.filteredChanges(for: odrAddr)

    // 重建会话模拟复位：开启新段后首次读取不与上一轮做无意义差分
    let resetLab = try LabSession(install: install, firmware: firmware)
    try resetLab.advance(milliseconds: 15)
    liveHist.beginResetSegment(virtualTimeUS: 0, reason: "固件会话复位")
    let resetBatch = try resetLab.readRegisterBatch(
        requests: [RegisterRefreshRequest(windowID: "hist", addresses: [odrAddr, moderAddr])],
        chip: .xyd407
    )
    liveHist.record(resetBatch.freshValues, virtualTimeUS: 15_000)
    let liveOK = beforePulseCount == 0
        && afterPulseChanges.count == 1
        && afterPulseChanges[0].touchesBit(4)
        && afterPulseChanges[0].source == .snapshotDiff
        && afterPulseChanges[0].mayMissTransient
        && liveHist.currentSegmentIndex == 1
        && liveHist.filteredChanges(for: odrAddr, filter: RegisterHistoryFilter(segmentIndex: 1)).isEmpty
        && liveHist.filteredChanges(for: odrAddr).count == 1
    try checkCase("reghist.live.session_refresh_and_reset_segment", source: .firmware, liveOK,
                  "真实固件会话核对重复刷新幂等、K1 翻转 PC4 (bit 4) 变化高亮及复位新段零跨轮差分")
}

/// v0.28.3 DMA 数据流验收：分别验证 UART TX（DMA TC 与外设线路发送完成/空闲分开显示）、ADC 环形 RX（大块传输区段聚合、展开采样片段与 HT/TC 缓冲区定位）、错误通道配置（零搬运、无虚构缓冲区与采样片段）及开关视图不改变真实传输结果。
func checkDMAFlow(install: RenodeInstallation, firmware: Firmware) throws {
    let dma2S7 = DMAStream(2, 7)! // USART1_TX
    let dma2S0 = DMAStream(2, 0)! // ADC1_RX
    let dma2S5 = DMAStream(2, 5)! // USART1_RX
    let dma1S6 = DMAStream(1, 6)! // USART2_TX (错误通道用例)

    // 1. UART TX：DMA 写入完成 (TC) 与外设线路发送完成 (LINE_TC) 分开显示
    let dma2Snap = try DMAControllerSnapshot.parse("DMAINV_2|" + (0..<8).map { i in
        switch i {
        case 0:
            return "0,observe_native,ADC1,0,2,0,circular,1,16,16,0,1,4001204C,20000100,00000000,16,8,30,2,1,0,0,0,none"
        case 7:
            return "7,managed_tx,USART1_TX,4,1,1,normal,0,8,8,0,1,40011004,20000200,00000000,12,0,30,1,1,0,0,0,none"
        default:
            return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
        }
    }.joined(separator: ";"))
    let dma1Snap = try DMAControllerSnapshot.parse("DMAINV_1|" + (0..<8).map { i in
        if i == 6 {
            return "6,managed_tx,USART2_TX(CH7!),7,0,1,normal,0,8,8,0,1,40004404,20000300,00000000,8,8,08,0,0,1,0,0,invalid_channel"
        }
        return "\(i),idle,CH0,0,0,0,normal,0,8,8,0,0,00000000,00000000,00000000,0,0,00,0,0,0,0,0,none"
    }.joined(separator: ";"))
    let uartTxRec = dma2Snap.stream(7)!
    let adcRec = dma2Snap.stream(0)!
    let badChanRec = dma1Snap.stream(6)!
    let uartTxEvents: [DMAFlowEvent] = [
        DMAFlowEvent(id: 0, time: 1_000, stream: dma2S7, mode: "TX", action: "ARM", remaining: 12, bank: 0, source: 0x2000_0200, target: 0x4001_1004),
        DMAFlowEvent(id: 1, time: 2_000, stream: dma2S7, mode: "TX", action: "HT", remaining: 6, bank: 0, source: 0x2000_0206, target: 0x4001_1004),
        DMAFlowEvent(id: 2, time: 3_000, stream: dma2S7, mode: "TX", action: "TC", remaining: 0, bank: 0, source: 0x2000_020C, target: 0x4001_1004),
        DMAFlowEvent(id: 3, time: 3_100, stream: dma2S7, mode: "IRQ", action: "ENTER", remaining: 0, bank: 0, source: 0, target: 0),
        DMAFlowEvent(id: 4, time: 3_300, stream: dma2S7, mode: "IRQ", action: "EXIT", remaining: 0, bank: 0, source: 0, target: 0)
    ]
    let jDmaDoneOnly = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done")
    let jWithLineTC = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,7,TX_TC,12,0,33,dma_tx_done;2,USART1,7,LINE_TC,12,0,33,uart_line_tc")

    let snapBeforeLine = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 0, events: uartTxEvents),
        streams: [uartTxRec],
        journals: [jDmaDoneOnly]
    )
    let snapAfterLine = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 0, events: uartTxEvents),
        streams: [uartTxRec],
        journals: [jWithLineTC]
    )
    let segBefore = snapBeforeLine.segment(controller: 2, stream: 7)
    let segAfter = snapAfterLine.segment(controller: 2, stream: 7)
    let uartTxOK = segBefore != nil && segAfter != nil
        && segBefore?.kind == .uartTX
        && segBefore?.requestSource == "USART1_TX"
        && segBefore?.readAddress == 0x2000_0200
        && segBefore?.writeAddress == 0x4001_1004
        && segBefore?.initialNDTR == 12 && segBefore?.finalNDTR == 0
        && segBefore?.irqNumber == dma2S7.irq && segBefore?.irqEnterCount == 1 && segBefore?.irqExitCount == 1
        && segBefore?.tcReached == true && segBefore?.peripheralLineCompleted == false
        && segBefore?.peripheralLineBadge.contains("等待线路发送完成") == true
        && segAfter?.tcReached == true && segAfter?.peripheralLineCompleted == true
        && segAfter?.peripheralLineBadge.contains("LINE_TC") == true
    try checkCase("dmaflow.uart_tx.separate_dma_tc_and_line_status", source: .derived, uartTxOK,
                  "UART TX 关联请求源/读写地址/NDTR/中断，并将 DMA TC 与外设线路发送完成 (LINE_TC) 分开显示")

    // 2. ADC 环形 RX：大块传输区段聚合、展开采样片段截断及点击 HT/TC 定位到正确半区缓冲
    let recentItems = (0..<20).map { i in
        let slot = i % 16
        let half = slot < 8 ? 0 : 1
        let ch = (i % 2 == 0) ? 10 : 11
        let val = 400 + i * 25
        return "\(i + 1),\(ch),\(val),\(slot),\(half),\(i / 16)"
    }.joined(separator: ";")
    let adcSnap = try ADCCircularSnapshot.parse("ADCCIRC_0 12 1 1 1 1 0 0 16 8 32 2 1 1 0 0 0 0 0|10,11|3,4|\(recentItems)")
    let adcCorr = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 0, events: []),
        streams: [adcRec],
        journals: [],
        adcCircular: adcSnap,
        samplePreviewLimit: 6
    )
    let adcSeg = adcCorr.segment(controller: 2, stream: 0)
    let htLoc = adcSeg.flatMap { adcCorr.bufferLocation(forSegmentID: $0.id, moment: .halfTransfer) }
    let tcLoc = adcSeg.flatMap { adcCorr.bufferLocation(forSegmentID: $0.id, moment: .transferComplete) }
    let adcOK = adcSeg != nil
        && adcSeg?.kind == .adcCircularRX
        && adcSeg?.stream == dma2S0
        && adcSeg?.readAddress == 0x4001_204C && adcSeg?.writeAddress == 0x2000_0100
        && adcSeg?.transferredUnits == 32 && adcSeg?.elementBytes == 2
        && adcSeg?.sampleSlices.count == 6 && adcSeg?.truncatedSampleCount == 14
        && htLoc?.halfIndex == 0 && htLoc?.startAddress == 0x2000_0100 && htLoc?.inclusiveEndAddress == 0x2000_010F && htLoc?.byteLength == 16
        && tcLoc?.halfIndex == 1 && tcLoc?.startAddress == 0x2000_0110 && tcLoc?.inclusiveEndAddress == 0x2000_011F && tcLoc?.byteLength == 16
    try checkCase("dmaflow.adc_circular.bulk_aggregation_and_ht_tc_locator", source: .derived, adcOK,
                  "ADC 环形 RX 按区段聚合（20 条采样折叠为 6 条预览/省略 14 条），点击 HT/TC 精确定位前半区与后半区缓冲")

    // 3. 错误通道配置：严禁显示虚构搬运、虚构地址、缓冲区或采样片段
    let badChanEvents = [
        DMAFlowEvent(id: 0, time: 500, stream: dma1S6, mode: "TX", action: "ERROR", remaining: 8, bank: 0, source: 0x2000_0300, target: 0x4000_4404)
    ]
    let badCorr = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 0, events: badChanEvents),
        streams: [badChanRec]
    )
    let badSeg = badCorr.segment(controller: 1, stream: 6)
    let badOK = badSeg != nil
        && badCorr.rejectedStreamCount == 1
        && badCorr.activeStreamCount == 0
        && badCorr.totalTransferredUnits == 0
        && badSeg?.isErrorRejected == true
        && badSeg?.kind == .invalidChannel
        && badSeg?.transferredUnits == 0
        && badSeg?.readAddress == 0 && badSeg?.writeAddress == 0
        && badSeg?.htReached == false && badSeg?.tcReached == false
        && badSeg?.htBuffer == nil && badSeg?.tcBuffer == nil
        && badSeg.flatMap({ badCorr.bufferLocation(forSegmentID: $0.id, moment: .halfTransfer) }) == nil
        && badSeg.flatMap({ badCorr.bufferLocation(forSegmentID: $0.id, moment: .transferComplete) }) == nil
        && badSeg?.sampleSlices.isEmpty == true
    try checkCase("dmaflow.error_channel.no_fabricated_transfer", source: .derived, badOK,
                  "错误通道配置严格标记拒绝（0 搬运、无虚构读写地址/缓冲区/采样片段）")

    // 4. UART RX 线路空闲 (IDLE) 分离与区段 CSV 导出
    let rxEvents: [DMAFlowEvent] = [
        DMAFlowEvent(id: 0, time: 1_000, stream: dma2S5, mode: "RX", action: "REQUEST", remaining: 60, bank: 0, source: 0x4001_1004, target: 0x2000_0400),
        DMAFlowEvent(id: 1, time: 2_000, stream: dma2S5, mode: "RX", action: "IDLE", remaining: 57, bank: 0, source: 0x4001_1004, target: 0x2000_0400)
    ]
    let jRxIdle = try BusDMAJournalSnapshot.parse("BUSDMA_2|1,USART1,5,IDLE_FRAME,7,57,49,idle_frame")
    let combinedCorr = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 0, events: uartTxEvents + rxEvents + badChanEvents),
        streams: [uartTxRec, badChanRec],
        journals: [jWithLineTC, jRxIdle]
    )
    let rxSeg = combinedCorr.segment(controller: 2, stream: 5)
    let csv = combinedCorr.exportCSV()
    let rxCsvOK = rxSeg?.kind == .uartRX
        && rxSeg?.tcReached == false
        && rxSeg?.peripheralLineIdle == true
        && rxSeg?.peripheralLineBadge.contains("IDLE") == true
        && csv.contains("dma_tc_reached,peripheral_line_complete,peripheral_line_idle")
        && csv.contains("DMA2_Stream7") && csv.contains("DMA2_Stream5") && csv.contains("DMA1_Stream6")
        && csv.contains("invalid_channel")
    try checkCase("dmaflow.uart_rx.idle_and_csv_export", source: .derived, rxCsvOK,
                  "UART RX 线路空闲 (IDLE) 与 DMA TC 分离展示，且 CSV 导出完整保留分离列与错误拒绝标记")

    // 5. 大块传输丢事件告警与只读观测说明
    let bulkEvents = (0..<24).map { (idx: Int) -> DMAFlowEvent in
        let action = idx == 23 ? "TC" : (idx == 11 ? "HT" : "REQUEST")
        let source: UInt32 = 0x2000_0200 &+ UInt32(idx)
        return DMAFlowEvent(id: idx, time: Int64(idx * 100), stream: dma2S7, mode: "TX",
                            action: action, remaining: 24 - idx, bank: 0, source: source, target: 0x4001_1004)
    }
    let bulkCorr = DMAFlowAggregator.build(
        flow: DMAFlow(recording: true, dropped: 5, events: bulkEvents),
        samplePreviewLimit: 4
    )
    let bulkSeg = bulkCorr.segment(controller: 2, stream: 7)
    let bulkOK = bulkCorr.hasDroppedEvents && bulkCorr.droppedEvents == 5
        && bulkSeg?.sampleSlices.count == 4 && bulkSeg?.truncatedSampleCount == 20
        && bulkCorr.observabilityNote.contains("只读")
    try checkCase("dmaflow.bulk.sampling_truncation_and_dropped_flag", source: .derived, bulkOK,
                  "大块传输按区段折叠采样（4 条预览/省略 20 条）并保留环形缓冲覆盖计数与只读说明")

    // 6. 真实固件会话：开启并多次读取 DMA 数据流视图后关闭，与从未打开视图的对照会话传输结果完全一致
    let probe = Data("DMA-VIEW-TEST".utf8)
    let baseline = try LabSession(install: install, firmware: firmware)
    try baseline.advance(milliseconds: 15)
    _ = try baseline.snapshot()
    try baseline.send(probe, uart: 1)
    try baseline.advance(milliseconds: 25)
    let baselineUART = try baseline.snapshot().uart[0]
    let baselineFlow = try baseline.dmaFlow()

    let observed = try LabSession(install: install, firmware: firmware)
    try observed.advance(milliseconds: 15)
    _ = try observed.snapshot()
    // 模拟打开视图读取一次 -> 发起传输 -> 刷新视图 -> 关闭视图后推进完成
    _ = try observed.dmaFlowCorrelation()
    try observed.send(probe, uart: 1)
    _ = try observed.dmaFlowCorrelation()
    try observed.advance(milliseconds: 25)
    let observedUART = try observed.snapshot().uart[0]
    let observedFlow = try observed.dmaFlow()
    let invarianceOK = baselineUART == probe
        && observedUART == baselineUART
        && observedFlow.events == baselineFlow.events
        && observedFlow.dropped == baselineFlow.dropped
    try checkCase("dmaflow.live.view_toggle_preserves_transfer_result", source: .firmware, invarianceOK,
                  "开关并反复刷新 DMA 数据流视图前后，串口收发与 DMA 时间轴结果与未开视图对照完全一致")
}

/// v0.29.0 HardFault 现场分析验收：受控样例触发未定义指令、受支持的访问错误与损坏栈帧，区分原始故障与升级异常，判断 MSP/PSP 与基本/浮点扩展栈帧，核对固件记录，地址无效或平台不产生异常时严禁报告确定故障地址。
func checkHardFault(install: RenodeInstallation, firmware: Firmware) throws {
    let lines = SourceLines(firmware: firmware)
    let functions = DebugFunctionIndex(firmware: firmware)
    let symbols = DebugWatch.symbols(firmware)
    guard let recSym = DebugWatch.record("g_fault_record", words: HardFaultFirmwareRecord.wordCount, in: firmware),
          let scenSym = symbols.first(where: { $0.name == "g_fault_scenario" }),
          let fnUndef = functions.functions.first(where: { $0.name == "trigger_undef_instr" }),
          let fnDispatch = functions.functions.first(where: { $0.name == "dispatch_fault_scenario" }),
          let fnAccess = functions.functions.first(where: { $0.name == "trigger_access_fault" }) else {
        throw LabFailure("FAIL debug-hardfault-demo.elf 缺少预期符号 (g_fault_record/g_fault_scenario/trigger_*)")
    }

    // 1. 真实固件会话：场景 1 未定义指令 (udf #0) 触发 UsageFault 升级为 HardFault，映射 PC/LR 与源码行
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 5)
    let cpu1 = try lab.debugSnapshot(base: recSym.address, lines: lines)
    let report1 = try lab.analyzeHardFault(
        registers: cpu1.registers,
        functionIndex: functions,
        lines: lines,
        firmwareRecordAddress: recSym.address
    )
    let undefOK = report1.firmwareRecord?.magic == HardFaultFirmwareRecord.magicValue
        && report1.firmwareRecord?.scenario == 1
        && (report1.firmwareRecord?.handlerHits ?? 0) >= 1
        && report1.frameValidity.isValid
        && report1.selectedStack == DebugStackKind.msp.rawValue
        && report1.frameLayout == .basic32
        && report1.faultPCMapping?.functionName == "trigger_undef_instr"
        && report1.faultPCMapping?.sourceFile?.hasSuffix("debug-hardfault-demo.c") == true
        && report1.faultPCMapping?.sourceLine != nil
        && report1.callerLRMapping?.functionName == "dispatch_fault_scenario"
        && report1.confirmedFaultAddress == nil // 未定义指令无有效 BFAR/MMFAR
        && (!report1.scb.undefinstr || report1.escalation.isEscalated)
    try checkCase("hardfault.undef_instr.escalation_and_source_map", source: .firmware, undefOK,
                  "未定义指令样例进入 HardFault 处理函数，完成 MSP 基本栈帧解析、PC/LR 源码映射且不伪造故障地址")

    // 2. 访问错误：精确 BusFault (BFARVALID=1) 报告确定地址；非精确 (IMPRECISERR=1) 或有效位为 0 时严禁报告确定地址
    let accessRetLR = (fnDispatch.startAddress &+ 8) | 1
    let preciseSCB = HardFaultSCBRegisters(
        icsr: 3, shcsr: 0,
        cfsr: (1 << 9) | (1 << 15), // PRECISERR | BFARVALID
        hfsr: 1 << 30,              // FORCED
        bfar: 0xE00F_FFFC
    )
    let preciseFrame: [UInt32] = [0xE00F_FFFC, 0, 0, 0, 0, accessRetLR, fnAccess.startAddress &+ 4, 0x0100_0000]
    let preciseReport = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
        scb: preciseSCB,
        functionIndex: functions,
        lines: lines,
        pauseSequence: 2
    ) { _, _ in preciseFrame }

    let impreciseSCB = HardFaultSCBRegisters(
        icsr: 3, shcsr: 0,
        cfsr: (1 << 10), // IMPRECISERR, BFARVALID=0
        hfsr: 1 << 30,
        bfar: 0xE00F_FFFC // 残留脏地址，绝不可当确定地址报告
    )
    let impreciseReport = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FE00, "MSP": 0x2001_FE00, "LR": 0xFFFF_FFF9],
        scb: impreciseSCB,
        functionIndex: functions,
        lines: lines,
        pauseSequence: 3
    ) { _, _ in preciseFrame }

    let accessOK = preciseReport.escalation.isEscalated
        && preciseReport.confirmedFaultAddress == 0xE00F_FFFC
        && preciseReport.bfarStatus == .valid(0xE00F_FFFC)
        && preciseReport.mmfarStatus.confirmedAddress == nil
        && preciseReport.faultPCMapping?.functionName == "trigger_access_fault"
        && preciseReport.reasons.contains { $0.id == "bfsr.preciserr" }
        && impreciseReport.confirmedFaultAddress == nil
        && impreciseReport.bfarStatus.confirmedAddress == nil
        && impreciseReport.reasons.contains { $0.id == "bfsr.impreciserr" }
    try checkCase("hardfault.access_fault.precise_vs_imprecise_address_guard", source: .derived, accessOK,
                  "精确 BusFault (BFARVALID=1) 报告确定地址 0xE00FFFFC；非精确/无效标志时严禁报告确定地址")

    // 3. 损坏栈帧：BFSR.STKERR=1 或越界/未对齐 PSP 均判定为损坏，绝不伪造源码定位与故障地址
    let stkerrSCB = HardFaultSCBRegisters(
        icsr: 3, shcsr: 0,
        cfsr: (1 << 12), // STKERR, BFARVALID=0
        hfsr: 1 << 30,
        bfar: 0x2002_0004
    )
    let badSPReport = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FFC0, "MSP": 0x2001_FFC0, "PSP": 0x2002_0004, "LR": 0xFFFF_FFFD],
        scb: stkerrSCB,
        functionIndex: functions,
        lines: lines,
        pauseSequence: 4
    ) { _, _ in [] }
    let unalignedSPReport = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FFF2, "MSP": 0x2001_FFF2, "LR": 0xFFFF_FFF9],
        scb: HardFaultSCBRegisters(icsr: 3, cfsr: 1 << 16, hfsr: 1 << 30),
        functionIndex: functions,
        lines: lines,
        pauseSequence: 5
    ) { _, _ in [] }
    let corruptOK = !badSPReport.frameValidity.isValid
        && badSPReport.stackedFrame == nil
        && badSPReport.faultPCMapping == nil
        && badSPReport.confirmedFaultAddress == nil
        && badSPReport.selectedStack == DebugStackKind.psp.rawValue
        && badSPReport.reasons.contains { $0.id == "stack.corrupted" }
        && !unalignedSPReport.frameValidity.isValid
        && unalignedSPReport.faultPCMapping == nil
    try checkCase("hardfault.corrupted_stack.stkerr_and_bad_sp_guard", source: .derived, corruptOK,
                  "压栈失败 (STKERR) 与未对齐/越界 SP 判定为损坏栈帧，不伪造源码映射与确定地址")

    // 4. 栈与帧布局识别：MSP 基本帧 (0xFFFFFFF9)、PSP 扩展浮点帧 (0xFFFFFFED) 及 xPSR bit 9 (+4B 对齐填充)
    let fpuSCB = HardFaultSCBRegisters(icsr: 6, shcsr: 1 << 18, cfsr: 1 << 19, hfsr: 0) // 直接 UsageFault.NOCP（未升级）
    let fpuFrame: [UInt32] = [1, 2, 3, 4, 12, accessRetLR, fnUndef.startAddress &+ 2, 0x0100_0200] // bit 9 = 1
    let fpuReport = HardFaultAnalyzer.analyze(
        registers: ["PC": 0x0800_0200, "SP": 0x2001_FF00, "MSP": 0x2001_FF00, "PSP": 0x2000_0100, "LR": 0xFFFF_FFED],
        scb: fpuSCB,
        functionIndex: functions,
        lines: lines,
        pauseSequence: 6
    ) { _, _ in fpuFrame }
    var directConfigurableOK = false
    if case .directConfigurableFault(.usageFault, _) = fpuReport.escalation { directConfigurableOK = true }
    let layoutOK = fpuReport.selectedStack == DebugStackKind.psp.rawValue
        && fpuReport.frameLayout == .extendedFPU104
        && fpuReport.frameAddress == 0x2000_0100
        && fpuReport.stackedFrame?.hasAlignmentPadding == true
        && fpuReport.stackedFrame?.totalFrameBytes == 108
        && !fpuReport.escalation.isEscalated
        && directConfigurableOK
        && fpuReport.reasons.contains { $0.id == "ufsr.nocp" }
    try checkCase("hardfault.frame_layout.msp_psp_and_fpu_extended", source: .derived, layoutOK,
                  "EXC_RETURN=0xFFFFFFED 识别 PSP 扩展浮点帧 (104B+4B对齐) 并区分未升级独立 UsageFault")

    // 5. 平台不产生异常 / CFSR=HFSR=0 时严禁报告确定故障地址（即使 MMFAR/BFAR 残留非零值）
    let silentSCB = HardFaultSCBRegisters(icsr: 0, shcsr: 0, cfsr: 0, hfsr: 0, mmfar: 0xDEAD_BEEF, bfar: 0xCAFE_BABE)
    let silentReport = HardFaultAnalyzer.analyze(
        registers: ["PC": fnAccess.startAddress, "SP": 0x2001_FF80, "MSP": 0x2001_FF80, "LR": accessRetLR],
        scb: silentSCB,
        functionIndex: functions,
        lines: lines,
        pauseSequence: 7
    ) { _, _ in preciseFrame }
    var unsupportedOK = false
    if case .unobservedOrPlatformUnsupported = silentReport.escalation,
       case .unsupportedByPlatform = silentReport.bfarStatus,
       case .unsupportedByPlatform = silentReport.mmfarStatus {
        unsupportedOK = silentReport.confirmedFaultAddress == nil
            && silentReport.reasons.contains { $0.id == "platform.unobserved" }
    }
    try checkCase("hardfault.platform_unsupported.no_fabricated_address", source: .derived, unsupportedOK,
                  "平台未产生硬件故障异常 (CFSR=HFSR=0) 时严禁将残留 BFAR/MMFAR 作为确定故障地址")

    // 6. 核对固件故障处理函数留下的 22 字记录与实时分析结果一致，并校验 Markdown/JSON 导出及场景 3 损坏栈帧实测
    let md = report1.exportMarkdown()
    let json = try report1.exportJSON()
    let decoded = try JSONDecoder().decode(HardFaultReport.self, from: json)
    let lab3 = try LabSession(install: install, firmware: firmware)
    try lab3.editDebugWord(scenSym.address, expected: 0, value: 3)
    try lab3.advance(milliseconds: 5)
    let cpu3 = try lab3.debugSnapshot(base: recSym.address, lines: lines)
    let report3 = try lab3.analyzeHardFault(
        registers: cpu3.registers,
        functionIndex: functions,
        lines: lines,
        firmwareRecordAddress: recSym.address
    )
    let crossOK = report1.crossCheck?.isConsistent == true
        && decoded == report1
        && md.contains("HardFault 现场分析报告")
        && md.contains("trigger_undef_instr")
        && report3.firmwareRecord?.scenario == 3
        && report3.firmwareRecord?.frameValid == false
        && !report3.frameValidity.isValid
        && report3.confirmedFaultAddress == nil
        && report3.crossCheck?.isConsistent == true
    if !crossOK {
        print("HardFault 复核", report1.crossCheck?.discrepancies ?? [], report3.frameValidity, report3.crossCheck?.discrepancies ?? [])
    }
    try checkCase("hardfault.firmware_record.cross_check_and_export", source: .firmware, crossOK,
                  "场景 1 与场景 3 (损坏 PSP 栈帧) 均与固件故障处理函数 22 字记录交叉核对一致且支持报告导出")
}

/// v0.29.1 内存越界与栈溢出工业级验收（配合 debug-memguard-demo.elf）
func checkMemoryGuard(install: RenodeInstallation, firmware: Firmware) throws {
    let symbols = DebugWatch.symbols(firmware)
    guard let scenSym = symbols.first(where: { $0.name == "g_memguard_scenario" }),
          let recSym = DebugWatch.record("g_memguard_record", words: MemoryGuardFirmwareRecord.wordCount, in: firmware) else {
        throw LabFailure("FAIL debug-memguard-demo.elf 缺少 g_memguard_scenario / g_memguard_record 符号")
    }

    // 1. 场景 1：最后一个合法字节写入不误报 + ELF/链接符号/任务栈/用户区间内存地图生成
    let lab1 = try LabSession(install: install, firmware: firmware)
    try lab1.advance(milliseconds: 5)
    let userSpec = UserMemoryRegionSpec(name: "user_dma_rx", base: 0x2000_0400, byteLength: 32, writable: true, isReservedSentinelZone: false)
    let rep1 = try lab1.analyzeMemoryGuard(
        firmware: firmware,
        observationMode: .reservedSentinel,
        userRegions: [userSpec],
        firmwareRecordAddress: recSym.address
    )
    let mapOK = rep1.memoryMap.region(named: "g_guarded_buf") != nil
        && rep1.memoryMap.region(named: "g_task_stack") != nil
        && rep1.memoryMap.region(named: "user_dma_rx") != nil
        && rep1.memoryMap.regions.contains(where: { $0.source == .elfSection })
        && rep1.memoryMap.regions.contains(where: { $0.kind == .mainStack })
        && rep1.firmwareRecord?.scenario == 1
        && rep1.writeObservations.contains(where: { $0.verdict == .legalLastByte && !$0.verdict.isViolation })
        && rep1.violations.isEmpty
    if !mapOK { print(rep1.markdownReport()) }
    try checkCase("memguard.map_and_last_legal_byte", source: .firmware, mapOK,
                  "由 ELF 段、链接符号、任务栈与用户区间生成内存地图，写入 g_guarded_buf 最后一个合法字节不误报")

    // 2. 场景 2：CPU 跨边界写触发告警并破坏预留尾哨兵，报告写入位置、来源与首次可见时刻
    let lab2 = try LabSession(install: install, firmware: firmware)
    try lab2.editDebugWord(scenSym.address, expected: 0, value: 2)
    try lab2.advance(milliseconds: 5)
    let rep2 = try lab2.analyzeMemoryGuard(
        firmware: firmware,
        observationMode: .reservedSentinel,
        userRegions: [userSpec],
        firmwareRecordAddress: recSym.address
    )
    guard let rec2 = rep2.firmwareRecord else { throw LabFailure("缺少完整写入记录") }
    let tail = try lab2.readRAMWord(rec2.sentinelTailBase)
    let lastWord = try lab2.readRAMWord(rec2.guardedBufBase + 12)
    try lab2.advance(milliseconds: 1)
    let again = try lab2.analyzeMemoryGuard(firmware: firmware)
    let crossOK = rec2.scenario == 2
        && rec2.guardedBufBase + 16 == rec2.sentinelTailBase
        && lastWord == 0xB2B11D1C && tail == 0xDEADF00D
        && rep2.virtualTimeUS == 5_000 && again.virtualTimeUS > rep2.virtualTimeUS
        && again.firstViolationTimeUS == rep2.virtualTimeUS
        && rep2.writeObservations.contains(where: {
            $0.verdict == .crossBoundaryWrite
                && $0.event.source == .cpu
                && $0.firstSeenVirtualTimeUS == rep2.virtualTimeUS
        })
        && rep2.sentinelReports.contains(where: { $0.zone.name == "g_sentinel_tail" && $0.status.isCorrupted })
        && rep2.violations.contains(where: { $0.kind == .crossBoundaryWrite && $0.source == .cpu && $0.firstSeenVirtualTimeUS == rep2.virtualTimeUS })
    if !crossOK { print(rep2.markdownReport(), hex(lastWord), hex(tail), again.virtualTimeUS, again.firstViolationTimeUS as Any) }
    try checkCase("memguard.cpu_cross_boundary_write", source: .firmware, crossOK,
                  "CPU 跨边界写检出越界并命中预留尾哨兵，准确报告写入位置、触发来源与首次可见时刻")

    // 3. DMA 越界写与调试器写入来源区分
    let dmaEvt = MemoryWriteEvent(
        address: 0x2000_041C,
        byteLength: 8,
        source: .dma(controller: 2, stream: 0),
        virtualTimeUS: 3_200,
        expectedRegionName: "user_dma_rx"
    )
    let dbgEvt = MemoryWriteEvent(
        address: 0x2000_0400,
        byteLength: 4,
        source: .debugger,
        virtualTimeUS: 3_300,
        expectedRegionName: "user_dma_rx"
    )
    let dmaObs = MemoryGuardAnalyzer.evaluateWrite(dmaEvt, in: rep1.memoryMap)
    let dbgObs = MemoryGuardAnalyzer.evaluateWrite(dbgEvt, in: rep1.memoryMap)
    let dmaOK = dmaObs.verdict == .dmaOutOfBounds
        && dmaObs.firstOverflowAddress == 0x2000_0420
        && dmaObs.overflowBytes == 4
        && dmaObs.event.source == .dma(controller: 2, stream: 0)
        && dmaObs.firstSeenVirtualTimeUS == 3_200
        && dbgObs.verdict == .withinBounds
        && dbgObs.event.source == .debugger
    try checkCase("memguard.dma_out_of_bounds_write", source: .derived, dmaOK,
                  "DMA2 Stream0 越界写被识别为 dmaOutOfBounds（首越界地址 0x20000420，4 B），并与调试器合法写入区分")

    // 4. 场景 3：任务栈接近上限（剩余 <= 20%）与栈底预留哨兵溢出判定
    let lab3 = try LabSession(install: install, firmware: firmware)
    try lab3.editDebugWord(scenSym.address, expected: 0, value: 3)
    try lab3.advance(milliseconds: 5)
    let rep3 = try lab3.analyzeMemoryGuard(
        firmware: firmware,
        observationMode: .reservedSentinel,
        userRegions: [userSpec],
        firmwareRecordAddress: recSym.address
    )
    let taskStackRep = rep3.stackReports.first(where: { $0.name == "g_task_stack" })
    let stackOK = rep3.firmwareRecord?.scenario == 3
        && taskStackRep?.state == .nearLimit
        && taskStackRep?.remainingBytes == 32
        && rep3.violations.contains(where: { $0.kind == .stackNearLimit && $0.firstSeenVirtualTimeUS == rep3.virtualTimeUS })
    try checkCase("memguard.task_stack_near_limit_and_overflow", source: .firmware, stackOK,
                  "任务栈水位接近上限时准确触发 stackNearLimit 告警并记录首次可见时刻")

    // 5. 未知堆对象边界必须显示「无法判断」
    let heapBase = rep1.firmwareRecord?.heapPoolBase ?? 0x2000_0140
    let heapObs = MemoryGuardAnalyzer.evaluateWrite(
        MemoryWriteEvent(address: heapBase &+ 24, byteLength: 8, source: .cpu, virtualTimeUS: 5_100),
        in: rep1.memoryMap
    )
    let heapOK = heapObs.verdict == .unknownHeapBoundary
        && !heapObs.canDetermineBounds
        && !heapObs.verdict.isViolation
        && heapObs.explanation.contains("无法判断")
    try checkCase("memguard.unknown_heap_boundary_indeterminate", source: .derived, heapOK,
                  "未知堆对象写入明确显示无法判断（unknownHeapBoundary），不编造越界结论")

    // 6. 观察模式不修改用户内存，哨兵仅用于明确预留的测试区
    let nonReservedZone = MemorySentinelZone(
        name: "g_guarded_buf",
        base: rep1.firmwareRecord?.guardedBufBase ?? 0x2000_0010,
        wordCount: 4,
        expectedPattern: 0xA5A5_5A5A,
        isReservedSentinelZone: false
    )
    let guardRep = MemoryGuardAnalyzer.analyze(
        memoryMap: rep1.memoryMap,
        observationMode: .observeOnly,
        virtualTimeUS: 6_000,
        sentinelZones: [nonReservedZone],
        readWord: { _ in 0x1122_3344 }
    )
    let md = rep2.markdownReport()
    let unchangedTail = try lab2.readRAMWord(rec2.sentinelTailBase)
    let guardOK = unchangedTail == tail && !again.mutatesUserMemory && !guardRep.mutatesUserMemory
        && guardRep.observationMode == .observeOnly
        && guardRep.sentinelReports.first?.status.isRejected == true
        && md.contains("内存越界与栈溢出诊断报告")
        && md.contains("5000 µs")
    try checkCase("memguard.observe_readonly_and_reserved_sentinel_guard", source: .derived, guardOK,
                  "观察模式严格只读不修改用户内存，非预留区拒绝部署哨兵且报告含写入位置、来源与首次可见时刻")
}
