import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct VirtualLabApp: App {
    @NSApplicationDelegateAdaptor(ClosingDelegate.self) private var appDelegate
    @StateObject private var model = LabModel()

    var body: some Scene {
        Window("STM32 Virtual Lab", id: "workbench") {
            Workbench(model: model)
                .frame(minWidth: 845, minHeight: 630)
                .onAppear { appDelegate.stop = { await model.stopForQuit() } }
                .onOpenURL { model.importFirmware($0) }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                if let example = Bundle.main.url(forResource: "board-fixture", withExtension: "elf") {
                    Button("导入板卡自检固件") { model.importFirmware(example) }.disabled(model.busy)
                }
                if let analog = Bundle.main.url(forResource: "analog-demo", withExtension: "elf") {
                    Button("导入光敏与 MQ-2 示例") { model.importFirmware(analog) }.disabled(model.busy)
                }
                if let lesson=Bundle.main.url(forResource:"lesson-demo",withExtension:"elf"){Button("导入测距、双 RGB 与舵机示例"){model.importFirmware(lesson)}.disabled(model.busy)}
                if let demo=Bundle.main.url(forResource:"peripheral-demo",withExtension:"elf"){Button("导入屏幕与存储示例"){model.importFirmware(demo)}.disabled(model.busy)}
                Button("导入固件…", action: model.chooseFirmware)
                    .keyboardShortcut("o")
                    .disabled(model.busy)
            }
        }
        Window("开发板 · STM32F407",id:"board-window"){
            BoardDock(model:model,detached:true).frame(minWidth:430,minHeight:380)
                .preferredColorScheme(.light)
                .onAppear{model.detached=true}.onDisappear{model.detached=false}
        }.defaultSize(width:850,height:680)
        Window("虚拟仪器 · STM32F407", id: "instrument-window") {
            InstrumentsView(lab: model, instrument: model.instruments, standalone: true)
                .frame(minWidth: 660, minHeight: 500)
        }.defaultSize(width: 960, height: 650)

    }
}

@MainActor
final class ClosingDelegate: NSObject, NSApplicationDelegate {
    var stop: (() async -> Void)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let stop else { return .terminateNow }
        Task {
            await stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private struct Workbench: View {
    @ObservedObject var model: LabModel
    @StateObject private var settings = Settings()

    private final class Settings: ObservableObject {
        @Published var tab = WorkspaceTab.circuits
        @Published var preset = false
        @Published var uart = 1
        @Published var view = Detail.firmware
        @Published var duration = 60
        @Published var inspector = true
    }

    enum Detail: String, CaseIterable, Identifiable {
        case inputs = "外接模块", registers = "寄存器", clocks = "时钟", firmware = "固件", log = "日志"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Header(model: model)
            if let error = model.errorText { errorBar(error) }
            GeometryReader{g in
                HStack(spacing:0){
                    if !model.detached{
                        BoardDock(model:model).frame(width:(g.size.width-1)/2)
                        Rectangle().fill(Color.black.opacity(0.15)).frame(width:1)
                    }
                    VStack(spacing:0){
                        HStack(spacing:4){
                            ForEach(WorkspaceTab.allCases){t in
                                Button{settings.tab=t}label:{Label(t.rawValue,systemImage:t.icon).font(.callout.weight(.semibold))
                                        .frame(maxWidth:.infinity).padding(.vertical,8)
                                        .foregroundStyle(settings.tab==t ? .white : Studio.ink)
                                        .background(settings.tab==t ? Studio.accent : Color.clear,in:RoundedRectangle(cornerRadius:7))}
                                    .buttonStyle(.plain)
                            }
                        }.padding(8).background(Color.white)
                        Divider()
                        switch settings.tab {
                        case .circuits:CircuitsPane(model:model)
                        case .modules:
                            Picker("模块来源",selection:$settings.preset){Text("我的模块").tag(false);Text("课程配件").tag(true)}
                                .pickerStyle(.segmented).labelsHidden().padding(12)
                            if settings.preset{inputs}else{ModuleRack(model:model)}
                        case .serial:
                            Picker("串口",selection:$settings.uart){Text("USART1 · CH340").tag(1);Text("USART2 · 扩展口").tag(2)}
                                .pickerStyle(.segmented).labelsHidden().padding(12)
                            SerialPane(model:model,uart:settings.uart).id(settings.uart)
                        case .debug:details
                        case .instruments: InstrumentsView(lab: model, instrument: model.instruments)
                        }
                        Spacer(minLength:0)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Studio.paper)
                }
            }
        }.onChange(of: model.instrumentFocus) { _, _ in settings.tab = .instruments }.onChange(of:model.circuitFocus){_,_ in settings.tab = .circuits}.onChange(of:model.moduleFocus){_,_ in settings.tab = .modules;settings.preset=false}.tint(Studio.accent).preferredColorScheme(.light)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard !model.busy, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { value, _ in
                if let url = value { Task { @MainActor in model.importFirmware(url) } }
            }
            return true
        }
    }

