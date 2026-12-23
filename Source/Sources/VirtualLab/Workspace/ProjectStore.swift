import SwiftUI
import LabCore
import UniformTypeIdentifiers

enum Example: String, CaseIterable {
    case gpio = "GPIO · LED 与按键", exti = "EXTI · 传感器与编码器", pwm = "PWM · 双 RGB 与舵机"
    case ranging = "超声波测距", analog = "光敏与 MQ-2（ADC1 扫描）", serial = "USART · 双串口"
    case diagnosis = "FreeRTOS · 反转、死锁与堆"
    case syncLab = "FreeRTOS · 同步与优先级继承"
    case rtos = "FreeRTOS · 任务抢占与延时"
    case transmit = "DMA · K1 排查串口发送"
    case flow = "DMA · 发送、双缓冲与内存复制"
    case rates = "双串口 · 9600 与 115200 对照"
    case idle = "双串口 · DMA 循环接收与 IDLE"
    case dma4 = "ADC1 + DMA2 · Stream4"
    case dma = "ADC1 + DMA2 · 双通道采集"
    case debugger = "C 固件 · 单步与断点"
    case irq = "NVIC · 嵌套中断"
    case protect = "存储器 · 两种写保护对照"
    case ack = "AT24C02 · 应答与随机读"
    case bulk = "W25Q64 · 30,000 B 写入与 RAM 读回"
    case cross = "W25Q64 · 跨页连续读写"
    case erase = "W25Q64 · 软件 SPI 与扇区擦除"
    case pages = "W25Q64 · 整页读写与回绕"
    case nor = "W25Q64 · 写忙与写保护"
    case i2c = "I²C · EEPROM", spi = "SPI · 屏幕、总线与存储"

    var files: (String, String) {
        switch self {
        case .protect: return ("protect-demo", "digital-probe")
        case .ack: return ("ack-demo", "digital-probe")
        case .bulk: return ("bulk-demo", "digital-probe")
        case .cross: return ("cross-demo", "digital-probe")
        case .erase: return ("erase-demo", "digital-probe")
        case .pages: return ("page-demo", "digital-probe")
        case .nor: return ("nor-demo", "digital-probe")
        case .debugger: return ("debug-demo", "digital-probe")
        case .irq: return ("irq-demo", "digital-probe")
        case .gpio: return ("board-fixture", "digital-probe")
        case .exti, .serial: return ("board-fixture", "input-demo")
        case .ranging, .pwm: return ("lesson-demo", "lesson-demo")
        case .diagnosis: return ("diagnosis-demo", "digital-probe")
        case .syncLab: return ("sync-demo", "digital-probe")
        case .rtos: return ("freertos-demo", "digital-probe")
        case .transmit: return ("tx-gate-demo", "digital-probe")
        case .flow: return ("flow-demo", "digital-probe")
        case .rates: return ("rates-demo", "digital-probe")
        case .idle: return ("idle-demo", "digital-probe")
        case .dma4: return ("dma4-demo", "analog-demo")
        case .dma: return ("dma-demo", "analog-demo")
        case .analog: return ("analog-demo", "analog-demo")
        case .spi, .i2c: return ("peripheral-demo", "peripheral-demo")
        }
    }
}

extension LabModel {
    func restoreOnce() {
        guard !restored else { return }
        restored = true
        if UserDefaults.standard.bool(forKey: "restoreProject"), let url = recent.first, firmware == nil { openDocument(url) }
    }

