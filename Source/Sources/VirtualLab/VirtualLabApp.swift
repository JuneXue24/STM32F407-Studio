import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct VirtualLabApp: App {
    @NSApplicationDelegateAdaptor(ClosingDelegate.self) private var appDelegate
    @StateObject private var model = LabModel()

    @AppStorage("appearance") private var appearance = "跟随系统"
    private var scheme: ColorScheme? { appearance == "深色" ? .dark : appearance == "浅色" ? .light : nil }

    var body: some Scene {
        Window("STM32F407 Studio", id: "workbench") {
            Workbench(model: model)
                .frame(minWidth: 810, minHeight: 610)
                .preferredColorScheme(scheme)
                .onAppear {
                    appDelegate.stop = { await model.stopForQuit() }
                    model.restoreOnce()
                }
                .onOpenURL { model.openDocument($0) }
        }
        .defaultSize(width: 1320, height: 840)
        .commands { StudioCommands(model: model) }
        Window("开发板 · STM32F407", id: "board-window") {
            BoardDock(model: model, detached: true).frame(minWidth: 430, minHeight: 380)
                .preferredColorScheme(scheme)
                .onAppear { model.detached = true }.onDisappear { model.detached = false }
        }.defaultSize(width: 850, height: 680)
        Window("虚拟仪器 · STM32F407", id: "instrument-window") {
            InstrumentsView(lab: model, instrument: model.instruments, standalone: true)
                .frame(minWidth: 660, minHeight: 550).preferredColorScheme(scheme)
        }.defaultSize(width: 960, height: 680)
        Settings { StudioSettings(model: model).preferredColorScheme(scheme) }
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
    @State private var uart = 1
    @State private var detail = Detail.registers
    @Environment(\.openWindow) private var openWindow

    enum Detail: String, CaseIterable, Identifiable {
        case registers = "寄存器", clocks = "时钟", firmware = "固件", log = "日志"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.errorText { errorBar(error) }
            GeometryReader { proxy in
                let focus = model.workspace.layout == .focus
                let linked = model.workspace.layout == .linked && model.page != .board && !model.detached
                let minimum: CGFloat = linked ? 800 : 440
                let showSidebar = !focus && model.workspace.sidebar && proxy.size.width >= minimum + 196
                let showInspector = !focus && model.workspace.inspector && proxy.size.width >= minimum + 270 + (showSidebar ? 196 : 0)
                HStack(spacing: 0) {
                    if showSidebar { StudioSidebar(model: model).frame(width: 196) }
                    if linked {
                        BoardSplit(model: model) { currentPage }
                    } else { currentPage.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    if showInspector { Divider(); StudioInspector(model: model).frame(width: 268) }
                }
            }
            Divider()
            StudioStatus(model: model, instrument: model.instruments)
        }
        .background(Studio.paper)
        .tint(Studio.accent)
        .navigationTitle(model.projectURL?.deletingPathExtension().lastPathComponent ?? "STM32F407 Studio")
        .navigationSubtitle(model.firmware?.url.lastPathComponent ?? "未导入固件")
        .toolbar { StudioToolbar(model: model) }
        .sheet(isPresented: $model.searching) { ActionSearch(model: model) }
        .onChange(of: model.instrumentFocus) { _, _ in model.select(.instruments) }
        .onChange(of: model.circuitFocus) { _, _ in model.select(.circuits) }
        .onChange(of: model.moduleFocus) { _, _ in model.select(.modules) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard !model.busy, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { value, _ in
                if let url = value { Task { @MainActor in model.openDocument(url) } }
            }
            return true
        }
    }

    @ViewBuilder private var currentPage: some View {
        switch model.page {
        case .board:
            if model.detached {
                Button("显示独立开发板") { openWindow(id: "board-window") }
            } else { BoardDock(model: model) }
        case .circuits: CircuitsPane(model: model)
        case .modules: ModuleRack(model: model)
        case .serial:
            VStack {
                Picker("串口", selection: $uart) {
                    Text("USART1 · CH340").tag(1)
                    Text("USART2 · 扩展口").tag(2)
                }.pickerStyle(.segmented).labelsHidden().padding(10)
                SerialPane(model: model, uart: uart, expanded: true).id(uart)
            }
        case .debug: details
        case .instruments: InstrumentsView(lab: model, instrument: model.instruments)
        case .pins: PinBrowser(model: model, instrument: model.instruments)
        case .project: ProjectPane(model: model)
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
            Picker("检查器", selection: $detail) {
                ForEach(Detail.allCases) { option in Text(option.rawValue).tag(option) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Divider()
            switch detail {
            case .registers: RegisterPane(model: model)
            case .clocks: clocks
            case .firmware: firmware
            case .log: log
            }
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
    var expanded = false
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
