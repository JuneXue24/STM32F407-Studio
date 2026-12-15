import LabCore
import SwiftUI

struct RTOSRuntimeView: View {
    let runtime: RTOSRuntime
    @Binding var start: RTOSRuntime?
    let demo: Bool
    let stale: Bool
    let advance: () -> Void
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Text(start.map { "起点 Tick \($0.tick)" } ?? "启动累计").bold()
                Text("至 Tick \(runtime.tick)").foregroundStyle(.secondary)
                Spacer()
                Button("设为起点") { start = runtime }.disabled(stale)
                    .help("保存当前切换时的计数，之后只计算增量，不修改固件")
                Button("启动累计") { start = nil }.disabled(start == nil)
                Button("推进 200 ms", action: advance).buttonStyle(.borderedProminent)
            }
            if demo, let work = runtime.loggerWork {
                HStack {
                    Label("Logger 忙等 \(work) Tick，延时 8 Tick。切换后重设起点，再推进 200 ms 对比占比。", systemImage: "lightbulb")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("按 K2 切换负载", action: toggle)
                }
            }
            if let report = try? runtime.report(since: start) {
                if report.duration > 0 {
                    RTOSRuntimeBreakdown(report: report)
                } else {
                    ContentUnavailableView("等待下一次任务切换", systemImage: "clock",
                        description: Text("当前区间尚无已结算时间。点击「推进 200 ms」后查看。"))
                }
            } else {
                ContentUnavailableView("统计起点已失效", systemImage: "clock.badge.exclamationmark",
                    description: Text("请点击「启动累计」或重新设定起点。"))
            }
            Text("按内核最近一次切换结算，当前运行段将在切出后计入。中断和调度开销一并计入当时的任务。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct RTOSRuntimeBreakdown: View {
    let report: RTOSRuntimeReport

    private func time(_ count: UInt64) -> String {
        let ms = report.milliseconds(count)
        return ms > 0 && ms < 0.001 ? "< 0.001 ms" : String(format: "%.3f ms", ms)
    }

    private func percent(_ count: UInt64?) -> String {
        guard let count, let share = report.fraction(count) else { return "—" }
        if share > 0 && share < 0.0001 { return "< 0.01%" }
        return String(format: "%.2f%%", share * 100)
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                metric("CPU 占用率", percent(report.busy), .blue)
                metric("空闲占比", percent(report.idle), .teal)
                metric("已结算时间", time(report.duration), .primary)
                metric("计时频率", "\(report.hz) Hz", .secondary)
            }.padding(12).studioGlass()
            if report.idle == nil {
                Label("未登记内核空闲任务，无法计算整体占用率。", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(report.rows) { row in
                        entry(row.task.name, address: hex(row.id), count: row.count,
                              color: row.isIdle ? .teal : .blue, idle: row.isIdle)
                    }
                    if report.unassigned > 0 {
                        entry("未归属", address: "已删除或未登记", count: report.unassigned,
                              color: .orange, idle: false)
                    }
                }
            }
        }
    }

    private func entry(_ name: String, address: String, count: UInt64, color: Color, idle: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).bold().lineLimit(1).help(name)
                Text(address).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.frame(width: 138, alignment: .leading)
            Text(idle ? "空闲" : "").font(.caption).foregroundStyle(.teal)
                .frame(width: 32)
            ProgressView(value: report.fraction(count) ?? 0, total: 1).tint(color)
            Text(percent(count)).bold().frame(width: 82, alignment: .trailing)
            Text(time(count)).frame(width: 148, alignment: .trailing)
        }.monospacedDigit().padding(.horizontal, 12).padding(.vertical, 7)
            .background(color.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            .help("\(name) · \(count) 个计数")
    }
}
