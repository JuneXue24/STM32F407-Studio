import SwiftUI
import LabCore

struct QuickBar: View {
    @ObservedObject var model: LabModel
    @Environment(\.openWindow) private var openWindow
    let hasSidebar: Bool

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 12) {
                documents
                simulation
                Spacer(minLength: 4)
                display
            }
        }.padding(.horizontal, 12).frame(height: 58)
        .onChange(of: model.rtosFocus) { _, _ in openWindow(id: "rtos-window") }
        .onChange(of: model.dmaFocus) { _, _ in openWindow(id: "rx-dma-window") }
    }

    private var documents: some View {
        HStack(spacing: 10) {
            if hasSidebar {
                Button { model.workspace.sidebar = false } label: { Image(systemName: "sidebar.left") }
                    .help("收起导航")
            } else {
                Menu {
                    ForEach(WorkspaceTab.allCases) { tab in
                        Button { model.select(tab) } label: { Label(tab.rawValue, systemImage: tab.icon) }
                    }
                    if !model.workspace.sidebar {
                        Divider()
                        Button("显示导航栏") { model.workspace.sidebar = true }
                    }
                } label: { Label(model.page.rawValue, systemImage: model.page.icon) }.fixedSize()
            }
            Menu("文件") {
                Button("打开工程或固件…", action: model.chooseDocument)
                Button("新建实验…") { model.newProject() }
                Menu("示例实验") {
                    ForEach(Example.allCases, id: \.self) { item in
                        Button(item.rawValue) { model.example(item) }
                    }
                }
                if !model.recent.isEmpty {
                    Menu("最近打开") {
                        ForEach(model.recent, id: \.self) { url in
                            Button(url.lastPathComponent) { model.openDocument(url) }
                        }
                    }
                }
                Divider()
                Button("保存") { model.saveProject() }
                Button("另存为…") { model.saveProject(asCopy: true) }
                Button("重新读取固件") { if let file = model.firmware { model.importFirmware(file.url) } }
                    .disabled(model.firmware == nil)
            }.fixedSize().disabled(model.busy)
        }.buttonStyle(.borderless).menuStyle(.borderlessButton)
            .padding(.horizontal, 14).frame(height: 36).studioGlass()
    }

    private var simulation: some View {
        HStack(spacing: 8) {
            if model.install == nil {
                Button("选择 Renode…", action: model.chooseEngine).disabled(model.busy || model.available)
            } else if model.firmware == nil {
                Button("打开固件…", action: model.chooseFirmware).buttonStyle(.glassProminent).disabled(model.busy)
            } else {
                Button {
                    model.isRunning ? model.pause() : model.run()
                } label: {
                    Label(model.isRunning ? "暂停" : model.state == .paused ? "继续" : "运行",
                          systemImage: model.isRunning ? "pause.fill" : "play.fill")
                }.buttonStyle(.glassProminent).disabled(model.busy)
                Button("停止", action: model.stop)
                    .disabled(model.busy || (!model.available && model.state != .failed))
                Menu {
                    Button("单步", action: model.step).disabled(!model.available || model.isRunning)
                    Button("复位") { model.load(start: model.isRunning, fresh: true) }
                } label: { Image(systemName: "ellipsis.circle") }.fixedSize().help("单步与复位").disabled(model.busy)
            }
        }.buttonStyle(.glass)
    }

    private var display: some View {
        HStack(spacing: 10) {
            if model.page == .serial {
                Button("返回工作区") { model.closeSerial() }
            } else {
                Toggle(isOn: $model.serialDock) { Label("底部双串口", systemImage: "rectangle.bottomthird.inset.filled") }
                    .toggleStyle(.button).help("展开或收起 ⌥⌘4，放大 ⌘4")
            }
            Menu("视图") {
                Picker("布局", selection: Binding(get: { model.workspace.layout }, set: model.layout)) {
                    ForEach(WorkspaceLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("导航栏", isOn: $model.workspace.sidebar)
                Toggle("检查器", isOn: $model.workspace.inspector)
                Button("恢复等宽分栏") { model.workspace.ratio = 0.5 }
                Divider()
                Toggle("板卡探针", isOn: $model.boardProbeMode)
                Button("FreeRTOS 任务调度") { openWindow(id: "rtos-window") }
                Button("FreeRTOS 诊断历史…") { openWindow(id: "rtos-archive") }
                Button("串口 DMA 与 IDLE") { openWindow(id: "rx-dma-window") }
                Button("AT24C02 页面与 I²C 应答") { openWindow(id: "eeprom-window") }
                Button("\(model.norModel.title) 页面与 SPI 事务") { openWindow(id: "nor-window") }
                Button("独立源码调试窗口") { openWindow(id: "debug-window") }
                Button("独立开发板窗口") { openWindow(id: "board-window") }
                Button("信号发生器") { openWindow(id: "generator-window") }
                Button("独立仪器窗口") { openWindow(id: "instrument-window") }
            }.fixedSize()
        }.menuStyle(.borderlessButton)
            .padding(.horizontal, 12).frame(height: 36).studioGlass()

    }
}

struct DualConsole: View {
    @ObservedObject var model: LabModel
    var docked = false
    var body: some View {
        GeometryReader { proxy in
            let stacked = !docked && proxy.size.width < 820
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                SerialPane(model: model, uart: 1, expanded: true, fields: model.terminals[0])
                Rectangle().fill(Color.secondary.opacity(0.24))
                    .frame(width: stacked ? nil : 1, height: stacked ? 1 : nil)
                SerialPane(model: model, uart: 2, expanded: true, fields: model.terminals[1])
            }
        }.background { StudioBackdrop() }
    }
}
