import LabCore
import SwiftUI

private struct RTOSProbeControls: View {
    @Binding var window: RTOSProbeWindow
    let sample: () -> Void

    var body: some View {
        Picker("采样时长", selection: $window) {
            ForEach(RTOSProbeWindow.allCases, id: \.self) { choice in
                Text(choice.title).tag(choice)
            }
        }.labelsHidden().frame(width: 100)
        Button("采样 \(window.title)", action: sample)
            .buttonStyle(.borderedProminent)
            .help("推进仿真，\(window.cadence)当前任务，共 80 点")
    }
}

struct RTOSProbeView: View {
    let probe: RTOSProbe?
    let previous: RTOSProbe?
    let timeline: Bool
    @Binding var window: RTOSProbeWindow
    let sample: () -> Void
    let exportComparison: () -> Void

    private func color(_ index: Int) -> Color {
        let palette: [Color] = [.blue, .orange, .purple, .pink, .indigo, .cyan, .brown]
        return palette[index % palette.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(timeline ? "当前任务采样时间轴" : "CPU 采样估算", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                RTOSProbeControls(window: $window, sample: sample)
            }
            Text("下次\(window.cadence)，共 80 点。点击采样才会推进仿真。可能漏掉短任务，请结合不同档位判断。")
                .font(.callout).foregroundStyle(.secondary)
            if let probe {
                results(probe)
            } else {
                ContentUnavailableView("尚未采样", systemImage: "chart.bar",
                    description: Text("选择时长并点击采样。连续两次使用相同时长可对照各地址的样本占比。"))
            }
        }
    }

    private func results(_ data: RTOSProbe) -> some View {
        let comparison = RTOSProbeComparison(previous, data)
        let addresses = comparison?.rows.map(\.id) ?? Array(Set(data.samples)).sorted()
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(data.busy.map { String(format: "非空闲样本 %.1f%%", $0 * 100) }
                     ?? "未识别空闲任务，仅显示样本占比").font(.headline)
                Spacer()
                Text("最近 \(data.window.title) · \(data.window.cadence) · 结束 Tick \(data.tick.map { String($0) } ?? "—")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if timeline { chart(data, addresses) }
            if let comparison {
                HStack {
                    Text("对照前次采样（结束 Tick \(comparison.previous.tick.map { String($0) } ?? "—")）· 按地址比较，任务删除后地址可能复用")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("导出对照…", action: exportComparison)
                }
            } else {
                Text(previous == nil ? "再用相同时长采样一次，可对照样本占比。" : "两次采样时长不同，仅展示最近一次。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(addresses.enumerated()), id: \.element) { index, address in
                        let row = comparison?.rows.first { $0.id == address }
                        taskRow(data, address, row, color(index))
                    }
                }
            }
        }
    }

    private func taskRow(_ data: RTOSProbe, _ address: UInt32, _ row: RTOSProbeComparison.Row?, _ tint: Color) -> some View {
        let count = data.samples.filter { $0 == address }.count
        let fraction = Double(count) / Double(data.samples.count)
        let label = data.names[address] ?? (address == data.idle ? "IDLE" : "任务")
        return HStack {
            Circle().fill(tint).frame(width: 10, height: 10)
            Text(label).frame(width: 100, alignment: .leading).lineLimit(1)
            Text(hex(address)).font(.body.monospaced()).textSelection(.enabled)
            ProgressView(value: fraction).tint(tint)
            if let row {
                Text("\(row.before) → \(row.after) 点").frame(width: 94, alignment: .trailing)
            } else {
                Text("\(count) 点")
            }
            Text(String(format: "%.2f%%", fraction * 100)).frame(width: 78, alignment: .trailing)
            if let row {
                Text(row.changedName ? "名称已变" : String(format: "%+.2f 个百分点", row.difference))
                    .foregroundStyle(row.changedName ? Color.orange : Color.secondary)
                    .frame(width: 142, alignment: .trailing)
            }
        }.monospacedDigit().padding(.horizontal, 8).padding(.vertical, 6)
    }

    private func chart(_ data: RTOSProbe, _ addresses: [UInt32]) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(data.samples.indices, id: \.self) { i in
                    let tcb = data.samples[i]
                    Rectangle().fill(color(addresses.firstIndex(of: tcb) ?? 0))
                        .help("\(data.window.offsetUS(at: i)) µs · \(data.names[tcb] ?? "任务") · \(hex(tcb))")
                }
            }.frame(height: 34).clipShape(RoundedRectangle(cornerRadius: 6))
            HStack { Text("0 ms"); Spacer(); Text("\(data.window.rawValue / 2) ms"); Spacer(); Text(data.window.title) }
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct RTOSPointerView: View {
    let pointers: [RTOSStackPointer]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("任务栈 · TCB 保存值").font(.headline)
            Text("当前任务的保存值可能早于本次暂停。栈底与保存的 SP 之间的距离不能代表历史最小余量。")
                .foregroundStyle(.secondary).font(.callout)
            ScrollView {
                VStack(spacing: 9) {
                    ForEach(pointers) { p in
                        HStack {
                            Text(p.task.name).bold().lineLimit(1)
                            Text(p.task.state.rawValue).foregroundStyle(.secondary)
                            Spacer()
                            Text("低地址 \(hex(p.low))")
                            Spacer()
                            Text("保存 SP \(p.saved.map(hex) ?? "—")")
                            Text(p.saved.map { "距栈底 \($0-p.low) B" } ?? "无法确认")
                                .frame(width: 160, alignment: .trailing)
                        }.monospacedDigit().padding(12).studioGlass()
                    }
                }.textSelection(.enabled)
            }
        }
    }
}

