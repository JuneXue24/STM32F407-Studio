import SwiftUI

struct SmartLockScheduleView: View {
    let groups: [SmartLockRTOSImport.Scenario]
    @Binding var cursor: SmartLockScheduleCursor
    var comparingSources = false
    private var grouping: String { comparingSources ? "来源" : "场景" }

    var body: some View {
        if groups.indices.contains(cursor.selected) {
            let rows = groups[cursor.selected].rows
            HStack {
                if groups.count > 1 {
                    Toggle("对照各" + grouping + "首次切入与节拍差异", isOn: $cursor.compare)
                }
                Spacer()
                markers(rows)
            }
            if cursor.compare {
                overview
            } else {
                browser(rows)
            }
        } else if !groups.isEmpty {
            Button("回到首个调度场景") { cursor = SmartLockScheduleCursor() }
        } else {
            Text("未载入调度场景").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func markers(_ rows: [SmartLockRTOSImport.Switch]) -> some View {
        let visible = cursor.filter.indices(in: rows)
        let source = visible.contains(cursor.index) ? cursor.index : visible.first
        let current = cursor.compare ? nil : source.flatMap { cursor.mark(groups, row: $0) }
        if let a = cursor.a, let b = cursor.b {
            let delta = b.tick - a.tick
            Text("\(a.group == b.group ? "" : "跨" + grouping + " ")B−A \(delta) tick")
                .monospacedDigit().help("按每节拍 200 µs 折算为 \(delta * 200) µs。仅比较记录节拍。")
        }
        Menu("标记 A/B") {
            Button("将当前记录设为 A") { cursor.a = current }.disabled(current == nil)
            Button("将当前记录设为 B") { cursor.b = current }.disabled(current == nil)
            Divider()
            if let a = cursor.a {
                Button("回到 A · \(a.label)") { cursor.jump(groups, to: a) }
            }
            if let b = cursor.b {
                Button("回到 B · \(b.label)") { cursor.jump(groups, to: b) }
            }
            if let a = cursor.a, let b = cursor.b {
                let delta = b.tick - a.tick
                Text("B−A = \(delta) tick · \(delta * 200) µs")
                Text(a.group == b.group ? "同节拍内无法推算耗时" : "不同" + grouping + "仅比较相对节拍")
                Button("交换 A 和 B") {
                    cursor.a = b
                    cursor.b = a
                }
            }
            Button("清除标记") {
                cursor.a = nil
                cursor.b = nil
            }.disabled(cursor.a == nil && cursor.b == nil)
        }.fixedSize()
    }

    private var overview: some View {
        let indices = cursor.comparisonIndices(groups)
        return ScrollView {
            if groups.count > 2 {
                HStack {
                    Text("参与对照").bold()
                    ForEach(groups.indices, id: \.self) { i in
                        let mode = groups[i].mode
                        Toggle(mode, isOn: Binding(
                            get: { !cursor.excludedModes.contains(mode) },
                            set: { cursor.include(mode, enabled: $0, in: groups) }
                        ))
                        .disabled(indices.count <= 2 && indices.contains(i))
                    }
                    Spacer()
                    Button("全选") { cursor.includeAll() }.disabled(indices.count == groups.count)
                }
                .padding(.vertical, 6)
                Text("至少保留两个场景。更换组合从首处开始。对照使用完整记录。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text(grouping)
                    Text("总次数")
                    Text("Start")
                    Text("First")
                    Text("Second")
                    Text("IDLE")
                }.bold()
                ForEach(indices, id: \.self) { i in
                    let group = groups[i]
                    GridRow {
                        Button(group.mode) { cursor.show(groups, group: i, row: 0) }
                        Text(String(group.rows.count))
                        ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in
                            if let row = group.rows.firstIndex(where: { $0.task == task }) {
                                Button(String(group.rows[row].tick)) { cursor.show(groups, group: i, row: row) }
                                    .buttonStyle(.link)
                                    .help("查看 \(group.mode) 的 \(task) 首次切入 · #\(row + 1)")
                                    .accessibilityLabel("\(group.mode) 的 \(task) 首次切入，第 \(row + 1) 条，节拍 \(group.rows[row].tick)")
                            } else {
                                Text("未切入").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.padding(8).monospacedDigit()
            Text("每节拍 200 µs。点节拍查看该任务首次切入的原始记录。未切入仅限对应记录。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            SmartLockTickReview(groups: indices.map { groups[$0] }, position: $cursor.differenceIndex,
                                query: $cursor.differenceQuery) { group, row in
                guard indices.indices.contains(group) else { return }
                cursor.show(groups, group: indices[group], row: row)
            }
        }
    }

    @ViewBuilder
    private func browser(_ rows: [SmartLockRTOSImport.Switch]) -> some View {
        let visible = cursor.filter.indices(in: rows)
        let position = visible.firstIndex(of: cursor.index) ?? 0
        Picker(grouping, selection: Binding(get: { cursor.selected }, set: { cursor.selectScenario(groups, at: $0) })) {
            ForEach(groups.indices, id: \.self) { i in
                Text(groups[i].mode).tag(i)
            }
        }.pickerStyle(.segmented)
        HStack {
            Picker("任务", selection: $cursor.filter.task) {
                Text("全部").tag("")
                ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in Text(task).tag(task) }
            }.frame(width: 148)
            Text("节拍")
            TextField("0", text: $cursor.filter.start).frame(width: 55).accessibilityLabel("起始节拍")
            Text("至")
            TextField("740", text: $cursor.filter.end).frame(width: 55).accessibilityLabel("结束节拍")
            Button("清除筛选") { cursor.filter = SmartLockSwitchFilter() }
                .disabled(cursor.filter == SmartLockSwitchFilter())
            Spacer()
            Text("\(visible.count) / \(rows.count) 条").monospacedDigit()
        }
        if cursor.filter.range == nil {
            Text("节拍范围应为 0–740 的整数，起点不晚于终点。留空使用默认边界。")
                .foregroundStyle(.orange)
            Spacer()
        } else if visible.isEmpty {
            ContentUnavailableView("筛选范围内无切入记录", systemImage: "line.3.horizontal.decrease",
                                   description: Text("请调整任务或节拍范围。"))
        } else {
            filteredRows(rows, visible: visible, position: position)
        }
    }

    @ViewBuilder
    private func filteredRows(_ rows: [SmartLockRTOSImport.Switch], visible: [Int], position: Int) -> some View {
        let source = visible[position]
        HStack {
            Text("筛选内跳转")
            Spacer()
            ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in
                let hits = visible.filter { rows[$0].task == task }
                Button("\(task) · \(hits.count)") {
                    if let next = hits.first(where: { $0 > source }) ?? hits.first { cursor.index = next }
                }.disabled(hits.isEmpty).help("定位下一次切入，末尾回到首次")
            }
        }
        let match = SmartLockSwitchFilter.tick(cursor.query).flatMap { tick in
            visible.first { rows[$0].tick >= tick }
        }
        HStack {
            TextField("节拍 0–740", text: $cursor.query).frame(width: 112)
            Button("定位到该节拍或之后") { if let match { cursor.index = match } }.disabled(match == nil)
            if !cursor.query.isEmpty && match == nil { Text("无匹配或输入有误").foregroundStyle(.orange) }
            Spacer()
            let sameTick = visible.filter { rows[$0].tick == rows[source].tick }.count
            Text("同节拍可见 \(sameTick) 条")
        }
        let step = Binding<Int>(get: { position }, set: { next in
            if visible.indices.contains(next) { cursor.index = visible[next] }
        })
        Stepper("原序号 #\(source + 1) · \(rows[source].task) · \(rows[source].tick) tick · 优先级 \(rows[source].priority)",
                value: step, in: 0...(visible.count - 1))
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(visible, id: \.self) { i in
                        let row = rows[i]
                        Button {
                            cursor.index = i
                        } label: {
                            HStack {
                                Text("#\(i + 1)").frame(width: 60, alignment: .leading)
                                Text(row.task).frame(width: 90, alignment: .leading)
                                Text("优先级 \(row.priority)")
                                Spacer()
                                Text("\(row.tick) tick · \(row.tick * 200) µs")
                            }.padding(6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(source == i ? Color.accentColor.opacity(0.18) : Color.clear)
                        .id(i)
                    }
                }
            }
            .onAppear { cursor.index = source; proxy.scrollTo(source, anchor: .center) }
            .onChange(of: source) { _, i in proxy.scrollTo(i, anchor: .center) }
            .onChange(of: cursor.filter) { _, _ in cursor.index = source; proxy.scrollTo(source, anchor: .center) }
            .onChange(of: cursor.selected) { _, _ in proxy.scrollTo(source, anchor: .center) }
        }
        Text("范围包含两端。对照使用完整记录，跳转到范围外会清除筛选。切入次数不代表 CPU 使用率。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

/// Temporary cursor, filters and marks; nothing is applied to the loaded trace.
struct SmartLockSourceSwitchSheet: View {
    let mode: String
    let groups: [SmartLockRTOSImport.Scenario]
    @Environment(\.dismiss) private var dismiss
    @StudioState private var cursor = SmartLockScheduleCursor(compare: true)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("同场景切入对照 · " + mode).font(.title2.bold())
                Spacer()
                Button("返回预览") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("比较当前与待载入两份记录。查看原序号后，重新勾选对照即可返回。此处的筛选和 A/B 标记仅在预览中保留。")
                .font(.caption).foregroundStyle(.secondary)
            SmartLockScheduleView(groups: groups, cursor: $cursor, comparingSources: true)
        }.padding(18).frame(width: 680, height: 530)
    }
}
