import SwiftUI
import LabCore

struct RTOSStateSheet: View {
    let history: RTOSTaskStateHistory
    @Environment(\.dismiss) private var dismiss
    @StudioState private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("任务状态记录").font(.headline)
                Spacer()
                Text("保留 \(history.points.count) 次暂停 · 已覆盖 \(history.dropped) 次")
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("只记录打开时间轴时的暂停点。中间状态、唤醒方和源码位置缺少事件证据时留空。")
                .foregroundStyle(.secondary)
            TextField("按任务名或 TCB 地址筛选", text: $filter)
            List {
                ForEach(history.points.reversed()) { point in
                    Section("暂停 #\(point.id) · Tick \(point.tick.map { String($0) } ?? "未知")") {
                        if point.tasks.isEmpty { Text("没有有效任务表").foregroundStyle(.secondary) }
                        ForEach(point.tasks.filter(matches)) { task in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(task.name).bold()
                                    Text(hex(task.tcb)).monospaced()
                                    if let number = point.generations[task.tcb] { Text("代次 \(number)") }
                                    Spacer()
                                    Text(task.state.rawValue)
                                    if let change = history.change(at: point, task: task) {
                                        Text(change).foregroundStyle(.secondary)
                                    }
                                }
                                Text(task.detail).font(.caption)
                            }.textSelection(.enabled)
                        }
                        ForEach(history.departed(at: point).filter(matches)) { task in
                            Text("\(task.name) · \(hex(task.tcb)) · 上次代次已退出完整任务表")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.padding(20).frame(width: 760, height: 540)
    }

    private func matches(_ task: RTOSTask) -> Bool {
        filter.isEmpty || task.name.localizedCaseInsensitiveContains(filter) ||
            hex(task.tcb).localizedCaseInsensitiveContains(filter)
    }
}
