import LabCore
import SwiftUI

struct StudioToolbar: ToolbarContent {
    @ObservedObject var model: LabModel
    @Environment(\.openWindow) var openWindow
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.workspace.sidebar.toggle() } label: { Image(systemName: "sidebar.left") }.help("显示或隐藏侧边栏")
            Menu {
                ForEach(WorkspaceTab.allCases) { tab in
                    Button { model.select(tab) } label: { Label(tab.rawValue, systemImage: tab.icon) }
                }
            } label: { Label(model.page.rawValue, systemImage: model.page.icon) }
        }
        ToolbarItemGroup {
            Menu {
                Button("新建实验…") { model.newProject() }
                Button("打开工程或固件…") { model.chooseDocument() }
                Button("保存") { model.saveProject() }
                Button("另存为…") { model.saveProject(asCopy: true) }
                Divider()
                ForEach(model.recent, id: \.self) { url in
                    Button(url.lastPathComponent) { model.openDocument(url) }
                }
            } label: { Label("工程", systemImage: "folder") }.disabled(model.busy)
            Button(action: model.chooseFirmware) { Label("导入固件", systemImage: "square.and.arrow.down") }.disabled(model.busy)
            Menu {
                Button("重新读取固件文件") { if let file = model.firmware { model.importFirmware(file.url) } }
                    .disabled(model.firmware == nil)
                Divider()
                ForEach(Example.allCases, id: \.self) { item in Button(item.rawValue) { model.example(item) } }
            } label: { Label("示例固件", systemImage: "books.vertical") }.disabled(model.busy)
        }
        ToolbarItemGroup {
            Button { model.isRunning ? model.pause() : model.run() } label: {
                Label(model.isRunning ? "暂停" : "运行", systemImage: model.isRunning ? "pause.fill" : "play.fill")
            }.disabled(model.busy || model.firmware == nil)
            Button(action: model.step) { Label("单步", systemImage: "forward.frame") }
                .disabled(!model.available || model.isRunning || model.busy)
            Button { model.load(start: model.isRunning, fresh: true) } label: {
                Label("复位", systemImage: "arrow.counterclockwise")
            }.disabled(model.busy || model.firmware == nil)
            Button(action: model.stop) { Label("停止", systemImage: "stop.fill") }
                .disabled(model.busy || (!model.available && model.state != .failed))
        }
        ToolbarItemGroup {
            Menu {
                ForEach(InstrumentModel.Face.allCases) { face in
                    Button(face.rawValue) { model.instruments.face = face; model.select(.instruments) }
                }
                Toggle("板卡探针", isOn: $model.boardProbeMode)
                Button("独立仪器窗口") { openWindow(id: "instrument-window") }
                Button("独立开发板窗口") { openWindow(id: "board-window") }
            } label: { Label("仪器", systemImage: "waveform") }
            Menu {
                Picker("工作区布局", selection: Binding(get: { model.workspace.layout }, set: model.layout)) {
                    ForEach(WorkspaceLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Button("恢复等宽分栏") { model.workspace.ratio = 0.5 }
            } label: { Label("布局", systemImage: "rectangle.split.2x1") }
            Button { model.workspace.inspector.toggle() } label: { Label("检查器", systemImage: "sidebar.right") }
        }
    }
}

struct StudioCommands: Commands {
    @ObservedObject var model: LabModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建实验…") { model.newProject() }.keyboardShortcut("n")
            Button("打开工程或固件…") { model.chooseDocument() }.keyboardShortcut("o")
            Button("保存实验") { model.saveProject() }.keyboardShortcut("s")
            Button("另存为…") { model.saveProject(asCopy: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandMenu("仿真") {
            Button("运行或继续", action: model.run).keyboardShortcut("r").disabled(model.busy || model.isRunning || model.firmware == nil)
            Button("复位并重新加载") { model.load(start: model.isRunning, fresh: true) }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.busy || model.firmware == nil)
            Button("暂停或继续") { model.isRunning ? model.pause() : model.run() }
                .keyboardShortcut(KeyEquivalent(Character("\u{F709}")), modifiers: []).disabled(!model.available || model.busy)
            Button("单步", action: model.step).keyboardShortcut(KeyEquivalent(Character("\u{F70A}")), modifiers: [])
                .disabled(!model.available || model.busy || model.isRunning)
        }
        CommandMenu("工作区") {
            ForEach(Array(WorkspaceTab.allCases.prefix(5).enumerated()), id: \.offset) { index, tab in
                Button(tab.rawValue) { model.select(tab) }.keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Button("快捷操作…") { model.searching = true }.keyboardShortcut("k")
            Button("显示或隐藏检查器") { model.workspace.inspector.toggle() }.keyboardShortcut("i", modifiers: [.option, .command])
        }
    }
}

struct ActionSearch: View {
    @ObservedObject var model: LabModel
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    var body: some View {
        VStack {
            TextField("查找页面、操作或已添加的模块", text: $query)
            List {
                ForEach(WorkspaceTab.allCases.filter { matches($0.rawValue) }) { tab in
                    Button(tab.rawValue) { model.select(tab); dismiss() }
                }
                ForEach(model.modules.filter { matches($0.name + $0.wiring) }) { item in
                    Button(item.name + " · " + item.wiring) {
                        model.selectedModule = item.id; model.moduleFocus += 1; dismiss()
                    }
                }
                if matches("导入固件") { Button("导入固件…") { dismiss(); model.chooseFirmware() } }
                if matches("运行") { Button("运行") { dismiss(); model.run() }.disabled(model.isRunning || model.firmware == nil) }
                if matches("停止") { Button("停止") { dismiss(); model.stop() }.disabled(!model.available) }
            }.buttonStyle(.plain)
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding().frame(width: 460, height: 410)
    }
    func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }
}

struct StudioSettings: View {
    @ObservedObject var model: LabModel
    @AppStorage("appearance") var theme = "跟随系统"
    @AppStorage("restoreProject") var restore = false
    @AppStorage("defaultLayout") var layout = WorkspaceLayout.linked.rawValue
    @AppStorage("refreshPeriod") var refresh = 160
    @AppStorage("buffer") var buffer = 32
    @AppStorage("projectFolder") var folder = ""
    var body: some View {
        Form {
            Picker("应用外观", selection: $theme) { ForEach(["跟随系统", "浅色", "深色"], id: \.self) { Text($0) } }
            Picker("默认布局", selection: $layout) { ForEach(WorkspaceLayout.allCases, id: \.self) { Text($0.rawValue) } }
            Toggle("启动时恢复上次工程", isOn: $restore)
            Button(folder.isEmpty ? "选择默认保存目录…" : folder) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false
                if panel.runModal() == .OK { folder = panel.url?.path ?? "" }
            }
            Button(model.install?.executable.path ?? "选择 Renode…", action: model.chooseEngine)
                .disabled(model.busy || model.available)
            Picker("仿真时钟", selection: $model.lessonClock) {
                ForEach(LessonClock.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(model.busy || model.available)
            Picker("新建仪器缓冲", selection: $buffer) { ForEach([32, 64, 128], id: \.self) { Text("\($0) MiB") } }
            Picker("板卡刷新间隔", selection: $refresh) { ForEach([100, 160, 320], id: \.self) { Text("\($0) ms") } }
            Text("⌘N 新建   ⌘O 打开   ⌘S 保存   ⌘R 运行   ⇧⌘R 复位\nF6 暂停 / 继续   F7 单步   ⌘1–5 切换页面   ⌘K 快捷操作   ⌥⌘I 检查器")
                .font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped).frame(width: 540, height: 480)
    }
}
