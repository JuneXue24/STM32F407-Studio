import AppKit
import UniformTypeIdentifiers
import LabCore
import SwiftUI

struct SmartLockSequenceWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @StudioState private var gap = 500
    @StudioState private var inserting = false
    @StudioState private var playing = false
    @StudioState private var rate = SmartLockInputSequence.Rate.normal
    @StudioState private var locating = false
    @StudioState private var anchor: Int?
    @StudioState private var selection: ClosedRange<Int>?
    @StudioState private var playbackEnd: Int?
    @StudioState private var confirmClear = false
    private struct Preview: Identifiable {
        let id = UUID()
        let lesson: SmartLockInputSequence.Lesson?
        let original: SmartLockInputSequence
        let incoming: SmartLockInputSequence
    }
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
                        playing = false
                        bench.sequence.seek(step.id)
                    } label: {
                        HStack {
                            Image(systemName: step.id == script.cursor ? "play.fill" : "circle")
                            Text("#\(step.id + 1) · \(step.ms) ms").monospacedDigit()
                            Text(step.action.label)
                            Spacer()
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
        .sheet(isPresented: $restoring) {
            if let saved = bench.savedScript {
                restoreSheet(saved)
            }
        }
        .sheet(isPresented: $locating) {
            SmartLockInputLocator(script: script) { step in
                if script.steps.indices.contains(step.id), script.steps[step.id] == step {
                    bench.sequence.seek(step.id)
                }
                locating = false
            }
        }
        .sheet(isPresented: $showingReview) {
            if !script.steps.isEmpty {
                SmartLockInputReview(script: script, range: selection ?? (0...(script.steps.count - 1))) { step in
                    if script.steps.indices.contains(step.id), script.steps[step.id] == step {
                        bench.sequence.seek(step.id)
                    }
                    showingReview = false
                }
            }
        }
        .sheet(item: $preview) { item in previewSheet(item) }
        .confirmationDialog("清空全部合成步骤？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { bench.sequence = SmartLockInputSequence() }
        }
        .task(id: playing) {
            guard playing else { return }
            await bench.previewInputs(through: playbackEnd, rate: rate)
            if !Task.isCancelled { playing = false }
        }
        .onChange(of: script.steps) { _, _ in
            playing = false
            anchor = nil
            selection = nil
            playbackEnd = nil
        }
        .onDisappear { playing = false }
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
            Button(playing ? "暂停" : "播放") {
                if !playing {
                    playbackEnd = nil
                    if script.cursor == script.steps.count - 1 { bench.sequence.seek(0) }
                }
                playing.toggle()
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
                Button("按时间和模块查找…") { locating = true }
                Button("首步") { bench.sequence.seek(0) }
                Button("末步") { bench.sequence.seek(script.steps.count - 1) }
                Divider()
                Picker("预览速度", selection: $rate) {
                    ForEach(SmartLockInputSequence.Rate.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }.fixedSize().disabled(playing || script.steps.isEmpty)
            Spacer()
            if compact {
                Text(rate.rawValue).monospacedDigit().help("当前 \(script.current?.ms ?? 0) ms")
            } else {
                Text("\(rate.rawValue) · \(script.current?.ms ?? 0) ms").monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var clipMenu: some View {
        Divider()
        Button("以当前 #\(script.cursor + 1) 为片段起点") {
            anchor = script.cursor
            selection = nil
        }
        if let anchor {
            Button("选取 #\(anchor + 1) 至当前 #\(script.cursor + 1)") {
                guard anchor <= script.cursor else { return }
                selection = anchor...script.cursor
            }.disabled(script.cursor < anchor)
        }
        if let selection, let clip = script.fragment(selection) {
            Text("片段 #\(selection.lowerBound + 1)–\(selection.upperBound + 1) · \(clip.steps.last?.ms ?? 0) ms")
            Button("从片段起点播放") {
                bench.sequence.seek(selection.lowerBound)
                playbackEnd = selection.upperBound
                playing = selection.count > 1
            }
            Button("仅另存选中片段…") { chooseCSV(saving: true, clip: clip) }
        }
        if anchor != nil {
            Button("清除片段标记") {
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
                        if bench.prepareInputStep() { bench.run(install) }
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

private struct SmartLockInputReview: View {
    @Environment(\.dismiss) private var dismiss
    let script: SmartLockInputSequence
    let range: ClosedRange<Int>
    let jump: (SmartLockInputSequence.Step) -> Void
    @StudioState private var changesOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("输入变化 · #\(range.lowerBound + 1)–\(range.upperBound + 1)").font(.title2.bold())
                Spacer()
                Toggle("隐藏重复预设", isOn: $changesOnly)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("首个预设计作一次变化。沿用项来自起点之前，单独另存片段时不会带入。点记录可回到原步骤。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(script.review(range)) { module in
                        moduleSection(module)
                        Divider()
                    }
                }
            }
        }.padding(18).frame(width: 600, height: 490)
    }

    private func moduleSection(_ module: SmartLockInputSequence.ModuleReview) -> some View {
        let changes = module.changes
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(module.id).font(.headline)
                Spacer()
                Text("输入 \(module.events.count) 次 · 变化 \(changes.count) 次").monospacedDigit()
            }
            if let previous = module.previous { link(previous, note: "起点前") }
            if module.events.isEmpty {
                Text(module.previous == nil ? "未设置" : "全段沿用，片段文件不含此项")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(changesOnly ? changes : module.events) { step in
                    link(step, note: changes.contains(step) ? "变化" : "重复")
                }
                if let final = module.final { link(final, note: "末态") }
            }
        }
    }

    private func link(_ step: SmartLockInputSequence.Step, note: String) -> some View {
        Button { jump(step) } label: {
            HStack {
                Text(note).frame(width: 58, alignment: .leading)
                Text("#\(step.id + 1) · \(step.ms) ms").frame(width: 141, alignment: .leading)
                Text(step.action.label)
            }
        }.buttonStyle(.link)
    }
}

private struct SmartLockInputLocator: View {
    @Environment(\.dismiss) private var dismiss
    let script: SmartLockInputSequence
    let jump: (SmartLockInputSequence.Step) -> Void
    @StudioState private var module = ""
    @StudioState private var query = ""

    var body: some View {
        let modules = script.steps.isEmpty ? [] : script.review(0...(script.steps.count - 1))
        let source = modules.first { $0.id == module }?.events ?? script.steps
        let threshold = query.isEmpty ? 0 : Int(query)
        let valid = threshold.map { $0 >= 0 && (query.isEmpty || String($0) == query) } ?? false
        let hits = source.filter { $0.ms >= (threshold ?? 0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("定位输入").font(.title2.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("模块", selection: $module) {
                Text("全部").tag("")
                ForEach(modules) { Text($0.id).tag($0.id) }
            }.pickerStyle(.segmented)
            HStack {
                TextField("起始毫秒", text: $query).frame(width: 104)
                Text("ms 及之后")
                Spacer()
                Button("定位首条") { if let first = hits.first { jump(first) } }
                    .disabled(!valid || hits.isEmpty).keyboardShortcut(.defaultAction)
            }
            if !valid || hits.isEmpty {
                ContentUnavailableView(valid ? "该时刻之后无匹配输入" : "请输入非负整数毫秒",
                                       systemImage: "magnifyingglass")
            } else {
                List(hits) { step in
                    Button { jump(step) } label: {
                        HStack {
                            Text("#\(step.id + 1) · \(step.ms) ms").monospacedDigit()
                            Text(step.action.label)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(18).frame(width: 500, height: 400)
    }
}

private struct SmartLockScriptDifferences: View {
    let original: SmartLockInputSequence
    let proposal: SmartLockInputSequence
    let insertedCount: Int

    private struct Change: Identifiable {
        let id: Int
        let before: SmartLockInputSequence.Step?
        let after: SmartLockInputSequence.Step?

        var kind: String {
            guard let before else { return "新增" }
            guard let after else { return "移除" }
            if before.action == after.action { return "时刻变化" }
            if before.ms == after.ms { return "预设变化" }
            return "时刻和预设变化"
        }
    }

    private var changes: [Change] {
        let start = proposal.cursor
        let finish = start + insertedCount
        return (0..<max(original.steps.count, proposal.steps.count)).compactMap { i in
            // Merge aligns the retained tail even if it now has different row numbers.
            let old = i < start ? i : (i < finish ? -1 : i - insertedCount)
            let before = original.steps.indices.contains(old) ? original.steps[old] : nil
            let after = proposal.steps.indices.contains(i) ? proposal.steps[i] : nil
            if let before, let after, before.action == after.action, before.ms == after.ms { return nil }
            return Change(id: i, before: before, after: after)
        }
    }

    var body: some View {
        let rows = changes
        if rows.isEmpty {
            ContentUnavailableView("预设与时刻相同", systemImage: "equal")
        } else {
            List(rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.kind).bold()
                    if let step = row.before {
                        Text("原 #\(step.id + 1) · \(step.ms) ms · \(step.action.label)").foregroundStyle(.secondary)
                    }
                    if let step = row.after {
                        Text("新 #\(step.id + 1) · \(step.ms) ms · \(step.action.label)")
                    }
                }.monospacedDigit()
            }
        }
    }
}
