import SwiftUI

/// Local pair selection does not redirect any window's live sample or shared baseline.
struct SmartLockBootArchive: View {
    typealias Record = SmartLockBootHistory.Record
    typealias Section = SmartLockBootHistory.Section
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var session: UUID
    @StudioState private var left: Int
    @StudioState private var right: Int
    @StudioState private var section = Section.parameters
    @StudioState private var timeline = false
    @StudioState private var selectedField: SmartLockBootHistory.Difference.Key?
    @StudioState private var selectedGroup: Section?
    @StudioState private var overview = false
    @StudioState private var coverage = false
    @StudioState private var showingEvidence = false
    @StudioState private var searching = false
    @StudioState private var cleanup: SmartLockBootHistory.Cleanup?
    @StudioState private var changesOnly = false

    init(bench: SmartLockBench, initialReport: Int? = nil, initialReference: Int? = nil) {
        self.bench = bench
        let history = bench.boots
        _session = StudioState(wrappedValue: history.session)
        let current = initialReport ?? history.latest?.number ?? 0
        let prior = history.available.first { $0.number < current }?.number
        let fixed = history.pinned?.number
        let baseline = fixed.flatMap { $0 == current ? nil : $0 } ?? prior ?? current
        _left = StudioState(wrappedValue: initialReference ?? baseline)
        _right = StudioState(wrappedValue: current)
    }

    var body: some View {
        let records = bench.boots.session == session ? bench.boots.available : []
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("启动历史").font(.title2.bold())
                Text("最近 \(bench.boots.recent.count) / \(SmartLockBootHistory.capacity) 份")
                Spacer()
                Button("字段历史…") { timeline = true }.disabled(records.isEmpty)
                Button("查找报告…") { searching = true }.disabled(records.isEmpty)
                Button("最近两次") {
                    if let current = records.first {
                        right = current.number
                        left = bench.boots.previous?.number ?? current.number
                    }
                }.disabled(records.isEmpty)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if bench.boots.failure != nil {
                Text("最近一次启动未产生新报告，以下保留已有摘要。").foregroundStyle(.orange)
            }
            HStack {
                picker("A", selection: $left, records: records)
                Button("交换") {
                    let old = left
                    left = right
                    right = old
                }.disabled(left == right)
                picker("B", selection: $right, records: records)
            }
            if let a = records.first(where: { $0.number == left }),
               let b = records.first(where: { $0.number == right }) {
                comparison(a, b)
            } else {
                ContentUnavailableView("所选报告已移出历史", systemImage: "clock",
                                       description: Text("请选择其他报告或返回最近两次。"))
            }
            HStack {
                Text("A、B 的选择不改变当前启动。固定 A 会更新所有 F401 窗口的基准。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("清理旧摘要…") { cleanup = bench.boots.cleanup }
                    .disabled(bench.busy || bench.boots.session != session || bench.boots.cleanup == nil)
            }
        }.padding(18).frame(width: 620, height: 490)
        .sheet(item: $cleanup) { proposal in
            cleanupSheet(proposal)
        }
        .sheet(isPresented: $coverage) {
            if let a = records.first(where: { $0.number == left }),
               let b = records.first(where: { $0.number == right }),
               let before = a.evidence, let after = b.evidence {
                SmartLockBootCoverage(a: before, b: after, left: left, right: right, samePlan: a.plan == b.plan)
            } else {
                Button("报告已移出，返回历史") { coverage = false }.padding()
            }
        }
        .sheet(isPresented: $showingEvidence) {
            if let record = records.first(where: { $0.number == right }) {
                SmartLockBootEvidenceSheet(record: record)
            } else {
                Button("报告已移出，返回历史") { showingEvidence = false }.padding()
            }
        }
        .sheet(isPresented: $searching) {
            SmartLockBootSearch(bench: bench, session: session, left: $left, right: $right, section: $section)
        }
        .sheet(isPresented: $timeline) {
            SmartLockBootTimeline(records: records, reference: left, initial: section,
                                  initialKey: selectedGroup == section ? selectedField : nil,
                                  pinned: bench.boots.pinned?.number) { group, field, a, b in
                selectedField = field
                selectedGroup = group
                section = group
                left = a
                right = b
                changesOnly = false
                timeline = false
            }
        }
        .sheet(isPresented: $overview) {
            if let a = records.first(where: { $0.number == left }),
               let b = records.first(where: { $0.number == right }) {
                SmartLockBootOverview(a: a, b: b) { group, changed in
                    section = group
                    changesOnly = changed
                    overview = false
                }
            } else {
                Button("报告已移出，返回历史") { overview = false }.padding()
            }
        }
        .onChange(of: bench.boots.session) { _, _ in dismiss() }
    }

