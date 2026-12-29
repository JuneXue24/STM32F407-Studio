import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SmartLockTraceView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var input: SmartLockRTOSImport
    @StudioState private var importing = false
    @StudioState private var filePath = ""
    @StudioState private var showingSources = false
    @StudioState private var showPath = false
    @StudioState private var folderPreview: SmartLockRTOSImport.FolderPreview?

    static func importPanel(multiple: Bool = true) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "导入 FreeRTOS 教学跟踪"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = multiple
        panel.message = multiple ? "每类限一份，可同时选择任务切入、同步和栈。导入成功后替换对应类别。" : "请选择一份任务切入、同步或栈 CSV。"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        return panel
    }

    /// Keep the parent trace sheet responsive to AppKit while the file picker is open.
    static func choose(_ panel: NSOpenPanel, for window: NSWindow) async -> (NSApplication.ModalResponse, [URL]) {
        let response = await panel.beginSheetModal(for: window)
        return (response, response == .OK ? panel.urls : [])
    }

    private func chooseFolder() {
        guard let parent = NSApp.keyWindow, !importing else { return }
        let panel = NSOpenPanel()
        panel.title = "预览教学实验目录"
        panel.message = "只读取目录下的 schedule.csv、sync.csv、stack.csv，不遍历其他文件。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = "预览"
        NSApp.activate()
        importing = true
        Task { @MainActor in
            defer { importing = false }
            let (_, urls) = await Self.choose(panel, for: parent)
            if let folder = urls.first { folderPreview = input.preview(folder: folder) }
        }
    }

    private func chooseFiles(multiple: Bool) {
        guard let parent = NSApp.keyWindow, !importing else { return }
        NSApp.activate()
        importing = true
        Task { @MainActor in
            defer { importing = false }
            let (_, urls) = await Self.choose(Self.importPanel(multiple: multiple), for: parent)
            if !urls.isEmpty { input.load(urls) }
        }
    }

    private var historyMenu: some View {
        let undo = !input.undoKinds.isEmpty
        let names = (undo ? input.undoKinds : input.redoKinds).map(\.rawValue).joined(separator: "、")
        return Menu("历史") {
            Text("涉及类别 · " + names)
            Button(undo ? "撤销上次载入或移除" : "重做上次载入或移除") {
                if undo { input.undoLoad() } else { input.redoLoad() }
            }
            Divider()
            Button("丢弃历史，保留当前记录") { input.forgetHistory() }
        }.fixedSize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FreeRTOS 教学跟踪").font(.title2.bold())
                Spacer()
                Menu("载入示例") {
                    ForEach(SmartLockRTOSImport.Example.allCases, id: \.self) { example in
                        Button(example.rawValue) { input.loadExample(example) }
                            .disabled(input.kinds.contains(example.kind))
                    }
                    Divider()
                    Text("切换同类示例前请先移除当前记录")
                }.fixedSize().disabled(importing)
                Button("导入 CSV…") { chooseFiles(multiple: false) }
                Button("批量导入…") { chooseFiles(multiple: true) }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top) {
                Button("预览目录…") { chooseFolder() }.disabled(importing)
                if !input.undoKinds.isEmpty || !input.redoKinds.isEmpty {
                    historyMenu.disabled(importing)
                }
                if !input.kinds.isEmpty {
                    Button(input.mixedBatches ? "多批次来源…" : "来源…") { showingSources = true }
                        .disabled(importing)
                }
                DisclosureGroup("从本地路径导入单份 CSV", isExpanded: $showPath) {
                    HStack {
                        TextField("CSV 文件绝对路径", text: $filePath)
                        Button("读取文件") {
                            input.load(URL(fileURLWithPath: filePath))
                            if input.notice.isEmpty { filePath = ""; showPath = false }
                        }.disabled(!filePath.hasPrefix("/") || filePath.hasPrefix("//") ||
                                   filePath.contains("\u{0}") || filePath.utf8.count > 4096 || importing)
                    }
                }
            }
            Text("仅导入独立合成实验记录，每份最多 256 KiB。文件与当前冷启动无关联，来源未经验证。")
                .font(.callout).foregroundStyle(.secondary)
            if !input.notice.isEmpty {
                HStack {
                    Text(input.notice).foregroundStyle(.orange).textSelection(.enabled)
                    Button("关闭提示") { input.dismissNotice() }
                }
            }
            if let filename = input.filename {
                HStack {
                    Picker("已载入", selection: Binding(get: { input.selection }, set: { input.select($0) })) {
                        ForEach(input.kinds, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
                    }.pickerStyle(.segmented).fixedSize()
                    Text(filename).lineLimit(1).truncationMode(.middle).help(filename)
                    Spacer()
                    Button("移除当前") { input.removeCurrent() }.help("不修改源文件")
                }
            }
            Group {
                switch input.trace {
                case .schedule(let groups):
                    SmartLockScheduleView(groups: groups, cursor: $input.scheduleCursor)
                case .sync(let points):
                    SmartLockSyncView(points: points, showExpectations: $input.syncCursor.showExpectations,
                                      task: $input.syncCursor.task,
                                      reason: $input.syncCursor.reason, issuesOnly: $input.syncCursor.issuesOnly,
                                      span: $input.syncCursor.span, current: $input.syncCursor.current)
                case .stack(let points):
                    SmartLockStackView(points: points, reference: $input.stackCursor.reference,
                                       focus: $input.stackCursor.focus, bytes: $input.stackCursor.bytes,
                                       compareDepth: $input.stackCursor.compareDepth)
                case nil:
                    ContentUnavailableView("暂无跟踪", systemImage: "list.number",
                        description: Text("选择独立实验导出的 schedule.csv、sync.csv 或 stack.csv。"))
                }
            }.id(input.revision)
        }.padding(18).frame(width: 640, height: 540)
        .sheet(isPresented: $showingSources) {
            SmartLockTraceSources(input: $input)
        }
        .sheet(item: $folderPreview) { preview in
            SmartLockFolderSheet(preview: preview, existing: input.entries) { selected in
                input.apply(preview, including: selected)
                folderPreview = nil
            }
        }
    }
}

