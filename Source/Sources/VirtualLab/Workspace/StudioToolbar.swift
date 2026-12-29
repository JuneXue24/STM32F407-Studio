import LabCore
import SwiftUI

struct StudioCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建实验…") { model.newProject() }.keyboardShortcut("n")
            Button("打开工程或固件…") { model.chooseDocument() }.keyboardShortcut("o")
            Button("保存实验") { model.saveProject() }.keyboardShortcut("s")
            Button("另存为…") { model.saveProject(asCopy: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandMenu("仿真") {
            Button("F401 存储…") { openWindow(id: "smartlock-storage") }
            Button("F401 启动对照…") { openWindow(id: "smartlock-boots") }
            Button("F401 GPIO 复用…") { openWindow(id: "smartlock-mux") }
            Button("F401 MG200 指纹…") { openWindow(id: "smartlock-mg200") }
            Button("F401 MFRC522 读卡…") { openWindow(id: "smartlock-rc522") }
            Button("F401 触摸键盘…") { openWindow(id: "smartlock-keypad") }
            Button("F401 分步练习进度…") { openWindow(id: "smartlock-progress") }
            Button("F401 输入时间轴…") { openWindow(id: "smartlock-sequence") }
            Button("F401 FreeRTOS 观察…") { openWindow(id: "smartlock-tasks") }
            Button("F401 语音观察…") { openWindow(id: "smartlock-voice") }
            Divider()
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
            Button(model.page == .serial ? "返回工作区" : "显示或隐藏底部双串口") {
                if model.page == .serial { model.closeSerial() }
                else { model.serialDock.toggle() }
            }.keyboardShortcut("4", modifiers: [.command, .option])
            Button("快捷操作…") { model.searching = true }.keyboardShortcut("k")
            Button("显示或隐藏检查器") { model.workspace.inspector.toggle() }.keyboardShortcut("i", modifiers: [.option, .command])
        }
    }
}

struct ActionSearch: View {
    @ObservedObject var model: LabModel
    @Environment(\.dismiss) var dismiss
    @StudioState private var query = ""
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