    private func cleanupSheet(_ plan: SmartLockBootHistory.Cleanup) -> some View {
        let current = bench.boots.cleanup
        let stale = current?.session != plan.session || current?.current != plan.current ||
            current?.fixed != plan.fixed || current?.removed != plan.removed
        return VStack(alignment: .leading, spacing: 12) {
            Text("清理 \(plan.removed.count) 份旧摘要？").font(.title2.bold())
            Text("保留最新采样 #\(plan.current)")
            if let fixed = plan.fixed { Text("保留共享基准 #\(fixed)") }
            Text("移除 " + plan.removed.map { "#\($0)" }.joined(separator: "、")).monospacedDigit()
            Text("所有 F401 窗口将不再显示这些报告，无法撤销。不会修改当前采样、练习脚本、存储副本或磁盘文件。")
            if stale { Text("历史已变化，请返回后重新选择。").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { cleanup = nil }.keyboardShortcut(.cancelAction)
                Button("移除旧摘要", role: .destructive) {
                    guard !bench.busy, bench.boots.applyCleanup(plan) else { return }
                    left = plan.fixed ?? plan.current
                    right = plan.current
                    changesOnly = false
                    selectedField = nil
                    cleanup = nil
                }.disabled(stale || bench.busy)
            }
        }.padding(18).frame(width: 450)
    }

    private func picker(_ label: String, selection: Binding<Int>, records: [Record]) -> some View {
        Picker(label, selection: selection) {
            if !records.contains(where: { $0.number == selection.wrappedValue }) {
                Text("已移出").tag(selection.wrappedValue)
            }
            ForEach(records, id: \.number) { record in
                let pinned = record.number == bench.boots.pinned?.number ? " · 固定" : ""
                let warning = record.hasIssue ? " · 有告警" : ""
                Text("#\(record.number)\(pinned)\(warning)").tag(record.number)
            }
        }
    }

    @ViewBuilder
    private func comparison(_ a: Record, _ b: Record) -> some View {
        let same = a.number == b.number
        HStack {
            Picker("观测组", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.frame(width: 208)
            Toggle("仅变化", isOn: $changesOnly).disabled(same)
            Button("各组变化…") { overview = true }.disabled(same)
            Spacer()
            SmartLockPinButton(bench: bench, target: a.number, title: "固定 A 为共享基准")
        }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button("查看 B #\(b.number) 的请求与采样…") { showingEvidence = true }
                        if !same, a.evidence != nil, b.evidence != nil {
                            Button("比较采样时刻…") { coverage = true }
                        }
                    }
                    status(a)
                    if !same {
                        status(b)
                        let changes = b.plan.changes(from: a.plan)
                        Text(changes.isEmpty ? "提交参数一致" : "参数变化 · " + changes.joined(separator: "、"))
                    } else {
                        Text("两端为同一报告，仅显示一列。").foregroundStyle(.secondary)
                    }
                    SmartLockComparisonGrid(reference: same ? nil : a, current: b, section: section,
                                            changesOnly: changesOnly && !same,
                                            highlighted: selectedGroup == section ? selectedField : nil,
                                            openHistory: { field in
                                                selectedGroup = section
                                                selectedField = field
                                                timeline = true
                                            })
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: timeline) { _, visible in
                if !visible, let selectedField, selectedGroup == section {
                    proxy.scrollTo(selectedField, anchor: .center)
                }
            }
        }
    }

    private func status(_ record: Record) -> some View {
        Text("#\(record.number) · \(record.status)")
            .foregroundStyle(record.hasIssue ? Color.orange : Color.primary)
            .textSelection(.enabled)
    }
}

