import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SmartLockTraceView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var input: SmartLockRTOSImport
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
            else { input.load(urls) }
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

    private var bookmarkMenu: some View {
        let entries = input.bookmarks
        let limit = SmartLockRTOSImport.bookmarkLimit
        return Menu("书签 \(entries.count)") {
            Button("记住当前视图") { input.bookmarkCurrent() }
                .disabled(entries.count >= limit)
            Text("本份记录最多 \(limit) 个，替换后不沿用")
            if !entries.isEmpty {
                Divider()
                ForEach(entries) { item in
                    Button(item.title) {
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
                    bookmarkMenu.disabled(importing)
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
            }.id(input.revision).id(recallID)
        }.padding(18).frame(width: 640, height: 540)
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
