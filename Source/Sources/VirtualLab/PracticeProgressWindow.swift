import LabCore
import SwiftUI

/// One entry per validated synthetic category, most recent first.
struct PracticeProgress: Equatable {
    typealias ReportLink = SmartLockBootHistory.ReportLink
    struct Pass: Equatable {
        let report: ReportLink?
        let preset: String
        let rows: [Observation]
        let readings: [Reading]

        /// A teaching checkpoint consumes just the first sample at its instant.
        func firstSample(at milliseconds: Int) -> Int? {
            rows.firstIndex { $0.milliseconds == milliseconds }
        }

        func reading(_ index: Int?) -> Reading? {
            guard let index, readings.indices.contains(index) else { return nil }
            return readings[index]
        }
    }
    enum Reading: Equatable {
        case finger(received: UInt32, idle: UInt32)
        case reader(polls: UInt32)
        case keyboard(presetSeen: Bool, release: UInt32)
        case voice(high: Bool, inverted: Bool, tasks: UInt32)

        init(_ sample: SmartLockSample, for outcome: PracticeOutcome) {
            switch outcome {
            case .finger: self = .finger(received: sample.ram4, idle: sample.ram18)
            case .reader: self = .reader(polls: sample.ram18)
            case .keyboard: self = .keyboard(presetSeen: sample.ram4 != 0, release: sample.ram18)
            case .voice, .inverted, .stuck, .silent:
                self = .voice(high: sample.pc4, inverted: outcome == .inverted, tasks: sample.ram18)
            }
        }

        var summary: String {
            switch self {
            case .finger(let received, let idle):
                "USART6 接收 \(received) B · IDLE \(idle) 次"
            case .reader(let polls):
                "固件轮询计数 \(polls)"
            case .keyboard(let seen, let release):
                "预设掩码\(seen ? "非零" : "为零") · 释放标记 \(release)"
            case .voice(let high, let inverted, let tasks):
                "PC4 \(high ? 1 : 0) · 按预设极性为\(high != inverted ? "忙" : "闲") · 合成任务标记 \(tasks)"
            }
        }
    }

    private(set) var readings: [PracticeOutcome: [Reading]] = [:]
    private(set) var previous: [PracticeOutcome: Pass] = [:]
    private(set) var presets: [PracticeOutcome: String] = [:]

    func latest(_ outcome: PracticeOutcome) -> Pass? {
        guard let rows = observations[outcome], !rows.isEmpty else { return nil }
        return Pass(report: reports[outcome], preset: presets[outcome] ?? outcome.title,
                    rows: rows, readings: readings[outcome] ?? [])
    }

    private(set) var reports: [PracticeOutcome: ReportLink] = [:]
    private(set) var completed: [PracticeOutcome] = []

    struct Observation: Equatable {
        let milliseconds: Int
        let pc, exception, result: UInt32

        init(_ sample: SmartLockSample) {
            milliseconds = sample.milliseconds
            pc = sample.pc
            exception = sample.exception
            result = sample.ram0
        }
    }
    private(set) var observations: [PracticeOutcome: [Observation]] = [:]

    enum Module: String, CaseIterable {
        case finger = "MG200 指纹"
        case reader = "MFRC522 读卡"
        case keyboard = "触摸键盘"
        case voice = "NV400F 语音"

        var window: String {
            switch self {
            case .finger: "smartlock-mg200"
            case .reader: "smartlock-rc522"
            case .keyboard: "smartlock-keypad"
            case .voice: "smartlock-voice"
            }
        }

        var categories: [PracticeOutcome] {
            switch self {
            case .finger: [.finger]
            case .reader: [.reader]
            case .keyboard: [.keyboard]
            case .voice: [.voice, .inverted, .stuck, .silent]
            }
        }
    }

    mutating func record(_ outcome: PracticeOutcome, samples: [SmartLockSample] = [], report: ReportLink? = nil,
                         preset: String? = nil) {
        if let prior = latest(outcome), !samples.isEmpty { previous[outcome] = prior }
        presets[outcome] = preset
        reports[outcome] = report
        readings[outcome] = samples.map { Reading($0, for: outcome) }
        observations[outcome] = samples.map(Observation.init)
        completed.removeAll { $0 == outcome }
        completed.insert(outcome, at: 0)
    }

    func count(_ module: Module) -> Int {
        module.categories.filter { completed.contains($0) }.count
    }

    var moduleCount: Int { Module.allCases.filter { count($0) > 0 }.count }
}

