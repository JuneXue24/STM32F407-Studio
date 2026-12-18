import LabCore
import SwiftUI

enum RTOSPage: String, CaseIterable {
    case tasks = "任务管理器"
    case stacks = "任务栈"
    case runtime = "CPU 统计"
    case queues = "消息队列"
    case sync = "同步与通知"
    case diagnosis = "任务诊断"
    case timeline = "切换时间轴"
}

struct RTOSTaskList: View {
    let table: RTOSTaskTable
    let events: [RTOSSwitch]
    @Binding var state: RTOSTaskState?
    @Binding var search: String
    let locate: (UInt32) -> Void

    private var visible: [RTOSTask] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return table.tasks.filter { task in
            (state == nil || state == task.state) &&
            (query.isEmpty || task.name.localizedCaseInsensitiveContains(query)
                || hex(task.tcb).localizedCaseInsensitiveContains(query))
        }
    }

    private func tint(_ value: RTOSTaskState) -> Color {
        switch value {
        case .running: return .green
        case .ready: return .blue
        case .blocked: return .orange
        case .suspended: return .purple
        case .unknown: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("任务状态", selection: $state) {
                    Text("全部 \(table.tasks.count)").tag(nil as RTOSTaskState?)
                    ForEach(RTOSTaskState.allCases, id: \.self) { item in
                        let count = table.tasks.filter { $0.state == item }.count
                        if item != .unknown || count > 0 || state == item {
                            Text("\(item.rawValue) \(count)").tag(Optional(item))
                        }
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 480)
                Spacer()
                TextField("搜索任务名或 TCB", text: $search)
                    .textFieldStyle(.roundedBorder).frame(width: 188)
                Button("重置") { search = ""; state = nil }
                    .disabled(search.isEmpty && state == nil)
            }
            HStack(spacing: 10) {
                Text("任务 / TCB").frame(width: 155, alignment: .leading)
                Text("优先级").frame(width: 48)
                Text("状态").frame(width: 84)
                Text("内核状态说明").frame(maxWidth: .infinity, alignment: .leading)
                Text("到期 Tick / 剩余").frame(width: 137, alignment: .trailing)
                Text("最近切入").frame(width: 95, alignment: .trailing)
            }.padding(.horizontal, 12).font(.caption.bold()).foregroundStyle(.secondary)
            if visible.isEmpty {
                ContentUnavailableView("没有匹配的任务", systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("请调整状态筛选或清空搜索框。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(visible) { task in row(task) }
                    }
                }
            }
            Divider()
            Text(table.coverage + "。到期 Tick 是等待的截止时间，任务可能提前被事件唤醒。")
                .font(.callout).foregroundStyle(.secondary)
            Text("就绪任务可参与调度。阻塞任务在等时间或事件，挂起任务需要被显式恢复。最近切入仅查找保留的 32 条记录。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ task: RTOSTask) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.name).bold().lineLimit(1).help(task.name)
                Text(hex(task.tcb)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }.frame(width: 155, alignment: .leading)
            Text("P\(task.priority)").monospacedDigit().frame(width: 48)
            Text(task.state.rawValue).font(.callout.bold()).foregroundStyle(tint(task.state))
                .padding(.vertical, 5).frame(width: 84)
                .background(tint(task.state).opacity(0.12), in: Capsule())
            Text(task.detail).frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(task.wake.map { String($0) } ?? "—")
                if let ticks = task.remaining {
                    Text("剩余 \(ticks) Tick").font(.caption).foregroundStyle(.secondary)
                }
            }.monospacedDigit().frame(width: 137, alignment: .trailing)
            Group {
                if let entry = events.last(where: { $0.tcb == task.tcb }) {
                    Button("#\(entry.id)  ↗") { locate(entry.id) }
                        .buttonStyle(.link).help("定位到此 TCB 在时间轴中最近一次切入")
                } else {
                    Text("无记录").foregroundStyle(.secondary)
                }
            }.frame(width: 95, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(tint(task.state).opacity(task.state == .running ? 0.10 : 0.04),
                    in: RoundedRectangle(cornerRadius: 10))
    }
}
