import LabCore
import SwiftUI

struct RTOSCPUWindowView: View {
    let window: RTOSCPUWindow
    let advance: () -> Void

    private func share(_ kind: RTOSCPUWindow.Kind, _ name: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).foregroundStyle(tint).bold()
            Text(window.percent(kind).map { String(format: "%.2f%%", $0) } ?? "—")
                .font(.title3.bold().monospacedDigit())
            Text("\(window.total(kind)) 周期").font(.caption).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(format: "%.3f ms", Double(window.duration) * 1000 / Double(window.hz)))
                    .font(.headline)
                Text("\(window.duration) 周期 · \(window.hz) Hz")
                Spacer()
                Button("推进 200 ms", action: advance)
            }
            HStack {
                share(.task, "任务", .blue)
                share(.idle, "空闲", .teal)
                share(.interrupt, "已记录中断", .purple)
                share(.unknown, "未归属", .orange)
            }.padding(10).studioGlass()
            Text("按首末事件计算 \(window.slices.count) 段 · 窗口前覆盖 \(window.overwritten) 条 · 累计写入冲突 \(window.dropped) 次")
                .font(.callout).foregroundStyle(.secondary)
            if window.duration == 0 {
                Text("尚无正时长区间。推进仿真后再查看占比。")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(window.slices) { item in
                        HStack {
                            Text("#\(item.id)").frame(width: 79, alignment: .leading)
                            Text(item.name).bold()
                            Spacer()
                            Text("\(item.start) → \(item.end)").foregroundStyle(.secondary)
                            Text("\(item.cycles) 周期").frame(width: 124, alignment: .trailing)
                        }.monospacedDigit().textSelection(.enabled)
                    }
                }
            }
            Text("仅扣除已记录的中断区间。教学固件记录 SysTick，未记录的异常与调度开销仍计入相邻任务。未闭合的末段不参与计算。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
