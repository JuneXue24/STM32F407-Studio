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
        let targets = debugBreakpoints, lines = debugLines, watches = debugWatches
        let image = lines == nil ? firmware : nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await worker.run { session -> (DebugSnapshot, DebugResult?, SourceLines?, BoardSnapshot, [DebugWatch]?) in
                    guard let session else { throw LabFailure("请先载入固件。") }
                    let mapping = lines ?? image.map { SourceLines(firmware: $0) }
                    if let edit { try session.editDebugWord(edit.address, expected: edit.old, value: edit.new) }
                    let result = try mode.map { try session.debugRun($0, lines: mapping, targets: targets) }
                    let cpu = try session.debugSnapshot(base: base, watches: watches)
                    return (cpu, result, mapping, try session.snapshot(), image.map(DebugWatch.symbols))
                }
                if mode != nil { state = .paused }
                debugLines = value.2
                if let symbols = value.4 { debugSymbols = symbols }
                previousCPU = cpuSnapshot
                cpuSnapshot = value.0
                accept(value.3)
                if let result = value.1 {
                    switch result.stop {
                    case .breakpoint: debugNotice = "命中断点 " + hex(result.pc)
                    case .limit: debugNotice = "已达 128 条上限，尚未到达目标"
                    case .completed: debugNotice = "已执行 \(result.steps) 条指令"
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
    @State private var address = "20000000"
    @State private var target = ""
    @State private var showRegisters = false
    @State private var lineAddresses: [Int: Set<UInt32>] = [:]
    @State private var sourceName = ""
    @State private var source: [String] = []
    private var paused: Bool { model.available && !model.isRunning }
    private var base: UInt32 { model.cpuSnapshot?.base ?? 0x20000000 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if model.isRunning {
                        Button("暂停并查看") { model.pause() }
                    } else if !model.available {
                        Button("载入并停在入口") { model.load() }.disabled(model.firmware == nil)
                        Button("打开 C 调试示例") { model.example(.debugger) }
                    } else {
                        Button("指令单步") { model.inspectCPU(base: base, mode: .instruction) }
                        Button("运行到断点") { model.inspectCPU(base: base, mode: .breakpoint) }
                            .buttonStyle(.glassProminent).disabled(model.debugBreakpoints.isEmpty)
                        Button("刷新") { model.inspectCPU(base: base) }
                    }
                }
                if paused {
                    Text("每次最多 128 条指令。顶部普通运行不检查断点。").font(.caption).foregroundStyle(.secondary)
                    if let snap = model.cpuSnapshot {
                        Text(model.debugNotice).foregroundStyle(Studio.accent)
                        core(snap)
                        HStack {
                            let mapped = model.debugLines?.lookup(snap.pc) != nil
                            Text("源码").foregroundStyle(.secondary)
                            Button("进入") { model.inspectCPU(base: base, mode: .into) }.disabled(!mapped)
                            Button("跳过") { model.inspectCPU(base: base, mode: .over) }.disabled(!mapped)
                            Button("跳出") { model.inspectCPU(base: base, mode: .out) }.disabled(snap.frames.isEmpty)
                        }
                        sourceView(snap)
                        stack(snap)
                        DebugWatchPane(model: model, snap: snap)
                        code(snap)
                        memory(snap)
                    }
                } else {
                    Text("暂停后可检查指令、设置断点和对比内存变化。").foregroundStyle(.secondary)
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small).disabled(model.busy)
        .onAppear { address = hex(base); refreshIfNeeded() }
        .onChange(of: model.busy) { _, busy in if !busy { refreshIfNeeded() } }
        .onChange(of: model.firmware?.sha256) { _, _ in source = []; sourceName = ""; address = "20000000" }
    }

    private func refreshIfNeeded() {
        guard paused, !model.busy, model.errorText == nil else { return }
        if let current = model.cpuSnapshot, let board = model.snapshot, current.pc == (board.pc & ~1) { return }
        model.inspectCPU(base: base)
    }

    private func core(_ snap: DebugSnapshot) -> some View {
        DisclosureGroup(isExpanded: $showRegisters) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), alignment: .leading)], alignment: .leading) {
                ForEach(["SP","LR"] + (0...12).map { "R" + String($0) }, id: \.self) { name in
                    let old = model.previousCPU?.registers[name]
                    Text(name + " " + (snap.registers[name].map(hex) ?? "—"))
                        .foregroundStyle(old != nil && old != snap.registers[name] ? Color.orange : Color.primary)
                }
            }
        } label: { Text("PC  " + hex(snap.pc) + "    内核寄存器").bold() }
        .font(.callout.monospaced())
    }

    @ViewBuilder private func sourceView(_ snap: DebugSnapshot) -> some View {
        if let location = model.debugLines?.lookup(snap.pc) {
            let name = location.file.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? location.file
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(name + " · 第 \(location.line) 行").font(.headline)
                    Spacer()
                    Button("选择源码…") { chooseSource(name) }
                }
                if sourceName == name && source.indices.contains(location.line - 1) {
                    Text("点行号切换断点 · 空心圆表示可执行行").font(.caption)
                    sourceRows(location, pc: snap.pc)
                } else { Text("请选择编译时使用的同名 UTF-8 源文件。").font(.caption) }
            }.panelCard()
            .task(id: location.file) {
                lineAddresses = model.debugLines?.breakpoints(file: location.file) ?? [:]
                loadDemoSource(name)
            }
        } else {
            Text("此地址没有可用的 DWARF 2–4 行号。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func sourceRows(_ location: SourceLocation, pc: UInt32) -> some View {
        ScrollViewReader { reader in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(1..<(source.count + 1), id: \.self) { line in
                        let addresses = lineAddresses[line] ?? []
                        let active = !addresses.isDisjoint(with: model.debugBreakpoints)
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
                            Text(source[line-1]).textSelection(.enabled)
                        }
                        .foregroundStyle(line == location.line ? Studio.accent : Color.secondary)
                        .padding(.vertical, 2)
                        .background(line == location.line ? Studio.accent.opacity(0.12) : .clear)
                        .id(line)
                    }
                }.font(.callout.monospaced())
            }
            .frame(height: 200)
            .onAppear { reader.scrollTo(location.line, anchor: .center) }
            .onChange(of: pc) { _, _ in reader.scrollTo(location.line, anchor: .center) }
        }
    }

    private func stack(_ snap: DebugSnapshot) -> some View {
        DisclosureGroup("调用跟踪 · \(snap.frames.count) 层") {
            VStack(alignment: .leading, spacing: 4) {
                Text("只记录本调试器跟踪的 BL / BLX，普通运行会清空。").font(.caption)
                ForEach(snap.frames.indices.reversed(), id: \.self) { index in
                    let frame = snap.frames[index]
                    let line = model.debugLines?.lookup(frame.call)
                    Text((line.map { "\($0.file):\($0.line)" } ?? hex(frame.call)) +
                         " → " + hex(frame.destination) + "  返回 " + hex(frame.resume))
                        .font(.caption.monospaced()).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadDemoSource(_ name: String) {
        guard source.isEmpty, name == "debug-demo.c",
              let url = Bundle.main.url(forResource: "debug-demo", withExtension: "elf"),
              let demo = try? Firmware(url: url), model.firmware?.sha256 == demo.sha256,
              let file = Bundle.main.url(forResource: "debug-demo", withExtension: "c") else { return }
        readSource(file)
    }

    private func chooseSource(_ name: String) {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.lastPathComponent == name else { model.report(LabFailure("请选择 " + name)); return }
        readSource(url)
    }

    private func readSource(_ url: URL) {
        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let count = info.fileSize, count <= 4_000_000 else {
                throw LabFailure("请选择不超过 4 MB 的源文件。")
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            source = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            sourceName = url.lastPathComponent
        } catch { model.report(error) }
    }

    private func code(_ snap: DebugSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("从 PC 向后解码 · 点击指令切换断点").font(.headline)
            HStack {
                TextField("十六进制断点地址", text: $target).onSubmit(add)
                Button("添加", action: add)
                Button("清空") { model.debugBreakpoints.removeAll() }
            }
            if !model.debugBreakpoints.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.debugBreakpoints.sorted(), id: \.self) { value in
                            Button(hex(value) + " ×") { model.debugBreakpoints.remove(value) }
                        }
                    }
                }
            }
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
