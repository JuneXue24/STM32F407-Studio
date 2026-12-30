import LabCore
import SwiftUI

struct SmartLockRecordHistoryView: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    private typealias Entry = SmartLockRecordHistory.Entry
    private struct Pair: Identifiable {
        let id = UUID()
        let a: Entry
        let b: Entry
    }
    @StudioState private var reference: Entry?
    @StudioState private var pair: Pair?
    @StudioState private var report: SmartLockBootHistory.ReportLink?

    private enum Device: String, CaseIterable {
        case all = "全部"
        case small = "C02"
        case large = "C04A"
        case unavailable = "无可用介质"

        func accepts(_ mode: SmartEEPROMMode) -> Bool {
            switch self {
            case .all: true
            case .small: mode.capacity == 256
            case .large: mode.capacity == 512
            case .unavailable: mode.capacity == nil
            }
        }
    }

    private enum Filter: String, CaseIterable {
        case all = "全部"
        case changed = "两项中有变化"
        case unchanged = "两项均未变"
        case protected = "写保护"
        case requested = "请求掉电"
        case discarded = "掉电丢弃页"
        case idle = "掉电时无待提交页"
        case recovery = "掉电后复查"
        case divergence = "跨启动有差异"
        case issue = "告警或异常"

        func accepts(_ entry: SmartLockRecordHistory.Entry) -> Bool {
            switch self {
            case .all: true
            case .changed: entry.changedFields?.isEmpty == false
            case .unchanged: entry.changedFields?.isEmpty == true
            case .protected: entry.mode.writeProtected
            case .requested: entry.cutRequested
            case .discarded: entry.cut == .buffered || entry.cut == .pending
            case .idle: entry.cut == .idle
            case .recovery: entry.continuity?.followsLoss == true
            case .divergence: (entry.continuity?.differenceCount ?? 0) > 0
            case .issue: entry.hasIssue
            }
        }
    }

    @StudioState private var device = Device.all
    @StudioState private var filter = Filter.all

    private var filters: some View {
        HStack {
            Picker("介质", selection: $device) {
                ForEach(Device.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.frame(width: 160)
            Picker("条件", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.frame(width: 206)
            Spacer()
            Button("清除筛选") { device = .all; filter = .all }
                .disabled(device == .all && filter == .all)
        }
    }

    var body: some View {
        let entries = bench.recordHistory.entries
        let rows = entries.filter { device.accepts($0.mode) && filter.accepts($0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("首次开机练习 · \(rows.count) / \(entries.count)").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            filters
            if let reference {
                HStack {
                    Text("A #\(reference.id) · \(reference.action.rawValue) · \(reference.mode.title)")
                        .lineLimit(1)
                    Spacer()
                    Button("清除 A") { self.reference = nil }
                }
            }
            Text("每行比较同一次冷启动前后的工程工作副本。两次之间可能编辑过介质或切换型号。")
                .font(.callout).foregroundStyle(.secondary)
            List(rows) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(entry.id) · \(entry.action.rawValue)").bold()
                        if entry.hasIssue { Text("有告警或异常").foregroundStyle(.orange) }
                        Spacer()
                        if let reference, reference.report != entry.report {
                            Button("作为 B 对照") { pair = Pair(a: reference, b: entry) }.buttonStyle(.bordered)
                        } else {
                            Button("设为 A") { self.reference = entry }
                                .buttonStyle(.bordered).disabled(reference != nil)
                        }
                        if entry.report.available(in: bench.boots) {
                            Button("启动报告 #\(entry.report.number)…") { report = entry.report }
                                .buttonStyle(.bordered)
                        } else {
                            Text("仅保留摘要").foregroundStyle(.secondary)
                        }
                    }
                    Text("\(entry.mode.title) · \(entry.duration) ms" + (entry.cutRequested ? " · 请求掉电" : ""))
                    Text("启动前 · " + entry.before)
                    Text("启动后 · " + entry.after)
                    if let fields = entry.changedFields {
                        Text(fields.isEmpty ? "两项字节均未变化" : "字节变化 · " + fields.joined(separator: "、"))
                    }
                    if let cut = entry.cut {
                        Text("模型掉电反馈 · " + cut.summary)
                    } else if entry.cutRequested {
                        Text("未保留掉电反馈").foregroundStyle(.orange)
                    }
                    Text("完整执行预期 · " + entry.expected)
                    Text("实际反馈 · " + entry.status)
                    Text(entry.verdict).bold()
                    Text(entry.continuity?.summary ?? "无同容量前次输出可对照").font(.caption)
                        .foregroundStyle((entry.continuity?.differenceCount ?? 0) > 0 ? Color.orange : Color.secondary)
                    if let counts = entry.counts { Text(counts.summary).font(.callout).monospacedDigit() }
                }.textSelection(.enabled).padding(.vertical, 4)
            }.overlay {
                if rows.isEmpty { Text("没有匹配的练习记录").foregroundStyle(.secondary) }
            }
            Text("最多保留 24 条，仅记录有采样的启动，最新在前。切换练习操作保留摘要，切换其他固件或恢复工程后清空。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 570, height: 470)
        .onChange(of: entries.map(\.report.id)) { _, ids in
            if let reference, !ids.contains(reference.report.id) { self.reference = nil }
            if let pair, !ids.contains(pair.a.report.id) || !ids.contains(pair.b.report.id) {
                self.pair = nil
            }
        }
        .sheet(item: $pair) { value in
            SmartLockRecordComparison(a: value.a, b: value.b)
        }
        .sheet(item: $report) { link in
            if link.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: link.number)
            } else {
                Button("原报告不可用，返回练习历史") { report = nil }.padding()
            }
        }
    }
}

