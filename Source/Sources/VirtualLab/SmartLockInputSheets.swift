import SwiftUI

struct SmartLockInputReview: View {
    @Environment(\.dismiss) private var dismiss
    let script: SmartLockInputSequence
    let range: ClosedRange<Int>
    let jump: (SmartLockInputSequence.Step) -> Void
    @StudioState private var changesOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("输入变化 · #\(range.lowerBound + 1)–\(range.upperBound + 1)").font(.title2.bold())
                Spacer()
                Toggle("隐藏重复预设", isOn: $changesOnly)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("首个预设计作一次变化。沿用项来自起点之前，单独另存片段时不会带入。点记录可回到原步骤。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(script.review(range)) { module in
                        moduleSection(module)
                        Divider()
                    }
                }
            }
        }.padding(18).frame(width: 600, height: 490)
    }

    private func moduleSection(_ module: SmartLockInputSequence.ModuleReview) -> some View {
        let changes = module.changes
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(module.id).font(.headline)
                Spacer()
                Text("输入 \(module.events.count) 次 · 变化 \(changes.count) 次").monospacedDigit()
            }
            if let previous = module.previous { link(previous, note: "起点前") }
            if module.events.isEmpty {
                Text(module.previous == nil ? "未设置" : "全段沿用，片段文件不含此项")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(changesOnly ? changes : module.events) { step in
                    link(step, note: changes.contains(step) ? "变化" : "重复")
                }
                if let final = module.final { link(final, note: "末态") }
            }
        }
    }

    private func link(_ step: SmartLockInputSequence.Step, note: String) -> some View {
        Button { jump(step) } label: {
            HStack {
                Text(note).frame(width: 58, alignment: .leading)
                Text("#\(step.id + 1) · \(step.ms) ms").frame(width: 141, alignment: .leading)
                Text(step.action.label)
            }
        }.buttonStyle(.link)
    }
}

struct SmartLockInputLocator: View {
    @Environment(\.dismiss) private var dismiss
    let script: SmartLockInputSequence
    let jump: (SmartLockInputSequence.Step) -> Void
    @StudioState private var module = ""
    @StudioState private var query = ""

