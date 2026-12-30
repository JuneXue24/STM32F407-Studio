import LabCore
import SwiftUI

/// F401 startup only. The F407 scheduler session and its archive are independent.
struct SmartLockTasksWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @StudioState private var showTable = false

    @StudioState private var showTrace = false

    private var entries: [String: UInt32] { bench.image?.taskEntries ?? [:] }
    private var available: Bool { bench.probe == nil && !entries.isEmpty }

    var body: some View {
        SmartLockTool(model: model, bench: bench, title: "FreeRTOS 入口",
                      canRun: available && bench.observeTasks) {
            Button("入口表…") { showTable = true }
            Button("打开固件…") { bench.open() }
        } content: {
            HStack {
                Button("查看教学跟踪 CSV…") { showTrace = true }
                Text("已载入 \(bench.traceImport.kinds.count) / 3 类")
                if !bench.traceImport.notice.isEmpty {
                    Label("导入有误", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Toggle("下次冷启动只读观测函数入口", isOn: $bench.observeTasks)
                .disabled(!available)
            if available {
                Picker("初始观测时长", selection: $bench.duration) {
                    ForEach(SmartLockBench.durations, id: \.self) { ms in
                        Text("\(ms) ms").tag(ms)
                    }
                }
                Text("已识别 \(entries.count) 个函数。下表按函数分组，同刻命中不推断先后。")
            } else {
                Text("请打开带有可识别符号的 F401 教学 AXF 或 ELF。HEX 不携带符号。也可独立查看入口表。")
            }
            SmartLockTaskGrid(entries: entries, observations: bench.result?.taskObservations ?? [])
            if let run = bench.result, let last = run.samples.last {
                Text("上次冷启动 · 截至 \(last.milliseconds) ms").font(.headline)
                Text("SysTick LOAD \(last.reload) · 异常号 \(last.exception) · PC4 \(last.pc4 ? 1 : 0)")
                if let voice = run.voice { Text(voice.summary) }
                if run.taskObservations.isEmpty {
                    Text("该次启动没有函数入口观测记录。")
                } else {
                    let hits = run.taskObservations.compactMap(\.timeNS).count
                    if hits > 0 { TaskEventContext(run: run) }
                    Text("命中 \(hits) / \(run.taskObservations.count) 个已观测函数。")
                }
            } else {
                Text("暂无启动采样。")
            }
            Text("只记录首次到达入口的虚拟时间。未命中仅限本次窗口。进入调度器不能证明任务已切入、返回或阻塞。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showTrace) { SmartLockTraceView(input: $bench.traceImport) }
        .sheet(isPresented: $showTable) { SmartLockStartupView(input: $bench.startupImport) }
    }
}

private struct SmartLockTaskGrid: View {
    let entries: [String: UInt32]
    let observations: [SmartLockEntry]

    private func status(_ name: String) -> String {
        guard entries[name] != nil else { return "无符号" }
        guard let entry = observations.first(where: { $0.name == name }) else { return "未观测" }
        guard let time = entry.timeNS else { return "未命中" }
        return String(time)
    }

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("函数")
                    Text("入口地址")
                    Text("上次首次到达 (ns)")
                }.bold()
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(SmartLockStartupTable.functions, id: \.self) { name in
                    GridRow {
                        Text(name)
                        Text(entries[name].map(hex) ?? "—")
                        Text(status(name))
                    }
                }
            }.font(.system(.callout, design: .monospaced)).padding(.vertical, 5).textSelection(.enabled)
        }
    }
}


/// Input is the sorted peripheral-only timeline from a single capture.
func adjacentVoiceEvents(_ rows: [SmartLockVoiceTimeline.Row], at time: Int64) -> [SmartLockVoiceTimeline.Row] {
    let before = rows.last { $0.ns < time }?.ns
    let after = rows.first { $0.ns > time }?.ns
    return rows.filter { $0.ns == before || $0.ns == time || $0.ns == after }
}

private struct TaskEventContext: View {
    let run: SmartLockRun
    @StudioState private var selection = ""

    var body: some View {
        let hits = run.taskObservations.filter { $0.timeNS != nil }
        let focus = hits.first { $0.name == selection } ?? hits.first
        if let focus, let time = focus.timeNS {
            GroupBox("入口附近的语音事件") {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("首次命中", selection: Binding(get: { focus.name }, set: { selection = $0 })) {
                        ForEach(hits, id: \.name) { hit in Text(hit.name).tag(hit.name) }
                    }
                    Text("入口 \(time) ns · 仅本次启动，时间相邻不代表调用关系")
                        .foregroundStyle(.secondary)
                    let rows = SmartLockVoiceTimeline(decoded: run.voiceCommands,
                        events: run.voice?.events ?? [], entries: []).rows
                    let nearby = adjacentVoiceEvents(rows, at: time)
                    if nearby.isEmpty {
                        Text("本次没有 PC5 解码或 NV400F 模型事件。")
                    } else {
                        ForEach(nearby.indices, id: \.self) { index in
                            let event = nearby[index]
                            let offset = event.ns == time ? "同刻" : String(format: "%+lld ns", event.ns - time)
                            let code = event.command.map { String(format: " 0x%02X", $0) } ?? ""
                            Text("\(offset) · \(event.source)\(code) · \(event.detail)")
                                .monospacedDigit().textSelection(.enabled)
                        }
                    }
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