    private func errorBar(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(error).font(.caption).lineLimit(4).textSelection(.enabled)
            Spacer(minLength: 8)
            Button(action: model.dismissError) { Image(systemName: "xmark") }
                .buttonStyle(.plain).help("关闭提示")
        }
        .padding(11)
        .background(Color.orange.opacity(0.09))
    }

    private var details: some View {
        VStack(spacing: 0) {
            Picker("检查器", selection: $settings.view) {
                ForEach(Detail.allCases.filter{$0 != .inputs}) { option in Text(option.rawValue).tag(option) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Divider()
            switch settings.view {
            case .inputs: inputs
            case .registers: RegisterPane(model: model)
            case .clocks: clocks
            case .firmware: firmware
            case .log: log
            }
        }
    }

    private var inputs: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(model.sensors.indices, id: \.self) { i in
                    let item = model.sensors[i]
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(item.label).font(.subheadline.weight(.semibold))
                            Spacer()
                            Toggle("接线", isOn: Binding(get: { item.connected }, set: { _ in model.configureSensor(i) }))
                                .toggleStyle(.switch).controlSize(.small).disabled(model.busy)
                        }
                        HStack(spacing: 8) {
                            TextField("GPIO", text: $model.sensors[i].pinText).font(.system(.callout, design: .monospaced))
                                .frame(width: 66).disabled(item.connected || model.busy)
                            Picker("有效电平", selection: $model.sensors[i].activeHigh) {
                                Text("低电平有效").tag(false)
                                Text("高电平有效").tag(true)
                            }
                            .labelsHidden().disabled(item.connected || model.busy)
                        }
                        Toggle(item.activeLabel, isOn: Binding(get: { item.active }, set: { _ in model.toggleSensor(i) }))
                            .disabled(!item.connected || !model.available || model.busy)
                        if item.pin?.description == "PD4" || item.pin?.description == "PD5" {
                            Text("此引脚也连接 TFT 并口。").font(.caption2).foregroundStyle(.secondary)
                        } else if item.pin?.description == "PD2" {
                            Text("此引脚也接板载 TF 卡 CMD。").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("旋转编码器").font(.subheadline.weight(.semibold))
                        Spacer()
                        Toggle("接线", isOn: Binding(get: { model.encoderConnected }, set: { _ in model.connectEncoder() }))
                            .toggleStyle(.switch).controlSize(.small).disabled(model.busy)
                    }
                    Text("CLK PE10 · DT PE11 · SW PE12").font(.caption.monospaced()).foregroundStyle(.secondary)
                    HStack {
                        Button { model.turn(false) } label: { Label("逆时针", systemImage: "arrow.counterclockwise") }
                        Button { model.turn(true) } label: { Label("顺时针", systemImage: "arrow.clockwise") }
                    }
                    .disabled(!model.encoderConnected || !model.available || model.busy)
                    Toggle("按住 SW", isOn: Binding(get: { model.encoderSwitch }, set: { _ in model.pressEncoder() }))
                        .disabled(!model.encoderConnected || !model.available || model.busy)
                    Text("PE10–PE12 与 TFT 数据线共用。").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            }
            .padding(12)
        }
    }

    private var firmware: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let file = model.firmware {
                    Text(file.url.lastPathComponent).font(.headline)
                    item("ELF 入口", hex(file.entry))
                    item("复位向量", hex(file.resetVector))
                    item("初始 MSP", hex(file.stackPointer))
                    item("向量表", hex(file.vectorAddress))
                    item("加载字节", "\(file.loadBytes)")
                    item("符号表", file.hasSymbols ? "存在" : "未发现")
                    item("当前 PC", model.snapshot.map { hex($0.pc) } ?? "—")
                    Divider()
                    item("Flash", "1 MiB")
                    item("SRAM / CCM", "128 KiB / 64 KiB")
                } else { Text("选择 Keil 工程 Objects 目录中的 AXF 文件。").foregroundStyle(.secondary) }
                Divider()
                Text("Renode").font(.headline)
                if let install = model.install {
                    Text(install.executable.path).font(.caption.monospaced()).textSelection(.enabled)
                }
                if let version = model.engineVersion { Text(version).font(.caption.monospaced()) }
                Button("选择 Renode…", action: model.chooseEngine).disabled(model.busy || model.available)
                Link("Renode 官方下载", destination: URL(string: "https://github.com/renode/renode/releases")!)
            }
            .padding(14)
        }
    }

    private var clocks: some View {
        let clocks = model.registers[0x40023808].flatMap { cfgr in
            model.registers[0x40023804].map { pll in ClockTree(configuration: cfgr, pll: pll) }
        }
        return VStack(alignment: .leading, spacing: 11) {
            Text("寄存器计算值").font(.headline)
            item("HSE", "25 MHz")
            item("LSE", "32.768 kHz")
            Divider()
            item("SYSCLK", mhz(clocks?.system))
            item("HCLK", mhz(clocks?.ahb))
            item("PCLK1", mhz(clocks?.apb1))
            item("PCLK2", mhz(clocks?.apb2))
            Text("以上结果由 RCC 寄存器推导。Renode 的时钟和定时器精度取决于所选外设模型。")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(14)
    }

    private func mhz(_ hz: UInt32?) -> String {
        hz.map { String(format: "%.3g MHz", Double($0) / 1_000_000) } ?? "—"
    }

    private func item(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospaced().textSelection(.enabled)
        }
        .font(.callout)
    }

    private var log: some View {
        ScrollView {
            Text(model.outputLog.isEmpty ? "暂无仿真记录" : model.outputLog.joined(separator: "\n\n"))
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(12)
        }
    }
}

