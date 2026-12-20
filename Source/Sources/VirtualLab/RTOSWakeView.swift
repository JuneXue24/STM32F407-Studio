import LabCore
import SwiftUI

struct RTOSWakeView: View {
    let study: RTOSWakeStudy
    let start, advance: () -> Void
    let demo: Bool

    private func time(_ cycles: UInt32?) -> String {
        guard let cycles else { return "—" }
        return String(format: "%.3f µs", Double(cycles) * 1_000_000 / Double(study.hz))
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Text("SysTick → IRQWorker · \(study.hz) Hz").bold()
                Spacer()
                if study.task == nil && demo {
                    Button("K3 + K4 启动联合实验", action: start)
                } else if study.rows.count < 2 || study.rows.last?.marks[6] == nil {
                    Button("推进 200 ms", action: advance)
                }
            }
            Text("K3 + K4 同时启动队列实验。两轮都从 SysTick 通知高优先级任务，只有第一轮显式请求切换。内核仍可能在 Tick 结束时自行调度。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                ForEach(study.rows) { row in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(row.explicitYield ? "显式请求切换" : "未显式请求切换").bold()
                        HStack {
                            Text("就绪到切入   " + time(row.readyToSwitch))
                            Spacer()
                            Text("中断入口到任务响应   " + time(row.response))
                        }.foregroundStyle(row.paired ? Color.blue : Color.orange)
                        if !row.paired {
                            Text("证据不足，保留原始记录。").foregroundStyle(.orange)
                        }
                        ForEach(row.marks.indices,id: \.self) { i in
                            HStack {
                                Text(RTOSWakeStudy.labels[i])
                                Spacer()
                                Text(row.marks[i].map { String($0) } ?? "—")
                            }
                        }.font(.caption.monospacedDigit())
                    }.padding(12).studioGlass()
                }
            }
            Text("时间戳单位为目标时钟周期。切入点取 PendSV 内的切换钩子，响应点取任务从等待函数返回后。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
