import AppKit
import SwiftUI
import LabCore

extension LabModel {
    func inspectCPU(base: UInt32, mode: DebugMode? = nil, edit: DebugEdit? = nil) {
        guard available, !busy, !isRunning else { return }
        guard DebugAddress.readable(base, count: 64) else {
            report(LabFailure("请输入能读取 64 字节的 Flash、SRAM 或 CCM 对齐地址。"))
            return
        }
        let targets = debugBreakpoints, lines = debugLines, types = debugTypes, functions = debugFunctions, watches = debugWatches
        let conditions = debugConditions, array = debugArray
        let image = (lines == nil || types == nil || functions == nil) ? firmware : nil
        let remapper = debugRemapper
        let budget = max(1, min(LabSession.maxDebugStepBudget, debugBudget))
        let token = mode == nil ? nil : DebugCancellationToken()
        let priorLocation = cpuSnapshot?.sourceResolution?.location ?? cpuSnapshot.flatMap { lines?.lookup($0.pc) }
        let priorPC = cpuSnapshot?.pc
        debugCancellation = token
        debugRunning = mode != nil
        busy = true
        Task {
            defer {
                busy = false
                debugRunning = false
                debugCancellation = nil
            }
            do {
                let existingSymbols = debugSymbols
                let activeFirmware = firmware
                let value = try await worker.run { session -> (DebugSnapshot, DebugResult?, SourceLines?, BoardSnapshot, [DebugWatch]?, DebugTypeIndex?, DebugVariableEvaluationResult?, DebugFunctionIndex?, DebugCallStack?, DebugDisassemblyWindow?, HardFaultReport?, MemoryGuardReport?) in
                    guard let session else { throw LabFailure("请先载入固件。") }
                    let mapping = lines ?? image.map { SourceIndexCache.shared.index(for: $0) }
                    let typeIdx = types ?? image.map { DebugTypeIndex(firmware: $0) }
                    let fnIdx = functions ?? image.map { DebugFunctionIndex(firmware: $0) }
                    if let edit {
                        try session.editDebugWord(edit.address, expected: edit.old, value: edit.new,
                                                  expectedPauseSequence: edit.pauseSequence)
                    }
                    let result = try mode.map {
                        try session.debugRun($0, lines: mapping, targets: targets, conditions: conditions,
                                             limit: budget, remapper: remapper, cancellation: token)
                    }
                    let cpu = try session.debugSnapshot(base: base, watches: watches, array: array,
                                                        lines: mapping, remapper: remapper,
                                                        previousLocation: priorLocation, previousPC: priorPC)
                    let vars: DebugVariableEvaluationResult?
                    if let typeIdx, typeIdx.hasDWARFInfo {
                        vars = try? session.evaluateDebugVariables(typeIndex: typeIdx, pc: cpu.pc, registers: cpu.registers)
                    } else {
                        vars = nil
                    }
                    let callStack: DebugCallStack?
                    let disasm: DebugDisassemblyWindow?
                    if let fnIdx {
                        callStack = try? session.unwindCallStack(registers: cpu.registers, functionIndex: fnIdx, lines: mapping)
                        disasm = try? session.disassembleVerifiedWindow(pc: cpu.pc, functionIndex: fnIdx, lines: mapping)
                    } else {
                        callStack = nil
                        disasm = nil
                    }
                    let loadedSymbols = image.map(DebugWatch.symbols)
                    let activeSymbols = loadedSymbols ?? existingSymbols
                    let faultRecAddr = activeSymbols.first(where: { $0.name == "g_fault_record" })?.address
                    let hardFault = try? session.analyzeHardFault(
                        registers: cpu.registers,
                        functionIndex: fnIdx,
                        lines: mapping,
                        remapper: remapper,
                        firmwareRecordAddress: faultRecAddr
                    )
                    let memRecAddr = activeSymbols.first(where: { $0.name == "g_memguard_record" })?.address
                    let memGuard: MemoryGuardReport? = activeFirmware.flatMap { fw in
                        try? session.analyzeMemoryGuard(
                            firmware: fw,
                            observationMode: .observeOnly,
                            firmwareRecordAddress: memRecAddr
                        )
                    }
                    return (cpu, result, mapping, try session.snapshot(), loadedSymbols, typeIdx, vars, fnIdx, callStack, disasm, hardFault, memGuard)
                }
                if mode != nil { state = .paused }
                debugLines = value.2
                debugTypes = value.5
                debugVariables = value.6
                debugFunctions = value.7
                debugCallStack = value.8
                debugDisassembly = value.9
                debugHardFault = value.10
                debugMemoryGuard = value.11
                selectedDisasmAddress = value.0.pc
                selectedSourceLine = value.0.sourceResolution?.location?.line ?? value.2?.lookup(value.0.pc)?.line
                if let symbols = value.4 { debugSymbols = symbols }
                previousCPU = cpuSnapshot?.markedReadOnly()
                cpuSnapshot = value.0
                accept(value.3)
                debugConditionWarning = nil
                if let result = value.1 {
                    switch result.stop {
                    case .breakpoint:
                        debugNotice = "命中断点 " + hex(result.pc)
                        if let condition = conditions[result.pc] { debugNotice += " · " + condition.description }
                        if result.interruptedCount > 0 { debugNotice += " · 途经 \(result.interruptedCount) 次中断" }
                        if freezeOnHit && instruments.collecting && !instruments.busy {
                            do {
                                try await instruments.finish(self)
                                debugNotice += " · 已冻结波形"
                            } catch {
                                debugNotice += " · 波形冻结失败"
                                instruments.report(error)
                            }
                        }
                    case .limit:
                        debugNotice = "已达 \(budget) 条指令预算上限，可继续操作（已保留 \(debugBreakpoints.count) 个用户断点）"
                    case .cancelled:
                        debugNotice = result.conditionNotice ?? "已取消执行，已有用户断点已保留"
                    case .conditionError:
                        debugConditionWarning = result.conditionNotice ?? "断点条件无法安全读取，已暂停执行。"
                        debugNotice = "条件求值暂停 " + hex(result.pc)
                    case .completed:
                        debugNotice = "已执行 \(result.steps) 条指令" + (result.interruptedCount > 0 ? "（途经 \(result.interruptedCount) 次中断）" : "")
                    }
                } else if let edit {
                    debugNotice = hex(edit.address) + " 已写入并读回 " + hex(edit.new)
                } else { debugNotice = "暂停快照已刷新" }
                dismissError()
            } catch {
                if mode != nil || edit != nil { cpuSnapshot = nil }
                report(error)
            }
        }
    }
}

