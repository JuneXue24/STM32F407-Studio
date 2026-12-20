import AppKit
import LabCore
import SwiftUI

struct RTOSSyncView: View {
    let report: RTOSSyncReport
    let demo: Bool
    let key: (Int) -> Void
    let rearm: () -> Void

    private var locks: [RTOSSyncReport.Object] { report.objects.filter { $0.kind.contains("互斥锁") } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if demo {
                HStack {
                    Button("K1 争锁") { key(0) }.buttonStyle(.borderedProminent)
                        .disabled(locks.first?.holder == nil || locks.first?.inherited == true)
                    Button("K2 释放并清空") { key(1) }.disabled(locks.first?.holder == nil)
                    Button("K3 置位 2") { key(2) }
                    Button("K4 置位 6") { key(3) }
                    Spacer()
                    Button("推进 100 ms",action: rearm)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(report.warnings.enumerated()),id: \.offset) { _, text in
                        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if let problem = report.semaphoreTraceError {
                        Label(problem, systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                    if let trace = report.semaphoreTrace {
                        SemaphoreEvents(trace: trace, objects: report.objects)
                    }
                    if let problem = report.lockStudyError {
                        Label(problem, systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                    if let study = report.lockStudy { LockStudyPanel(study: study) }
                    if let problem = report.signalTraceError {
                        Label(problem, systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                    if let trace = report.signalTrace { SignalTracePanel(trace: trace) }
                    ForEach(locks) { lock in lockRow(lock) }
                    ForEach(report.objects.filter { $0.capacity == nil }) { group in eventRow(group) }
                    ForEach(report.objects.filter { $0.kind.contains("信号量") }) { sem in
                        HStack {
                            Text(sem.kind).foregroundStyle(.secondary)
                            Text(sem.name).bold().lineLimit(1).help(hex(sem.id))
                            if let initial = report.semaphoreTrace?.initial[sem.id] {
                                Text("初值 \(initial)").foregroundStyle(.secondary)
                            }
                            ProgressView(value: Double(sem.value),total: Double(sem.capacity ?? 1))
                                .frame(maxWidth: 130)
                            Text("\(sem.value) / \(sem.capacity ?? 1)").monospacedDigit()
                            Spacer()
                            Text(waitText(sem))
                        }.padding(10).studioGlass()
                    }
                    if report.objects.isEmpty {
                        Text("未识别到同步对象。请确认对象已创建，并保留全局 SemaphoreHandle_t、EventGroupHandle_t 及内核的调试类型。")
                            .foregroundStyle(.secondary)
                    }
                    if !report.notifications.isEmpty {
                        Text("任务通知").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 225))],alignment: .leading) {
                            ForEach(report.notifications) { note in
                                HStack {
                                    Text("\(note.task.name) [\(note.slot)]").lineLimit(1).bold()
                                    Spacer()
                                    Text(note.state).foregroundStyle(note.state == "已收到" ? Color.green : Color.secondary)
                                    Text(String(note.value)).monospacedDigit().help(hex(note.value))
                                }.padding(9).studioGlass()
                            }
                        }
                    } else {
                        Text("未识别到任务通知数组。").foregroundStyle(.secondary)
                    }
                }.padding(.trailing, 6).padding(.vertical, 3)
            }
        }
    }

    private func waitText(_ object: RTOSSyncReport.Object) -> String {
        object.waits.isEmpty ? "无人等待" : "等待获取  " + object.waits.map { $0.task.name }.joined(separator: "、")
    }

    private func lockRow(_ lock: RTOSSyncReport.Object) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(lock.name,systemImage: lock.holder == nil ? "lock.open" : "lock.fill").bold()
                Text(lock.kind).foregroundStyle(.secondary)
                Text(hex(lock.id)).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                if lock.inherited {
                    Label("优先级继承",systemImage: "arrow.up.circle.fill").foregroundStyle(.orange)
                }
            }
            HStack {
                if let owner = lock.holder {
                    Text("持有者  \(owner.name)").bold()
                    Text("基础优先级 \(lock.basePriority.map { String($0) } ?? "—")  →  当前 \(owner.priority)")
                    Text(owner.state.rawValue).foregroundStyle(.secondary)
                } else { Text("已释放") }
                Spacer()
                Text(waitText(lock))
            }
            if demo && lock.inherited {
                Text("High 正在等锁。Low 已提升到优先级 4，仍要等 K2 唤醒才能释放锁。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(12).studioGlass()
    }

    private func eventRow(_ group: RTOSSyncReport.Object) -> some View {
        let mask = group.waits.reduce(UInt32(0)) { $0 | $1.mask }
        return VStack(alignment: .leading,spacing: 7) {
            HStack {
                Label(group.name,systemImage: "rectangle.split.3x1").bold().help(hex(group.id))
                Text("事件组").foregroundStyle(.secondary)
                Text(hex(group.value)).font(.body.monospaced())
                Spacer()
                Text("蓝色已置位 · 橙框为等待位").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach((0..<24).reversed(), id: \.self) { index in
                    bit(index, value: group.value, mask: mask)
                }
            }
            ForEach(group.waits) { wait in
                HStack {
                    Text(wait.task.name).bold()
                    Text("等待 \(hex(wait.mask))").monospacedDigit()
                    Text(wait.all ? "全部满足" : "任一满足")
                    Text(wait.clear ? "满足后清位" : "保留事件位")
                    Spacer()
                    Text("缺少 \(hex(wait.mask & ~group.value))").foregroundStyle(.secondary)
                }
            }
            if group.waits.isEmpty { Text("无人等待").foregroundStyle(.secondary) }
        }.padding(12).studioGlass()
    }

    private func bit(_ index: Int, value: UInt32, mask: UInt32) -> some View {
        let flag = UInt32(1) << index
        let set = value & flag != 0
        let active = mask & flag != 0
        return Text(String(index)).font(.caption.monospacedDigit().bold())
            .frame(maxWidth: .infinity, minHeight: 25)
            .foregroundStyle(set ? Color.white : Color.primary)
            .background(set ? Color.blue : Color.secondary.opacity(0.10),in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? Color.orange : Color.clear,lineWidth: 2))
            .accessibilityLabel("事件位 \(index)，\(set ? "已置位" : "未置位")\(active ? "，有任务等待" : "")")
    }
}

