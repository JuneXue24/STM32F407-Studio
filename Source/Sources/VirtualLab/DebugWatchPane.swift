import SwiftUI
import LabCore

struct DebugEdit {
    let address: UInt32
    let old: UInt32
    let new: UInt32
    let pauseSequence: UInt64
}

struct DebugWatchPane: View {
    @ObservedObject var model: LabModel
    let snap: DebugSnapshot
    @StudioState private var expanded: Bool
    init(model: LabModel, snap: DebugSnapshot, expanded: Bool = false) {
        self.model = model
        self.snap = snap
        _expanded = State(initialValue: expanded)
    }
    @StudioState private var query = ""
    @StudioState private var editing: DebugWatch?
    @StudioState private var editingTypedID: String?
    @StudioState private var replacement = ""
    @StudioState private var pending: DebugEdit?
    @StudioState private var confirming = false
    @StudioState private var expandedNodes: Set<String> = []

    private var choices: [DebugWatch] {
        let matching = model.debugSymbols.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return Array(matching.prefix(40))
    }

    var body: some View {
        DisclosureGroup("变量、结构体与监视 · \(model.debugWatches.count)/12", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                if let vars = model.debugVariables {
                    typedVariablesSection(vars)
                    Divider()
                }
                Text("手动 32 位 SRAM / CCM 监视 · 暂停 #\(snap.pauseSequence) 时读取（默认只读）")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("变量名或十六进制地址", text: $query).onSubmit(add)
                    Menu("全局变量") {
                        ForEach(choices, id: \.self) { watch in
                            Button(watch.name + "  " + hex(watch.address)) { addWatch(watch) }
                        }
                    }.fixedSize().disabled(choices.isEmpty)
                    Button("添加", action: add)
                }.disabled(model.debugWatches.count >= 12)
                ForEach(model.debugWatches, id: \.address) { watch in
                    watchRow(watch)
                }
            }.padding(.top, 6)
        }.panelCard()
        .alert("修改仿真内存？", isPresented: $confirming, presenting: pending) { edit in
            Button("取消", role: .cancel) {}
            Button("写入", role: .destructive) {
                editing = nil
                editingTypedID = nil
                model.inspectCPU(base: snap.base, edit: edit)
            }
        } message: { edit in
            Text("暂停 #\(edit.pauseSequence) · \(hex(edit.address))  \(hex(edit.old)) → \(hex(edit.new))\n将校验暂停序号与旧值，写入后不可撤销。")
        }
    }

    @ViewBuilder
    private func typedVariablesSection(_ vars: DebugVariableEvaluationResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("DWARF 类型求值 · 暂停 #\(vars.pauseSequence)")
                    .font(.caption.bold())
                Spacer()
                Text("已读 \(vars.bytesRead)/\(vars.byteBudget) B\(vars.budgetTruncated ? " · 已达上限" : "")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(vars.budgetTruncated ? Color.orange : Color.secondary)
            }
            if !vars.locals.isEmpty {
                Text("当前作用域局部变量（\(vars.locals.count)）")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(vars.locals) { item in
                    typedNodeView(item, depth: 0)
                }
            }
            if !vars.globals.isEmpty {
                Text("全局变量 / 结构体 / 指针（\(vars.globals.count)）")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(vars.globals) { item in
                    typedNodeView(item, depth: 0)
                }
            }
        }
    }

    private func typedNodeView(_ node: DebugEvaluatedVariable, depth: Int) -> AnyView {
        let isOpen = expandedNodes.contains(node.id)
        return AnyView(
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if !node.children.isEmpty {
                        Button {
                            if isOpen { expandedNodes.remove(node.id) }
                            else { expandedNodes.insert(node.id) }
                        } label: {
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .frame(width: 12)
                        }.buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 12)
                    }
                    Text(node.name).font(.caption.monospaced()).bold()
                    Text(node.typeName).font(.caption2).foregroundStyle(.secondary)
                    if node.isShadowed {
                        Text("外层同名").font(.caption2).foregroundStyle(.orange)
                    }
                    Spacer(minLength: 4)
                    Text(node.state.displayText)
                        .font(.caption.monospaced())
                        .foregroundStyle(node.state.isUnavailable ? Color.orange : Color.primary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    if node.canEditWord, let raw = node.state.editableUInt32 {
                        Button("修改") {
                            editing = nil
                            editingTypedID = node.id
                            replacement = hex(raw)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Spacer().frame(width: 12)
                    if let addr = node.address {
                        Text(hex(addr)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    } else if let reg = node.registerName {
                        Text("寄存器 \(reg)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    if let scope = node.scopeLabel {
                        Text(scope).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("默认只读").font(.caption2).foregroundStyle(.secondary)
                }
                if editingTypedID == node.id, let addr = node.address, let old = node.state.editableUInt32 {
                    HStack {
                        Spacer().frame(width: 12)
                        TextField("十六进制新值", text: $replacement)
                        Button("取消") { editingTypedID = nil }
                        Button("确认…") {
                            guard let new = DebugAddress.parse(replacement) else {
                                model.report(LabFailure("请输入 32 位十六进制值。")); return
                            }
                            pending = DebugEdit(address: addr, old: old, new: new, pauseSequence: snap.pauseSequence)
                            confirming = true
                        }
                    }
                }
                if isOpen && !node.children.isEmpty {
                    ForEach(node.children) { child in
                        typedNodeView(child, depth: depth + 1)
                    }
                }
            }
            .padding(.leading, CGFloat(min(depth, 4) * 12))
        )
    }

    private func watchRow(_ watch: DebugWatch) -> some View {
        let value = snap.watched[watch.address]
        let old = model.previousCPU?.watched[watch.address]
        return VStack(alignment: .leading) {
            HStack {
                Text(watch.name).lineLimit(1).help(watch.name)
                Spacer()
                if let value {
                    Text(hex(value) + " · " + String(value)).font(.caption.monospaced())
                        .foregroundStyle(old != nil && old != value ? Color.orange : Color.primary)
                    Button("修改") { editingTypedID = nil; editing = watch; replacement = hex(value) }
                }
                Button("移除") {
                    if editing == watch { editing = nil }
                    model.debugWatches.removeAll { $0 == watch }
                }
            }
            Text(hex(watch.address)).font(.caption.monospaced()).foregroundStyle(.secondary)
            if editing == watch, let value {
                HStack {
                    TextField("十六进制新值", text: $replacement)
                    Button("取消") { editing = nil }
                    Button("确认…") {
                        guard let new = DebugAddress.parse(replacement) else {
                            model.report(LabFailure("请输入 32 位十六进制值。")); return
                        }
                        pending = DebugEdit(address: watch.address, old: value, new: new, pauseSequence: snap.pauseSequence)
                        confirming = true
                    }
                }
            }
        }
    }

    private func add() {
        let exact = model.debugSymbols.filter { $0.name == query }
        if exact.count == 1 { addWatch(exact[0]); return }
        guard let address = DebugAddress.parse(query), DebugWatch.valid(address) else {
            model.report(LabFailure("请选择变量或输入 4 字节对齐的 RAM 地址。")); return
        }
        addWatch(DebugWatch(name: "RAM", address: address))
    }

    private func addWatch(_ watch: DebugWatch) {
        guard !model.debugWatches.contains(where: { $0.address == watch.address }) else { return }
        model.debugWatches.append(watch)
        query = ""
        model.inspectCPU(base: snap.base)
    }
}
