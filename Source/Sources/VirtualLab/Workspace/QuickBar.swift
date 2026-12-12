import SwiftUI
import LabCore

struct QuickBar: View {
    @ObservedObject var model: LabModel
    var body: some View {
        HStack(spacing: 8) {
            if model.install == nil {
                Button("选择 Renode…", action: model.chooseEngine).disabled(model.busy || model.available)
            }
            Button(action: model.chooseDocument) {
                Label("打开", systemImage: "folder")
            }.disabled(model.busy).help("打开工程或 AXF / ELF 固件，也可以直接拖入窗口")
            if model.firmware == nil && model.install != nil {
                Menu("试用示例") {
                    ForEach(Example.allCases, id: \.self) { item in
                        Button(item.rawValue) { model.example(item) }
                    }
                }.fixedSize().disabled(model.busy)
            }
            Button {
                model.isRunning ? model.pause() : model.run()
            } label: {
                Label(model.isRunning ? "暂停" : model.state == .paused ? "继续" : "运行",
                      systemImage: model.isRunning ? "pause.fill" : "play.fill")
            }.buttonStyle(.borderedProminent)
                .disabled(model.busy || model.firmware == nil || model.install == nil)
            Button("停止", action: model.stop)
                .disabled(model.busy || (!model.available && model.state != .failed))
            Divider().frame(height: 16)
            ForEach([WorkspaceTab.modules, .instruments, .debug], id: \.self) { tab in
                Button(tab == .modules ? "模块接线" : tab == .debug ? "寄存器" : "仪器") {
                    model.select(tab)
                }.tint(model.page == tab ? Studio.accent : Color.secondary)
            }
            Spacer(minLength: 0)
            if model.page == .serial {
                Button("返回工作区") { model.closeSerial() }
            } else {
                Toggle("底部双串口", isOn: $model.serialDock).toggleStyle(.button)
                    .help("在当前页面下方同时查看 USART1 和 USART2  ⌥⌘4")
                Button("放大串口") { model.select(.serial) }.help("打开双串口工作区  ⌘4")
            }
        }.controlSize(.small).padding(.horizontal, 12).frame(height: 36)
            .background(Studio.surface)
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
        }.background(Studio.paper)
    }
}