struct PracticeProgressWindow: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.openWindow) private var openWindow
    private enum Status: String, CaseIterable {
        case all = "全部"
        case pending = "待练习"
        case completed = "已通过"
        case comparable = "可对照"
    }

    @StudioState private var moduleFilter: PracticeProgress.Module?
    @StudioState private var status = Status.all
    @StudioState private var voiceSnapshot: PracticeVoiceComparison.Snapshot?
    @StudioState private var topic: PracticeObservationGuide.Topic?
    @StudioState private var comparison: PracticePassComparison.Pair?
    @StudioState private var summary: PracticeStudySummary?
    @StudioState private var selected: PracticeProgress.ReportLink?
    private var progress: PracticeProgress { bench.progress }

    private func visibleItems(in module: PracticeProgress.Module) -> [PracticeOutcome] {
        module.categories.filter { item in
            switch status {
            case .all: true
            case .pending: !progress.completed.contains(item)
            case .completed: progress.completed.contains(item)
            case .comparable: progress.previous[item] != nil && progress.latest(item) != nil
            }
        }
    }

    private var visibleModules: [PracticeProgress.Module] {
        PracticeProgress.Module.allCases.filter {
            (moduleFilter == nil || moduleFilter == $0) && !visibleItems(in: $0).isEmpty
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("模块", selection: $moduleFilter) {
                    Text("全部").tag(nil as PracticeProgress.Module?)
                    ForEach(PracticeProgress.Module.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.frame(width: 190)
                Spacer()
                Button("清除筛选") { moduleFilter = nil; status = .all }
                    .disabled(moduleFilter == nil && status == .all)
            }
            Picker("状态", selection: $status) {
                ForEach(Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Text("筛选仅影响列表，进度按本次应用运行中的全部练习计算。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func category(_ item: PracticeOutcome) -> some View {
        let done = progress.completed.contains(item)
        if done, let rows = progress.observations[item], !rows.isEmpty {
            DisclosureGroup {
                Text("最近通过 · 虚拟 CPU 采样 · \(rows.count) 次")
                    .font(.caption).foregroundStyle(.secondary)
                Button("为此类别准备 EEPROM 副本…") {
                    bench.requestCopyPage(for: item)
                    openWindow(id: "smartlock-storage")
                }.disabled(bench.busy)
                if let before = progress.previous[item], let after = progress.latest(item) {
                    Button("对照最近两次通过…") {
                        comparison = .init(outcome: item, before: before, after: after)
                    }
                }
                if let link = progress.reports[item] {
                    if link.available(in: bench.boots) {
                        Button("查看通过时的报告 #\(link.number)…") { selected = link }
                    } else {
                        Text(link.session == bench.boots.session ?
                             "该报告已移出历史，保留通过时的采样摘要。" :
                             "来自之前的固件会话，仅保留通过时的采样摘要。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.milliseconds) ms · PC " + String(format: "0x%08X", row.pc))
                        Text("异常号 \(row.exception) · RAM[0] " + String(format: "0x%08X", row.result))
                    }
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityElement(children: .combine)
                }
            } label: {
                Label(item.title + " · 已通过", systemImage: "checkmark.circle.fill")
            }
        } else if done {
            Label(item.title + " · 已通过，未保留采样", systemImage: "checkmark.circle.fill")
        } else {
            HStack {
                Label(item.title + " · 待练习", systemImage: "circle")
                    .foregroundStyle(.secondary)
                Spacer()
                if let module = PracticeProgress.Module.allCases.first(where: { $0.categories.contains(item) }) {
                    Button("前往") { openWindow(id: module.window) }
                        .accessibilityLabel("前往" + item.title)
                        .help("仅打开模块窗口，请手动选择对应练习。")
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("本次分步练习").font(.title2.bold())
                    Spacer()
                    Button("复习摘要…") { summary = PracticeStudySummary(progress) }
                }
                ProgressView(value: Double(progress.completed.count), total: Double(PracticeOutcome.allCases.count)) {
                    Text("已练习 \(progress.moduleCount) / 4 个模块 · 已通过 \(progress.completed.count) / 7 项")
                        .monospacedDigit()
                }
                Text("打开模块，载入对应自检，再开始分步操作。普通冷启动和副本回读不计入进度。")
                    .foregroundStyle(.secondary)
                if let next = progress.suggestion { recommendation(next) }
                filters
                if visibleModules.isEmpty {
                    Text("当前条件下没有练习项目。").foregroundStyle(.secondary)
                }
                ForEach(visibleModules, id: \.self) { module in
                    Divider()
                    HStack {
                        Text(module.rawValue).font(.headline)
                        Text("\(progress.count(module)) / \(module.categories.count)").monospacedDigit()
                        Spacer()
                        Button("打开练习") { openWindow(id: module.window) }
                            .accessibilityLabel("打开" + module.rawValue + "练习")
                    }
                    if module == .voice {
                        Button("四种语音反馈对照…") { voiceSnapshot = .init(progress) }
                    }
                    ForEach(visibleItems(in: module), id: \.self) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            category(item)
                            Button("观察指引…") { topic = .init(outcome: item) }
                                .buttonStyle(.link)
                                .accessibilityLabel(item.title + "观察指引")
                        }
                    }
                }
                Divider()
                Text("展开已通过项查看采样。RAM[0] 是教学固件的首个结果字，含义随模块而变。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("最近通过 · " + (bench.lastExercise?.title ?? "暂无"))
                if bench.verifiedCopy != nil {
                    GroupBox {
                        PracticeCopyProgressLink(bench: bench)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button("查看 EEPROM 副本") {
                    bench.requestCopyPage()
                    openWindow(id: "smartlock-storage")
                }.disabled(bench.busy)
                Text("进度只在本次运行中保留。存储窗口可选本次已通过的单项类别制作副本。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .sheet(item: $summary) { snapshot in
            PracticeSummaryPreview(summary: snapshot)
        }
        .sheet(item: $voiceSnapshot) { snapshot in
            PracticeVoiceComparison(snapshot: snapshot, bench: bench)
        }
        .sheet(item: $topic) { selection in
            PracticeObservationGuide(topic: selection, bench: bench)
        }
        .sheet(item: $comparison) { pair in
            PracticePassComparison(pair: pair, bench: bench)
        }
        .sheet(item: $selected) { link in
            if link.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: link.number)
            } else {
                Button("报告已移出，返回进度") { selected = nil }.padding()
            }
        }
    }
}

/// Global suggestions use validated passes only. Filtering never changes the order.
extension PracticeProgress {
    struct Suggestion {
        enum Goal: String {
            case first = "下一项"
            case repeatPass = "再练一次，建立对照"
            case review = "复习最久未练的一项"
        }

        let module: Module
        let outcome: PracticeOutcome
        let goal: Goal

        var action: String {
            switch outcome {
            case .finger: "开始三次手动按放"
            case .reader: "开始放卡与移卡练习"
            case .keyboard: "开始分步按键"
            default: "分步观察 BUSY"
            }
        }

        var probe: SmartLockBench.Probe {
            switch module {
            case .finger: .mg200
            case .reader: .rc522
            case .keyboard: .keypad
            case .voice: .voice
            }
        }
    }

    var suggestion: Suggestion? {
        for module in Module.allCases {
            if let next = module.categories.first(where: { !completed.contains($0) }) {
                return Suggestion(module: module, outcome: next, goal: .first)
            }
        }
        let oldest = completed.reversed()
        let missingPair = oldest.first { previous[$0] == nil || latest($0) == nil }
        guard let next = missingPair ?? oldest.first,
              let module = Module.allCases.first(where: { $0.categories.contains(next) }) else { return nil }
        return Suggestion(module: module, outcome: next, goal: missingPair == nil ? .review : .repeatPass)
    }
}

private extension PracticeProgressWindow {
    func recommendation(_ next: PracticeProgress.Suggestion) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(next.outcome.title).font(.headline)
                if bench.busy {
                    Text("请先结束当前运行。")
                } else if bench.probe != next.probe || bench.image == nil {
                    Text("打开\(next.module.rawValue)窗口，载入对应自检。")
                } else if let mode = next.outcome.practiceMode, bench.voice != mode {
                    Text("在“下次冷启动”选择“\(mode.title)”。")
                } else {
                    Text("确认已选 Renode，点击“\(next.action)”。")
                }
                HStack {
                    Button("打开练习") { openWindow(id: next.module.window) }
                    Button("观察指引…") { topic = .init(outcome: next.outcome) }
                    if let a = progress.previous[next.outcome], let b = progress.latest(next.outcome) {
                        Button("回顾对照…") {
                            comparison = .init(outcome: next.outcome, before: a, after: b)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(next.goal.rawValue, systemImage: "arrow.right.circle")
        }
    }
}
