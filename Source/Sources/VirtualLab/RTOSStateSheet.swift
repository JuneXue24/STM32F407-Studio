import AppKit
import SwiftUI
import LabCore

struct RTOSStateSheet: View {
    let history: RTOSTaskStateHistory
    let schedule: RTOSSchedule?
    let errorText: String?
    @StudioState private var showEvents = true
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
            if let schedule {
                Picker("来源", selection: $showEvents) {
                    Text("固件任务事件").tag(true)
                    Text("暂停观测").tag(false)
                }.pickerStyle(.segmented)
                if showEvents { RTOSScheduleView(schedule: schedule) }
                else { observations }
            } else {
                Text(errorText ?? "当前固件没有 FSE1 任务事件，无法确认唤醒来源及内核源码位置。")
                    .foregroundStyle(.secondary)
                observations
            }
        }.padding(20).frame(width: 760, height: 540)
    }

    private var observations: some View {
        VStack(alignment: .leading) {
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
        }
    }

    private func matches(_ task: RTOSTask) -> Bool {
        filter.isEmpty || task.name.localizedCaseInsensitiveContains(filter) ||
            hex(task.tcb).localizedCaseInsensitiveContains(filter)
    }
}