    private func remember(_ url: URL) {
        recent = Array(([url] + recent.filter { $0 != url }).prefix(8))
        UserDefaults.standard.set(recent.map(\.path), forKey: "recentLabs")
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func chooseDocument() {
        let panel = NSOpenPanel()
        panel.title = "打开 AXF、ELF 或实验工程"
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { openDocument(url) }
    }

    func openDocument(_ url: URL) {
        guard !busy else { return }
        guard url.pathExtension.lowercased() == "stm32lab" else { importFirmware(url); return }
        guard canSwitch() else { return }
        do {
            let document: ProjectDocument
            do { document = try ProjectDocument.read(url) }
            catch ProjectError.locateFirmware {
                let panel = NSOpenPanel()
                panel.message = "固件缺失或已更改，请定位原始固件（将核对 SHA-256）。"
                guard panel.runModal() == .OK, let file = panel.url else { return }
                document = try ProjectDocument.read(url, replacement: file)
            }
            apply(document, at: url)
            remember(url)
        } catch { report(error) }
    }

    private func canSwitch() -> Bool {
        guard !busy, !available else { report(LabFailure("请先停止仿真，再切换实验。")); return false }
        guard recoveryError == nil else { select(.modules); return false }
        return confirmChanges()
    }

    func confirmChanges() -> Bool {
        if projectURL == nil && notes.isEmpty && boardNetwork.nodes.isEmpty { return true }
        if let lastSaved, lastSaved == signature() { return true }
        let alert = NSAlert()
        alert.messageText = "是否保存当前实验的配置和备注？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveProject()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func newProject() {
        guard canSwitch() else { return }
        var project = ProjectDocument()
        project.modules = modules.map { var m = $0; m.enabled = false; return m }
        project.workspace.layout = WorkspaceLayout(rawValue: UserDefaults.standard.string(forKey: "defaultLayout") ?? "") ?? .linked
        if project.workspace.layout == .focus { project.workspace.page = WorkspaceTab.instruments.rawValue }
        project.manifest.clock = lessonClock.rawValue
        let buffer = UserDefaults.standard.integer(forKey: "buffer")
        if [32, 64, 128].contains(buffer) {
            project.instruments.scopeConfig.bufferMiB = buffer
            project.instruments.logicConfig.bufferMiB = buffer
        }
        if let url = destination() {
            do { try project.write(to: url, embed: true); apply(project, at: url); remember(url) }
            catch { report(error) }
        }
    }

    func createFromTemplate(_ template: ExperimentTemplate) {
        guard canSwitch() else { return }
        guard let url = destination() else { return }
        do {
            let doc = try ExperimentTemplateCenter.instantiate(template: template, to: url)
            apply(doc, at: url)
            remember(url)
        } catch { report(error) }
    }

    func localWorkspace() {
        guard canSwitch() else { return }
        do {
            var project = ProjectDocument()
            project.modules = try ModuleMigration.load(defaults: .standard)
            project.manifest.clock = UserDefaults.standard.string(forKey: "lesson-clock") ?? LessonClock.course.rawValue
            project.workspace.layout = WorkspaceLayout(rawValue: UserDefaults.standard.string(forKey: "defaultLayout") ?? "") ?? .linked
            if project.workspace.layout == .focus { project.workspace.page = WorkspaceTab.instruments.rawValue }
            apply(project, at: nil)
        } catch { report(error) }
    }

    private func destination() -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (projectURL?.deletingPathExtension().lastPathComponent ?? "新实验") + ".stm32lab"
        if let name = UserDefaults.standard.string(forKey: "projectFolder"), !name.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: name)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.pathExtension.lowercased() == "stm32lab" ? url : url.appendingPathExtension("stm32lab")
    }

    @discardableResult func saveProject(asCopy: Bool = false) -> Bool {
        guard !busy, recoveryError == nil else { return false }
        guard let url = (asCopy ? nil : projectURL) ?? destination() else { return false }
        if available && url != projectURL { report(LabFailure("请先停止仿真，再切换工程存储目录。")); return false }
        let doc = currentDocument()
        do {
            try doc.write(to: url, embed: embedFirmware)
            projectURL = url
            lastSaved = signature()
            remember(url)
            dismissError()
            return true
        } catch { report(error); return false }
    }

    private func signature() -> Data? {
        let doc = currentDocument()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try encoder.encode([encoder.encode(doc.network), encoder.encode(doc.modules), encoder.encode(doc.workspace),
                                       encoder.encode(doc.manifest), encoder.encode(doc.instruments),
                                       encoder.encode(doc.notes), encoder.encode(doc.firmware?.sha256),
                                       encoder.encode(doc.firmware?.url), encoder.encode(embedFirmware)])
        } catch { return nil }
    }

    private func currentDocument() -> ProjectDocument {
        var doc = ProjectDocument()
        doc.network = boardNetwork
        doc.modules = modules
        doc.notes = notes
        doc.workspace = workspace
        doc.workspace.camera = savedCamera
        doc.instruments = instruments.settings
        doc.firmware = firmware
        doc.manifest.clock = lessonClock.rawValue
        doc.manifest.boot = boot
        doc.manifest.battery = battery
        doc.manifest.cardInserted = cardInserted
        doc.manifest.cardSPI = cardSPI
        doc.manifest.sdCapacity = sdCapacity
        doc.manifest.norModel = norModel
        doc.manifest.bridgeTX = bridgeTX
        doc.manifest.bridgeRX = bridgeRX
        doc.manifest.powered = powered
        doc.manifest.shortcuts = shortcuts
        return doc
    }

    private func apply(_ doc: ProjectDocument, at url: URL?) {
        clearSnapshots()
        projectURL = url
        boardNetwork = doc.network
        networkReport = ""
        selectedModule = nil
        firmware = doc.firmware
        state = firmware == nil ? .empty : .chosen
        terminals = [SerialFields(), SerialFields()]
        lastWorkspaceTab = .modules
        lastWorkspaceLayout = nil
        workspace = doc.workspace
        savedCamera = workspace.camera
        cameraAction = "restore"
        cameraRevision += 1
        instruments.settings = doc.instruments
        modules = doc.modules
        notes = doc.notes
        let info = doc.manifest
        embedFirmware = info.externalPath == nil
        lessonClock = LessonClock(rawValue: info.clock) ?? .course
        boot = info.boot
        romURL = nil
        battery = info.battery
        cardInserted = info.cardInserted
        cardSPI = info.cardSPI
        sdCapacity = info.sdCapacity
        norModel = info.norModel
        bridgeTX = info.bridgeTX
        bridgeRX = info.bridgeRX
        powered = info.powered
        shortcuts = info.shortcuts
        lastSaved = url == nil ? nil : signature()
        dismissError()
    }

    func example(_ item: Example) {
        guard canSwitch() else { return }
        do {
            let (elf, json) = item.files
            guard let image = Bundle.main.url(forResource: elf, withExtension: "elf"),
                  let config = Bundle.main.url(forResource: json, withExtension: "json", subdirectory: "Modules")
            else { throw LabFailure("请在打包后的应用中打开示例。") }
            var doc = ProjectDocument()
            doc.modules = try ModuleMigration.decode(Data(contentsOf: config))
            doc.firmware = try Firmware(url: image)
            let serialDMA = [Example.idle, .rates, .flow, .transmit].contains(item)
            doc.workspace.page = ((item == .dma || item == .dma4 || item == .irq || item == .debugger) ? WorkspaceTab.debug : (item == .serial || serialDMA) ? .serial : .modules).rawValue
            doc.notes = item.rawValue
            if item == .bulk || item == .cross || item == .erase || item == .pages || item == .nor || item == .protect { doc.workspace.page = WorkspaceTab.circuits.rawValue }
            if item == .ack { doc.workspace.page = WorkspaceTab.circuits.rawValue }
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("lab.xyd.stm32virtuallab/Examples", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(item.rawValue.replacingOccurrences(of: "/", with: "-") + "-" + String(UUID().uuidString.prefix(8)) + ".stm32lab")
            doc.instruments = try AnalysisPreset.example(item).settings(for: doc.modules, current: doc.instruments)
            if item == .rates { doc.instruments.baud = 9600 }
            if item == .diagnosis {
                doc.workspace.page = WorkspaceTab.debug.rawValue
                doc.notes += "\n载入并推进 25 ms。依次按 K1、K2，每次推进 130 ms 结算 High 等待时间。K3 让 Alpha 和 Beta 互相等待，停止后重新载入可复位。K4 切换堆碎片与回收。"
            }
            if item == .syncLab {
                doc.workspace.page = WorkspaceTab.debug.rawValue
                doc.notes += "\n载入并推进 25 ms，在「同步与通知」按 K1 争锁，观察 Low 的优先级。按 K3、K4 设置位 2 和 6，查看通知与计数。按 K2 释放，再推进 100 ms 重试。"
            }
            if item == .rtos {
                doc.workspace.page = WorkspaceTab.debug.rawValue
                doc.notes += "\n载入后推进 25 ms，查看四个任务的状态。按 K1 唤醒 Beacon，观察 LED3 和剩余 Tick，再推进 50 ms。切到「任务栈」后逐轮按 K1，对比 1、3、5、7 层递归。在「CPU 统计」设为起点、推进 200 ms，按 K2 切换 Logger 负载后重复测量。进入「消息队列」，按 K3 发送、K4 接收，观察队列满与队列空时任务如何等待。"
            }
            if item == .transmit {
                doc.notes += "\n载入并推进 2 ms 后打开发送检查。依次按 K1，观察 DMAT 放行、CH3 模型报错、恢复 CH4 和重新等待。"
            }
            try doc.write(to: url, embed: true)
            apply(doc, at: url)
            if item == .rtos || item == .syncLab || item == .diagnosis { rtosFocus += 1 }
            if serialDMA {
                bridgeTX = true
                dmaPort = 1
                bridgeRX = true
                for port in terminals.prefix(item == .rates ? 2 : 1) where item != .transmit {
                    port.ending = .none
                    port.command = item == .idle ? "01 03 00 00 00 02 C4 0B" : "0123456789ABCDEFGHIJ"
                    port.hexMode = item == .idle
                }
                dmaFocus += 1
            }
            if item == .ack {
                circuit = .memory
                storageChip = .eeprom
                eepromAddress = 0x50
                eepromDelay = true
                eepromWPHigh = false
            }
            if item == .debugger { debugFocus += 1 }
            if item == .dma || item == .dma4 { adcFocus += 1 }
            if item == .irq { irqFocus += 1 }
            if item == .bulk {
                bridgeRX = true
                terminals[0].showHex = true
            }
            if item == .bulk || item == .cross || item == .erase || item == .pages || item == .nor || item == .protect { circuit = .memory; storageChip = .nor }
            remember(url)
        } catch { report(error) }
    }
}