struct RTOSAddressView: View {
    let report: RTOSAddresses
    let reason: String?
    @Binding var window: RTOSProbeWindow
    let sample: () -> Void
    let timeline: () -> Void

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Label("任务地址",systemImage: "list.number").font(.headline)
                if report.sampleCount > 0 {
                    Text("上次 \(report.sampleWindow?.title ?? "—") · 结束 Tick \(report.sampleTick.map { String($0) } ?? "未知") · \(report.observed) 个地址")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("查看时间轴",action: timeline)
                RTOSProbeControls(window: $window, sample: sample)
            }
            Text("当前地址来自暂停快照。每次采集 80 点，短任务或一直阻塞的任务可能不会出现。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
            Grid(alignment: .leading,horizontalSpacing: 16) {
                GridRow {
                    Text("任务地址（TCB）")
                    Text("来源")
                    Text("采样命中")
                    Text("首次出现")
                    Text("末次出现")
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(report.rows) { row in
                    GridRow {
                        Text(hex(row.id)).font(.body.monospaced()).textSelection(.enabled)
                        Text(row.current ? "当前" : "仅上次采样")
                            .foregroundStyle(row.current ? Color.accentColor : Color.secondary)
                        Text(report.sampleCount == 0 ? "—" : "\(row.hits) / \(report.sampleCount)")
                        Text(row.firstUS.map { "\($0) µs" } ?? "—")
                        Text(row.lastUS.map { "\($0) µs" } ?? "—")
                    }.monospacedDigit().padding(.vertical,4)
                }
            }.frame(maxWidth: .infinity,alignment: .leading).padding(12).studioGlass()
            Text("时间从上次采样起点算起。任务删除后地址可能复用，出现过的地址数不等于当前任务数。")
                .font(.callout).foregroundStyle(.secondary)
            if let reason {
                Label(reason,systemImage: "info.circle").font(.callout).textSelection(.enabled)
            }
            Text("如需任务名和优先级，请点工具栏的文档放大镜检查固件，保留内核调试信息后完整重编。")
                .font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity,alignment: .leading)
    }
}
