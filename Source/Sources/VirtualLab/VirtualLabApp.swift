import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct VirtualLabApp: App {
    @NSApplicationDelegateAdaptor(ClosingDelegate.self) private var appDelegate
    @StateObject private var model = LabModel()

    @AppStorage("appearance") private var appearance = "跟随系统"
    private var scheme: ColorScheme? {
        // 测试外观仅对本次启动生效，避免覆盖用户的设置。
        let theme = ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] ?? appearance
        return theme == "深色" ? .dark : theme == "浅色" ? .light : nil
    }

    init() {
        if let theme = ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] {
            setvbuf(stdout, nil, _IOLBF, 0)
            print("UI_CHECK_INIT " + theme)
        }
    }

    var body: some Scene {
        Window("STM32F407 Studio", id: "workbench") {
            Workbench(model: model)
                .frame(minWidth: 810, minHeight: 610)
                .preferredColorScheme(scheme)
                .onAppear {
                    appDelegate.stop = {
                        guard model.confirmChanges() else { return false }
                        await model.stopForQuit()
                        return true
                    }
                    if ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] == nil { model.restoreOnce() }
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
        Window("F401 启动对照 · SmartLock", id: "smartlock-boots") {
            SmartLockBootWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 GPIO 复用 · SmartLock", id: "smartlock-mux") {
            SmartLockMuxWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 MG200 指纹 · SmartLock", id: "smartlock-mg200") {
            SmartLockFingerWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 MFRC522 读卡 · SmartLock", id: "smartlock-rc522") {
            SmartLockCardWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 分步练习进度 · SmartLock", id: "smartlock-progress") {
            PracticeProgressWindow(bench: model.smartLock)
                .frame(minWidth: 400, minHeight: 380)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 510, height: 720)
        Window("F401 输入时间轴 · SmartLock", id: "smartlock-sequence") {
            SmartLockSequenceWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 720, height: 680)
        Window("F401 触摸键盘 · SmartLock", id: "smartlock-keypad") {
            SmartLockKeypadWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 FreeRTOS 观察 · SmartLock", id: "smartlock-tasks") {
            SmartLockTasksWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 680, height: 660)
        Window("F401 语音观察 · SmartLock", id: "smartlock-voice") {
            SmartLockVoiceWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 660, height: 670)
        Window("F401 存储 · SmartLock", id: "smartlock-storage") {
            SmartLockStorageWindow(model: model, bench: model.smartLock)
                .frame(minWidth: 520, minHeight: 460)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 660, height: 640)
        Window("虚拟仪器 · STM32F407", id: "instrument-window") {
            InstrumentsView(lab: model, instrument: model.instruments, standalone: true)
                .frame(minWidth: 660, minHeight: 550).preferredColorScheme(scheme)
        }.defaultSize(width: 960, height: 680)
        Window("FreeRTOS 诊断历史", id: "rtos-archive") {
            RTOSArchiveWindow().frame(minWidth: 845,minHeight: 560)
                .preferredColorScheme(scheme)
        }.defaultSize(width: 1050,height: 735)
        Window("FreeRTOS 任务调度", id: "rtos-window") {
            RTOSWindow(model: model).id(model.rtosSessionID)
                .frame(minWidth: 845, minHeight: 560)
                .preferredColorScheme(scheme)
                .onAppear { model.rtosWindowVisible = true }
                .onDisappear { model.rtosWindowVisible = false }
        }.defaultSize(width: 1060, height: 735)
        Window("串口 DMA 与 IDLE", id: "rx-dma-window") {
            SerialDMAWindow(model: model)
                .frame(minWidth: 865, minHeight: 595)
                .preferredColorScheme(scheme)
                .onAppear { model.dmaWindowVisible = true }
                .onDisappear { model.dmaWindowVisible = false }
        }.defaultSize(width: 1020, height: 725)
        Window("AT24C02 页面与 I²C 应答", id: "eeprom-window") {
            EEPROMWindow(model: model).id(model.mediaFolder)
                .frame(minWidth: 955, minHeight: 630)
                .preferredColorScheme(scheme)
                .onAppear { model.eepromWindowVisible = true }
                .onDisappear { model.eepromWindowVisible = false }
        }.defaultSize(width: 1060, height: 770)
        Window("NOR Flash 页面与 SPI 事务", id: "nor-window") {
            NORWindow(model: model).id(model.mediaFolder)
                .frame(minWidth: 1050, minHeight: 665)
                .preferredColorScheme(scheme)
                .onAppear { model.norWindowVisible = true }
                .onDisappear { model.norWindowVisible = false }
        }.defaultSize(width: 1180, height: 785)
        Window("源码调试 · STM32F407", id: "debug-window") {
            FirmwareDebugPane(model: model, standalone: true)
                .frame(minWidth: 900, minHeight: 610)
                .preferredColorScheme(scheme)
                .onAppear { model.debugWindowVisible = true }
                .onDisappear { model.debugWindowVisible = false }
        }.defaultSize(width: 1170, height: 810)
        Window("信号发生器 · STM32F407", id: "generator-window") {
            GeneratorWindow(model: model, instrument: model.instruments).preferredColorScheme(scheme)
        }.defaultSize(width: 500, height: 720)
        Window("数字万用表 · STM32F407", id: "multimeter-window") {
            MultimeterWindow(model: model, instrument: model.instruments).preferredColorScheme(scheme)
        }.defaultSize(width: 540, height: 480)
        Settings { StudioSettings(model: model).preferredColorScheme(scheme) }
    }
}

