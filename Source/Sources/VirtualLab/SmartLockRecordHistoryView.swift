import LabCore
import SwiftUI

struct SmartLockRecordHistoryView: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var report: SmartLockBootHistory.ReportLink?

    var body: some View {
        let rows = bench.recordHistory.entries
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("首次开机练习 · \(rows.count) / \(SmartLockRecordHistory.capacity)").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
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
                    Text(entry.status)
                    if let counts = entry.counts { Text(counts).font(.callout).monospacedDigit() }
                }.textSelection(.enabled).padding(.vertical, 4)
            }
            Text("仅记录有采样的启动，最新在前。切换练习操作保留摘要，切换其他固件或恢复工程后清空。")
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
