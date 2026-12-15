import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct RTOSWindow: View {
    @ObservedObject var model: LabModel
    @State private var sample: RTOSSnapshot?
    @State private var previous: RTOSSnapshot?
    @State private var notice = ""
    @State private var refresh = 0
    @State private var selection: UInt32?
    @State private var exportError: String?

    private var request: String {
        "\(model.firmware?.sha256 ?? "")/\(model.state.rawValue)/\(model.busy)/\(refresh)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            controls
            Divider()
            if let sample {
                if !notice.isEmpty {
                    Label("显示上次完整快照（Tick \(sample.tick.map { String($0) } ?? "未知")）。" + notice,
                          systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange).font(.callout)
                }
                RTOSOverview(sample: sample, selection: $selection)
            } else if !model.available {
                ContentUnavailableView("观察 FreeRTOS 任务调度", systemImage: "clock.arrow.2.circlepath",
                    description: Text(model.errorText ?? "打开抢占实验，载入固件后推进 25 ms。\n也可以导入保留调试符号的单核 AXF 或 ELF。"))
            } else if model.isRunning {
                ContentUnavailableView("仿真运行中", systemImage: "pause.circle",
                    description: Text("暂停后自动读取调度快照。固件在运行期间持续记录最近 32 次切入。"))
            } else if !notice.isEmpty {
                ContentUnavailableView("暂时无法读取调度", systemImage: "info.circle",
                    description: Text(notice))
            } else {
                ProgressView("读取调度快照…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18).background { StudioBackdrop() }
        .task(id: request) {
            sample = nil
            notice = ""
            selection = nil
            guard model.available else { previous = nil; return }
            guard !model.busy, !model.isRunning else { return }
            do {
                let next = try await model.worker.run(priority: .normal) { session in
                    try session?.rtosSnapshot()
                }
                guard !Task.isCancelled else { return }
                if let next {
                    sample = next
                    previous = next
                } else { notice = "仿真会话已结束。" }
            } catch let error as RTOSCaptureError {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
                if previous?.events.isEmpty == false { sample = previous }
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
        .alert("导出失败", isPresented: Binding(get: { exportError != nil },
            set: { if !$0 { exportError = nil } })) {
            Button("好") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Label("FreeRTOS", systemImage: "cpu").font(.title3.bold())
            Text(model.state.rawValue).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if !model.available {
                Button("打开抢占实验") { model.example(.rtos) }
                Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                    .buttonStyle(.borderedProminent)
            } else {
                if model.isRunning {
                    Button("暂停并采集") { model.pause() }.buttonStyle(.borderedProminent)
                } else {
                    Button("推进 1 ms") { model.advanceFirmware(milliseconds: 1) }
                    Button("推进 25 ms") { model.advanceFirmware(milliseconds: 25) }
                        .buttonStyle(.borderedProminent)
                    Button("运行") { model.run() }
                    Button("刷新") { refresh += 1 }
                    Button("导出 CSV…") { if let sample { save(sample) } }
                        .disabled(!notice.isEmpty || sample?.events.isEmpty != false)
                }
                Button("停止") { model.stop() }
            }
        }.disabled(model.busy)
    }

    private func save(_ snapshot: RTOSSnapshot) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "FreeRTOS-\(snapshot.tick ?? 0).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try snapshot.csv().write(to: url, atomically: true, encoding: .utf8) }
        catch { exportError = error.localizedDescription }
    }
}

private struct RTOSOverview: View {
    let sample: RTOSSnapshot
    @Binding var selection: UInt32?

    private var tasks: [RTOSSwitch] {
        var seen = Set<UInt32>()
        return sample.events.reversed().filter { seen.insert($0.tcb).inserted }
            .sorted { ($0.priority, $0.tcb) > ($1.priority, $1.tcb) }
    }
    private var selected: RTOSSwitch? {
        sample.events.first { $0.id == selection } ?? sample.events.last
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary).font(.caption)
            Text(value).font(.title3.monospacedDigit().weight(.semibold)).lineLimit(1)
                .minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                metric("当前任务", sample.currentTask?.name ?? sample.current.map(hex) ?? "—")
                metric("内核任务数", sample.taskCount.map { String($0) } ?? "—")
                metric("系统 Tick", sample.tick.map { String($0) } ?? "—")
                metric("配置频率", sample.hz.map { "\($0) Hz" } ?? "—")
                metric("累计切入", sample.total.map { String($0) } ?? "—")
            }.padding(14).studioGlass()
            if sample.events.isEmpty {
                ContentUnavailableView(sample.total == nil ? "仅有内核符号快照" : "等待首次调度",
                    systemImage: "list.bullet.rectangle",
                    description: Text(sample.total == nil
                        ? "固件未提供匹配的 StudioTrace 记录区。接入切换钩子后可查看任务名称和切入历史。"
                        : "推进 25 ms，等待固件启动调度器。"))
            } else {
                HStack {
                    Text("任务时间轴").font(.headline)
                    Text("按切入时的优先级排序").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("保留 \(sample.events.count) 条 · 已覆盖 \(sample.dropped) 条")
                        .font(.callout.monospacedDigit())
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(tasks.enumerated()), id: \.element.tcb) { index, task in
                            lane(task, tint: color(index))
                        }
                    }.padding(.vertical, 4)
                }.frame(height: min(192, CGFloat(tasks.count) * 42 + 10))
                HStack {
                    Text("Tick \(sample.events.first?.tick ?? 0)")
                    Spacer()
                    Text("短线表示同一 Tick 内切换，区间按 Tick 差估算，包含中断时间。")
                    Spacer()
                    Text("Tick \(sample.tick ?? sample.events.last?.tick ?? 0)")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Divider()
                if let selected {
                    HStack {
                        Text("#\(selected.id)   \(selected.name)").font(.headline)
                        Text("TCB \(hex(selected.tcb))").font(.body.monospaced()).textSelection(.enabled)
                        Spacer()
                        Text("优先级 \(selected.priority)   ·   Tick \(selected.tick)   ·   \(duration(selected))")
                    }
                }
                List(sample.events.reversed(), selection: $selection) { event in
                    HStack(spacing: 16) {
                        Text("#\(event.id)").frame(width: 96, alignment: .leading)
                        Text("Tick \(event.tick)").frame(width: 140, alignment: .leading)
                        Text(event.name).bold().lineLimit(1)
                        Text("P\(event.priority)").foregroundStyle(.secondary)
                        Spacer()
                        if event.id == sample.events.last?.id { Text("当前").foregroundStyle(.green) }
                        Text(duration(event))
                    }.monospacedDigit().tag(event.id)
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
    }

    private func duration(_ event: RTOSSwitch) -> String {
        guard let ticks = event.elapsed, let hz = sample.hz else { return "区间未结束" }
        return String(format: "%u Tick · %.2f ms", ticks, Double(ticks) * 1000 / Double(hz))
    }

    private func color(_ index: Int) -> Color {
        let palette: [Color] = [.blue, .teal, .orange, .purple, .pink, .indigo]
        return palette[index % palette.count]
    }

    private func lane(_ task: RTOSSwitch, tint: Color) -> some View {
        let origin = sample.events.first?.tick ?? 0
        let span = max(1, sample.events.reduce(UInt64(0)) { $0 + UInt64($1.elapsed ?? 0) })
        return HStack(spacing: 10) {
            Circle().fill(tint).frame(width: 9, height: 9)
            Text(task.name).font(.body.bold()).frame(width: 114, alignment: .leading).lineLimit(1)
            Text("P\(task.priority)").frame(width: 42)
            GeometryReader { proxy in
                let scale = max(0, proxy.size.width - 3) / CGFloat(span)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.09))
                    ForEach(sample.events.filter { $0.tcb == task.tcb }) { event in
                        let width = max(3, CGFloat(event.elapsed ?? 0) * scale)
                        RoundedRectangle(cornerRadius: 4).fill(tint.opacity(selected?.id == event.id ? 1 : 0.68))
                            .frame(width: width, height: selected?.id == event.id ? 26 : 18)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = event.id }
                            .help("#\(event.id) · Tick \(event.tick) · \(duration(event))")
                            .offset(x: CGFloat(event.tick &- origin) * scale)
                    }
                }
            }
            Text("× \(sample.events.filter { $0.tcb == task.tcb }.count)")
                .monospacedDigit().frame(width: 44, alignment: .trailing)
        }.frame(height: 34).help(hex(task.tcb))
    }
}