@MainActor
final class ClosingDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] != nil {
            print("UI_CHECK_LAUNCHED")
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    var stop: (() async -> Bool)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let stop else { return .terminateNow }
        Task {
            let confirmed = await stop()
            sender.reply(toApplicationShouldTerminate: confirmed)
        }
        return .terminateLater
    }
}

private struct Workbench: View {
    @ObservedObject var model: LabModel
    @AppStorage("consoleHeight") private var consoleHeight = 212.0
    @StudioState private var dragOrigin: CGFloat?
    @StudioState private var detail = Detail.registers
    @Environment(\.openWindow) private var openWindow

    enum Detail: String, CaseIterable, Identifiable {
        case debugger = "固件调试", registers = "寄存器", adc = "ADC/DMA", irq = "中断", clocks = "时钟", firmware = "固件", log = "日志"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.errorText { errorBar(error) }
            GeometryReader { proxy in
                let height = min(max(164, CGFloat(consoleHeight)), max(164, proxy.size.height - 372))
                VStack(spacing: 0) {
                    QuickBar(model: model, hasSidebar: showsNavigation(proxy.size.width))
                    workspace(width: proxy.size.width)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.serialDock && model.page != .serial {
                        Capsule().fill(.secondary).frame(width: 36, height: 3)
                            .frame(maxWidth: .infinity).frame(height: 9)
                            .background(Studio.surface).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { event in
                                    if dragOrigin == nil { dragOrigin = height }
                                    consoleHeight = Double(max(164, min(proxy.size.height - 372,
                                        (dragOrigin ?? height) - event.translation.height)))
                                }.onEnded { _ in dragOrigin = nil })
                            .onTapGesture(count: 2) { consoleHeight = 212 }
                            .help("拖动调整串口高度，双击恢复")
                        DualConsole(model: model, docked: true).frame(height: height)
                    }
                }
            }
            Divider()
            StudioStatus(model: model, instrument: model.instruments)
        }
        .background { StudioBackdrop() }
        .tint(Studio.accent)
        .navigationTitle(model.projectURL?.deletingPathExtension().lastPathComponent ?? "STM32F407 Studio")
        .navigationSubtitle(model.firmware?.url.lastPathComponent ?? "未导入固件")
        .task { await checkWorkspace(model, open: openWindow) }
        .sheet(isPresented: $model.searching) { ActionSearch(model: model) }
        .onChange(of: model.debugFocus) { _, _ in detail = .debugger }
        .onChange(of: model.registerFocus) { _, _ in detail = .registers }
        .onChange(of: model.adcFocus) { _, _ in detail = .adc }
        .onChange(of: model.irqFocus) { _, _ in detail = .irq }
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

    private var linked: Bool {
        model.workspace.layout == .linked && !model.detached &&
            ![WorkspaceTab.board, .serial, .instruments].contains(model.page)
    }

    private func showsNavigation(_ width: CGFloat) -> Bool {
        model.workspace.layout != .focus && model.workspace.sidebar && width >= (linked ? 960 : 640)
    }

    private func workspace(width: CGFloat) -> some View {
        let focus = model.workspace.layout == .focus
        let minimum: CGFloat = linked ? 800 : model.page == .instruments ? 620 : 440
        let showSidebar = showsNavigation(width)
        let showInspector = !focus && model.workspace.inspector && width >= minimum + 270 + (showSidebar ? 160 : 0)
        return HStack(spacing: 0) {
            if showSidebar { StudioSidebar(model: model).frame(width: 160) }
            if linked {
                BoardSplit(model: model) { currentPage }
            } else { currentPage.frame(maxWidth: .infinity, maxHeight: .infinity) }
            if showInspector { StudioInspector(model: model).studioGlass(radius: 20).padding(8).frame(width: 270) }
        }
    }

    @ViewBuilder private var currentPage: some View {
        switch model.page {
        case .board:
            if model.detached {
                StudioEmptyState(
                    icon: "cpu",
                    title: "开发板已在独立窗口显示",
                    subtitle: "主窗口与独立窗口共享同一仿真会话，无需额外启动。",
                    actionTitle: "显示独立开发板",
                    action: { openWindow(id: "board-window") }
                )
            } else { BoardDock(model: model) }
        case .circuits: CircuitsPane(model: model)
        case .modules: ModuleRack(model: model)
        case .serial: DualConsole(model: model)
        case .debug: details
        case .instruments: InstrumentsView(lab: model, instrument: model.instruments)
        case .pins: PinBrowser(model: model, instrument: model.instruments)
        case .project: ProjectPane(model: model)
        }
    }

    private func errorBar(_ error: String) -> some View {
        StudioAlertBanner(message: error, dismiss: model.dismissError)
    }

    private var detailPicker: some View {
        Picker("检查器", selection: $detail) {
            ForEach(Detail.allCases) { option in Text(option.rawValue).tag(option) }
        }.labelsHidden()
    }

    private var details: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                detailPicker.pickerStyle(.segmented).fixedSize()
                detailPicker.pickerStyle(.menu)
            }
            .padding(12)
            Divider()
            switch detail {
            case .debugger: FirmwareDebugPane(model: model)
            case .registers: RegisterPane(model: model)
            case .adc: DiagnosticsPane(model: model, interrupts: false)
            case .irq: DiagnosticsPane(model: model, interrupts: true)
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
                } else {
                    StudioEmptyState(
                        icon: "doc.badge.gearshape",
                        title: "尚未加载固件",
                        subtitle: "选择 Keil 工程 Objects 目录中的 AXF 或 ELF 文件。"
                    )
                }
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
        let tree = model.registers[0x40023808].flatMap { cfgr in
            model.registers[0x40023804].map { pll in
                ClockTree(cr: model.registers[0x40023800] ?? ClockTree.resetCR, pllcfgr: pll, cfgr: cfgr)
            }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                Text("RCC 时钟树与 PLL").font(.headline)
                item("HSI / HSE / LSE", "16 MHz / 25 MHz / 32.768 kHz")
                if let tree {
                    item("振荡器状态", "HSI \(tree.hsiState.rawValue) · HSE \(tree.hseState.rawValue) · PLL \(tree.pllState.rawValue)")
                    item("系统时钟源", tree.isSwitching
                         ? "请求 \(tree.requestedSource.label) → 生效 \(tree.effectiveSource.label)"
                         : tree.effectiveSource.label)
                }
                Divider()
                item("SYSCLK", mhz(tree?.system))
                item("HCLK (AHB)", mhz(tree?.ahb))
                item("PCLK1 (APB1)", mhz(tree?.apb1))
                item("PCLK2 (APB2)", mhz(tree?.apb2))
                item("TIM2–7 (APB1)", mhz(tree?.timAPB1))
                item("TIM1 / TIM8 (APB2)", mhz(tree?.timAPB2))
                if let pll48 = tree?.pll48 {
                    item("PLL48CLK (USB/SDIO)", mhz(pll48))
                }
                if let tree {
                    let issues = tree.pll.validationIssues(hseHz: tree.hseHz)
                    if tree.pllState != .off && !issues.isEmpty {
                        Text("PLL 参数告警：" + issues.joined(separator: "；"))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Divider()
                    Text("端点改频能力").font(.subheadline.weight(.semibold))
                    ForEach(tree.endpoints()) { ep in
                        VStack(alignment: .leading, spacing: 2) {
                            item(ep.label, "\(mhz(ep.targetHz)) · \(ep.reclockMode.label)")
                            if let limit = ep.limitation {
                                Text(limit).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("以上结果由 RCC 寄存器推导。无法运行中动态改频的端点（如 SysTick）已标明限制。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(14)
        }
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
