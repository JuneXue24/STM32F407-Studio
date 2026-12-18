import LabCore
import SwiftUI

struct RTOSProbeView: View {
    let probe: RTOSProbe?
    let timeline: Bool
    let sample: () -> Void

    private func color(_ index: Int) -> Color {
        let palette: [Color] = [.blue, .orange, .purple, .pink, .indigo, .cyan, .brown]
        return palette[index % palette.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(timeline ? "当前任务采样时间轴" : "CPU 采样估算", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Button("采样 20 ms", action: sample).buttonStyle(.borderedProminent)
            }
            Text("点击采样会推进仿真，每 250 µs 读取一次当前任务。短任务可能漏采，同一任务连续出现也可能发生过切换。")
                .font(.callout).foregroundStyle(.secondary)
            if let probe {
                let addresses = Array(Set(probe.samples)).sorted()
                HStack {
                    Text(probe.busy.map { String(format: "非空闲样本 %.1f%%", $0 * 100) }
                         ?? "未识别空闲任务，仅显示样本占比").font(.headline)
                    Spacer()
                    Text("上次采样 · \(probe.samples.count) 点 · 结束 Tick \(probe.tick.map { String($0) } ?? "—")")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if timeline {
                    HStack(spacing: 1) {
                        ForEach(probe.samples.indices, id: \.self) { i in
                            let tcb = probe.samples[i]
                            Rectangle().fill(color(addresses.firstIndex(of: tcb) ?? 0))
                                .help("\((i+1)*250) µs · \(hex(tcb))")
                        }
                    }.frame(height: 34).clipShape(RoundedRectangle(cornerRadius: 6))
                    HStack { Text("0 ms"); Spacer(); Text("10 ms"); Spacer(); Text("20 ms") }
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(Array(addresses.enumerated()), id: \.element) { index, address in
                            let n = probe.samples.filter { $0 == address }.count
                            HStack {
                                Circle().fill(color(index)).frame(width: 10, height: 10)
                                Text(probe.names[address] ?? (address == probe.idle ? "IDLE" : "任务"))
                                    .frame(width: 110, alignment: .leading).lineLimit(1)
                                Text(hex(address)).font(.body.monospaced()).textSelection(.enabled)
                                ProgressView(value: Double(n), total: Double(probe.samples.count)).tint(color(index))
                                Text("\(n) 点").frame(width: 60, alignment: .trailing)
                                Text(String(format: "%.1f%%", Double(n)*100 / Double(probe.samples.count)))
                                    .frame(width: 72, alignment: .trailing)
                            }.monospacedDigit().padding(.horizontal, 10).padding(.vertical, 6)
                        }
                    }
                }
            } else {
                ContentUnavailableView("尚未采样", systemImage: "chart.bar",
                    description: Text("点击「采样 20 ms」可查看接下来 20 ms 的任务分布。"))
            }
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
    let sample: () -> Void
    let timeline: () -> Void

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Label("任务地址",systemImage: "list.number").font(.headline)
                if report.sampleCount > 0 {
                    Text("上次采样 · 结束 Tick \(report.sampleTick.map { String($0) } ?? "未知") · \(report.observed) 个地址")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("查看时间轴",action: timeline)
                Button("采样 20 ms",action: sample).buttonStyle(.borderedProminent)
            }
            Text("当前地址来自暂停快照。采样会推进 20 ms，每 250 µs 读一次当前任务。短任务或一直阻塞的任务可能不会出现。")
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
