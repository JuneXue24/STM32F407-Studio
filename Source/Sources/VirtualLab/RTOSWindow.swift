import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct RTOSWindow: View {
    @ObservedObject var model: LabModel
    @StudioState private var inspection: RTOSInspection?
    @StudioState private var showInspection = false
    @StudioState private var showObjects = false
    @StudioState private var sample: RTOSSnapshot?
    @StudioState private var sampleTimeline = false
    @StudioState private var probeWindow = RTOSProbeWindow.standard
    @StudioState private var previous: RTOSSnapshot?
    @StudioState private var notice = ""
    @StudioState private var refresh = 0
    @StudioState private var selection: UInt32?
    @StudioState private var timelineAddress: UInt32?
    @StudioState private var page: RTOSPage = .tasks
    @StudioState private var stackSelection: UInt32?
    @StudioState private var queueSelection: UInt32?
    @StudioState private var cpuSource = 0
    @StudioState private var runtimeStart: RTOSRuntime?
    @StudioState private var threshold = 25
    @StudioState private var filter: RTOSTaskState?
    @StudioState private var query = ""
    @StudioState private var scanRule = RTOSScanRule.resolved
    @StudioState private var scanThreshold = "7168"
    @StudioState private var diagnosisPanel = DiagnosisPanel.live
    @StudioState private var historyStart: UInt64?
    @StudioState private var historyEnd: UInt64?
    @StudioState private var diagnosisDemo = false
    @StudioState private var syncDemo = false
    @StudioState private var demo = false
    @StudioState private var exportError: String?

    private var watchPage: Bool {
        page == .timeline && !sampleTimeline && sample?.total == nil && sample?.current != nil
    }

    private var usesProbe: Bool { !watchPage && sample?.current != nil && sample?.usesProbe(on: page) == true }

    private var request: String {
        "\(model.firmware?.sha256 ?? "")/\(model.state.rawValue)/\(model.busy)/\(refresh)/\(page.rawValue)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            controls
            if model.watchingTasks || model.taskWatchError != nil {
                HStack {
                    if model.watchingTasks {
                        Label("PendSV 追踪中 · 可能降低仿真速度", systemImage: "record.circle").foregroundStyle(.orange)
                        Spacer()
                        Button("停止追踪") { model.watchTasks(false) }.disabled(model.busy || model.isRunning)
                    }
                    if let error = model.taskWatchError { Text(error).foregroundStyle(.orange) }
                }.font(.callout)
            }
            Divider()
            if let sample {
                if !notice.isEmpty {
                    Label("显示上次完整快照（Tick \(sample.tick.map { String($0) } ?? "未知")）。" + notice,
                          systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange).font(.callout)
                }
                RTOSOverview(sample: sample, selection: $selection, timelineAddress: $timelineAddress, page: $page, filter: $filter, query: $query,
                             stackSelection: $stackSelection, threshold: $threshold, demo: demo,
                             runtimeStart: $runtimeStart, cpuSource: $cpuSource, stale: !notice.isEmpty,
                             advance: { model.advanceFirmware(milliseconds: 200) },
                             toggle: { model.pulse(Board.keys[1], milliseconds: 8) },
                             queueSelection: $queueSelection,
                             queueKey: { model.pulse(Board.keys[$0], milliseconds: 8) },
                             startExamples: {
                                 model.boardAction({ session in
                                     try session.startQueueExamples()
                                     return true
                                 }) { _ in refresh += 1 }
                             },
                             timeout: { model.advanceFirmware(milliseconds: 350) },
                             sampleTimeline: $sampleTimeline, watching: model.watchingTasks,
                             beginWatch: { model.watchTasks(true) }, probeWindow: $probeWindow,
                             probeAction: { model.sampleRTOS(sample.table?.tasks ?? [], window: probeWindow) },
                             exportComparison: { save(sample, comparison: true) },
                             syncDemo: syncDemo, rearm: { model.advanceFirmware(milliseconds: 100) },
                             scanRule: $scanRule, scanThreshold: $scanThreshold,
                             scanAction: { model.scanRTOS(scanRule,threshold: Int(scanThreshold) ?? 0) },
                             diagnosisPanel: $diagnosisPanel, historyStart: $historyStart, historyEnd: $historyEnd,
                             diagnosisDemo: diagnosisDemo, finish: { model.advanceFirmware(milliseconds: 130) })
            } else if !model.available, let inspection {
                if let message = model.errorText {
                    Label(message,systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                RTOSInspectionView(report: inspection)
            } else if !model.available {
                ContentUnavailableView("观察 FreeRTOS 任务调度", systemImage: "clock.arrow.2.circlepath",
                    description: Text(model.errorText ?? "打开一个 FreeRTOS 实验，载入固件后推进 25 ms。\n也可以导入保留调试符号的单核 AXF 或 ELF。"))
            } else if model.isRunning {
                ContentUnavailableView("仿真运行中", systemImage: "pause.circle",
                    description: Text("暂停后自动读取调度快照。普通固件可在暂停后选择采样时长。"))
            } else if !notice.isEmpty {
                ContentUnavailableView("暂时无法读取调度", systemImage: "info.circle",
                    description: Text(notice))
            } else {
                ProgressView("读取调度快照…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(18).background { StudioBackdrop() }
        .task(id: model.firmware?.sha256) {
            sampleTimeline = false
            probeWindow = .standard
            inspection = nil
            showInspection = false
            demo = model.matchesExample(.rtos)
            syncDemo = model.matchesExample(.syncLab)
            diagnosisDemo = model.matchesExample(.diagnosis)
            page = diagnosisDemo ? .diagnosis : syncDemo ? .sync : .tasks
            stackSelection = nil
            queueSelection = nil
            timelineAddress = nil
            runtimeStart = nil
            cpuSource = 0
            query = ""
            filter = nil
            if let image = model.firmware {
                let report = await Task.detached(priority: .userInitiated) { RTOSInspection(image) }.value
                if !Task.isCancelled { inspection = report }
            }
        }
        .sheet(isPresented: $showObjects) {
            RTOSObjectSheet(model: model)
        }
        .sheet(isPresented: $showInspection) {
            VStack(alignment: .leading,spacing: 12) {
                if let inspection { RTOSInspectionView(report: inspection) }
                HStack {
                    Spacer()
                    Button("完成") { showInspection = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 750,height: 570)
        }
        .task(id: request) {
            sample = nil
            notice = ""
            selection = nil
            guard model.available else {
                timelineAddress = nil
                previous = nil
                runtimeStart = nil
                cpuSource = 0
                historyStart = nil
                historyEnd = nil
                diagnosisPanel = .live
                return
            }
            guard !model.busy, !model.isRunning else { return }
            do {
                let includeWatch = page == .timeline
                let includeStacks = page == .stacks
                let includeRuntime = page == .runtime
                let includeDiagnosis = page == .diagnosis
                let includeSync = page == .sync
                let includeQueues = page == .queues
                let next = try await model.worker.run(priority: .normal) { session in
                    try session?.rtosSnapshot(includeStacks: includeStacks, includeRuntime: includeRuntime,
                                              includeQueues: includeQueues, includeSync: includeSync, includeDiagnosis: includeDiagnosis, includeWatch: includeWatch,
                                              includeTaskStates: includeWatch)
                }
                guard !Task.isCancelled else { return }
                if let next {
                    sample = next
                    previous = next
                } else { notice = "仿真会话已结束。" }
            } catch let error as RTOSCaptureError {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
                switch page {
                case .diagnosis: if previous?.diagnosis != nil { sample = previous }
                case .sync: if previous?.syncReport != nil { sample = previous }
                case .queues: if previous?.queues != nil { sample = previous }
                case .runtime: if previous?.runtime != nil { sample = previous }
                case .stacks: if previous?.stacks != nil { sample = previous }
                case .tasks: if previous?.table != nil { sample = previous }
                case .timeline: if previous?.events.isEmpty == false { sample = previous }
                }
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
                Button("打开诊断实验") { model.example(.diagnosis) }
                Button("打开同步实验") { model.example(.syncLab) }
                Button("打开抢占实验") { model.example(.rtos) }
                Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                    .buttonStyle(.borderedProminent)
            } else {
                Button { showObjects = true } label: {
                    Image(systemName: "list.bullet.rectangle")
                }.help("查看本次暂停的内核对象、分配方式与创建代次")
                    .accessibilityLabel("内核对象").disabled(model.isRunning)
                Button { showInspection = true } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }.help("检查固件符号与调试类型").accessibilityLabel("固件检查").disabled(inspection == nil)
                if model.isRunning {
                    Button("暂停并采集") { model.pause() }.buttonStyle(.borderedProminent)
                } else {
                    Button("推进 1 ms") { model.advanceFirmware(milliseconds: 1) }
                    Button("推进 25 ms") { model.advanceFirmware(milliseconds: 25) }
                        .buttonStyle(.borderedProminent)
                    if demo {
                        Button("按 K1") { model.pulse(Board.keys[0], milliseconds: 8) }
                            .help("按下 8 ms 并松开 10 ms，唤醒 Beacon，观察 LED3")
                    }
                    Button("运行") { model.run() }
                    Button("刷新") { refresh += 1 }
                    Button(exportTitle) { if let sample { save(sample) } }
                        .disabled(!notice.isEmpty || !canExport)
                        .help(usesProbe ? "导出上次采样的时间偏移和任务地址" : "导出此页完整快照，包含被筛选隐藏的行")
                }
                Button("停止") { model.stop() }
            }
        }.disabled(model.busy)
    }

    private var exportTitle: String {
        if watchPage { return "导出追踪…" }
        if usesProbe { return "导出采样…" }
        switch page {
        case .diagnosis: return "当前诊断 CSV…"
        case .sync: return "导出同步…"
        case .tasks: return sample?.addresses == nil ? "导出任务…" : "导出地址…"
        case .stacks: return "导出栈…"
        case .queues: return "导出队列…"
        case .runtime: return "导出统计…"
        case .timeline: return "导出切换…"
        }
    }

    private var canExport: Bool {
        if watchPage { return sample?.watch?.changes.isEmpty == false }
        if usesProbe { return sample?.probe != nil }
        switch page {
        case .diagnosis: return sample?.diagnosis?.rows.isEmpty == false
        case .sync:
            guard let r = sample?.syncReport else { return false }
            return !r.objects.isEmpty || !r.notifications.isEmpty
        case .tasks: return sample?.addresses != nil || sample?.table?.tasks.isEmpty == false
        case .stacks: return sample?.stacks?.rows.isEmpty == false || sample?.pointers.isEmpty == false
        case .queues: return sample?.queues?.queues.isEmpty == false
        case .runtime:
            if cpuSource == 2, let study = sample?.wakeStudy { return !study.rows.isEmpty }
            if cpuSource == 1, let window = sample?.cpuWindow { return !window.slices.isEmpty }
            guard let runtime = sample?.runtime, let report = try? runtime.report(since: runtimeStart) else { return false }
            return report.duration > 0
        case .timeline: return sample?.events.isEmpty == false
        }
    }

    private func save(_ snapshot: RTOSSnapshot, comparison: Bool = false) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let csv: String?
        let kind: String
        switch page {
        case .diagnosis: csv = snapshot.diagnosis?.csv(); kind = "diagnosis"
        case .sync: csv = snapshot.syncReport?.csv(); kind = "sync"
        case .tasks:
            csv = snapshot.table?.csv() ?? snapshot.addresses?.csv()
            kind = snapshot.table == nil ? "addresses" : "tasks"
        case .stacks:
            csv = snapshot.stacks?.csv(threshold: threshold) ?? RTOSStackPointer.csv(snapshot.pointers)
            kind = snapshot.stacks == nil ? "saved-sp" : "stacks"
        case .queues: csv = snapshot.queues?.csv(); kind = "queues"
        case .runtime where usesProbe, .timeline where usesProbe:
            csv = comparison ? snapshot.comparison?.csv() : snapshot.probe?.csv()
            kind = comparison ? "sample-comparison" : "samples"
        case .runtime:
            if cpuSource == 2, let study = snapshot.wakeStudy {
                csv = study.csv()
                kind = "irq-wake"
            } else if cpuSource == 1, let window = snapshot.cpuWindow {
                csv = window.csv()
                kind = "cpu-events"
            } else {
                csv = try? snapshot.runtime?.report(since: runtimeStart).csv()
                kind = "cpu"
            }
        case .timeline where watchPage:
            csv = snapshot.watch?.csv()
            kind = "pendsv"
        case .timeline: csv = snapshot.csv(); kind = "switches"
        }
        guard let csv else { return }
        let tick = usesProbe ? snapshot.probe?.tick : snapshot.tick
        panel.nameFieldStringValue = "FreeRTOS-\(kind)-\(tick ?? 0).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportError = error.localizedDescription }
    }
}

private extension RTOSSnapshot {
    func usesProbe(on page: RTOSPage) -> Bool {
        (page == .runtime && runtime == nil && runtimeError == nil) || (page == .timeline && total == nil)
    }
}

private struct RTOSOverview: View {
    let sample: RTOSSnapshot
    @Binding var selection: UInt32?
    @Binding var timelineAddress: UInt32?
    @StudioState private var showingStates = false
    @Binding var page: RTOSPage
    @Binding var filter: RTOSTaskState?
    @Binding var query: String
    @Binding var stackSelection: UInt32?
    @Binding var threshold: Int
    let demo: Bool
    @Binding var runtimeStart: RTOSRuntime?
    @Binding var cpuSource: Int
    let stale: Bool
    let advance: () -> Void
    let toggle: () -> Void
    @Binding var queueSelection: UInt32?
    let queueKey: (Int) -> Void
    let startExamples: () -> Void
    let timeout: () -> Void
    @Binding var sampleTimeline: Bool
    let watching: Bool
    let beginWatch: () -> Void
    @Binding var probeWindow: RTOSProbeWindow
    let probeAction: () -> Void
    let exportComparison: () -> Void
    let syncDemo: Bool
    let rearm: () -> Void
    @Binding var scanRule: RTOSScanRule
    @Binding var scanThreshold: String
    let scanAction: () -> Void
    @Binding var diagnosisPanel: DiagnosisPanel
    @Binding var historyStart: UInt64?
    @Binding var historyEnd: UInt64?
    let diagnosisDemo: Bool
    let finish: () -> Void

    private var tasks: [RTOSSwitch] {
        var seen = Set<UInt32>()
        return sample.events.reversed().filter { seen.insert($0.tcb).inserted }
            .sorted { ($0.priority, $0.tcb) > ($1.priority, $1.tcb) }
    }
    private var selected: RTOSSwitch? {
        filteredEvents.first { $0.id == selection } ?? filteredEvents.last
    }

    private var filteredEvents: [RTOSSwitch] {
        sample.switches(for: activeAddress)
    }

    private var activeAddress: UInt32? {
        tasks.contains { $0.tcb == timelineAddress } ? timelineAddress : nil
    }

    private var pageDescription: String {
        if page == .timeline && sample.total == nil && !sampleTimeline { return "PendSV · 地址变化" }
        if sample.usesProbe(on: page) { return "按地址采样 · 估算" }
        switch page {
        case .tasks where sample.addresses != nil: return "地址模式 · 当前地址在前"
        case .tasks,.stacks: return "暂停快照 · 按优先级降序"
        case .diagnosis: return diagnosisPanel == .live ? "暂停快照" : "历史记录"
        case .sync: return "暂停快照 · 同步对象"
        case .queues: return "消息按接收顺序排列"
        case .runtime:
            if cpuSource == 2 && sample.wakeStudy != nil { return "中断唤醒 · 两轮对照" }
            if cpuSource == 1 && sample.cpuWindow != nil { return "按虚拟时间排列的事件区间" }
            return "已结算区间 · 按运行时间降序"
        case .timeline: return "切入记录 · 最新在上"
        }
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
                metric("当前任务", sample.currentName ?? sample.current.map(hex) ?? "—")
                metric("内核任务数", sample.taskCount.map { String($0) } ?? "—")
                metric("系统 Tick", sample.tick.map { String($0) } ?? "—")
                if sample.automatic && sample.total == nil {
                    metric("数据来源", sample.table == nil ? "内核符号" : "调试信息")
                    metric("上次采样", sample.probe.map { "\($0.samples.count) 点" } ?? "未采样")
                } else {
                    metric("配置频率", sample.hz.map { "\($0) Hz" } ?? "—")
                    metric("累计切入", sample.total.map { String($0) } ?? "—")
                }
            }.padding(14).studioGlass()
            HStack {
                Picker("视图", selection: $page) {
                    ForEach(RTOSPage.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 644)
                Spacer()
                if page == .timeline {
                    Button("状态记录") { showingStates = true }
                        .sheet(isPresented: $showingStates) {
                            RTOSStateSheet(history: sample.taskStates, schedule: sample.schedule, errorText: sample.scheduleError)
                        }
                }
                Text(pageDescription)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if sample.usesProbe(on: page), sample.current != nil {
                if page == .timeline {
                    Picker("数据来源", selection: $sampleTimeline) {
                        Text("切换追踪").tag(false)
                        Text("定时采样").tag(true)
                    }.pickerStyle(.segmented).frame(width: 260)
                }
                if page == .timeline && !sampleTimeline {
                    if let error = sample.watchError { Text(error).foregroundStyle(.orange) }
                    RTOSTaskWatchView(watch: sample.watch, tasks: sample.table?.tasks ?? [],
                                      active: watching, begin: beginWatch).disabled(stale)
                } else {
                    RTOSProbeView(probe: sample.probe, previous: sample.previousProbe, timeline: page == .timeline,
                                  window: $probeWindow, sample: probeAction, exportComparison: exportComparison)
                        .disabled(stale)
                }
            } else if page == .diagnosis {
                if let report = sample.diagnosis, sample.current != nil {
                    RTOSHistoryView(history: sample.history, panel: $diagnosisPanel, start: $historyStart, end: $historyEnd)
                        .disabled(stale)
                    if diagnosisPanel == .live {
                        RTOSScanView(rule: $scanRule,threshold: $scanThreshold,result: sample.lastScan,run: scanAction)
                            .disabled(stale)
                        RTOSDiagnosisView(report: report, demo: diagnosisDemo, key: queueKey, finish: finish, history: sample.history)
                            .disabled(stale)
                    }
                } else {
                    ContentUnavailableView("等待调度器启动", systemImage: "clock",
                        description: Text("载入后请推进 25 ms。"))
                }
            } else if page == .sync {
                if let report = sample.syncReport {
                    RTOSSyncView(report: report, demo: syncDemo, key: queueKey, rearm: rearm)
                        .disabled(stale)
                } else {
                    ContentUnavailableView(sample.current == nil ? "等待调度器启动" : "无法识别同步对象",
                        systemImage: "lock.rectangle.stack",
                        description: Text(sample.syncError ?? sample.tableError ?? (sample.current == nil
                            ? "请推进 25 ms。" : "请保留内核调试类型，或打开「同步与优先级继承」实验。")))
                }
            } else if page == .tasks {
                if let table = sample.table {
                    RTOSTaskList(table: table, events: sample.events, state: $filter, search: $query) { id in
                        timelineAddress = nil
                        selection = id
                        page = .timeline
                    }
                } else if let addresses = sample.addresses {
                    ScrollView {
                        RTOSAddressView(report: addresses,reason: sample.tableError,
                                        window: $probeWindow, sample: probeAction,timeline: { sampleTimeline = addresses.sampleCount > 0; page = .timeline })
                            .disabled(stale)
                    }
                } else {
                    let waiting = sample.current == nil || sample.total == 0
                    ContentUnavailableView(waiting ? "等待调度器启动" : "任务目录不可用",
                        systemImage: "list.bullet.rectangle",
                        description: Text(sample.tableError ?? (waiting ? "载入后点击「推进 25 ms」。"
                            : "请保留内核调试信息后完整重编。也可在时间轴按地址采样。")))
                }
            } else if page == .queues {
                if let report = sample.queues, !report.queues.isEmpty {
                    RTOSQueueView(report: report, selection: $queueSelection, demo: demo,
                                  key: queueKey, timeout: timeout, startExamples: startExamples)
                } else {
                    let waiting = sample.current == nil || sample.total == 0
                    ContentUnavailableView(waiting ? "等待调度器启动" : "没有可用的消息队列",
                        systemImage: "tray.2",
                        description: Text(sample.queueError ?? sample.tableError ?? (waiting ? "请推进 25 ms。"
                            : "请确认已创建普通消息队列，保留全局 QueueHandle_t 及 queue.c 的调试信息。")))
                }
            } else if page == .runtime {
                if let runtime = sample.runtime {
                    if let problem = sample.cpuWindowError {
                        Text(problem).font(.caption).foregroundStyle(.orange)
                    }
                    if let issue = sample.wakeStudyError {
                        Text(issue).font(.caption).foregroundStyle(.orange)
                    }
                    if sample.cpuWindow != nil || sample.wakeStudy != nil {
                        Picker("统计来源", selection: $cpuSource) {
                            Text("内核累计 / 区间").tag(0)
                            if sample.cpuWindow != nil { Text("最近事件窗口").tag(1) }
                            if sample.wakeStudy != nil { Text("中断唤醒").tag(2) }
                        }.pickerStyle(.segmented)
                    }
                    if cpuSource == 2, let study = sample.wakeStudy {
                        RTOSWakeView(study: study, start: startExamples, advance: advance, demo: demo)
                    } else if cpuSource == 1, let window = sample.cpuWindow {
                        RTOSCPUWindowView(window: window, advance: advance)
                    } else {
                        RTOSRuntimeView(runtime: runtime, start: $runtimeStart, demo: demo, stale: stale,
                                        advance: advance, toggle: toggle)
                    }
                } else {
                    let waiting = sample.current == nil || sample.total == 0
                    ContentUnavailableView(waiting ? "等待调度器启动" : "运行统计不可用", systemImage: "chart.bar",
                        description: Text(sample.runtimeError ?? sample.tableError ?? (waiting ? "请推进 25 ms。"
                            : "请新建本版示例，或在自有固件中启用内核运行统计及 Studio 记录。")))
                }
            } else if page == .stacks {
                if !sample.pointers.isEmpty {
                    RTOSPointerView(pointers: sample.pointers)
                } else if let report = sample.stacks, !report.rows.isEmpty {
                    RTOSStackView(report: report, demo: demo, threshold: $threshold, selected: $stackSelection)
                } else {
                    let waiting = sample.current == nil || sample.total == 0
                    ContentUnavailableView(waiting ? "等待调度器启动" : "栈信息不可用", systemImage: "square.stack.3d.up",
                        description: Text(sample.stackError ?? sample.tableError ?? (waiting ? "请推进 25 ms。"
                            : "请保留 TCB 的 pxStack 和 pxTopOfStack 调试信息。历史高水位需要栈记录。")))
                }
            } else if sample.events.isEmpty {
                ContentUnavailableView("等待首次调度",
                    systemImage: "list.bullet.rectangle",
                    description: Text("推进 25 ms，等待固件启动调度器。"))
            } else {
                HStack {
                    Text("任务时间轴").font(.headline)
                    Picker("任务", selection: Binding(get: { activeAddress }, set: { value in
                        timelineAddress = value
                        selection = nil
                    })) {
                        Text("全部任务").tag(UInt32?.none)
                        ForEach(tasks, id: \.tcb) { task in
                            Text(task.name + " · " + hex(task.tcb)).tag(Optional(task.tcb))
                        }
                    }.labelsHidden().frame(width: 245)
                    Spacer()
                    Text("显示 \(filteredEvents.count) / \(sample.events.count) 条 · 已覆盖 \(sample.dropped) 条")
                        .font(.callout.monospacedDigit())
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(tasks.enumerated()), id: \.element.tcb) { index, task in
                            if activeAddress == nil || activeAddress == task.tcb {
                                lane(task, tint: color(index))
                            }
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
                ScrollViewReader { proxy in
                    List(filteredEvents.reversed(), selection: $selection) { event in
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
                    .onChange(of: selection, initial: true) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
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
                            .offset(x: CGFloat(sample.tickOffset(of: event)) * scale)
                    }
                }
            }
            Text("× \(sample.events.filter { $0.tcb == task.tcb }.count)")
                .monospacedDigit().frame(width: 44, alignment: .trailing)
        }.frame(height: 34).help(hex(task.tcb))
    }
}
