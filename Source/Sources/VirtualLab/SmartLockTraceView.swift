import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SmartLockTraceView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var input: SmartLockRTOSImport
    @StudioState private var historyPreview: SmartLockRTOSImport.HistoryPreview?
    @StudioState private var pendingRemoval: SmartLockRTOSImport.Document?
    @StudioState private var browseBookmarks = false
    @StudioState private var recallID = UUID()
    @StudioState private var importing = false
    @StudioState private var filePath = ""
    @StudioState private var showingSources = false
    @StudioState private var showPath = false
    @StudioState private var batchPreview: SmartLockRTOSImport.BatchPreview?

    static func importPanel(multiple: Bool = true) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "导入 FreeRTOS 教学跟踪"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = multiple
        panel.message = multiple ? "每类限一份，可同时选择任务切入、同步和栈。预览确认后替换所选类别。" : "请选择一份任务切入、同步或栈 CSV。"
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
            if let folder = urls.first { batchPreview = input.preview(folder: folder) }
        }
    }

    private func chooseFiles(multiple: Bool) {
        guard let parent = NSApp.keyWindow, !importing else { return }
        NSApp.activate()
        importing = true
        Task { @MainActor in
            defer { importing = false }
            let (_, urls) = await Self.choose(Self.importPanel(multiple: multiple), for: parent)
            guard !urls.isEmpty else { return }
            if multiple { batchPreview = input.previewFiles(urls) }
            else { loadSingle(urls) }
        }
    }

    private func loadSingle(_ urls: [URL]) {
        guard let preview = input.previewFiles(urls) else { return }
        let replacesBookmarks = input.entries.contains {
            !$0.bookmarks.isEmpty && preview.order.contains($0.trace.kind)
        }
        if replacesBookmarks {
            batchPreview = preview
        } else {
            input.apply(preview, including: Set(preview.order))
        }
    }

    private var historyMenu: some View {
        let undo = !input.undoKinds.isEmpty
        let names = (undo ? input.undoKinds : input.redoKinds).map(\.rawValue).joined(separator: "、")
        return Menu("历史") {
            Text("涉及类别 · " + names)
            Button(undo ? "预览撤销影响…" : "预览重做影响…") { historyPreview = input.historyPreview }
            Button(undo ? "撤销上次载入或移除" : "重做上次载入或移除") {
                if undo { input.undoLoad() } else { input.redoLoad() }
            }
            Divider()
            Button("丢弃历史，保留当前记录") { input.forgetHistory() }
        }.fixedSize()
    }

    private var bookmarkMenu: some View {
        let entries = input.bookmarks
        let limit = SmartLockRTOSImport.bookmarkLimit
        return Menu("书签 \(entries.count)") {
            Button(input.currentBookmark == nil ? "记住当前视图" : "当前视图已记住") { input.bookmarkCurrent() }
                .disabled(entries.count >= limit || input.currentBookmark != nil)
            Text("本份记录最多 \(limit) 个，替换后不沿用")
            Button("浏览全部书签…") { browseBookmarks = true }
                .disabled(!input.entries.contains { !$0.bookmarks.isEmpty })
            if input.backKind != nil || input.forwardKind != nil {
                Divider()
                if let kind = input.backKind {
                    Button("后退 · \(kind.rawValue)") {
                        input.navigateBookmarkHistory(back: true)
                        recallID = UUID()
                    }
                }
                if let kind = input.forwardKind {
                    Button("前进 · \(kind.rawValue)") {
                        input.navigateBookmarkHistory(back: false)
                        recallID = UUID()
                    }
                }
                Button("清除跳转历史") { input.clearBookmarkHistory() }
            }
            if !entries.isEmpty {
                Divider()
                ForEach(entries) { item in
                    let active = item.id == input.currentBookmark?.id
                    Button((active ? "✓ " : "") + item.title) {
                        input.recallBookmark(item.id)
                        recallID = UUID()
                    }
                }
                Divider()
                Menu("删除书签") {
                    ForEach(entries) { item in
                        Button(item.title) { input.removeBookmark(item.id) }
                    }
                }
            }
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
                    Button("预览组合 · 正常同步…") { batchPreview = input.previewExamples(deviations: false) }
                    Button("预览组合 · 三处偏差…") { batchPreview = input.previewExamples(deviations: true) }
                    Text("预览组合可替换指定类别")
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
                            loadSingle([URL(fileURLWithPath: filePath)])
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
                    bookmarkMenu.disabled(importing)
                    Button("移除当前") {
                        if input.bookmarks.isEmpty { input.removeCurrent() }
                        else { pendingRemoval = input.entries.first { $0.trace.kind == input.selection } }
                    }.disabled(importing).help("不修改源文件")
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
                                      span: $input.syncCursor.span, current: $input.syncCursor.current,
                                      marks: $input.syncCursor.marks)
                case .stack(let points):
                    SmartLockStackView(points: points, reference: $input.stackCursor.reference,
                                       focus: $input.stackCursor.focus, bytes: $input.stackCursor.bytes,
                                       compareDepth: $input.stackCursor.compareDepth)
                case nil:
                    ContentUnavailableView("暂无跟踪", systemImage: "list.number",
                        description: Text("选择独立实验导出的 schedule.csv、sync.csv 或 stack.csv。"))
                }
            }.id(input.revision).id(recallID)
        }.padding(18).frame(width: 640, height: 540)
        .alert(item: $pendingRemoval) { request in
            Alert(title: Text("移除\(request.trace.kind.rawValue)记录和 \(request.bookmarks.count) 个书签？"),
                  message: Text("不修改源文件。可在下次载入或移除前通过“历史”撤销。"),
                  primaryButton: .destructive(Text("移除")) {
                      guard input.selection == request.trace.kind,
                            input.entries.contains(where: {
                                $0.id == request.id &&
                                $0.bookmarks.map(\.id) == request.bookmarks.map(\.id)
                            }) else { return }
                      input.removeCurrent()
                  }, secondaryButton: .cancel(Text("取消")))
        }
        .sheet(item: $historyPreview) { plan in
            SmartLockHistorySheet(input: $input, plan: plan)
        }
        .sheet(isPresented: $browseBookmarks) {
            SmartLockBookmarkBrowser(input: $input) { id in
                input.recallBookmark(id)
                recallID = UUID()
                browseBookmarks = false
            }
        }
        .sheet(isPresented: $showingSources) {
            SmartLockTraceSources(input: $input)
        }
        .sheet(item: $batchPreview) { preview in
            SmartLockBatchSheet(preview: preview, existing: input.entries) { selected in
                input.apply(preview, including: selected)
                batchPreview = nil
            }
        }
    }
}