struct ProjectPane: View {
    @ObservedObject var model: LabModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.projectURL?.lastPathComponent ?? "本机工作区").font(.title2.bold())
                HStack {
                    Button("新建…") { model.newProject() }
                    Button("打开…") { model.chooseDocument() }
                    Button("保存") { model.saveProject() }
                    Button("另存为…") { model.saveProject(asCopy: true) }
                }
                BoardNetworkPane(model: model)
                IndustrialPane(model: model)
                Toggle("将主工作台固件副本嵌入工程", isOn: $model.embedFirmware)
                Text("仅保存配置和备注。每个工程使用同目录下独立的 .media 文件夹，另存时从空白介质开始。").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $model.notes).frame(height: 120)
                Button("回到本机模块") { model.localWorkspace() }
                Text("实验模板中心（只读模板 · 复制到用户工程）").font(.headline)
                ForEach(ExperimentTemplateCenter.builtInTemplates, id: \.id) { tpl in
                    Button(tpl.title) { model.createFromTemplate(tpl) }
                }
                Text("内置实验").font(.headline)
                ForEach(Example.allCases, id: \.self) { example in
                    Button(example.rawValue) { model.example(example) }
                }
                Text("最近打开").font(.headline)
                ForEach(model.recent, id: \.self) { url in
                    Button(url.lastPathComponent) { model.openDocument(url) }.help(url.path)
                }
            }.panelCard().padding()
        }
    }
}