private struct SmartLockRecordComparison: View {
    typealias Entry = SmartLockRecordHistory.Entry
    let a: Entry
    let b: Entry
    @Environment(\.dismiss) private var dismiss
    @StudioState private var differences = false
    @StudioState private var swapped = false

    private struct Field: Identifiable {
        let id: String
        let left: String?
        let right: String?
        var changed: Bool { left != right }

        init(_ name: String, _ a: String?, _ b: String?) {
            id = name
            left = a
            right = b
        }
    }

    var body: some View {
        let a = swapped ? self.b : self.a
        let b = swapped ? self.a : self.b
        let all = fields(a, b)
        let visible = differences ? all.filter(\.changed) : all
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("开机练习 · A #\(a.id) 与 B #\(b.id)").font(.title2.bold())
                Spacer()
                Button("交换 A/B") { swapped.toggle() }
                Toggle("只看不同", isOn: $differences)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if a.mode.capacity != b.mode.capacity || a.mode.capacity == nil {
                Text("两侧未使用相同容量的可用介质。状态按各自型号判读，地址不可直接对照。")
                    .foregroundStyle(.orange)
            }
            if a.action != b.action || a.duration != b.duration {
                Text("启动操作或时长不同，计数差不能单独说明原因。").foregroundStyle(.secondary)
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("项目")
                        Text("A · #\(a.id)").frame(width: 198, alignment: .leading)
                        Text("B · #\(b.id)").frame(width: 198, alignment: .leading)
                    }.bold()
                    ForEach(visible) { item in
                        GridRow {
                            Text(item.id).bold(item.changed)
                            Text(item.left ?? "—").frame(width: 198, alignment: .leading)
                            Text(item.right ?? "—").frame(width: 198, alignment: .leading)
                        }
                    }
                    if visible.isEmpty {
                        Text("两次启动的摘要字段均相同。").foregroundStyle(.secondary)
                    }
                }.monospacedDigit().textSelection(.enabled)
            }
            Text("— 表示没有对应记录。两列均来自独立启动，状态名称相同不能证明整个镜像相同。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 590, height: 505)
    }

    private func change(_ entry: Entry) -> String? {
        entry.changedFields.map { $0.isEmpty ? "无" : $0.joined(separator: "、") }
    }

    private func fields(_ a: Entry, _ b: Entry) -> [Field] {
        [
            Field("操作", a.action.rawValue, b.action.rawValue),
            Field("介质", a.mode.title, b.mode.title),
            Field("时长", "\(a.duration) ms", "\(b.duration) ms"),
            Field("请求掉电", a.cutRequested ? "是" : "否", b.cutRequested ? "是" : "否"),
            Field("掉电反馈", a.cut?.summary, b.cut?.summary),
            Field("启动前", a.before, b.before),
            Field("启动后", a.after, b.after),
            Field("变化项", change(a), change(b)),
            Field("返回状态", a.status, b.status),
            Field("告警或异常", a.hasIssue ? "有" : "无", b.hasIssue ? "有" : "无"),
            Field("读取字节", a.counts.map { String($0.reads) }, b.counts.map { String($0.reads) }),
            Field("写入次数", a.counts.map { String($0.writes) }, b.counts.map { String($0.writes) }),
            Field("忙时 NACK", a.counts.map { String($0.busy) }, b.counts.map { String($0.busy) }),
            Field("地址 NACK", a.counts.map { String($0.rejected) }, b.counts.map { String($0.rejected) }),
            Field("写保护拦截", a.counts.map { String($0.blocked) }, b.counts.map { String($0.blocked) }),
        ]
    }
}