private struct SmartLockBookmarkBrowser: View {
    @Binding var input: SmartLockRTOSImport
    let recall: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss

    private func details(_ bookmark: SmartLockRTOSImport.Bookmark) -> String {
        switch bookmark.position {
        case .schedule(let cursor):
            var lines: [String] = []
            if cursor.compare {
                let excluded = cursor.excludedModes.sorted().joined(separator: "、")
                lines.append(excluded.isEmpty ? "比较全部场景" : "排除场景 · " + excluded)
            } else {
                let tasks = cursor.filter.task.isEmpty ? "所有任务" : cursor.filter.task
                let ticks = cursor.filter.range.map { "\($0.lowerBound)–\($0.upperBound) tick" } ?? "无效区间"
                lines.append(tasks + " · " + ticks)
            }
            if let a = cursor.a { lines.append("A · " + a.label) }
            if let b = cursor.b { lines.append("B · " + b.label) }
            return lines.joined(separator: "\n")
        case .sync(let cursor):
            let flags = cursor.marks.a == nil && cursor.marks.b == nil ? "" : cursor.marks.label + " · "
            let expected = flags + (cursor.showExpectations ? "显示预期" : "隐藏预期")
            if cursor.span != nil {
                let task = cursor.task.isEmpty ? "所有任务" : cursor.task
                let reason = cursor.reason?.rawValue ?? (cursor.issuesOnly ? "仅偏差" : "全部事件")
                return "\(expected) · 返回列表后筛选 \(task) · \(reason)"
            }
            return expected + " · 全程"
        case .stack(let cursor):
            return "参考记录 #\(cursor.reference + 1) · 观察记录 #\(cursor.focus + 1)"
        }
    }

    var body: some View {
        let documents = input.entries.filter { !$0.bookmarks.isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("教学跟踪书签").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            List {
                ForEach(documents, id: \.trace.kind) { document in
                    Section {
                        ForEach(document.bookmarks) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).bold()
                                    Text(details(item)).font(.callout).foregroundStyle(.secondary)
                                    let changes = input.viewChanges(for: item)
                                    Text(changes.isEmpty ? "与该类别当前设置一致" : "恢复时改变 · " + changes.joined(separator: "、"))
                                        .font(.caption).foregroundStyle(Color.accentColor)
                                }
                                Spacer()
                                Button("前往") { recall(item.id) }
                                Button("删除", role: .destructive) { input.removeBookmark(item.id) }
                            }.buttonStyle(.bordered).padding(.vertical, 3)
                        }
                    } header: {
                        Text("\(document.trace.kind.rawValue) · 批次 \(document.batch) · \(document.name)")
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }.overlay {
                if documents.isEmpty { Text("暂无书签").foregroundStyle(.secondary) }
            }
            Text("前往书签会切换到对应记录，恢复查看设置。删除书签不移除跟踪文件。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 565, height: 440)
    }
}