struct FirmwareDebugPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var address = "20000000"
    @StudioState private var target = ""
    @StudioState private var showRegisters = false
    @StudioState private var lineAddresses: [Int: Set<UInt32>] = [:]
    var standalone = false
    @Environment(\.openWindow) private var openWindow
    private var source: [String] { model.debugSource }
    private var sourceName: String { model.debugSourceName }
    private var paused: Bool { model.available && !model.isRunning }
    private var base: UInt32 { model.cpuSnapshot?.base ?? 0x20000000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if standalone, let error = model.errorText {
                HStack {
                    Text(error).foregroundStyle(.red)
                    Spacer()
                    Button("关闭") { model.dismissError() }
                }
            }
            if standalone {
                HStack {
                    Text(model.firmware?.url.lastPathComponent ?? "未选择固件").font(.headline)
                    Text(model.state.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    Button("开发板") { openWindow(id: "board-window") }
                    Button("虚拟仪器") { openWindow(id: "instrument-window") }
                    if model.available {
                        Button("复位") { model.load(start: false, fresh: true) }
                        Button("停止") { model.stop() }
                    } else {
                        Button("打开固件…") { model.chooseFirmware() }
                    }
                }
            } else {
                Button { openWindow(id: "debug-window") } label: {
                    Label("打开独立源码调试窗口", systemImage: "macwindow.badge.plus")
                }
            }
            HStack(spacing: 8) {
                controls.disabled(model.busy)
                if model.debugRunning {
                    Button("取消执行") { model.cancelDebugRun() }
                        .tint(.red)
                }
            }
            if paused {
                HStack(spacing: 8) {
                    Text("执行预算").font(.caption).foregroundStyle(.secondary)
                    Picker("执行预算", selection: $model.debugBudget) {
                        ForEach([64, 128, 512, 1024], id: \.self) { n in
                            Text("\(n) 条指令").tag(n)
                        }
                    }.labelsHidden().fixedSize()
                    Text("顶部普通运行不检查断点；达预算后可继续操作且不丢失用户断点。").font(.caption).foregroundStyle(.secondary)
                }.disabled(model.busy)
                if let warning = model.debugConditionWarning {
                    Text(warning).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                if let snap = model.cpuSnapshot {
                    Text(model.debugNotice).foregroundStyle(Studio.accent).textSelection(.enabled)
                    Group {
                        if standalone {
                            HSplitView {
                                VStack(alignment: .leading, spacing: 10) {
                                    sourceView(snap)
                                    ScrollView { code(snap) }
                                }.padding(.trailing, 10).frame(minWidth: 410, maxWidth: .infinity)
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 12) {
                                        boardStatus
                                        HardFaultPanel(model: model)
                                        MemoryGuardPanel(model: model)
                                        BreakpointList(model: model)
                                        DebugWatchPane(model: model, snap: snap, expanded: true)
                                        DebugArrayPane(model: model, snap: snap)
                                        core(snap)
                                        stack(snap)
                                        memory(snap)
                                    }.padding(.leading, 10)
                                }.frame(minWidth: 415, idealWidth: 455, maxWidth: 670)
                            }
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    HardFaultPanel(model: model)
                                    MemoryGuardPanel(model: model)
                                    core(snap)
                                    sourceView(snap)
                                    BreakpointList(model: model)
                                    stack(snap)
                                    DebugWatchPane(model: model, snap: snap)
                                    DebugArrayPane(model: model, snap: snap)
                                    code(snap)
                                    memory(snap)
                                }
                            }
                        }
                    }.disabled(model.busy)
                }
            } else {
                Text("暂停后可检查指令、设置断点和对比内存变化。").foregroundStyle(.secondary)
            }
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .controlSize(.small)
        .onAppear { address = hex(base); refreshIfNeeded() }
        .onChange(of: model.busy) { _, busy in if !busy { refreshIfNeeded() } }
        .onChange(of: base) { _, value in address = hex(value) }
    }

    @ViewBuilder private var controls: some View {
        if model.isRunning {
            Button("暂停并查看") { model.pause() }
        } else if !model.available {
            HStack {
                Button("载入并停在入口") { model.load() }.disabled(model.firmware == nil)
                Button("打开 C 调试示例") { model.example(.debugger) }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack { runButtons; Divider().frame(height: 18); sourceButtons }.fixedSize()
                VStack(alignment: .leading) { HStack { runButtons }; HStack { sourceButtons } }
            }
        }
    }

    @ViewBuilder private var runButtons: some View {
        Button("运行到断点") { model.inspectCPU(base: base, mode: .breakpoint) }
            .keyboardShortcut(KeyEquivalent(Character("\u{F708}")), modifiers: [])
            .buttonStyle(.glassProminent).disabled(model.debugBreakpoints.isEmpty)
            .help("F5 · 运行到断点")
        Button("指令单步") { model.inspectCPU(base: base, mode: .instruction) }
        Button("刷新") { model.inspectCPU(base: base) }
    }

    @ViewBuilder private var sourceButtons: some View {
        let mapped = model.cpuSnapshot.flatMap { model.debugLines?.lookup($0.pc) } != nil
        Button("跳过 F10") { model.inspectCPU(base: base, mode: .over) }
            .keyboardShortcut(KeyEquivalent(Character("\u{F70D}")), modifiers: []).disabled(!mapped)
        Button("进入 F11") { model.inspectCPU(base: base, mode: .into) }
            .keyboardShortcut(KeyEquivalent(Character("\u{F70E}")), modifiers: []).disabled(!mapped)
        Button("跳出 ⇧F11") { model.inspectCPU(base: base, mode: .out) }
            .keyboardShortcut(KeyEquivalent(Character("\u{F70E}")), modifiers: .shift)
            .disabled(model.cpuSnapshot?.frames.isEmpty != false)
    }

    @ViewBuilder private var boardStatus: some View {
        if let board = model.snapshot {
            HStack(spacing: 12) {
                ForEach(board.leds.indices, id: \.self) { index in
                    let on = board.leds[index]
                    Label("L\(index+1)", systemImage: on == nil ? "circle.dashed" : "circle.fill")
                        .foregroundStyle(on == true ? Color.green : Color.secondary)
                }
                Spacer()
                Label("蜂鸣器", systemImage: board.buzzer == true ? "speaker.wave.2.fill" : "speaker.slash")
            }.font(.caption)
        }
    }

    private func refreshIfNeeded() {
        guard paused, !model.busy, model.errorText == nil else { return }
        if let current = model.cpuSnapshot, let board = model.snapshot, current.pc == (board.pc & ~1) { return }
        model.inspectCPU(base: base)
    }

    private func core(_ snap: DebugSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("暂停 #\(snap.pauseSequence)").font(.caption.monospaced()).foregroundStyle(.secondary)
                if snap.isReadOnly {
                    Text("只读历史快照").font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Text(snap.readableRanges.map(\.name).joined(separator: " / ")).font(.caption).foregroundStyle(.secondary)
            }
            if !snap.readErrors.isEmpty {
                Text(snap.readErrors.joined(separator: "；")).font(.caption).foregroundStyle(.orange)
            }
            DisclosureGroup(isExpanded: $showRegisters) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), alignment: .leading)], alignment: .leading) {
                    ForEach(["SP", "MSP", "PSP", "LR", "CONTROL", "XPSR"] + (0...12).map { "R" + String($0) }, id: \.self) { name in
                        let old = model.previousCPU?.registers[name]
                        Text(name + " " + (snap.registers[name].map(hex) ?? "—"))
                            .foregroundStyle(old != nil && old != snap.registers[name] ? Color.orange : Color.primary)
                    }
                }
            } label: { Text("PC  " + hex(snap.pc) + "    内核寄存器").bold() }
            .font(.callout.monospaced())
        }
    }

    @ViewBuilder private func sourceView(_ snap: DebugSnapshot) -> some View {
        let resolution = snap.sourceResolution ?? model.debugLines?.resolve(snap.pc, remapper: model.debugRemapper)
        if let location = resolution?.location ?? model.debugLines?.lookup(snap.pc) {
            let desc = resolution?.fileDescriptor ?? model.debugLines?.descriptor(for: location)
            let displayName = desc?.displayName ?? location.basename
            let fileID = location.fileID
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName + " · 第 \(location.line) 行").font(.headline)
                        if let path = desc?.normalizedPath, !path.isEmpty {
                            Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button("重映射工程目录…") { chooseProjectRoot(for: desc) }
                    Button("选择源码…") { chooseSource(location.basename, fileID: fileID) }
                }
                if let reason = resolution?.reason {
                    Text(reason).font(.caption).foregroundStyle(resolution?.isOptimizedJump == true ? .orange : .secondary)
                }
                if model.debugSourceFileID == fileID && source.indices.contains(location.line - 1) {
                    Text("点行号切换断点 · 空心圆表示可执行行").font(.caption)
                    sourceRows(location, pc: snap.pc)
                } else if resolution?.reason == nil {
                    Text("请选择编译时使用的同名 UTF-8 源文件或重映射工程根目录。").font(.caption)
                }
            }.panelCard()
            .task(id: "\(fileID)|\(model.debugRemapper.projectRoot?.path ?? "")") {
                lineAddresses = model.debugLines?.breakpoints(fileID: fileID) ?? [:]
                loadMappedOrDemoSource(location: location, descriptor: desc)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("源码定位 · 地址视图").font(.headline)
                    Spacer()
                    Button("重映射工程目录…") { chooseProjectRoot(for: nil) }
                }
                Text(resolution?.reason ?? "地址 \(hex(snap.pc)) 没有可用的 DWARF 2–4 行号，已保留反汇编与地址视图。")
                    .font(.caption).foregroundStyle(.secondary)
            }.panelCard()
        }
    }

    private func sourceRows(_ location: SourceLocation, pc: UInt32) -> some View {
        ScrollViewReader { reader in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(1..<(source.count + 1), id: \.self) { line in
                        let addresses = lineAddresses[line] ?? []
                        let active = !addresses.isDisjoint(with: model.debugBreakpoints)
                        let isPC = line == location.line
                        let isSelected = model.selectedSourceLine == line && !isPC
                        HStack(spacing: 8) {
                            Button {
                                if active { model.debugBreakpoints.subtract(addresses) }
                                else { model.debugBreakpoints.formUnion(addresses) }
                            } label: {
                                HStack {
                                    Image(systemName: active ? "circle.fill" : "circle")
                                        .foregroundStyle(active ? Color.red : Color.secondary)
                                        .opacity(addresses.isEmpty ? 0 : 1)
                                    Text(String(line)).frame(minWidth: 32, alignment: .trailing)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(addresses.isEmpty)
                            Text(source[line-1])
                                .textSelection(.enabled)
                                .help(hoverInfo(source[line-1]))
                                .onTapGesture {
                                    model.selectedSourceLine = line
                                    if let firstAddr = model.debugDisassembly?.rows(forFileID: location.fileID, line: line).first?.instruction.address ?? addresses.min() {
                                        model.selectedDisasmAddress = firstAddr
                                    }
                                }
                        }
                        .foregroundStyle(isPC ? Studio.accent : (isSelected ? Color.orange : Color.secondary))
                        .padding(.vertical, 2)
                        .background(isPC ? Studio.accent.opacity(0.12) : (isSelected ? Color.orange.opacity(0.12) : .clear))
                        .id(line)
                    }
                }.font(.callout.monospaced())
            }
            .frame(minHeight: standalone ? 245 : 200, maxHeight: standalone ? 430 : 200)
            .onAppear { reader.scrollTo(location.line, anchor: .center) }
            .onChange(of: pc) { _, _ in reader.scrollTo(location.line, anchor: .center) }
            .onChange(of: model.selectedSourceLine) { _, targetLine in
                if let targetLine, source.indices.contains(targetLine - 1) {
                    reader.scrollTo(targetLine, anchor: .center)
                }
            }
        }
    }

    private func hoverInfo(_ line: String) -> String {
        guard !model.debugWatches.isEmpty, let snap = model.cpuSnapshot else { return "" }
        let words = Set(line.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init))
        return model.debugWatches.compactMap { watch -> String? in
            guard watch.name != "RAM", words.contains(watch.name), let value = snap.watched[watch.address] else { return nil }
            return "监视项 \(watch.name) [\(hex(watch.address))] = \(value) · \(hex(value))"
        }.joined(separator: "\n")
    }

    private func stack(_ snap: DebugSnapshot) -> some View {
        let callStack = model.debugCallStack
        let title = callStack.map { "调用栈 · \($0.frames.count) 帧 · \($0.activeStack.rawValue)" } ?? "调用跟踪 · \(snap.frames.count) 层"
        return DisclosureGroup(title) {
            VStack(alignment: .leading, spacing: 5) {
                if let cs = callStack {
                    HStack(spacing: 8) {
                        Text("活动栈：\(cs.activeStack.rawValue)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        if let msp = cs.msp { Text("MSP \(hex(msp))").font(.caption2.monospaced()).foregroundStyle(.secondary) }
                        if let psp = cs.psp, psp != 0 { Text("PSP \(hex(psp))").font(.caption2.monospaced()).foregroundStyle(.secondary) }
                    }
                    if cs.stopReason != .reachedEntry {
                        Text(cs.stopReason.summary)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                    ForEach(cs.frames) { frame in
                        Button {
                            model.selectedDisasmAddress = frame.pc
                            if let loc = frame.sourceLocation { model.selectedSourceLine = loc.line }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("#\(frame.index)").foregroundStyle(.secondary)
                                    Text(frame.displayTitle).bold()
                                    Text("[\(frame.stackKind.rawValue) · \(frame.confidence.rawValue)]")
                                        .foregroundStyle(frame.confidence == .candidate ? .orange : (frame.confidence == .exceptionFrame ? .purple : .secondary))
                                    if let src = frame.displaySource { Text(src).foregroundStyle(Studio.accent) }
                                    Spacer(minLength: 0)
                                }
                                if let note = frame.note {
                                    Text(note).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption.monospaced())
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } else {
                    Text("只记录本调试器跟踪的 BL / BLX，普通运行会清空。").font(.caption)
                    ForEach(snap.frames.indices.reversed(), id: \.self) { index in
                        let frame = snap.frames[index]
                        let line = model.debugLines?.lookup(frame.call)
                        let label = line.map { (model.debugLines?.descriptor(for: $0)?.displayName ?? $0.basename) + ":\($0.line)" }
                        let prefix = frame.kind == .interrupt ? "[中断 #\(frame.exceptionNumber)] " : ""
                        Text(prefix + (label ?? hex(frame.call)) +
                             " → " + hex(frame.destination) + "  返回 " + hex(frame.resume))
                            .font(.caption.monospaced())
                            .foregroundStyle(frame.kind == .interrupt ? Color.orange : Color.primary)
                            .textSelection(.enabled)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadMappedOrDemoSource(location: SourceLocation, descriptor: SourceFileDescriptor?) {
        if let descriptor, let mapped = model.debugRemapper.resolveLocalURL(for: descriptor) {
            readSource(mapped, fileID: location.fileID)
            return
        }
        guard model.debugSourceFileID != location.fileID, location.basename == "debug-demo.c",
              let url = Bundle.main.url(forResource: "debug-demo", withExtension: "elf"),
              let demo = try? Firmware(url: url), model.firmware?.sha256 == demo.sha256,
              let file = Bundle.main.url(forResource: "debug-demo", withExtension: "c") else { return }
        readSource(file, fileID: location.fileID)
    }

    private func chooseProjectRoot(for descriptor: SourceFileDescriptor?) {
        let panel = NSOpenPanel()
        panel.title = "选择 C 工程根目录以重映射 DWARF 源码路径"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.debugRemapper.projectRoot = url
        if let digest = model.firmware?.sha256 {
            SourceIndexCache.shared.setRemapper(model.debugRemapper, for: digest)
        }
        if let descriptor, let resolved = model.debugRemapper.resolveLocalURL(for: descriptor) {
            readSource(resolved, fileID: descriptor.id)
        }
        model.inspectCPU(base: base)
    }

    private func chooseSource(_ name: String, fileID: String) {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.lastPathComponent == name else { model.report(LabFailure("请选择 " + name)); return }
        model.debugRemapper.manualMappings[fileID] = url
        if let digest = model.firmware?.sha256 {
            SourceIndexCache.shared.setRemapper(model.debugRemapper, for: digest)
        }
        readSource(url, fileID: fileID)
    }

    private func readSource(_ url: URL, fileID: String) {
        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let count = info.fileSize, count <= 4_000_000 else {
                throw LabFailure("请选择不超过 4 MB 的源文件。")
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            model.debugSource = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            model.debugSourceName = url.lastPathComponent
            model.debugSourceFileID = fileID
        } catch { model.report(error) }
    }

    private func code(_ snap: DebugSnapshot) -> some View {
        let disasm = model.debugDisassembly
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("反汇编 · 已验证指令边界").font(.headline)
                Spacer()
                if let disasm, !disasm.hasSourceCoverage {
                    Text("无源码区域").font(.caption2).foregroundStyle(.orange)
                }
            }
            if let disasm {
                Text(disasm.boundaryNote).font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                TextField("十六进制断点地址", text: $target).onSubmit(add)
                Button("添加", action: add)
            }
            if let disasm, !disasm.rows.isEmpty {
                ForEach(disasm.rows) { row in
                    let item = row.instruction
                    let isSelected = model.selectedDisasmAddress == item.address && !row.isCurrentPC
                    HStack(spacing: 5) {
                        Button {
                            if !model.debugBreakpoints.insert(item.address).inserted { model.debugBreakpoints.remove(item.address) }
                        } label: {
                            Image(systemName: model.debugBreakpoints.contains(item.address) ? "circle.fill" : "circle").foregroundStyle(.red)
                        }.buttonStyle(.plain)
                        Button {
                            model.selectedDisasmAddress = item.address
                            if let loc = row.sourceLocation { model.selectedSourceLine = loc.line }
                        } label: {
                            HStack(spacing: 5) {
                                Text(hex(item.address))
                                Text(item.bytes).frame(minWidth: 78, alignment: .leading)
                                Text(item.assembly)
                                Spacer(minLength: 4)
                                if let src = row.sourceLabel {
                                    Text(src).foregroundStyle(.secondary)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    .font(.caption.monospaced()).padding(.vertical, 3)
                    .background(row.isCurrentPC ? Studio.accent.opacity(0.16) : (isSelected ? Color.orange.opacity(0.14) : Color.clear))
                }
            } else {
                if snap.instructions.isEmpty { Text("PC 不在可解码的 Flash 或 SRAM 范围。") }
                ForEach(snap.instructions.prefix(10)) { item in
                    Button {
                        if !model.debugBreakpoints.insert(item.address).inserted { model.debugBreakpoints.remove(item.address) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: model.debugBreakpoints.contains(item.address) ? "circle.fill" : "circle").foregroundStyle(.red)
                            Text(hex(item.address))
                            Text(item.bytes).frame(minWidth: 78, alignment: .leading)
                            Text(item.assembly)
                            Spacer(minLength: 0)
                        }.font(.caption.monospaced()).padding(.vertical, 3).contentShape(Rectangle())
                            .background(item.address == snap.pc ? Studio.accent.opacity(0.16) : Color.clear)
                    }.buttonStyle(.plain)
                }
            }
        }.panelCard()
    }

    private func add() {
        guard let value = DebugAddress.parse(target), DebugAddress.code(value) else {
            model.report(LabFailure("断点需要 Flash 或 SRAM 中的偶数地址。")); return
        }
        model.debugBreakpoints.insert(value)
        target = ""
    }

    private func memory(_ snap: DebugSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("内存 · 64 B · 橙色标记变化").font(.headline)
            HStack {
                Menu("区域") {
                    Button("SRAM") { jump(Board.sram.lowerBound) }
                    Button("Flash") { jump(Board.flash.lowerBound) }
                    Button("CCM") { jump(Board.ccm.lowerBound) }
                }.fixedSize()
                TextField("地址", text: $address).onSubmit(go)
                Button("定位", action: go)
                Button("上一页") { jump(snap.base - 64) }.disabled(!DebugAddress.readable(snap.base - 64, count: 64))
                Button("下一页") { jump(snap.base + 64) }.disabled(!DebugAddress.readable(snap.base + 64, count: 64))
            }
            ForEach(0..<8, id: \.self) { row in
                Text(memoryRow(snap, row: row)).font(.callout.monospaced()).textSelection(.enabled)
            }
        }.panelCard()
    }

    private func memoryRow(_ snap: DebugSnapshot, row: Int) -> AttributedString {
        var text = AttributedString(hex(snap.base + UInt32(row*8)) + "  ")
        for i in row*8..<(row+1)*8 {
            var byte = AttributedString(String(format: "%02X ", snap.memory[i]))
            if let old = model.previousCPU, old.base == snap.base && old.memory[i] != snap.memory[i] {
                byte.foregroundColor = Color.orange
            }
            text += byte
        }
        return text
    }

    private func jump(_ value: UInt32) { address = hex(value); model.inspectCPU(base: value) }
    private func go() {
        guard let value = DebugAddress.parse(address) else { model.report(LabFailure("请输入十六进制地址。")); return }
        jump(value)
    }
}
