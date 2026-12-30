import AppKit
import UniformTypeIdentifiers
import LabCore
import SwiftUI

struct SmartLockSequenceWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @StudioState private var gap = 500
    @StudioState private var inserting = false
    @StudioState private var playbackID: UUID?
    private var playing: Bool { playbackID != nil }
    private var pausedClip: Bool {
        guard let selection, playbackEnd == selection.upperBound else { return false }
        return !playing && selection.contains(script.cursor) && script.cursor < selection.upperBound
    }
    @StudioState private var rate = SmartLockInputSequence.Rate.normal
    @StudioState private var timing = false
    @StudioState private var locating = false
    @StudioState private var anchor: Int?
    @StudioState private var selection: ClosedRange<Int>?
    @StudioState private var playbackEnd: Int?
    @StudioState private var round = 1
    @StudioState private var rounds = 1
    @StudioState private var editClip: SmartLockClipEditor.Request?
    @StudioState private var confirmClear = false
    private struct Preview: Identifiable {
        let id = UUID()
        let lesson: SmartLockInputSequence.Lesson?
        let original: SmartLockInputSequence
        let incoming: SmartLockInputSequence
    }
    @StudioState private var showReports = false
    @StudioState private var restoring = false
    @StudioState private var showingReview = false
    @StudioState private var comparePreview = false
    @StudioState private var merge = false
    @StudioState private var firstStep = 1
    @StudioState private var lastStep = 1
    @StudioState private var joinDelay = 0
    @StudioState private var preview: Preview?
    @StudioState private var panelOpen = false
    @StudioState private var fileNotice = ""
    private var script: SmartLockInputSequence { bench.sequence }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Text("\(bench.scriptStatus) · 合成预览独立于 CPU，播放不会启动固件。")
                .font(.callout).foregroundStyle(.secondary)
            if !fileNotice.isEmpty {
                HStack {
                    Text(fileNotice).font(.callout)
                    Button("关闭提示") { fileNotice = "" }
                }
            }
            ViewThatFits(in: .vertical) {
                controls.fixedSize(horizontal: false, vertical: true)
                Menu("添加合成预设") {
                    Picker("新增间隔", selection: $gap) {
                        ForEach(SmartLockInputSequence.delays, id: \.self) { Text("\($0) ms").tag($0) }
                    }
                    Toggle("插在选中步后", isOn: $inserting)
                    Divider()
                    presetOptions
                }.fixedSize()
            }.disabled(playing || script.full)
            playback
            ScrollViewReader { proxy in
                List(script.steps) { step in
                    Button {
                        stopPlayback()
                        bench.sequence.seek(step.id)
                    } label: {
                        HStack {
                            Image(systemName: step.id == script.cursor ? "play.fill" : "circle")
                            Text("#\(step.id + 1) · \(step.ms) ms").monospacedDigit()
                            Text(step.action.label)
                            Spacer()
                            reportBadge(step)
                            if selection?.contains(step.id) == true {
                                Image(systemName: "scissors").accessibilityLabel("已选片段")
                            } else if anchor == step.id {
                                Text("起点").foregroundStyle(Color.accentColor)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .listRowBackground(step.id == script.cursor ? Color.accentColor.opacity(0.16) : Color.clear)
                }
                .frame(minHeight: 80)
                .overlay { if script.steps.isEmpty { Text("添加合成输入，或载入六步示例。").foregroundStyle(.secondary) } }
                .onChange(of: script.cursor) { _, i in proxy.scrollTo(i, anchor: .center) }
                .onAppear { proxy.scrollTo(script.cursor, anchor: .center) }
            }
            if let step = script.current {
                detail(step).disabled(playing || bench.busy)
            }
        }
        .padding(16)
        .disabled(panelOpen)
        .sheet(isPresented: $showReports) {
            SmartLockStepReports(bench: bench)
        }
        .sheet(isPresented: $restoring) {
            if let saved = bench.savedScript {
                restoreSheet(saved)
            }
        }
        .sheet(isPresented: $locating) {
            SmartLockInputLocator(script: script) { step in
                if script.matches(step) {
                    bench.sequence.seek(step.id)
                }
                locating = false
            }
        }
        .sheet(isPresented: $showingReview) {
            if !script.steps.isEmpty {
                SmartLockInputReview(script: script, range: selection ?? (0...(script.steps.count - 1))) { step in
                    if script.matches(step) {
                        bench.sequence.seek(step.id)
                    }
                    showingReview = false
                }
            }
        }
        .sheet(item: $editClip) { request in
            SmartLockClipEditor(bench: bench, request: request)
        }
        .sheet(item: $preview) { item in previewSheet(item) }
        .confirmationDialog("清空全部合成步骤？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { bench.sequence = SmartLockInputSequence() }
        }
        .task(id: playbackID) { [token = playbackID] in
            guard let token, token == playbackID, !Task.isCancelled else { return }
            let original = script.steps
            for _ in round...rounds {
                await bench.previewInputs(through: playbackEnd, rate: rate) { playbackID == token }
                guard !Task.isCancelled, token == playbackID else { return }
                guard let selection, round < rounds, playbackEnd == selection.upperBound,
                      script.steps == original, script.cursor == selection.upperBound else { break }
                round += 1
                bench.sequence.seek(selection.lowerBound)
            }
            stopPlayback()
        }
        .onChange(of: script.steps) { _, _ in
            stopPlayback()
            anchor = nil
            selection = nil
        }
        .onChange(of: script.cursor) { _, _ in
            if !playing { stopPlayback() }
        }
        .onDisappear { stopPlayback() }
    }

    private func stopPlayback() {
        playbackID = nil
        playbackEnd = nil
        round = 1
        rounds = 1
    }

    @ViewBuilder
    private func reportBadge(_ step: SmartLockInputSequence.Step) -> some View {
        if let summary = bench.boots.reports(for: step) {
            let warning = summary.warnings > 0
            Label("#\(summary.newest)", systemImage: warning ? "exclamationmark.triangle" : "doc.text")
                .font(.caption).monospacedDigit()
                .foregroundStyle(warning ? Color.orange : Color.secondary)
                .help("最近匹配 #\(summary.newest) · 共 \(summary.count) 份，含告警 \(summary.warnings) 份")
                .accessibilityLabel("匹配报告 \(summary.count) 份，含告警 \(summary.warnings) 份")
        } else {
            Image(systemName: "doc.badge.ellipsis")
                .foregroundStyle(.secondary)
                .help("当前固件会话没有保留匹配报告")
                .accessibilityLabel("未保留匹配报告")
        }
    }

    private var coverageMenu: some View {
        let steps = script.steps
        let summaries = steps.map { bench.boots.reports(for: $0) }
        let missing = steps.indices.filter { summaries[$0] == nil }
        let warnings = steps.indices.filter { (summaries[$0]?.warnings ?? 0) > 0 }
        let reported = steps.indices.filter { summaries[$0] != nil }
        return Menu("匹配报告 · \(reported.count) / \(steps.count) 步") {
            jumpMenuItem("有报告", indices: reported)
            jumpMenuItem("含告警", indices: warnings)
            jumpMenuItem("无保留报告", indices: missing)
            Divider()
            Text("只统计当前固件会话仍保留的报告")
        }
    }

    private func jumpMenuItem(_ title: String, indices: [Int]) -> some View {
        Button("下一步 · \(title)（\(indices.count)）") {
            if let target = indices.first(where: { $0 > script.cursor }) ?? indices.first {
                bench.sequence.seek(target)
            }
        }.disabled(indices.isEmpty)
    }

    private var header: some View {
        HStack {
            Text("输入时间轴").font(.title2.bold())
            Spacer()
            Text("\(script.steps.count) / \(SmartLockInputSequence.limit)").monospacedDigit()
            HStack(spacing: 5) {
                Button { bench.undoScript() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("撤销编辑").accessibilityLabel("撤销编辑")
                    .disabled(!bench.canUndoScript)
                Button { bench.redoScript() } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("重做编辑").accessibilityLabel("重做编辑")
                    .disabled(!bench.canRedoScript)
            }.disabled(playing)
            Menu("练习") {
                Menu("内置合成练习") {
                    ForEach(SmartLockInputSequence.Lesson.allCases, id: \.self) { lesson in
                        Button(lesson.rawValue) {
                            preparePreview(lesson.sequence, original: script, lesson: lesson)
                        }
                    }
                }
                if !script.steps.isEmpty { coverageMenu }
                Button("单步自检报告…") { showReports = true }
                Button("从 CSV 导入…") { chooseCSV(saving: false) }
                Button("另存 CSV…") { chooseCSV(saving: true) }.disabled(script.steps.isEmpty)
                if let saved = bench.savedScript {
                    Button("对照并还原最近完整快照…") { restoring = true }
                        .disabled(script.steps == saved.steps)
                }
                if script.current != nil {
                    Button(selection == nil ? "查看全程输入变化…" : "查看片段输入变化…") {
                        showingReview = true
                    }
                    clipMenu
                }
                Divider()
                Button("删除末步") { bench.sequence.undo() }.disabled(script.steps.isEmpty)
                Button("清空…") { confirmClear = true }.disabled(script.steps.isEmpty)
            }.fixedSize().disabled(playing)
            if script.steps.isEmpty {
                Button("载入示例") { bench.sequence = .example }
            }
        }
    }

    private func restoreSheet(_ saved: SmartLockInputSequence) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("还原最近完整快照").font(.title2.bold())
            Text("当前 \(script.steps.count) 步 → 快照 \(saved.steps.count) 步。下方按序号列出还原后的改动。")
            SmartLockReportImpact(history: bench.boots, original: script, proposal: saved)
            SmartLockScriptDifferences(original: script, proposal: saved, insertedCount: 0)
            Text("快照来自最近一次全量另存或完整导入。不会读取或写入磁盘文件。")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { restoring = false }.keyboardShortcut(.cancelAction)
                Button("还原到时间轴") {
                    guard !playing, bench.savedScript?.steps == saved.steps else { return }
                    bench.sequence = saved
                    fileNotice = "已还原完整快照，可撤销本次操作。"
                    restoring = false
                }
            }
        }.padding(18).frame(width: 540, height: 420)
    }

    private var playback: some View {
        ViewThatFits(in: .horizontal) {
            playbackRow(compact: false)
            playbackRow(compact: true)
        }
    }

    private func playbackRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 8) {
            Button(playing ? "暂停" : (pausedClip ? "续播片段" : "播放")) {
                if playing {
                    playbackID = nil
                } else {
                    if !pausedClip {
                        stopPlayback()
                        if script.cursor == script.steps.count - 1 { bench.sequence.seek(0) }
                    }
                    playbackID = UUID()
                }
            }.disabled(script.steps.count < 2)
            Button(compact ? "‹" : "上一步") { bench.sequence.seek(script.cursor - 1) }
                .accessibilityLabel("上一步")
                .disabled(playing || script.cursor == 0)
            Button(compact ? "›" : "下一步") { bench.sequence.seek(script.cursor + 1) }
                .accessibilityLabel("下一步")
                .disabled(playing || script.cursor + 1 >= script.steps.count)
            if let step = script.current {
                editMenu(step).disabled(playing)
            }
            Menu("定位") {
                if pausedClip {
                    Button("结束片段续播") { stopPlayback() }
                }
                Button("按时间和模块查找…") { locating = true }
                Button("首步") { bench.sequence.seek(0) }
                Button("末步") { bench.sequence.seek(script.steps.count - 1) }
                Divider()
                Picker("预览速度", selection: $rate) {
                    ForEach(SmartLockInputSequence.Rate.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }.fixedSize().disabled(playing || script.steps.isEmpty)
            Spacer()
            Button { timing = true } label: {
                let now = script.current?.ms ?? 0
                let count = rounds > 1 ? "\(round)/\(rounds) · " : ""
                Text(count + (compact ? rate.rawValue : "\(rate.rawValue) · \(now) ms"))
                    .monospacedDigit()
            }
            .disabled(script.steps.isEmpty)
            .help("查看当前步骤至终点的时长和速度换算")
            .accessibilityLabel("预览时长与速度")
            .popover(isPresented: $timing) { timingDetails }
        }
    }

    @ViewBuilder
    private var timingDetails: some View {
        let end = playbackEnd ?? (script.steps.count - 1)
        if let start = script.current, script.steps.indices.contains(end), start.id <= end {
            let currentSpan = script.steps[end].ms - start.ms
            let clipSpan = selection.flatMap { script.fragment($0)?.steps.last?.ms } ?? 0
            let remaining = currentSpan + max(0, rounds - round) * clipSpan
            VStack(alignment: .leading, spacing: 9) {
                Text(playbackEnd == nil ? "到时间轴末尾" : "到片段末尾").font(.headline)
                Text("#\(start.id + 1) → #\(end + 1) · 相隔 \(currentSpan) ms")
                if rounds > 1 {
                    Text("第 \(round) / \(rounds) 遍 · 含后续共余 \(remaining) ms")
                }
                Divider()
                ForEach(SmartLockInputSequence.Rate.allCases, id: \.self) { speed in
                    HStack {
                        Text(speed.rawValue)
                        if speed == rate { Text("当前").foregroundStyle(Color.accentColor) }
                        Spacer()
                        Text("\(speed.waitMicroseconds(remaining) / 1000) ms")
                    }
                }
                Text("从当前步骤起算，包含完整的下一段等待。仅估算预览用时，不含界面调度开销。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.monospacedDigit().padding(14).frame(width: 290)
        } else {
            Text("没有可预览的步骤。").padding()
        }
    }

    private func startClip(_ range: ClosedRange<Int>, count: Int) {
        guard !playing, range == selection, let clip = script.fragment(range),
              [1, 2, 3, 5].contains(count),
              count == 1 || (clip.steps.last?.ms ?? 0) > 0 else { return }
        stopPlayback()
        bench.sequence.seek(range.lowerBound)
        if range.count > 1 {
            rounds = count
            playbackEnd = range.upperBound
            playbackID = UUID()
        }
    }

    @ViewBuilder
    private var clipMenu: some View {
        Divider()
        Button("以当前 #\(script.cursor + 1) 为片段起点") {
            stopPlayback()
            anchor = script.cursor
            selection = nil
        }
        if let anchor {
            Button("选取 #\(anchor + 1) 至当前 #\(script.cursor + 1)") {
                guard anchor <= script.cursor else { return }
                stopPlayback()
                selection = anchor...script.cursor
            }.disabled(script.cursor < anchor)
        }
        if let selection, let clip = script.fragment(selection) {
            Text("片段 #\(selection.lowerBound + 1)–\(selection.upperBound + 1) · \(clip.steps.last?.ms ?? 0) ms")
            Button("从片段起点播放") { startClip(selection, count: 1) }
            Menu("重复预览片段") {
                ForEach([2, 3, 5], id: \.self) { count in
                    Button("共 \(count) 遍") { startClip(selection, count: count) }
                }
            }.disabled((clip.steps.last?.ms ?? 0) == 0)
            Button("复制片段到当前步后…") {
                editClip = .init(original: script, range: selection, operation: .copy, gap: gap)
            }.disabled(script.steps.count + selection.count > SmartLockInputSequence.limit)
            Button("移动片段到当前步后…") {
                editClip = .init(original: script, range: selection, operation: .move, gap: gap)
            }.disabled(selection.contains(script.cursor) || script.cursor + 1 == selection.lowerBound)
            Button("移动片段到开头…") {
                editClip = .init(original: script, range: selection, operation: .front, gap: gap)
            }.disabled(selection.lowerBound == 0)
            Button("删除选中片段…") {
                editClip = .init(original: script, range: selection, operation: .remove, gap: gap)
            }
            Button("仅另存选中片段…") { chooseCSV(saving: true, clip: clip) }
        }
        if anchor != nil {
            Button("清除片段标记") {
                stopPlayback()
                anchor = nil
                selection = nil
            }
        }
    }

    private func chooseCSV(saving: Bool, clip: SmartLockInputSequence? = nil) {
        guard !playing, !panelOpen, let parent = NSApp.keyWindow else { return }
        let snapshot = clip ?? script
        let panel: NSSavePanel
        if saving {
            panel = NSSavePanel()
            panel.nameFieldStringValue = clip == nil ? "smartlock-input.csv" : "smartlock-clip.csv"
            panel.title = "另存合成练习"
        } else {
            let open = NSOpenPanel()
            open.canChooseDirectories = false
            open.canChooseFiles = true
            open.allowsMultipleSelection = false
            open.resolvesAliases = false
            open.title = "预览合成练习"
            panel = open
        }
        panel.allowedContentTypes = [.commaSeparatedText]
        panelOpen = true
        fileNotice = ""
        Task { @MainActor in
            defer { panelOpen = false }
            guard await panel.beginSheetModal(for: parent) == .OK, let url = panel.url else { return }
            do {
                if saving {
                    try snapshot.csvData().write(to: url, options: .atomic)
                    if clip == nil { bench.rememberSavedScript(snapshot) }
                    fileNotice = "已另存 \(snapshot.steps.count) 步合成练习。"
                } else {
                    let incoming = try SmartLockInputSequence.readCSV(url)
                    preparePreview(incoming, original: snapshot)
                }
            } catch {
                fileNotice = (error as? LabFailure)?.localizedDescription ??
                    (saving ? "无法另存练习。" : "无法读取练习，已保留当前步骤。")
            }
        }
    }

    private func preparePreview(_ incoming: SmartLockInputSequence, original: SmartLockInputSequence,
                                lesson: SmartLockInputSequence.Lesson? = nil) {
        guard !incoming.steps.isEmpty else { return }
        firstStep = 1
        lastStep = incoming.steps.count
        merge = false
        comparePreview = false
        joinDelay = gap
        preview = Preview(lesson: lesson, original: original, incoming: incoming)
    }

    private func previewSheet(_ item: Preview) -> some View {
        let incoming = item.incoming
        let stale = script.steps != item.original.steps || script.cursor != item.original.cursor
        let fragment = incoming.fragment((firstStep - 1)...(lastStep - 1))
        let proposal = merge ? fragment.flatMap { item.original.inserting($0, delay: joinDelay) } : fragment
        let count = lastStep - firstStep + 1
        return VStack(alignment: .leading, spacing: 10) {
            Text(item.lesson?.rawValue ?? "预览合成练习").font(.title2.bold())
            if let lesson = item.lesson {
                Text(lesson.prompt).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Stepper("源起步 #\(firstStep)", value: $firstStep, in: 1...lastStep)
                Stepper("末步 #\(lastStep)", value: $lastStep, in: firstStep...incoming.steps.count)
                Button("全选") { firstStep = 1; lastStep = incoming.steps.count }
            }
            if let step = item.original.current {
                HStack {
                    Toggle("插入当前 #\(step.id + 1) 后", isOn: $merge)
                    Picker("衔接间隔", selection: $joinDelay) {
                        ForEach(SmartLockInputSequence.delays, id: \.self) { Text("\($0) ms").tag($0) }
                    }.disabled(!merge).frame(width: 180)
                }
            }
            if let proposal {
                HStack {
                    Text("载入后共 \(proposal.steps.count) 步 · 总时长 \(proposal.steps.last?.ms ?? 0) ms")
                    Spacer()
                    Toggle("只看改动", isOn: $comparePreview)
                }
                SmartLockReportImpact(history: bench.boots, original: item.original, proposal: proposal)
                if comparePreview {
                    SmartLockScriptDifferences(original: item.original, proposal: proposal,
                                               insertedCount: merge ? count : 0)
                } else {
                    List(proposal.steps) { step in
                        let selected = (proposal.cursor..<(proposal.cursor + count)).contains(step.id)
                        HStack {
                            Text("#\(step.id + 1)").frame(width: 36, alignment: .leading)
                            Text("\(step.ms) ms").frame(width: 86, alignment: .trailing)
                            Text(step.action.label)
                            Spacer()
                            if selected {
                                Text("源 #\(firstStep + step.id - proposal.cursor)").foregroundStyle(Color.accentColor)
                            }
                        }.monospacedDigit()
                    }
                }
            } else {
                ContentUnavailableView("合并后超过 64 步", systemImage: "exclamationmark.triangle",
                    description: Text("最多还能插入 \(SmartLockInputSequence.limit - item.original.steps.count) 步。请缩短片段或取消插入。"))
            }
            Text(stale ? "原时间轴已变化，请取消后重新导入。" :
                 (merge ? "保留原步骤的前置间隔，定位到插入片段的首步。" :
                  "将替换当前 \(item.original.steps.count) 步，选中片段从 0 ms 开始。"))
            HStack {
                Spacer()
                Text(bench.scriptStatus).foregroundStyle(.secondary)
                Button("取消") { preview = nil }.keyboardShortcut(.cancelAction)
                Button(merge ? "确认插入" : "确认替换") {
                    guard script.steps == item.original.steps, script.cursor == item.original.cursor,
                          !playing, let proposal else { return }
                    bench.sequence = proposal
                    if !merge, item.lesson == nil, firstStep == 1, lastStep == incoming.steps.count {
                        bench.rememberSavedScript(incoming)
                    }
                    preview = nil
                }.disabled(stale || playing || proposal == nil)
            }
        }.padding(18).frame(width: 550, height: 480)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("新增间隔", selection: $gap) {
                    ForEach(SmartLockInputSequence.delays, id: \.self) { Text("\($0) ms").tag($0) }
                }.frame(width: 174)
                Button("按放指纹") { add(.finger(.normal)) }
                Button("移开手指") { add(.finger(.absent)) }
            }
            HStack {
                Button("放卡") { add(.card(.card)) }
                Button("移卡") { add(.card(.absent)) }
                Menu("更多预设") {
                    presetOptions
                }.fixedSize()
                Toggle("插在选中步后", isOn: $inserting).toggleStyle(.checkbox)
            }
        }
    }

    @ViewBuilder
    private var presetOptions: some View {
        ForEach(MG200Mode.allCases.filter { $0 != .off }, id: \.self) { item in
            Button("指纹 · " + item.title) { add(.finger(item)) }
        }
        Divider()
        ForEach(RC522Mode.allCases.filter { $0 != .off }, id: \.self) { item in
            Button("读卡 · " + item.title) { add(.card(item)) }
        }
        Divider()
        ForEach(KeypadMode.allCases.filter { $0 != .off }, id: \.self) { item in
            Button("键盘 · " + item.title) { add(.keys(item)) }
        }
        Divider()
        ForEach(NV400Mode.allCases.filter { $0 != .off }, id: \.self) { item in
            Button("语音 · " + item.title) { add(.voice(item)) }
        }
    }

    private func add(_ action: SmartLockInputSequence.Action) {
        if inserting {
            bench.sequence.insertAfterCurrent(action, delay: gap)
        } else {
            bench.sequence.append(action, delay: gap)
        }
    }

    private func editMenu(_ step: SmartLockInputSequence.Step) -> some View {
        Menu("编辑 #\(step.id + 1)") {
            Menu("与前一步间隔 · \(script.currentDelay) ms") {
                ForEach(SmartLockInputSequence.delays, id: \.self) { value in
                    Button("\(value) ms") { bench.sequence.setInterval(value) }
                        .disabled(value == script.currentDelay)
                }
            }.disabled(step.id == 0)
            Button("上移预设，保留时刻") { bench.sequence.moveCurrent(by: -1) }
                .disabled(step.id == 0)
            Button("下移预设，保留时刻") { bench.sequence.moveCurrent(by: 1) }
                .disabled(step.id + 1 == script.steps.count)
            Button("在其后复制一步（+\(gap) ms）") {
                bench.sequence.insertAfterCurrent(step.action, delay: gap)
            }.disabled(script.full)
            Divider()
            Button("删除此步及其前置间隔", role: .destructive) { bench.sequence.removeCurrent() }
        }.fixedSize()
    }

    private func detail(_ step: SmartLockInputSequence.Step) -> some View {
        let state = script.state
        return VStack(alignment: .leading, spacing: 6) {
            Text("截至 #\(step.id + 1) 的最近预设").font(.headline)
            Text("指纹 " + (state.finger?.title ?? "—") + "   ·   读卡 " + (state.card?.title ?? "—"))
            Text("键盘 " + (state.keys?.title ?? "—") + "   ·   语音 " + (state.voice?.title ?? "—"))
            HStack {
                if bench.probe != step.action.probe {
                    Button("载入对应自检") { bench.open(step.action.probe) }
                } else if let install = model.install {
                    Button("用第 \(step.id + 1) 步冷启动") {
                        bench.runStep(install, step: step)
                    }
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
                Text(bench.message).lineLimit(1).help(bench.message)
            }
            Text("仅将当前一项交给对应自检。载入不同固件会重置启动对照。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.callout)
    }
}