private struct Header: View {
    @ObservedObject var model: LabModel
    @Environment(\.openWindow) var openWindow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cpu.fill").font(.title2.weight(.medium)).foregroundStyle(Studio.accent)
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text("F407  电路工作台").font(.system(size:19,weight:.bold,design:.rounded))
                Text(model.firmware?.url.lastPathComponent ?? Board.name)
                    .font(.caption.monospaced()).lineLimit(1).foregroundStyle(.secondary)
            }
            .frame(minWidth: 140, alignment: .leading)
            Spacer(minLength: 5)
            if model.firmware == nil,let example=Bundle.main.url(forResource:"board-fixture",withExtension:"elf"){
                Menu("示例固件"){
                    if let analog = Bundle.main.url(forResource: "analog-demo", withExtension: "elf") {
                        Button("光敏与 MQ-2（ADC1 扫描）") { model.importFirmware(analog) }
                    }
                    if let lesson=Bundle.main.url(forResource:"lesson-demo",withExtension:"elf"){Button("测距、双 RGB 与舵机"){model.importFirmware(lesson)}};Button("按键、串口与编码器"){model.importFirmware(example)};if let demo=Bundle.main.url(forResource:"peripheral-demo",withExtension:"elf"){Button("屏幕、总线与存储"){model.importFirmware(demo)}}}.fixedSize().disabled(model.busy)
            }
            Button(action: model.chooseFirmware) { Label("导入 AXF", systemImage: "square.and.arrow.down") }
                .disabled(model.busy)
            ControlGroup {
                if model.isRunning {
                    Button(action: model.pause) { Image(systemName: "pause.fill") }.help("暂停")
                } else {
                    Button(action: model.run) { Image(systemName: "play.fill") }.help("启动或继续")
                }
                Button(action: model.step) { Image(systemName: "forward.frame") }
                    .disabled(!model.available || model.isRunning).help("单步执行")
                Button { model.load(start: model.isRunning, fresh: true) } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("复位并重新加载固件")
                Button(action: model.stop) { Image(systemName: "stop.fill") }
                    .disabled(!model.available && model.state != .failed).help("停止引擎")
            }
            .disabled(model.busy || model.firmware == nil)
            if model.busy && model.state == .loading {
                ProgressView().controlSize(.small)
            } else {
                Circle().fill(model.isRunning ? Color.green : model.state == .failed ? Color.orange : Color.secondary)
                    .frame(width: 7, height: 7)
            }
            Text(model.state.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if model.detached { Button { openWindow(id:"board-window") } label: { Label("显示开发板",systemImage:"macwindow") } }
        }
        .padding(.horizontal, 17).padding(.vertical, 12).background(Color.white)
    }
}

