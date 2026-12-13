import AppKit
import SwiftUI
import LabCore

extension LabModel {
    func inspectCPU(base: UInt32, steps: Int = 0) {
        guard available, !busy, !isRunning else { return }
        guard DebugAddress.readable(base, count: 64) else {
            report(LabFailure("请输入能读取 64 字节的 Flash、SRAM 或 CCM 对齐地址。"))
            return
        }
        let targets = debugBreakpoints
        let image = debugLines == nil ? firmware : nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await worker.run { session -> (DebugSnapshot, Int, SourceLines?, BoardSnapshot) in
                    guard let session else { throw LabFailure("请先载入固件。") }
                    var executed = 0
                    if steps == 1 {
                        try session.step()
                        executed = 1
                    } else if steps > 1 {
                        executed = try session.debugSteps(until: targets, limit: steps).steps
                    }
                    let cpu = try session.debugSnapshot(base: base)
                    return (cpu, executed, image.map { SourceLines(firmware: $0) }, try session.snapshot())
                }
                if steps > 0 { state = .paused }
                if let lines = value.2 { debugLines = lines }
                if steps > 0 || cpuSnapshot?.base != base || cpuSnapshot?.pc != value.0.pc {
                    previousCPU = cpuSnapshot
                }
                cpuSnapshot = value.0
                accept(value.3)
                if steps > 1 {
                    debugNotice = targets.contains(value.0.pc) ? "命中断点 " + hex(value.0.pc) + " · 已执行 \(value.1) 条" :
                        "已执行 \(value.1) 条，未命中。可继续查找。"
                } else { debugNotice = steps == 1 ? "已执行一条指令" : "暂停快照已刷新" }
                dismissError()
            } catch { report(error) }
        }
    }
}

struct FirmwareDebugPane: View {
    @ObservedObject var model: LabModel
    @State private var address = "20000000"
    @State private var target = ""
    @State private var showRegisters = false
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
                        Button("单步") { model.inspectCPU(base: base, steps: 1) }
                        Button("运行到断点") { model.inspectCPU(base: base, steps: 128) }
                            .buttonStyle(.glassProminent).disabled(model.debugBreakpoints.isEmpty)
                        Button("刷新") { model.inspectCPU(base: base) }
                    }
                }
                if paused {
                    Text("每次最多 128 条指令。顶部普通运行不检查断点。").font(.caption).foregroundStyle(.secondary)
                    if let snap = model.cpuSnapshot {
                        Text(model.debugNotice).foregroundStyle(Studio.accent)
                        core(snap)
                        sourceView(snap)
                        code(snap)
                        memory(snap)
                    }
                } else {
                    Text("暂停后可检查指令、设置断点和对比内存变化。").foregroundStyle(.secondary)
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small).disabled(model.busy)
        .onAppear { refreshIfNeeded() }
        .onChange(of: model.busy) { _, busy in if !busy { refreshIfNeeded() } }
        .onChange(of: model.firmware?.url) { _, _ in source = []; sourceName = ""; address = "20000000" }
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
                    ForEach(max(1,location.line-2)...min(source.count,location.line+2), id: \.self) { line in
                        Text("\(line)  " + source[line-1]).font(.callout.monospaced())
                            .foregroundStyle(line == location.line ? Studio.accent : Color.secondary)
                            .textSelection(.enabled)
                    }
                } else { Text("请选择编译时使用的同名 UTF-8 源文件。").font(.caption) }
            }.panelCard()
            .onAppear { loadDemoSource(name) }
        } else {
            Text("此地址没有可用的 DWARF 2–4 行号。").font(.caption).foregroundStyle(.secondary)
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
