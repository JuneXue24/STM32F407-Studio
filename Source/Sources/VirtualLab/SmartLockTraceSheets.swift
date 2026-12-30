import SwiftUI

struct SmartLockBatchSheet: View {
    let preview: SmartLockRTOSImport.BatchPreview
    typealias Kind = SmartLockRTOSImport.Kind
    let existing: [SmartLockRTOSImport.Document]
    let confirm: (Set<Kind>) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var selected: Set<Kind>

    init(preview: SmartLockRTOSImport.BatchPreview, existing: [SmartLockRTOSImport.Document],
         confirm: @escaping (Set<Kind>) -> Void) {
        self.preview = preview
        self.existing = existing
        self.confirm = confirm
        _selected = StudioState(wrappedValue: Set(preview.order))
    }
    @StudioState private var detail: Detail?

    private struct Detail: Identifiable {
        let id: Kind
        let rows: [SmartLockRTOSImport.Difference]
    }

    private var bookmarked: Set<Kind> {
        Set(existing.filter { !$0.bookmarks.isEmpty }.map { $0.trace.kind })
    }

    private var affected: Int {
        existing.filter { selected.contains($0.trace.kind) }.reduce(0) { $0 + $1.bookmarks.count }
    }

    private var changed: Set<Kind> {
        Set(preview.order.filter { kind in
            existing.first(where: { $0.trace.kind == kind })?.trace != preview.traces[kind]
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("预览 · " + preview.title).font(.title2.bold())
            HStack {
                Button("全选") { selected = Set(preview.order) }
                Button("仅新增或变化") { selected = changed }
                if !bookmarked.isDisjoint(with: preview.order) {
                    Button("跳过含书签类别") { selected.subtract(bookmarked) }
                        .disabled(affected == 0)
                }
                Spacer()
                Text("已选 \(selected.count) 类")
            }
            ScrollView {
                ForEach(preview.order, id: \.self) { kind in
                    if let trace = preview.traces[kind] {
                        comparison(trace, current: existing.first { $0.trace.kind == kind })
                    }
                }
            }
            if affected > 0 {
                Text("替换后有 \(affected) 个书签随旧记录移入历史。只保留一次载入或移除历史。")
                    .font(.callout).foregroundStyle(.orange)
            }
            Text("只重置勾选类别的查看位置。内容一致指解析记录相同，不核验文件来源或构建。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("载入所选记录") { confirm(selected) }.disabled(selected.isEmpty)
            }
        }.padding(18).frame(width: 590, height: 496)
        .sheet(item: $detail) { item in
            SmartLockTraceDifferences(kind: item.id, rows: item.rows)
        }
    }

    private func comparison(_ trace: SmartLockRTOSImport.Trace,
                            current: SmartLockRTOSImport.Document?) -> some View {
        let kind = trace.kind
        let status = current == nil ? "新增" : (current?.trace == trace ? "内容一致" : "有变化")
        return VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                Toggle(kind.rawValue + " · " + preview.name(for: kind), isOn: Binding(
                    get: { selected.contains(kind) },
                    set: { include in
                        if include { selected.insert(kind) } else { selected.remove(kind) }
                    }
                )).bold().lineLimit(1).truncationMode(.middle).help(preview.name(for: kind))
                Spacer()
                Text(status)
                if let current, current.trace != trace {
                    Button("逐条对照…") {
                        detail = Detail(id: kind, rows: SmartLockRTOSImport.differences(from: current.trace, to: trace))
                    }
                }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    Text(current.map { "当前 · 批次 #\($0.batch)" } ?? "当前").foregroundStyle(.secondary)
                    Text(current?.trace.overview ?? "未载入")
                    if let current, !current.bookmarks.isEmpty {
                        DisclosureGroup("当前书签 \(current.bookmarks.count) 个") {
                            ForEach(current.bookmarks) { bookmark in
                                Text(bookmark.title).font(.callout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading) {
                    Text(preview.source.rawValue).foregroundStyle(.secondary)
                    Text(trace.overview)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.monospacedDigit().textSelection(.enabled)
            if let current {
                SmartLockTraceOverview(current: current.trace, incoming: trace)
            }
        }.padding(.vertical, 3)
    }
}

struct SmartLockTraceSources: View {
    @StudioState private var report: SmartLockRTOSImport.SummarySnapshot?
    @Binding var input: SmartLockRTOSImport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("当前跟踪来源").font(.title2.bold())
            if input.mixedBatches {
                Label("这些记录分次载入，请分别解读。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            ForEach(input.entries, id: \.trace.kind) { entry in
                Divider()
                HStack {
                    Text(entry.trace.kind.rawValue).bold()
                    Text("批次 #\(entry.batch) · \(entry.source.rawValue)")
                    Spacer()
                    if !entry.bookmarks.isEmpty { Text("书签 \(entry.bookmarks.count)") }
                    Button("查看记录") {
                        input.select(entry.trace.kind)
                        dismiss()
                    }
                }
                Text(entry.name).lineLimit(1).truncationMode(.middle).help(entry.name)
                Text(entry.trace.overview).monospacedDigit().textSelection(.enabled)
            }
            Text("批次号只表示本次会话中的载入操作。相同批次也无法证明来自同一构建或启动。")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("预览教学摘要…") { report = input.summarySnapshot }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(18).frame(width: 510)
        .sheet(item: $report) { snapshot in
            SmartLockTraceReport(snapshot: snapshot)
        }
    }
}

private struct SmartLockTraceDifferences: View {
    let kind: SmartLockRTOSImport.Kind
    let rows: [SmartLockRTOSImport.Difference]
    @Environment(\.dismiss) private var dismiss
    @StudioState private var category = "全部"
    @StudioState private var field = ""
    @StudioState private var mode = ""
    @StudioState private var selected: String?
    private enum Direction: String, CaseIterable {
        case either = "不限方向"
        case positive = "增加"
        case negative = "减少"

        func accepts(_ amount: Int) -> Bool {
            switch self {
            case .either: true
            case .positive: amount > 0
            case .negative: amount < 0
            }
        }
    }

    @StudioState private var direction = Direction.either

    private func delta(_ row: SmartLockRTOSImport.Difference) -> SmartLockRTOSImport.Delta? {
        row.deltas.first { $0.name == field }
    }

    private func peaks(_ rows: [SmartLockRTOSImport.Difference]) -> [Int] {
        var maximum = 0
        var indices: [Int] = []
        for (index, row) in rows.enumerated() {
            guard let value = delta(row) else { continue }
            let magnitude = abs(value.amount)
            if magnitude > maximum {
                maximum = magnitude
                indices.removeAll(keepingCapacity: true)
            }
            if magnitude == maximum { indices.append(index) }
        }
        return indices
    }

    private func selector(_ label: String, choices: [String], value: Binding<String>) -> some View {
        Picker(label, selection: value) {
            Text("不限").tag("")
            ForEach(choices, id: \.self) { Text($0).tag($0) }
        }.frame(width: 160)
    }

    var body: some View {
        let fields = Set(rows.flatMap(\.fields)).sorted()
        let modes = Set(rows.compactMap(\.mode)).sorted()
        let numeric = !field.isEmpty && rows.contains { delta($0) != nil }
        let visible = rows.filter { row in
            (category == "全部" || row.change == category) &&
            (mode.isEmpty || row.mode == mode) &&
            (field.isEmpty || row.fields.contains(field)) &&
            (!numeric || direction.accepts(delta(row)?.amount ?? 0))
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(kind.rawValue) · \(visible.count) / \(rows.count) 处改动").font(.title2.bold())
                Spacer()
                Button("返回预览") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("类别", selection: $category) {
                ForEach(["全部", "新增", "移除", "变化"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                if !modes.isEmpty { selector("场景", choices: modes, value: $mode) }
                if !fields.isEmpty {
                    selector("字段", choices: fields, value: $field)
                        .disabled(category == "新增" || category == "移除")
                }
                Spacer()
                Button("清除筛选") {
                    category = "全部"
                    mode = ""
                    field = ""
                }
            }
            if numeric {
                Picker("差量方向", selection: $direction) {
                    ForEach(Direction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            }
            Text("筛选内 · 新增 \(visible.filter { $0.before == nil }.count) · 移除 \(visible.filter { $0.after == nil }.count) · 变化 \(visible.filter { $0.before != nil && $0.after != nil }.count)")
                .monospacedDigit()
            Text("按场景内原序号对齐。字段仅比较两侧均有的记录。中途插入可能影响后续多行。")
                .font(.callout).foregroundStyle(.secondary)
            Text(kind == .stack ? "差量为待载入减当前，每字 4 B。" : "差量为待载入减当前。节拍差按 5 kHz 换算，不能据此推断任务耗时。")
                .font(.caption).foregroundStyle(.secondary)
            results(visible)
        }.padding(18).frame(width: 560, height: 480)
        .onChange(of: category) { _, category in
            if category == "新增" || category == "移除" { field = "" }
            selected = nil
        }
        .onChange(of: field) { _, _ in
            direction = .either
            selected = nil
        }
        .onChange(of: direction) { _, _ in selected = nil }
        .onChange(of: mode) { _, _ in selected = nil }
    }

    private func results(_ visible: [SmartLockRTOSImport.Difference]) -> some View {
        let position = visible.firstIndex { $0.id == selected }
        let maxima = peaks(visible)
        return ScrollViewReader { proxy in
            HStack {
                Text(position.map { "第 \($0 + 1) / \(visible.count) 处" } ?? "未选择").monospacedDigit()
                Spacer()
                if let first = maxima.first, let value = delta(visible[first]) {
                    Button("最大幅度 · \(maxima.count) 处") {
                        let next = maxima.first { $0 > (position ?? -1) } ?? first
                        jump(next, rows: visible, proxy: proxy)
                    }.help("当前筛选内绝对差最大为 \(abs(value.amount))（原字段单位），重复点击切换并列记录")
                }
                Button("首处") { jump(0, rows: visible, proxy: proxy) }.disabled(visible.isEmpty)
                Button("上一处") { jump((position ?? 0) - 1, rows: visible, proxy: proxy) }
                    .disabled((position ?? 0) == 0)
                Button("下一处") { jump((position ?? -1) + 1, rows: visible, proxy: proxy) }
                    .disabled((position ?? -1) + 1 >= visible.count)
            }
            List(visible, selection: $selected) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(row.id) · \(row.change)").bold()
                    if !row.fields.isEmpty {
                        Text("变动字段 · " + row.fields.joined(separator: "、")).font(.callout)
                    }
                    if !row.deltas.isEmpty {
                        Text("差量 · " + row.deltas.map(\.label).joined(separator: " · "))
                            .font(.callout)
                    }
                    if let before = row.before { Text("当前 · \(before)").foregroundStyle(.secondary) }
                    if let after = row.after { Text("待载入 · \(after)") }
                }.monospacedDigit().textSelection(.enabled).tag(row.id).id(row.id)
            }.overlay { if visible.isEmpty { Text("此条件下无改动").foregroundStyle(.secondary) } }
        }
    }

    private func jump(_ i: Int, rows: [SmartLockRTOSImport.Difference], proxy: ScrollViewProxy) {
        guard rows.indices.contains(i) else { return }
        selected = rows[i].id
        proxy.scrollTo(rows[i].id, anchor: .center)
    }
}

struct SmartLockHistorySheet: View {
    typealias Plan = SmartLockRTOSImport.HistoryPreview
    @Binding var input: SmartLockRTOSImport
    let plan: Plan
    @Environment(\.dismiss) private var dismiss
    @StudioState private var detail: Plan.Change?

    private func source(_ label: String, _ document: SmartLockRTOSImport.Document?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.headline)
            if let document {
                Text("批次 #\(document.batch) · \(document.source.rawValue) · 书签 \(document.bookmarks.count)")
                Text(document.name).lineLimit(1).truncationMode(.middle).help(document.name)
                Text(document.trace.overview).foregroundStyle(.secondary)
                if !document.bookmarks.isEmpty {
                    DisclosureGroup("书签明细") {
                        ForEach(document.bookmarks) { bookmark in
                            Text(bookmark.title).font(.callout)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                Text("无记录").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("预览" + plan.action + "影响").font(.title2.bold())
            Text("目标视图 · " + (plan.selection?.rawValue ?? "暂无跟踪"))
            ScrollView {
                ForEach(plan.changes) { item in
                    Divider()
                    HStack {
                        Text(item.id.rawValue).bold()
                        Spacer()
                        if let a = item.current, let b = item.target {
                            if a.trace == b.trace {
                                Text("解析内容一致").foregroundStyle(.secondary)
                            } else {
                                Button("逐条对照…") { detail = item }
                            }
                        } else {
                            Text(item.target == nil ? "移除" : "恢复")
                        }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        source("当前", item.current)
                        source(plan.action + "后", item.target)
                    }.padding(.vertical, 6)
                    if let a = item.current, let b = item.target {
                        SmartLockTraceOverview(current: a.trace, incoming: b.trace)
                    }
                }
            }
            Text("只还原列出的类别及其查看设置。使用本次会话保存的记录，不重新读取源文件。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确认" + plan.action) {
                    guard input.historyPreview?.id == plan.id else { return }
                    if plan.undo { input.undoLoad() } else { input.redoLoad() }
                    dismiss()
                }.disabled(input.historyPreview?.id != plan.id)
            }
        }.padding(18).frame(width: 590, height: 470)
        .sheet(item: $detail) { item in
            if let a = item.current, let b = item.target {
                SmartLockTraceDifferences(kind: item.id,
                                          rows: SmartLockRTOSImport.differences(from: a.trace, to: b.trace))
            }
        }
    }
}

/// The selected export defines these two spans. Both bounds can move independently.
private struct SmartLockWaitComparison: View {
    typealias Span = SmartLockRTOSImport.WaitSpan
    typealias Point = SmartLockRTOSImport.SyncPoint
    let current: SmartLockRTOSImport.Trace
    let incoming: SmartLockRTOSImport.Trace

    var body: some View {
        if case .sync(let before) = current, case .sync(let after) = incoming {
            DisclosureGroup("同步观察区间 · 当前 → 待载入") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Span.spans) { span in
                        interval(span, before, after)
                    }
                    Text("只对照导出记录的节拍边界，不能确定 API 实际阻塞时长。")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func interval(_ span: Span, _ before: [Point], _ after: [Point]) -> some View {
        if let a = span.elapsed(before), let b = span.elapsed(after) {
            let minimum = span.minimumTicks
            let start = span.start
            let end = span.end
            let delta = SmartLockRTOSImport.Delta("间隔变化", b - a, .tick)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(span.title) #\(start + 1)–#\(end + 1) · 教学下限 \(minimum) tick").bold()
                    Spacer()
                    Text(status(a, b, minimum))
                        .foregroundStyle(b < minimum ? Color.orange : Color.secondary)
                }
                Text("起点 \(before[start].tick) → \(after[start].tick) · 终点 \(before[end].tick) → \(after[end].tick) tick")
                Text("间隔 \(a) → \(b) tick · " + delta.label)
            }.font(.callout).monospacedDigit().textSelection(.enabled)
        }
    }

    private func status(_ a: Int, _ b: Int, _ minimum: Int) -> String {
        switch (a >= minimum, b >= minimum) {
        case (true, true): "均达到下限"
        case (false, true): "恢复到下限或以上"
        case (true, false): "降至下限以下"
        case (false, false): "均低于下限"
        }
    }
}

private struct SmartLockDepthComparison: View {
    typealias Point = SmartLockRTOSImport.StackPoint
    let current: SmartLockRTOSImport.Trace
    let incoming: SmartLockRTOSImport.Trace
    @StudioState private var bytes = false

    var body: some View {
        if case .stack(let before) = current, case .stack(let after) = incoming {
            DisclosureGroup("同深度栈余量 · 当前 → 待载入") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("按字节显示", isOn: $bytes)
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 7) {
                        GridRow {
                            Text("深度与阶段")
                            Text("PSP 余量")
                            Text("历史最小余量")
                        }.bold()
                        ForEach(Array(Set(before.map(\.depth))).sorted(), id: \.self) { depth in
                            let a = before.filter { $0.depth == depth }
                            let b = after.filter { $0.depth == depth }
                            if let first = a.first, let second = b.first {
                                if a.count == 1 && b.count == 1 {
                                    line("\(depth) · 最深点", first, second)
                                } else if a.count == 2, b.count == 2, let endA = a.last, let endB = b.last {
                                    line("\(depth) · 进入", first, second)
                                    line("\(depth) · 返回", endA, endB)
                                }
                            }
                        }
                    }.font(.callout).monospacedDigit().textSelection(.enabled)
                    Text("括号为待载入减当前。正值表示余量增加。历史最小余量记录此前的最低值。")
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func line(_ label: String, _ a: Point, _ b: Point) -> some View {
        GridRow {
            Text(label)
            Text(amount(a.free, b.free))
            Text(amount(a.minimum, b.minimum))
        }
    }

    private func amount(_ a: Int, _ b: Int) -> String {
        let scale = bytes ? 4 : 1
        let unit = bytes ? "B" : "字"
        let delta = (b - a) * scale
        let sign = delta > 0 ? "+" : ""
        return "\(a * scale) → \(b * scale) \(unit)（\(sign)\(delta)）"
    }
}

private struct SmartLockTraceOverview: View {
    let current: SmartLockRTOSImport.Trace
    let incoming: SmartLockRTOSImport.Trace

    var body: some View {
        switch (current, incoming) {
        case (.schedule(let a), .schedule(let b)):
            SmartLockFirstSwitchComparison(current: a, incoming: b)
        case (.sync, .sync):
            SmartLockWaitComparison(current: current, incoming: incoming)
        case (.stack, .stack):
            SmartLockDepthComparison(current: current, incoming: incoming)
        default:
            EmptyView()
        }
    }
}

private struct SmartLockFirstSwitchComparison: View {
    typealias Scenario = SmartLockRTOSImport.Scenario
    let current: [Scenario]
    let incoming: [Scenario]

    private struct Sources: Identifiable {
        let id: String
        let groups: [Scenario]
    }

    @StudioState private var sources: Sources?

    private var modes: [String] {
        let names = current.map(\.mode)
        return names + incoming.map(\.mode).filter { !names.contains($0) }
    }

    var body: some View {
        DisclosureGroup("首次切入节拍 · 当前 → 待载入") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(modes, id: \.self) { mode in
                    let a = current.first { $0.mode == mode }
                    let b = incoming.first { $0.mode == mode }
                    HStack {
                        Text(mode).bold()
                        Spacer()
                        if let a, let b {
                            Button("按节拍对照…") {
                                sources = Sources(id: mode, groups: [
                                    Scenario(mode: "当前", rows: a.rows),
                                    Scenario(mode: "待载入", rows: b.rows)
                                ])
                            }
                        }
                        if a == nil { Text("当前无此场景") }
                        if b == nil { Text("待载入无此场景") }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 4) {
                        GridRow {
                            Text("任务")
                            Text("当前")
                            Text("待载入")
                            Text("差量")
                        }.foregroundStyle(.secondary)
                        ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in
                            comparison(task, a, b)
                        }
                    }.font(.callout).monospacedDigit().textSelection(.enabled)
                }
                Text("无场景表示文件没有该组。未切入仅表示该场景没有相应记录。差量按待载入减当前计算。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $sources) { selection in
            SmartLockSourceSwitchSheet(mode: selection.id, groups: selection.groups)
        }
    }

    private func comparison(_ task: String, _ a: Scenario?, _ b: Scenario?) -> some View {
        let before = a?.rows.first { $0.task == task }
        let after = b?.rows.first { $0.task == task }
        return GridRow {
            Text(task)
            Text(a?.firstTick(task) ?? "无场景")
            Text(b?.firstTick(task) ?? "无场景")
            if let before, let after {
                Text(SmartLockRTOSImport.Delta("节拍", after.tick - before.tick, .tick).label)
            } else {
                Text("—")
            }
        }
    }
}