private struct SmartLockScheduleView: View {
    let groups: [SmartLockRTOSImport.Scenario]
    @Binding var cursor: SmartLockScheduleCursor

    var body: some View {
        let rows = groups[cursor.selected].rows
        HStack {
            if groups.count > 1 {
                Toggle("对照各场景首次切入与节拍差异", isOn: $cursor.compare)
            }
            Spacer()
            markers(rows)
        }
        if cursor.compare {
            overview
        } else {
            browser(rows)
        }
    }

    @ViewBuilder
    private func markers(_ rows: [SmartLockRTOSImport.Switch]) -> some View {
        let visible = cursor.filter.indices(in: rows)
        let source = visible.contains(cursor.index) ? cursor.index : visible.first
        let current = cursor.compare ? nil : source.flatMap { cursor.mark(groups, row: $0) }
        if let a = cursor.a, let b = cursor.b {
            let delta = b.tick - a.tick
            Text("\(a.group == b.group ? "" : "跨场景 ")B−A \(delta) tick")
                .monospacedDigit().help("按每节拍 200 µs 折算为 \(delta * 200) µs。仅比较记录节拍。")
        }
        Menu("标记 A/B") {
            Button("将当前记录设为 A") { cursor.a = current }.disabled(current == nil)
            Button("将当前记录设为 B") { cursor.b = current }.disabled(current == nil)
            Divider()
            if let a = cursor.a {
                Button("回到 A · \(a.label)") { cursor.jump(groups, to: a) }
            }
            if let b = cursor.b {
                Button("回到 B · \(b.label)") { cursor.jump(groups, to: b) }
            }
            if let a = cursor.a, let b = cursor.b {
                let delta = b.tick - a.tick
                Text("B−A = \(delta) tick · \(delta * 200) µs")
                Text(a.group == b.group ? "同节拍内无法推算耗时" : "不同场景仅比较相对节拍")
                Button("交换 A 和 B") {
                    cursor.a = b
                    cursor.b = a
                }
            }
            Button("清除标记") {
                cursor.a = nil
                cursor.b = nil
            }.disabled(cursor.a == nil && cursor.b == nil)
        }.fixedSize()
    }

