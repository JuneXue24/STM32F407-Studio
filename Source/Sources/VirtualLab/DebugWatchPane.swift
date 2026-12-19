import SwiftUI
import LabCore

struct DebugEdit {
    let address: UInt32
    let old: UInt32
    let new: UInt32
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
    @StudioState private var replacement = ""
    @StudioState private var pending: DebugEdit?
    @StudioState private var confirming = false

    private var choices: [DebugWatch] {
        let matching = model.debugSymbols.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return Array(matching.prefix(40))
    }

    var body: some View {
        DisclosureGroup("变量监视 · \(model.debugWatches.count)/12", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 7) {
                Text("32 位 SRAM / CCM · 暂停时读取").font(.caption).foregroundStyle(.secondary)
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
                model.inspectCPU(base: snap.base, edit: edit)
            }
        } message: { edit in
            Text(hex(edit.address) + "  " + hex(edit.old) + " → " + hex(edit.new) + "\n会影响当前仿真，不能撤销。")
        }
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
                    Button("修改") { editing = watch; replacement = hex(value) }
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
                        pending = DebugEdit(address: watch.address, old: value, new: new)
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