private struct SemaphoreEvents: View {
    let trace: RTOSSemaphoreTrace
    let objects: [RTOSSyncReport.Object]

    var body: some View {
        DisclosureGroup("信号量实验 · \(trace.events.count) 条操作") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("任务 \(hex(trace.task)) · 释放、唤醒与等待返回分别记录")
                    Spacer()
                    Button("复制事件 CSV") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(trace.csv(), forType: .string)
                    }
                }
                ForEach(trace.events) { e in
                    HStack {
                        Text("#\(e.id) · Tick \(e.tick)").frame(width: 116, alignment: .leading)
                        Text(objects.first { $0.id == e.address }?.name ?? hex(e.address))
                        Text(e.operation.label)
                        Spacer()
                        if let woken = e.higherPriorityWoken {
                            Text(woken ? "唤醒更高优先级任务" : "未报告高优先级唤醒")
                        }
                        if let success = e.success {
                            Text(success ? "成功" : "失败").foregroundStyle(success ? Color.green : Color.orange)
                        } else if e.operation != .switchIn && e.operation != .wait {
                            Text("返回值未知")
                        }
                        Text(e.count.map { "计数 \($0)" } ?? "计数 —").frame(width: 65)
                    }.font(.callout.monospacedDigit())
                }
            }.padding(.top, 8)
        }.padding(10).studioGlass()
    }
}

private struct LockStudyPanel: View {
    let study: RTOSLockStudy
    @StudioState private var scenario = RTOSLockStudy.Scenario.mutex

    var body: some View {
        DisclosureGroup("优先级继承对照 · 互斥锁与二值信号量") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("实验", selection: $scenario) {
                        ForEach(RTOSLockStudy.Scenario.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    Button("复制三组 CSV") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(study.csv(), forType: .string)
                    }
                }
                Text(study.explanation(scenario)).fixedSize(horizontal: false, vertical: true)
                Text("High 请求资源后，观察 Events 与 Low 的运行顺序。释放函数返回前可能已发生抢占。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(study.events.filter { $0.scenario == scenario }) { e in
                    HStack {
                        Text("#\(e.id) · Tick \(e.tick)").frame(width: 114, alignment: .leading)
                        Text(e.step.label)
                        Spacer()
                        Text("Low P\(e.effective)")
                            .foregroundStyle(e.effective > study.base ? Color.orange : Color.primary)
                        Text(owner(e)).frame(width: 170, alignment: .trailing)
                    }.font(.callout.monospacedDigit()).help("资源 " + hex(e.resource))
                }
            }.padding(.top, 8)
        }.padding(10).studioGlass()
    }

    private func owner(_ e: RTOSLockStudy.Event) -> String {
        if scenario == .binary { return e.available ? "令牌可用" : "无令牌" }
        let name = e.owner == study.low ? "Low" : e.owner == study.high ? "High" : "空闲"
        return scenario == .nested ? "锁一 \(name) · 锁二 \(e.otherOwner == nil ? "空闲" : "Low")" : "锁一 \(name)"
    }
}

private struct SignalTracePanel: View {
    let trace: RTOSSignalTrace
    @StudioState private var group = true

    var body: some View {
        DisclosureGroup("事件组与任务通知 · 已覆盖 \(trace.dropped) 条") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("实验", selection: $group) {
                        Text("事件组").tag(true)
                        Text("任务通知").tag(false)
                    }.pickerStyle(.segmented)
                    Button("复制事件 CSV") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(trace.csv(), forType: .string)
                    }
                }
                Text(group ? "K3 置位 bit2，K4 置位 bit6。等待返回的快照与清位后的读数分别记录。" :
                    "High 使用通知索引 1。操作前的数值和通知是否待处理是两个不同条件。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(trace.events.reversed().filter { $0.action.group == group }) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("#\(e.id) · Tick \(e.tick)")
                            Text(e.action.label).bold()
                            Text(group ? hex(e.target) : "索引 \(e.target)")
                            Spacer()
                            Text(e.result).foregroundStyle(e.success == false ? Color.orange : Color.primary)
                        }
                        Text(details(e)).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }.padding(.top, 8)
        }.padding(10).studioGlass()
    }

    private func details(_ event: RTOSSignalTrace.Event) -> String {
        var result = "任务 " + hex(event.task)
        if event.action != .increment {
            result += (event.action.group || event.action.waiting ? " · 掩码 " : " · 参数 ") + hex(event.operand)
        }
        result += (event.action.waiting ? " · 返回快照 " : " · 操作前 ") + hex(event.value)
        if let after = event.after { result += " · 操作后 " + hex(after) }
        return result
    }
}