private struct SmartLockBootSearch: View {
    typealias Section = SmartLockBootHistory.Section
    typealias Record = SmartLockBootHistory.Record
    @ObservedObject var bench: SmartLockBench
    let session: UUID
    @Binding var left: Int
    @Binding var right: Int
    @Binding var section: Section
    @Environment(\.dismiss) private var dismiss
    @StudioState private var query = ""
    @StudioState private var group: Section?
    @StudioState private var issuesOnly = false
    @StudioState private var matchingPlan = false
    @StudioState private var timelineOnly = false

    private func groups(_ record: Record) -> [Section] {
        Section.allCases.filter { record.fields[$0]?.isEmpty == false }
    }

    var body: some View {
        let records = bench.boots.session == session ? bench.boots.available : []
        let reference = records.first { $0.number == left }
        let number = query.hasPrefix("#") ? String(query.dropFirst()) : query
        let hits = records.filter { record in
            if issuesOnly && !record.hasIssue { return false }
            if timelineOnly {
                guard case .timeline = record.plan.input else { return false }
            }
            if matchingPlan && record.plan != reference?.plan { return false }
            if let group, !groups(record).contains(group) { return false }
            return query.isEmpty || String(record.number) == number
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("查找启动报告 · \(hits.count) / \(records.count)").font(.title2.bold())
                Spacer()
                Button("清除筛选") {
                    query = ""
                    group = nil
                    issuesOnly = false
                    matchingPlan = false
                    timelineOnly = false
                }
                Button("返回对照") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("编号或 #编号", text: $query).frame(width: 120)
                Picker("包含", selection: $group) {
                    Text("任意观测组").tag(nil as Section?)
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Toggle("仅异常或告警", isOn: $issuesOnly)
            }
            HStack {
                Toggle("与 A #\(left) 提交的参数相同", isOn: $matchingPlan)
                    .disabled(reference == nil && !matchingPlan)
                Toggle("仅时间轴单步", isOn: $timelineOnly)
            }
            List(hits, id: \.number) { record in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(record.number)").bold()
                        if record.number == bench.boots.pinned?.number { Text("固定基准") }
                        if record.hasIssue { Text("异常或告警").foregroundStyle(.orange) }
                        Spacer()
                        Button("设为 A") { select(record, asLeft: true) }
                        Button("设为 B") { select(record, asLeft: false) }
                    }.buttonStyle(.bordered)
                    Text(record.plan.input.title).font(.callout)
                    Text(record.status).lineLimit(2).help(record.status)
                    Text(groups(record).map(\.rawValue).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
            }.overlay {
                if hits.isEmpty {
                    Text("没有匹配的报告，请检查编号或调整筛选。").foregroundStyle(.secondary)
                }
            }
            Text("相同参数仅比较提交项，不代表存储内容、输入时机或结果相同。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 550, height: 450)
    }

    private func select(_ record: Record, asLeft: Bool) {
        guard bench.boots.session == session, bench.boots.available.contains(where: { $0.number == record.number }) else { return }
        if asLeft { left = record.number } else { right = record.number }
        if let group { section = group }
        dismiss()
    }
}

private struct SmartLockBootOverview: View {
    let a: SmartLockBootHistory.Record
    let b: SmartLockBootHistory.Record
    let select: (SmartLockBootHistory.Section, Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("字段变化 · #\(a.number) → #\(b.number)").font(.title2.bold())
                Spacer()
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                GridRow {
                    Text("观测组")
                    Text("新增")
                    Text("缺失")
                    Text("改值")
                    Text("相同")
                }.bold()
                ForEach(SmartLockBootHistory.Section.allCases, id: \.self) { group in
                    let rows = SmartLockBootHistory.differences(group, from: a, to: b)
                    let added = rows.filter { $0.before == nil }.count
                    let missing = rows.filter { $0.after == nil }.count
                    let changed = rows.filter { $0.changed }.count
                    GridRow {
                        Button(group.rawValue) { select(group, changed > 0) }
                            .buttonStyle(.link).disabled(rows.isEmpty)
                        Text(String(added))
                        Text(String(missing))
                        Text(String(changed - added - missing))
                        Text(String(rows.count - changed))
                    }
                }
            }.monospacedDigit()
            Text("以 A 为基准。同名字段按出现顺序对应。缺失仅表示 B 中无该字段，不能推断数值为零。点组名查看明细，有变化时只列出变化项。")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(18).frame(width: 500)
    }
}