private struct RegisterPane: View {
    @ObservedObject var model: LabModel
    @StateObject private var fields = Fields()

    private final class Fields: ObservableObject {
        @Published var group = "GPIOC"
        @Published var search = ""
        @Published var selected: UInt32?
    }
    private let groups = ["GPIOA", "GPIOB", "GPIOC", "GPIOD", "GPIOE", "GPIOH", "RCC", "SYSCFG", "EXTI", "USART1", "USART2", "SysTick", "SPI1", "SPI2", "I2C1", "I2C2", "ADC1", "ADC_COMMON", "SDIO", "RTC", "USBFS"]
    private var rows: [Register] {
        if fields.search.isEmpty { return Register.all.filter { $0.name.hasPrefix(fields.group + "_") } }
        return Register.all.filter { $0.name.localizedCaseInsensitiveContains(fields.search) || hex($0.address).localizedCaseInsensitiveContains(fields.search) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("外设", selection: $fields.group) { ForEach(groups, id: \.self) { Text($0) } }
                    .labelsHidden().frame(width: 100)
                TextField("搜索名称或地址", text: $fields.search)
                Button { model.inspect(rows) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!model.available || model.busy || rows.isEmpty)
                    .help("读取当前所列寄存器")
            }
            List(rows, selection: $fields.selected) { register in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(register.name).font(.caption.weight(.medium).monospaced())
                        Text(hex(register.address)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(model.registers[register.address].map(hex) ?? "—").font(.caption.monospaced())
                }
                .tag(register.address)
            }
            .listStyle(.plain)
            if let selected = fields.selected, let register = Register.all.first(where: { $0.address == selected }) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(register.description).font(.caption)
                    if let value = model.registers[selected] {
                        let binary = String(value, radix: 2)
                        let padded = String(repeating: "0", count: 32 - binary.count) + binary
                        Text(padded).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("只读。为避免改变固件状态，USART_SR、USART_DR 和 SysTick_CTRL 不在读取列表。")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
    }
}

struct SerialPane: View {
    @ObservedObject var model: LabModel
    let uart: Int
    @StateObject private var fields = Fields()

    private final class Fields: ObservableObject {
        @Published var command = ""
        @Published var hexMode = false
        @Published var showHex = false
        @Published var ending = LineEnding.none
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("USART\(uart)").font(.subheadline.weight(.semibold).monospaced())
                    Text(uart == 1 ? "TX PA9 · RX PA10" : "TX PA2 · RX PA3").font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Text("RX \(model.received[uart - 1]) · TX \(model.sent[uart - 1])")
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                Toggle("HEX", isOn: $fields.showHex).toggleStyle(.button).controlSize(.small).help("以 HEX 查看接收字节")
                Button { model.exportSerial(uart) } label: { Image(systemName: "square.and.arrow.up") }
                    .help("导出已缓冲的原始接收字节")
                Button { model.clearSerial(uart) } label: { Image(systemName: "trash") }.help("清空串口显示")
            }
            .buttonStyle(.borderless)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(display).font(.caption.monospaced()).textSelection(.enabled)
                            .foregroundStyle(model.serial[uart - 1].isEmpty ? .secondary : .primary)
                        Color.clear.frame(height: 1).id("serial-end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: model.received[uart - 1]) { _, _ in reader.scrollTo("serial-end", anchor: .bottom) }
            }
            HStack {
                TextField(fields.hexMode ? "HEX 字节，例如 4C 45 44 31" : "输入要发送的内容", text: $fields.command).onSubmit(send)
                Toggle("HEX", isOn: $fields.hexMode).toggleStyle(.button).controlSize(.small).help("以 HEX 解析发送内容")
                Picker("换行", selection: $fields.ending) { ForEach(LineEnding.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 78)
                Button("发送", action: send).disabled(!model.isRunning || model.busy || (fields.command.isEmpty && fields.ending == .none))
            }
        }
        .padding(10)
    }

    private var display: String {
        let bytes = model.serial[uart - 1]
        if bytes.isEmpty { return "等待固件输出" }
        if fields.showHex { return bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }
        return decodeSerialText(bytes)
    }

    private func send() {
        guard model.isRunning, !model.busy else { return }
        model.send(fields.command, uart: uart, hexMode: fields.hexMode, ending: fields.ending)
    }
}