    var body: some View {
        let modules = script.steps.isEmpty ? [] : script.review(0...(script.steps.count - 1))
        let source = modules.first { $0.id == module }?.events ?? script.steps
        let threshold = query.isEmpty ? 0 : Int(query)
        let valid = threshold.map { $0 >= 0 && (query.isEmpty || String($0) == query) } ?? false
        let hits = source.filter { $0.ms >= (threshold ?? 0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("定位输入").font(.title2.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("模块", selection: $module) {
                Text("全部").tag("")
                ForEach(modules) { Text($0.id).tag($0.id) }
            }.pickerStyle(.segmented)
            HStack {
                TextField("起始毫秒", text: $query).frame(width: 104)
                Text("ms 及之后")
                Spacer()
                Button("定位首条") { if let first = hits.first { jump(first) } }
                    .disabled(!valid || hits.isEmpty).keyboardShortcut(.defaultAction)
            }
            if !valid || hits.isEmpty {
                ContentUnavailableView(valid ? "该时刻之后无匹配输入" : "请输入非负整数毫秒",
                                       systemImage: "magnifyingglass")
            } else {
                List(hits) { step in
                    Button { jump(step) } label: {
                        HStack {
                            Text("#\(step.id + 1) · \(step.ms) ms").monospacedDigit()
                            Text(step.action.label)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(18).frame(width: 500, height: 400)
    }
}

struct SmartLockScriptDifferences: View {
    let original: SmartLockInputSequence
    let proposal: SmartLockInputSequence
    let insertedCount: Int
    var removed: ClosedRange<Int>? = nil

    private struct Change: Identifiable {
        let id: Int
        let before: SmartLockInputSequence.Step?
        let after: SmartLockInputSequence.Step?

        var kind: String {
            guard let before else { return "新增" }
            guard let after else { return "移除" }
            if before.action == after.action { return "时刻变化" }
            if before.ms == after.ms { return "预设变化" }
            return "时刻和预设变化"
        }
    }

    private var changes: [Change] {
        let start = proposal.cursor
        let finish = start + insertedCount
        return (0..<max(original.steps.count, proposal.steps.count)).compactMap { i in
            // Merge aligns the retained tail even if it now has different row numbers.
            if let removed {
                guard original.steps.indices.contains(i) else { return nil }
                let before = original.steps[i]
                if removed.contains(i) { return Change(id: i, before: before, after: nil) }
                let index = i < removed.lowerBound ? i : i - removed.count
                guard proposal.steps.indices.contains(index) else { return nil }
                let after = proposal.steps[index]
                if before.action == after.action, before.ms == after.ms { return nil }
                return Change(id: i, before: before, after: after)
            }
            let old = i < start ? i : (i < finish ? -1 : i - insertedCount)
            let before = original.steps.indices.contains(old) ? original.steps[old] : nil
            let after = proposal.steps.indices.contains(i) ? proposal.steps[i] : nil
            if let before, let after, before.action == after.action, before.ms == after.ms { return nil }
            return Change(id: i, before: before, after: after)
        }
    }

    var body: some View {
        let rows = changes
        if rows.isEmpty {
            ContentUnavailableView("预设与时刻相同", systemImage: "equal")
        } else {
            List(rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.kind).bold()
                    if let step = row.before {
                        Text("原 #\(step.id + 1) · \(step.ms) ms · \(step.action.label)").foregroundStyle(.secondary)
                    }
                    if let step = row.after {
                        Text("新 #\(step.id + 1) · \(step.ms) ms · \(step.action.label)")
                    }
                }.monospacedDigit()
            }
        }
    }
}

struct SmartLockStepReports: View {
    private struct Link: Identifiable {
        let source: SmartLockBootHistory.ReportLink
        let record: SmartLockBootHistory.Record
        let step: SmartLockInputSequence.Step
        var id: Int { record.number }
    }

    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var selected: SmartLockBootHistory.ArchiveRequest?
    @StudioState private var reference: SmartLockBootHistory.ReportLink?
    private enum Scope: String, CaseIterable {
        case all = "全部"
        case current = "当前步"
        case matched = "仍匹配"
        case detached = "已失配"
    }
    @StudioState private var scope = Scope.all
    @StudioState private var issuesOnly = false

    private func matches(_ step: SmartLockInputSequence.Step) -> Bool {
        bench.sequence.matches(step)
    }

    private func includes(_ link: Link) -> Bool {
        guard !issuesOnly || link.record.hasIssue else { return false }
        switch scope {
        case .all: return true
        case .current: return bench.sequence.current == link.step
        case .matched: return matches(link.step)
        case .detached: return !matches(link.step)
        }
    }

    private func reason(_ step: SmartLockInputSequence.Step) -> String {
        let steps = bench.sequence.steps
        guard steps.indices.contains(step.id) else { return "原序号已超出当前时间轴。" }
        let now = steps[step.id]
        let time = now.ms == step.ms ? nil : "时刻 \(step.ms) → \(now.ms) ms"
        let action = now.action == step.action ? nil : "现预设为" + now.action.label
        return [time, action].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private func detached(_ link: Link) -> some View {
        let alternatives = bench.sequence.steps.filter { $0.action == link.step.action }
        Text(reason(link.step)).foregroundStyle(.secondary)
        if !alternatives.isEmpty {
            Menu("同预设候选 · \(alternatives.count)") {
                Text("仅定位当前时间轴，不重新关联报告")
                ForEach(alternatives) { candidate in
                    let delta = candidate.ms - link.step.ms
                    let sign = delta > 0 ? "+" : ""
                    Button("#\(candidate.id + 1) · \(candidate.ms) ms · 相差 \(sign)\(delta) ms") {
                        guard link.source.available(in: bench.boots), matches(candidate) else { return }
                        bench.sequence.seek(candidate.id)
                        dismiss()
                    }
                }
            }.fixedSize()
        } else {
            Text("当前时间轴没有同预设步骤。").font(.caption)
        }
    }

    var body: some View {
        let links: [Link] = bench.boots.available.compactMap { record in
            guard case .timeline(let step) = record.plan.input else { return nil }
            return Link(source: .init(session: bench.boots.session, number: record.number),
                        record: record, step: step)
        }
        let visible = links.filter { includes($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("单步自检报告 · \(visible.count) / \(links.count)").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("匹配状态", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Toggle("仅异常或告警", isOn: $issuesOnly)
            }
            if bench.boots.failure != nil {
                Text("最近一次启动未生成新报告，以下是已有记录。").foregroundStyle(.orange)
            }
            if let reference {
                HStack {
                    if let a = links.first(where: { $0.source == reference }) {
                        Text("A #\(a.id) · 步骤 #\(a.step.id + 1) · \(a.step.ms) ms · \(a.step.action.label)")
                            .lineLimit(1).help(a.record.plan.input.title)
                    } else {
                        Text("参照报告已移出，请重新选择。").foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("清除 A") { self.reference = nil }
                }
            }
            List(visible) { link in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("报告 #\(link.id)").bold()
                        if link.record.hasIssue { Text("异常或告警").foregroundStyle(.orange) }
                        Spacer()
                        if let reference, reference != link.source, reference.available(in: bench.boots) {
                            Button("作为 B 对照") { selected = .init(a: reference, b: link.source) }
                        } else {
                            Button("设为 A") { self.reference = link.source }
                                .disabled(reference == link.source)
                        }
                        Button("查看报告") { selected = .init(a: nil, b: link.source) }
                        Button("定位步骤") {
                            guard link.source.available(in: bench.boots), matches(link.step) else { return }
                            bench.sequence.seek(link.step.id)
                            dismiss()
                        }.disabled(!matches(link.step))
                    }.buttonStyle(.bordered)
                    Text(link.record.plan.input.title)
                    if !matches(link.step) {
                        detached(link)
                    }
                    Text(link.record.status).font(.callout).textSelection(.enabled)
                }.padding(.vertical, 4)
            }.overlay {
                if visible.isEmpty {
                    Text(links.isEmpty ? "当前固件会话未保留时间轴单步报告。" : "没有匹配的单步报告。")
                        .foregroundStyle(.secondary)
                }
            }
            Text("仅核对步骤序号、预览时刻和预设。匹配不代表整条时间轴相同。定位只移动光标，不会运行自检。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 535, height: 415)
        .sheet(item: $selected) { request in
            if request.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: request.b.number,
                                     initialReference: request.a?.number)
            } else {
                Button("原会话报告已不可用，返回列表") { selected = nil }.padding()
            }
        }
        .onChange(of: bench.boots.session) { _, _ in dismiss() }
    }
}

struct SmartLockClipEditor: View {
    enum Operation: String {
        case copy = "复制"
        case remove = "删除"
        case move = "移动"
        case front = "移到开头"
    }

    struct Request: Identifiable {
        let id = UUID()
        let original: SmartLockInputSequence
        let range: ClosedRange<Int>
        let operation: Operation
        let gap: Int
    }

    @ObservedObject var bench: SmartLockBench
    let request: Request
    @Environment(\.dismiss) private var dismiss
    @StudioState private var gap: Int

    init(bench: SmartLockBench, request: Request) {
        self.bench = bench
        self.request = request
        _gap = StudioState(wrappedValue: request.gap)
    }

    private var move: (script: SmartLockInputSequence, origins: [Int])? {
        guard request.operation == .move || request.operation == .front else { return nil }
        let target = request.operation == .front ? nil : request.original.cursor
        return request.original.moving(request.range, after: target, delay: gap)
    }

    private var proposal: SmartLockInputSequence? {
        let original = request.original
        if request.operation == .remove { return original.removing(request.range) }
        if request.operation != .copy { return move?.script }
        guard let clip = original.fragment(request.range) else { return nil }
        return original.inserting(clip, delay: gap)
    }

    private var stale: Bool {
        bench.sequence.steps != request.original.steps || bench.sequence.cursor != request.original.cursor
    }

    var body: some View {
        let range = request.range
        let original = request.original
        let result = proposal
        return VStack(alignment: .leading, spacing: 12) {
            Text("选中片段 · " + request.operation.rawValue).font(.title2.bold())
            Text("原 #\(range.lowerBound + 1)–#\(range.upperBound + 1) · 共 \(range.count) 步")
            if request.operation != .remove {
                HStack {
                    Text(request.operation == .front ? "片段末步到原首步" : "插到原 #\(original.cursor + 1) 之后")
                    Picker("衔接间隔", selection: $gap) {
                        ForEach(SmartLockInputSequence.delays, id: \.self) { Text("\($0) ms").tag($0) }
                    }.frame(width: 180)
                }
            } else {
                Text("移除片段及其各步前置间隔。保留步骤从 0 ms 重新计时。")
            }
            if let result {
                Text("总步数 \(original.steps.count) → \(result.steps.count) · 时长 \(original.steps.last?.ms ?? 0) → \(result.steps.last?.ms ?? 0) ms")
                SmartLockReportImpact(history: bench.boots, original: original, proposal: result)
                if let move {
                    List(result.steps) { step in
                        let source = move.origins[step.id]
                        let old = original.steps[source]
                        HStack {
                            Text("原 #\(source + 1) → #\(step.id + 1)")
                            Text("\(old.ms) → \(step.ms) ms")
                            Text(step.action.label)
                            Spacer()
                            if range.contains(source) {
                                Image(systemName: "arrow.up.arrow.down").accessibilityLabel("移动的片段")
                            }
                        }.monospacedDigit()
                    }
                } else {
                    SmartLockScriptDifferences(original: original, proposal: result,
                                               insertedCount: request.operation == .copy ? range.count : 0,
                                               removed: request.operation == .remove ? range : nil)
                }
            } else {
                ContentUnavailableView("片段无效或超过步骤上限", systemImage: "exclamationmark.triangle")
            }
            HStack {
                Text(stale ? "原时间轴已变化，请重新选择。" : "确认后可一次撤销。")
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if request.operation != .remove {
                    Button("确认" + request.operation.rawValue) { apply(result) }
                        .disabled(stale || result == nil || result?.steps == original.steps)
                } else {
                    Button("确认删除", role: .destructive) { apply(result) }.disabled(stale || result == nil)
                }
            }
        }.padding(18).frame(width: 540, height: 430)
    }

    private func apply(_ result: SmartLockInputSequence?) {
        guard !stale, let result else { return }
        bench.sequence = result
        dismiss()
    }
}

/// Match the exact same fields as the timeline badges. Editing never deletes boot records.
struct SmartLockReportImpact: View {
    let history: SmartLockBootHistory
    let original: SmartLockInputSequence
    let proposal: SmartLockInputSequence

    private enum Status: String {
        case retained = "仍匹配"
        case lost = "不再匹配"
        case gained = "重新匹配"
    }

    private struct Item: Identifiable {
        let id: Int
        let step: SmartLockInputSequence.Step
        let status: Status
        let issue: Bool
    }

    private var items: [Item] {
        history.available.compactMap { record in
            guard case .timeline(let step) = record.plan.input else { return nil }
            let before = original.matches(step)
            let after = proposal.matches(step)
            guard before || after else { return nil }
            return Item(id: record.number, step: step,
                        status: before ? (after ? .retained : .lost) : .gained,
                        issue: record.hasIssue)
        }
    }

    var body: some View {
        let rows = items
        let lost = rows.filter { $0.status == .lost }.count
        let gained = rows.filter { $0.status == .gained }.count
        if !rows.isEmpty {
            Menu("单步报告 · 仍匹配 \(rows.count - lost - gained) · 不再匹配 \(lost) · 重新匹配 \(gained)") {
                Text("按序号、时刻和预设匹配。编辑不删除报告。")
                Divider()
                ForEach(rows) { item in
                    let step = item.step
                    let flag = item.issue ? " · 异常或告警" : ""
                    Text("报告 #\(item.id) · \(item.status.rawValue)\(flag) · 步骤 #\(step.id + 1) · \(step.ms) ms · \(step.action.label)")
                }
            }.fixedSize()
        }
    }
}