    private var overview: some View {
        let indices = cursor.comparisonIndices(groups)
        return ScrollView {
            if groups.count > 2 {
                HStack {
                    Text("参与对照").bold()
                    ForEach(groups.indices, id: \.self) { i in
                        let mode = groups[i].mode
                        Toggle(mode, isOn: Binding(
                            get: { !cursor.excludedModes.contains(mode) },
                            set: { cursor.include(mode, enabled: $0, in: groups) }
                        ))
                        .disabled(indices.count <= 2 && indices.contains(i))
                    }
                    Spacer()
                    Button("全选") { cursor.includeAll() }.disabled(indices.count == groups.count)
                }
                .padding(.vertical, 6)
                Text("至少保留两个场景。更换组合从首处开始。对照使用完整记录。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text("场景")
                    Text("总次数")
                    Text("Start")
                    Text("First")
                    Text("Second")
                    Text("IDLE")
                }.bold()
                ForEach(indices, id: \.self) { i in
                    let group = groups[i]
                    GridRow {
                        Button(group.mode) { cursor.show(groups, group: i, row: 0) }
                        Text(String(group.rows.count))
                        ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in
                            if let row = group.rows.firstIndex(where: { $0.task == task }) {
                                Button(String(group.rows[row].tick)) { cursor.show(groups, group: i, row: row) }
                                    .buttonStyle(.link)
                                    .help("查看 \(group.mode) 的 \(task) 首次切入 · #\(row + 1)")
                                    .accessibilityLabel("\(group.mode) 的 \(task) 首次切入，第 \(row + 1) 条，节拍 \(group.rows[row].tick)")
                            } else {
                                Text("未切入").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.padding(8).monospacedDigit()
            Text("每节拍 200 µs。点节拍查看该任务首次切入的原始记录。未切入仅限当前文件。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            SmartLockTickReview(groups: indices.map { groups[$0] }, position: $cursor.differenceIndex,
                                query: $cursor.differenceQuery) { group, row in
                guard indices.indices.contains(group) else { return }
                cursor.show(groups, group: indices[group], row: row)
            }
        }
    }

    @ViewBuilder
    private func browser(_ rows: [SmartLockRTOSImport.Switch]) -> some View {
        let visible = cursor.filter.indices(in: rows)
        let position = visible.firstIndex(of: cursor.index) ?? 0
        Picker("场景", selection: Binding(get: { cursor.selected }, set: { cursor.selectScenario(groups, at: $0) })) {
            ForEach(groups.indices, id: \.self) { i in
                Text(groups[i].mode).tag(i)
            }
        }.pickerStyle(.segmented)
        HStack {
            Picker("任务", selection: $cursor.filter.task) {
                Text("全部").tag("")
                ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in Text(task).tag(task) }
            }.frame(width: 148)
            Text("节拍")
            TextField("0", text: $cursor.filter.start).frame(width: 55).accessibilityLabel("起始节拍")
            Text("至")
            TextField("740", text: $cursor.filter.end).frame(width: 55).accessibilityLabel("结束节拍")
            Button("清除筛选") { cursor.filter = SmartLockSwitchFilter() }
                .disabled(cursor.filter == SmartLockSwitchFilter())
            Spacer()
            Text("\(visible.count) / \(rows.count) 条").monospacedDigit()
        }
        if cursor.filter.range == nil {
            Text("节拍范围应为 0–740 的整数，起点不晚于终点。留空使用默认边界。")
                .foregroundStyle(.orange)
            Spacer()
        } else if visible.isEmpty {
            ContentUnavailableView("筛选范围内无切入记录", systemImage: "line.3.horizontal.decrease",
                                   description: Text("请调整任务或节拍范围。"))
        } else {
            filteredRows(rows, visible: visible, position: position)
        }
    }

    @ViewBuilder
    private func filteredRows(_ rows: [SmartLockRTOSImport.Switch], visible: [Int], position: Int) -> some View {
        let source = visible[position]
        HStack {
            Text("筛选内跳转")
            Spacer()
            ForEach(SmartLockSwitchFilter.tasks, id: \.self) { task in
                let hits = visible.filter { rows[$0].task == task }
                Button("\(task) · \(hits.count)") {
                    if let next = hits.first(where: { $0 > source }) ?? hits.first { cursor.index = next }
                }.disabled(hits.isEmpty).help("定位下一次切入，末尾回到首次")
            }
        }
        let match = SmartLockSwitchFilter.tick(cursor.query).flatMap { tick in
            visible.first { rows[$0].tick >= tick }
        }
        HStack {
            TextField("节拍 0–740", text: $cursor.query).frame(width: 112)
            Button("定位到该节拍或之后") { if let match { cursor.index = match } }.disabled(match == nil)
            if !cursor.query.isEmpty && match == nil { Text("无匹配或输入有误").foregroundStyle(.orange) }
            Spacer()
            let sameTick = visible.filter { rows[$0].tick == rows[source].tick }.count
            Text("同节拍可见 \(sameTick) 条")
        }
        let step = Binding<Int>(get: { position }, set: { next in
            if visible.indices.contains(next) { cursor.index = visible[next] }
        })
        Stepper("原序号 #\(source + 1) · \(rows[source].task) · \(rows[source].tick) tick · 优先级 \(rows[source].priority)",
                value: step, in: 0...(visible.count - 1))
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(visible, id: \.self) { i in
                        let row = rows[i]
                        Button {
                            cursor.index = i
                        } label: {
                            HStack {
                                Text("#\(i + 1)").frame(width: 60, alignment: .leading)
                                Text(row.task).frame(width: 90, alignment: .leading)
                                Text("优先级 \(row.priority)")
                                Spacer()
                                Text("\(row.tick) tick · \(row.tick * 200) µs")
                            }.padding(6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(source == i ? Color.accentColor.opacity(0.18) : Color.clear)
                        .id(i)
                    }
                }
            }
            .onAppear { cursor.index = source; proxy.scrollTo(source, anchor: .center) }
            .onChange(of: source) { _, i in proxy.scrollTo(i, anchor: .center) }
            .onChange(of: cursor.filter) { _, _ in cursor.index = source; proxy.scrollTo(source, anchor: .center) }
            .onChange(of: cursor.selected) { _, _ in proxy.scrollTo(source, anchor: .center) }
        }
        Text("范围包含两端。对照使用完整记录，跳转到范围外会清除筛选。切入次数不代表 CPU 使用率。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockSyncView: View {
    let points: [SmartLockRTOSImport.SyncPoint]
    typealias Issue = SmartLockRTOSImport.SyncIssue
    @Binding var showExpectations: Bool
    @Binding var task: String
    @Binding var reason: Issue?
    @Binding var issuesOnly: Bool
    @Binding var span: SmartLockRTOSImport.WaitSpan?
    @Binding var current: Int?

    private var filters: some View {
        HStack {
            Picker("任务", selection: $task) {
                Text("全部").tag("")
                Text("Consume").tag("Consume")
                Text("Produce").tag("Produce")
            }.frame(width: 152)
            Picker("偏差", selection: $reason) {
                Text("不限").tag(nil as Issue?)
                ForEach(Issue.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(Optional(item))
                }
            }.frame(width: 152)
            Toggle("仅偏差", isOn: Binding(get: { issuesOnly || reason != nil }, set: { issuesOnly = $0 }))
                .disabled(reason != nil)
            Spacer()
            Button("清除筛选") {
                task = ""
                reason = nil
                issuesOnly = false
            }.disabled(task.isEmpty && reason == nil && !issuesOnly)
        }
    }

    var body: some View {
        let filtered = points.indices.filter { i in
            let point = points[i]
            guard task.isEmpty || point.task == task else { return false }
            if let reason { return point.findings.contains { $0.reason == reason } }
            return !issuesOnly || !point.findings.isEmpty
        }
        let issues = filtered.filter { !points[$0].findings.isEmpty }
        let visible = span.map { Array($0.start...$0.end) } ?? filtered
        ScrollViewReader { proxy in
            if span == nil {
                filters
            }
            HStack {
                Text("显示 \(visible.count) / \(points.count) 条").font(.headline)
                if span == nil { Text("其中 \(issues.count) 条有偏差") }
                Spacer()
                Toggle("教学期望", isOn: $showExpectations)
                Button(current == nil ? "定位首个偏差" : "下一处偏差") {
                    if let next = issues.first(where: { $0 > (current ?? -1) }) ?? issues.first {
                        current = next
                        proxy.scrollTo(next, anchor: .center)
                    }
                }.disabled(issues.isEmpty || span != nil)
            }
            HStack {
                ForEach(SmartLockRTOSImport.WaitSpan.spans) { item in
                    Button("\(item.title) #\(item.start + 1)–\(item.end + 1)") {
                        span = item
                    }.disabled(span?.id == item.id)
                }
                if span != nil {
                    Button("返回列表") { span = nil }
                }
            }
            if let span, let elapsed = span.elapsed(points) {
                Text("观察点间隔 \(elapsed) tick · \(elapsed * 200) µs · 预期至少 \(span.minimumTicks) tick")
                    .foregroundStyle(elapsed < span.minimumTicks ? Color.orange : Color.primary)
                    .monospacedDigit()
            }
            if visible.isEmpty {
                Text("没有匹配的同步记录，请调整筛选。").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(visible, id: \.self) { i in
                        let point = points[i]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("#\(i + 1) · \(point.event)").bold()
                                Spacer()
                                Text("\(point.tick) tick · \(point.task)")
                            }
                            if showExpectations {
                                SmartLockSyncFields(points: points, index: i)
                            } else {
                                Text("优先级 \(point.priority) · 对端\(point.peer) · 事件值 \(point.value)")
                                if span == nil, let bound = SmartLockRTOSImport.WaitSpan.spans.first(where: { $0.end == i }),
                                   let ticks = bound.elapsed(points) {
                                    Text("距 #\(bound.start + 1) 已过 \(ticks) tick · \(ticks * 200) µs")
                                }
                                if !point.issues.isEmpty {
                                    Text(point.issues.joined(separator: "，")).foregroundStyle(.orange)
                                }
                            }
                            Divider()
                        }.padding(3)
                            .background(current == i ? Color.accentColor.opacity(0.16) : Color.clear)
                            .id(i)
                    }
                }.monospacedDigit().textSelection(.enabled)
            }
            .onAppear {
                if let target = span?.start ?? current, visible.contains(target) {
                    proxy.scrollTo(target, anchor: span == nil ? .center : .top)
                }
            }
            .onChange(of: visible) { _, _ in
                let retained = current.flatMap { visible.contains($0) ? $0 : nil }
                if span == nil && retained == nil { current = nil }
                if let target = span?.start ?? retained ?? visible.first {
                    proxy.scrollTo(target, anchor: span == nil ? .center : .top)
                }
            }
        }
        Text("按 5 kHz 计算观察点间隔。观察点不一定在 API 调用边界，无法据此确定精确阻塞时长。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockStackView: View {
    typealias Point = SmartLockRTOSImport.StackPoint
    let points: [Point]
    @Binding var reference: Int
    @Binding var focus: Int
    @Binding var bytes: Bool
    @Binding var compareDepth: Bool

    private func signedSize(_ words: Int) -> String {
        (words > 0 ? "+" : "") + size(words)
    }

    private func choosePoint(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(points.indices, id: \.self) { index in
                Text("#\(index + 1) · 深度 \(points[index].depth)").tag(index)
            }
        }.frame(width: 154)
    }

    @ViewBuilder
    private var positionControls: some View {
        if points.indices.contains(reference), points.indices.contains(focus) {
            let a = points[reference]
            let b = points[focus]
            HStack {
                choosePoint("A", selection: $reference)
                choosePoint("B", selection: $focus)
                Button("交换") {
                    let previous = reference
                    reference = focus
                    focus = previous
                }.disabled(reference == focus)
                Spacer()
                Menu("定位 B") {
                    if let low = points.map(\.free).min(), let i = points.firstIndex(where: { $0.free == low }) {
                        Button("PSP 距低地址端最近 · #\(i + 1)") { focus = i }
                    }
                    if let low = points.map(\.minimum).min(), let i = points.firstIndex(where: { $0.minimum == low }) {
                        Button("首次达到历史最低 · #\(i + 1)") { focus = i }
                    }
                    if let other = points.indices.first(where: { $0 != reference && points[$0].depth == a.depth }) {
                        Button("与 A 同深度 · #\(other + 1)") { focus = other }
                    }
                }.fixedSize()
            }
            Text("B−A · PSP 余量 \(signedSize(b.free - a.free)) · 历史最小余量 \(signedSize(b.minimum - a.minimum))")
                .monospacedDigit().help("差值顺序由 A、B 决定，正数表示 B 的余量更大。")
        }
    }

    private func size(_ words: Int) -> String {
        bytes ? "\(words * 4) B" : "\(words) 字"
    }

    var body: some View {
        HStack {
            Text("Frames · 容量 " + size(Point.capacity) + " · 每层数组 " + size(Point.local))
                .font(.headline)
            Spacer()
            Toggle("同深度对照", isOn: $compareDepth)
            Picker("单位", selection: $bytes) {
                Text("32 位字").tag(false)
                Text("字节").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        if !compareDepth { positionControls }
        ScrollViewReader { proxy in
            ScrollView {
                if compareDepth {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            Text("深度")
                            Text("观察点")
                            Text("PSP 距低地址端")
                            Text("历史最小余量")
                        }.bold()
                        ForEach(SmartLockRTOSImport.StackPair.pairs(points)) { pair in
                            let before = points[pair.start]
                            let after = points[pair.end]
                            GridRow {
                                Text(String(before.depth))
                                Button("#\(pair.start + 1) → #\(pair.end + 1)") {
                                    reference = pair.start
                                    focus = pair.end
                                    compareDepth = false
                                }.buttonStyle(.link)
                                Text(size(before.free) + " → " + size(after.free))
                                Text(size(before.minimum) + " → " + size(after.minimum))
                            }
                        }
                    }.padding(8).monospacedDigit().textSelection(.enabled)
                    Text("深度 3 只有一个观察点。返回同一深度时，PSP 可以恢复，历史最小余量保留曾经达到的低值。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 16) {
                        GridRow {
                            Text("序号")
                            Text("深度")
                            Text("PSP 距低地址端")
                            Text("历史最小余量")
                            Text("当前 / 容量")
                        }.bold()
                        ForEach(points.indices, id: \.self) { i in
                            let point = points[i]
                            GridRow {
                                Button("#\(i + 1)") { focus = i }.buttonStyle(.link)
                                    .accessibilityLabel("将观察点 \(i + 1) 设为 B")
                                Text(String(point.depth))
                                Text(size(point.free))
                                Text(size(point.minimum))
                                ProgressView(value: Double(point.free), total: Double(Point.capacity))
                                    .frame(width: 140)
                                    .accessibilityLabel("PSP 距低地址端")
                            }
                            .background(i == focus ? Color.accentColor.opacity(0.17) :
                                        (i == reference ? Color.secondary.opacity(0.12) : Color.clear))
                            .id(i)
                        }
                    }.padding(8).monospacedDigit().textSelection(.enabled)
                }
            }
            .onAppear { if !compareDepth { proxy.scrollTo(focus, anchor: .center) } }
            .onChange(of: focus) { _, i in if !compareDepth { proxy.scrollTo(i, anchor: .center) } }
            .onChange(of: compareDepth) { _, paired in
                if !paired { proxy.scrollTo(focus, anchor: .center) }
            }
        }
        if let start = points.first, let end = points.last, let low = points.map(\.free).min() {
            Text("相对首点，PSP 最多下移 " + size(start.free - low) + "，返回后历史最小余量为 " + size(end.minimum))
                .monospacedDigit()
        }
        Text("仅反映独立任务在七个观察点的记录，不能推断 MSP 用量或实际程序的栈安全余量。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockFolderSheet: View {
    let preview: SmartLockRTOSImport.FolderPreview
    typealias Kind = SmartLockRTOSImport.Kind
    let existing: [SmartLockRTOSImport.Document]
    let confirm: (Set<Kind>) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var selected = Set(Kind.allCases)
    @StudioState private var detail: Detail?

    private struct Detail: Identifiable {
        let id: Kind
        let rows: [SmartLockRTOSImport.Difference]
    }

    private var changed: Set<Kind> {
        Set(Kind.allCases.filter { kind in
            existing.first(where: { $0.trace.kind == kind })?.trace != preview.traces[kind]
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("教学跟踪目录预览").font(.title2.bold())
            HStack {
                Button("全选") { selected = Set(Kind.allCases) }
                Button("仅新增或变化") { selected = changed }
                Spacer()
                Text("已选 \(selected.count) 类")
            }
            ScrollView {
                ForEach(Kind.allCases, id: \.self) { kind in
                    if let trace = preview.traces[kind] {
                        comparison(trace, current: existing.first { $0.trace.kind == kind })
                    }
                }
            }
            Text("只重置勾选类别的查看位置。内容一致指解析记录相同，不核验文件来源或构建。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("载入所选记录") { confirm(selected) }.disabled(selected.isEmpty)
            }
        }.padding(18).frame(width: 590, height: 496)
        .sheet(item: $detail) { item in
            SmartLockTraceDifferences(kind: item.id, rows: item.rows)
        }
    }

    private func comparison(_ trace: SmartLockRTOSImport.Trace,
                            current: SmartLockRTOSImport.Document?) -> some View {
        let kind = trace.kind
        let status = current == nil ? "新增" : (current?.trace == trace ? "内容一致" : "有变化")
        return VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                Toggle(kind.exportFilename, isOn: Binding(
                    get: { selected.contains(kind) },
                    set: { include in
                        if include { selected.insert(kind) } else { selected.remove(kind) }
                    }
                )).bold()
                Spacer()
                Text(status)
                if let current, current.trace != trace {
                    Button("逐条对照…") {
                        detail = Detail(id: kind, rows: SmartLockRTOSImport.differences(from: current.trace, to: trace))
                    }
                }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    Text(current.map { "当前 · 批次 #\($0.batch)" } ?? "当前").foregroundStyle(.secondary)
                    Text(current?.trace.overview ?? "未载入")
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading) {
                    Text("目录").foregroundStyle(.secondary)
                    Text(trace.overview)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.monospacedDigit().textSelection(.enabled)
        }.padding(.vertical, 3)
    }
}

private struct SmartLockTraceSources: View {
    @Binding var input: SmartLockRTOSImport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("当前跟踪来源").font(.title2.bold())
            if input.mixedBatches {
                Label("这些记录分次载入，请分别解读。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            ForEach(input.entries, id: \.trace.kind) { entry in
                Divider()
                HStack {
                    Text(entry.trace.kind.rawValue).bold()
                    Text("批次 #\(entry.batch) · \(entry.source.rawValue)")
                    Spacer()
                    Button("查看记录") {
                        input.select(entry.trace.kind)
                        dismiss()
                    }
                }
                Text(entry.name).lineLimit(1).truncationMode(.middle).help(entry.name)
                Text(entry.trace.overview).monospacedDigit().textSelection(.enabled)
            }
            Text("批次号只表示本次会话中的载入操作。相同批次也无法证明来自同一构建或启动。")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(18).frame(width: 510)
    }
}

private struct SmartLockTraceDifferences: View {
    let kind: SmartLockRTOSImport.Kind
    let rows: [SmartLockRTOSImport.Difference]
    @Environment(\.dismiss) private var dismiss
    @StudioState private var category = "全部"

    var body: some View {
        let visible = category == "全部" ? rows : rows.filter { $0.change == category }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(kind.rawValue) · \(visible.count) / \(rows.count) 处改动").font(.title2.bold())
                Spacer()
                Button("返回预览") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("类别", selection: $category) {
                ForEach(["全部", "新增", "移除", "变化"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            Text("按原序号对齐，任务切入按场景分别计数。中途插入一条记录可能使后续多条序号发生变化。")
                .font(.callout).foregroundStyle(.secondary)
            List(visible) { row in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(row.id) · \(row.change)").bold()
                    if let before = row.before { Text("当前 · \(before)").foregroundStyle(.secondary) }
                    if let after = row.after { Text("目录 · \(after)") }
                }.monospacedDigit().textSelection(.enabled)
            }.overlay { if visible.isEmpty { Text("此类无改动").foregroundStyle(.secondary) } }
        }.padding(18).frame(width: 560, height: 440)
    }
}

private struct SmartLockSyncFields: View {
    let points: [SmartLockRTOSImport.SyncPoint]
    let index: Int

    var body: some View {
        let point = points[index]
        return Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
            GridRow {
                Text("字段")
                Text("记录值")
                Text("教学期望")
                Text("判定")
            }.foregroundStyle(.secondary)
            field(.priority, String(point.priority), String(point.expected.priority))
            field(.peer, point.peer, point.expected.peer)
            field(.value, String(point.value), String(point.expected.value))
            if let span = SmartLockRTOSImport.WaitSpan.spans.first(where: { $0.end == index }),
               let ticks = span.elapsed(points) {
                field(.wait, "\(ticks) tick", "至少 \(span.minimumTicks) tick")
                Text("\(span.title) · #\(span.start + 1) 到 #\(span.end + 1) · \(ticks * 200) µs")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.monospacedDigit()
    }

    private func field(_ reason: SmartLockRTOSImport.SyncIssue, _ actual: String, _ expected: String) -> some View {
        let differs = points[index].findings.contains { $0.reason == reason }
        return GridRow {
            Text(reason.rawValue)
            Text(actual)
            Text(expected)
            Text(differs ? "偏差" : "符合").foregroundStyle(differs ? Color.orange : Color.secondary)
        }
    }
}
