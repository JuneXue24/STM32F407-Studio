import SwiftUI
import LabCore

struct BreakpointList: View {
    @ObservedObject var model: LabModel
    @StudioState private var editing: UInt32?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("断点 · \(model.debugBreakpoints.count)").bold()
                Spacer()
                Button("清空") { model.debugBreakpoints.removeAll() }.disabled(model.debugBreakpoints.isEmpty)
            }
            if model.debugBreakpoints.isEmpty {
                Text("点源码行号或指令添加断点。").foregroundStyle(.secondary)
            }
            ForEach(model.debugBreakpoints.sorted(), id: \.self) { pc in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: model.debugConditions[pc] == nil ? "circle.fill" : "diamond.fill")
                            .foregroundStyle(.red)
                        Text(hex(pc)).monospaced()
                        if let location = model.debugLines?.lookup(pc) {
                            let label = model.debugLines?.descriptor(for: location)?.displayName ?? location.basename
                            Text("\(label):\(location.line)").font(.caption)
                        }
                        Spacer()
                        Button("条件…") { editing = pc }
                            .popover(isPresented: Binding(get: { editing == pc }, set: { if !$0 { editing = nil } })) {
                                ConditionEditor(model: model, pc: pc)
                            }
                        Button { model.debugBreakpoints.remove(pc) } label: {
                            Image(systemName: "xmark").accessibilityLabel("移除断点")
                        }
                    }
                    if let condition = model.debugConditions[pc] {
                        Text(condition.description).font(.caption.monospaced()).foregroundStyle(Studio.accent)
                    }
                }
            }
            Toggle("命中时冻结正在采集的波形", isOn: $model.freezeOnHit)
        }.panelCard()
    }
}

private struct ConditionEditor: View {
    @ObservedObject var model: LabModel
    let pc: UInt32
    @Environment(\.dismiss) private var dismiss
    @StudioState private var address = ""
    @StudioState private var op = DebugCondition.Comparison.equal
    @StudioState private var input = ""
    @StudioState private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("条件断点 · " + hex(pc)).font(.headline)
            Text("仅允许无读副作用的安全内存读取（Flash/SRAM/CCM 对齐 32 位值），禁止读取外设寄存器。").font(.caption)
            HStack {
                TextField("RAM 地址（十六进制）", text: $address)
                Menu("监视项") {
                    ForEach(model.debugWatches, id: \.address) { watch in
                        Button(watch.name + " · " + hex(watch.address)) { address = hex(watch.address) }
                    }
                }.fixedSize().disabled(model.debugWatches.isEmpty)
            }
            Picker("比较", selection: $op) {
                ForEach(DebugCondition.Comparison.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            TextField("比较值（十进制或 0x 十六进制）", text: $input)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("取消条件") { model.debugConditions[pc] = nil; dismiss() }
                    .disabled(model.debugConditions[pc] == nil)
                Spacer()
                Button("关闭") { dismiss() }
                Button("应用", action: apply).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 340)
        .onAppear {
            if let rule = model.debugConditions[pc] {
                address = hex(rule.watch.address)
                op = rule.comparison
                input = String(rule.threshold)
            } else if let first = model.debugWatches.first { address = hex(first.address) }
        }
    }

    private func apply() {
        guard let base = DebugAddress.parse(address), DebugWatch.valid(base),
              let threshold = DebugCondition.parse(input), model.debugBreakpoints.contains(pc) else {
            error = "请输入 4 字节对齐的 RAM 地址和有效的无符号整数。"
            return
        }
        let watch = model.debugWatches.first { $0.address == base } ?? DebugWatch(name: "RAM", address: base)
        model.debugConditions[pc] = DebugCondition(watch: watch, comparison: op, threshold: threshold)
        dismiss()
    }
}

struct DebugArrayPane: View {
    @ObservedObject var model: LabModel
    let snap: DebugSnapshot
    @StudioState private var address = "20000000"
    @StudioState private var count = "16"
    @StudioState private var width = 1
    @StudioState private var decimal = false
    @StudioState private var expanded = false
    @StudioState private var error = ""

    var body: some View {
        DisclosureGroup("数组监视 · 最多 256 字节", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("RAM 起始地址", text: $address)
                    TextField("个数", text: $count).frame(width: 50)
                    Picker("元素宽度", selection: $width) {
                        ForEach([1,2,4], id: \.self) { Text("u\($0 * 8)").tag($0) }
                    }.labelsHidden().fixedSize()
                    Button("监视") { apply() }
                }
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
                if let array = snap.array {
                    HStack {
                        Text(hex(array.address) + " · u\(array.width * 8)[\(array.count)]").monospaced()
                        Spacer()
                        Toggle("十进制", isOn: $decimal).toggleStyle(.button)
                        Button("移除") { model.debugArray = nil; model.inspectCPU(base: snap.base) }
                    }
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: array.width == 4 ? 147 : 102))]) {
                            ForEach(snap.elements.indices, id: \.self) { index in
                                cell(index, array: array)
                            }
                        }
                    }.frame(maxHeight: 220)
                } else {
                    Text("输入十六进制地址和十进制元素个数。").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.top, 6)
        }.panelCard()
        .onChange(of: model.debugArray, initial: true) { _, array in
            if let array {
                address = hex(array.address)
                count = String(array.count)
                width = array.width
                expanded = true
            }
        }
    }

    private func cell(_ index: Int, array: DebugArray) -> some View {
        let value = snap.elements[index]
        let prior = model.previousCPU
        let changed = prior?.array == array && prior?.elements[index] != value
        let formatted = decimal ? String(value) : String(format: "%0*X", Int32(array.width * 2), value)
        return HStack {
            Text("[\(index)]").foregroundStyle(.secondary)
            Spacer()
            Text(formatted).foregroundStyle(changed ? Color.orange : Color.primary)
        }.font(.caption.monospaced()).help(hex(array.address + UInt32(array.width * index)))
    }

    private func apply() {
        guard let start = DebugAddress.parse(address), let n = Int(count),
              let array = DebugArray(address: start, count: n, width: width) else {
            error = "请检查 RAM 范围、元素对齐和总长度（1–256 字节）。"
            return
        }
        error = ""
        model.debugArray = array
        model.inspectCPU(base: snap.base)
    }
}
