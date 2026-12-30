import LabCore
import SwiftUI

struct SmartLockRecordHistoryView: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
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
            Text("每行比较同一次冷启动前后的工程工作副本。两次之间可能编辑过介质或切换型号。")
                .font(.callout).foregroundStyle(.secondary)
            List(rows) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(entry.id) · \(entry.action.rawValue)").bold()
                        if entry.hasIssue { Text("有告警或异常").foregroundStyle(.orange) }
                        Spacer()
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
                    Text(entry.status)
                    if let counts = entry.counts { Text(counts).font(.callout).monospacedDigit() }
                }.textSelection(.enabled).padding(.vertical, 4)
            }.overlay {
                if rows.isEmpty { Text("没有匹配的练习记录").foregroundStyle(.secondary) }
            }
            Text("最多保留 24 条，仅记录有采样的启动，最新在前。切换练习操作保留摘要，切换其他固件或恢复工程后清空。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 570, height: 470)
        .sheet(item: $report) { link in
            if link.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: link.number)
            } else {
                Button("原报告不可用，返回练习历史") { report = nil }.padding()
            }
        }
    }
}
