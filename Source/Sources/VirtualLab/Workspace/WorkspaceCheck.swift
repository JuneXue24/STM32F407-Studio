import SwiftUI
import WebKit
import LabCore

// Run from the signed application so Bundle and WKWebView use production resources.
@MainActor
func checkWorkspace(_ model: LabModel, open: OpenWindowAction) async {
    guard let theme = ProcessInfo.processInfo.environment["STUDIO_UI_CHECK"] else { return }
    let savedAppearance = UserDefaults.standard.string(forKey: "appearance")
    print("UI_CHECK_START " + theme)
    NSApp.activate()
    try? await Task.sleep(for: .milliseconds(500))
    func check(_ value: Bool, _ name: String) {
        if !value { print("UI_CHECK_FAILED \(name) wires=\(model.checkedWires) \(model.errorText ?? "")"); exit(1) }
        print("UI_CHECK \(name)")
    }
    func waitUntil(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
    model.layout(.linked)
    model.select(.modules)
    model.showPins = true
    let ready = await waitUntil { model.boardReady || model.errorText != nil }
    check(ready && model.boardReady && model.errorText == nil, "加载三维模型和排针图层")
    let originalModules = model.modules
    let previousSelection = model.selectedModule
    let rgb = ModuleSpec.template(.rgb), servo = ModuleSpec.template(.servo)
    model.modules = [rgb, servo]
    model.selectedModule = rgb.id
    model.showJumpers = true
    check(await waitUntil { model.checkedWires == "R=PD12,G=PD13,B=PD14" }, "杜邦线 RGB 三路投影")
    model.cameraAction = "背面"
    model.cameraRevision += 1
    let rotated = await waitUntil { model.savedCamera?.contains("back") == true }
    check(rotated, "三维视角桥接")
    model.selectedModule = servo.id
    check(await waitUntil { model.checkedWires == "PWM=PB10" }, "杜邦线背面切换舵机")
    model.modules = [rgb]
    check(model.jumperModule?.id == rgb.id, "断开舵机后自动选择 RGB")
    // Projection reports only on-screen pins. Restore the front before checking all three.
    model.cameraAction = "正面"
    model.cameraRevision += 1
    check(await waitUntil { model.savedCamera?.contains("front") == true }, "恢复正面视角")
    check(await waitUntil { model.checkedWires == "R=PD12,G=PD13,B=PD14" }, "杜邦线断开后回到已接入模块")
    model.showJumpers = false
    check(await waitUntil { model.checkedWires.isEmpty }, "关闭杜邦线")
    model.locateRegister(Pin("PD12")!)
    check(await waitUntil { model.watchedRegister?.address == 0x40020c00 }, "PD12 联动 GPIOD_MODER")
    model.locateRegister(Pin("PB10")!)
    check(await waitUntil { model.watchedRegister?.address == 0x40020400 }, "PB10 切换 GPIOB_MODER")
    model.select(.modules)
    check(await waitUntil { model.watchedRegister == nil }, "离开寄存器页停止跟踪")
    model.modules = originalModules
    model.selectedModule = previousSelection
    for item in Example.allCases {
        let files = item.files
        let json = Bundle.main.url(forResource: files.1, withExtension: "json", subdirectory: "Modules")
        let elf = Bundle.main.url(forResource: files.0, withExtension: "elf")
        do {
            guard let json, let elf else { throw LabFailure("缺少实验资源") }
            let modules = try ModuleMigration.decode(Data(contentsOf: json))
            _ = try Firmware(url: elf)
            _ = try AnalysisPreset.example(item).settings(for: modules, current: InstrumentSettings())
        } catch { check(false, item.rawValue + " " + error.localizedDescription) }
    }
    check(true, "内置实验固件、接线和预设")
    for mode in [ScopeMode.spectrum, .xy] {
        let plot = ScopeAnalysisView(frame: .analysisFixture(), window: 0...10_000_000, mode: mode,
                                     x: TraceSource.pins[0], y: TraceSource.pins[1],
                                     theme: .daylight, ink: .blue, fullBand: false)
        let renderer = ImageRenderer(content: plot.frame(width: 640, height: 320))
        check(renderer.cgImage != nil, "渲染 " + mode.rawValue)
    }
    check(InstrumentModel.checkFrameNavigation(), "帧列表缩放、游标定位和模式切换")
    for palette in WaveTheme.allCases {
        check(checkPlot(palette, scope: true), "示波器像素 " + palette.rawValue)
        check(checkPlot(palette, scope: false), "逻辑分析仪像素 " + palette.rawValue)
    }
    let window = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
    check(window != nil, "主窗口")
    for layout in WorkspaceLayout.allCases {
        model.layout(layout)
        window?.setContentSize(layout == .linked ? NSSize(width: 1320, height: 810) : NSSize(width: 850, height: 640))
        let tabs: [WorkspaceTab] = layout == .focus ? [.instruments] : WorkspaceTab.allCases
        for tab in tabs {
            model.select(tab)
            try? await Task.sleep(for: .milliseconds(180))
            window?.contentView?.layoutSubtreeIfNeeded()
            check(model.page == tab && model.errorText == nil, layout.rawValue + " " + tab.rawValue)
        }
    }
    model.layout(.linked)
    model.select(.debug)
    model.serialDock = true
    model.terminals[0].command = "LED1 ON"
    model.terminals[1].showHex = true
    model.terminals[0].codec = .gbk
    for width in [810, 1320] {
        window?.setContentSize(NSSize(width: width, height: 650))
        for tab in [WorkspaceTab.debug, .serial] {
            model.select(tab)
            try? await Task.sleep(for: .milliseconds(200))
            window?.contentView?.layoutSubtreeIfNeeded()
            check(Set(model.visibleTerminals.values) == [1, 2], "两路终端同时出现")
            check(model.page == tab && model.terminals[0].command == "LED1 ON"
                  && !model.terminals[0].showHex && model.terminals[1].showHex
                  && model.terminals[0].codec == .gbk && model.terminals[1].codec == .automatic
                  && model.terminals[1].command.isEmpty, "双串口独立输入及显示偏好")
        }
        model.closeSerial()
        check(model.page == .debug && model.serialDock, "返回寄存器并保留串口栏")
    }
    model.serialLog = [[SerialEntry(outgoing: false, data: Data([65]))],
                       [SerialEntry(outgoing: false, data: Data([90]))]]
    model.clearSerial(1)
    check(model.serialLog[0].isEmpty && model.serialLog[1].first?.data == Data([90]), "单路清屏")
    model.serialDock = false
    model.layout(.focus)
    open(id: "board-window")
    open(id: "instrument-window")
    let windowsReady = await waitUntil { model.detached && model.instruments.visible >= 2 }
    check(windowsReady, "独立板卡及仪器窗口")
    open(id: "generator-window")
    check(await waitUntil { model.instruments.generatorVisible }, "独立信号发生器窗口")
    open(id: "debug-window")
    check(await waitUntil { model.debugWindowVisible }, "独立源码调试窗口")
    model.debugBreakpoints = [0x08000200]
    let watch = DebugWatch(name: "sum", address: 0x20000004)
    model.debugConditions[0x08000200] = DebugCondition(watch: watch, comparison: .equal, threshold: 12)
    model.debugBreakpoints.removeAll()
    check(model.debugConditions.isEmpty, "移除断点同步清除条件")
    open(id: "nor-window")
    check(await waitUntil { model.norWindowVisible }, "W25Q64 页面与 SPI 事务窗口")
    check(NORWindow.checkRendering(), "W25Q64 字节矩阵、回绕事务与逐位时序")
    open(id: "eeprom-window")
    check(await waitUntil { model.eepromWindowVisible }, "AT24C02 独立窗口")
    check(EEPROMWindow.checkRendering(), "AT24C02 第九拍应答时序")
    let edit = ImageEditSheet(model: model, chip: .eeprom, folder: model.mediaFolder,
                              original: Data(repeating: 65, count: 256), start: 0)
    let serialCheck = SerialCheckSheet(uart: 1, data: Data([65,66]), received: 2)
    check(ImageRenderer(content: edit).cgImage != nil && ImageRenderer(content: serialCheck).cgImage != nil,
          "HEX 编辑与串口校验窗口")
    guard let storageWindow = await checkSmartLockMenu() else {
        check(false, "F401 菜单、窗口复用或尺寸切换")
        return
    }
    check(true, "F401 仿真菜单、窗口复用与尺寸切换")
    let bench = model.smartLock
    do {
        try await checkSmartLockNativeModels(parent: storageWindow)
        check(true, "F401 输入预设、启动对照、语音事件与 FreeRTOS 教学跟踪")
    } catch { check(false, error.localizedDescription) }
    guard let comparison = await checkSmartLockMenu(itemTitle: "F401 启动对照…",
                                                     windowTitle: "F401 启动对照 · SmartLock"),
          let fingerTool = await checkSmartLockMenu(itemTitle: "F401 MG200 指纹…",
                                                    windowTitle: "F401 MG200 指纹 · SmartLock") else {
        check(false, "F401 启动对照与指纹窗口复用")
        return
    }
    do {
        try await checkSmartLockSequence(bench)
        check(true, "F401 输入时间轴回放与边界")
    } catch { check(false, error.localizedDescription) }
    bench.sequence = .example
    var progress = PracticeProgress()
    check(progress.completed.isEmpty && progress.moduleCount == 0, "分步进度初始为空")
    for item in PracticeOutcome.allCases { progress.record(item) }
    progress.record(.reader)
    check(progress.moduleCount == 4 && progress.completed.count == 7 &&
          progress.count(.voice) == 4 && progress.completed.first == .reader, "分步进度按类别去重并更新最近项")
    for title in ["分步练习进度", "GPIO 复用", "MFRC522 读卡", "触摸键盘", "输入时间轴", "FreeRTOS 观察"] {
        guard let tool = await checkSmartLockMenu(itemTitle: "F401 " + title + "…",
                                                 windowTitle: "F401 " + title + " · SmartLock") else {
            check(false, "F401 " + title + "菜单、窗口复用或缩放")
            return
        }
        tool.performClose(nil)
        check(await waitUntil { !tool.isVisible }, "F401 " + title + "窗口关闭")
    }
    bench.open(.signals(.switching))
    check(await waitUntil { !bench.busy } && bench.probe == .signals(.switching)
          && bench.observeIO && bench.result == nil, "F401 复用自检启用只读观测")
    check(bench.sequence.steps.count == 6 && bench.sequence.cursor == 0 && !bench.prepareInputStep(),
          "F401 输入时间轴跨窗口保留与错配拒绝")
    bench.sequence = SmartLockInputSequence()
    if let path = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_PROBE_RENODE"] {
        do {
            let install = try RenodeInstallation(url: URL(fileURLWithPath: path))
            let group = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_PROBE"] ?? "mux"
            try await checkSmartLockProbeHistory(bench, install: install, group: group)
            if group == "keys", ProcessInfo.processInfo.environment["STUDIO_CHECK_PRACTICE_COPY"] == "1" {
                try await checkPracticeCopies(bench, install: install)
            }
            check(true, "F401 原生探针联测 · " + group)
        } catch { check(false, "F401 原生探针联测 · " + error.localizedDescription) }
    }
    bench.open(.mg200)
    check(await waitUntil { !bench.busy } && bench.probe == .mg200 && bench.fingerprint == .normal
          && !bench.observeIO && bench.result == nil, "F401 MG200 载入时清除复用选项")
    bench.startupImport.load(nil)
    let fingerPlan = bench.bootPlan
    bench.boots.record(fingerPlan, status: "界面自检合成数据", hasIssue: false, fields: [:])
    bench.boots.pinLatest()
    bench.fingerprint = .checksum
    check(bench.bootPlan.changes(from: fingerPlan) == ["MG200"] && bench.boots.reference?.plan == fingerPlan,
          "F401 待用指纹预设不改变基准")

    bench.boots.record(bench.bootPlan, status: "界面自检合成数据", hasIssue: true, fields: [:])
    if let current = bench.boots.latest {
        let grid = SmartLockComparisonGrid(reference: bench.boots.reference, current: current,
                                           section: .parameters, changesOnly: true)
        check(comparison.isVisible && fingerTool.isVisible && model.smartLock === bench
              && ImageRenderer(content: grid.frame(width: 472, height: 260)).cgImage != nil,
              "F401 双窗口共用控制器及参数变化表")
    } else { check(false, "F401 缺少合成对照数据") }
    fingerTool.performClose(nil)
    check(await waitUntil { !fingerTool.isVisible } && comparison.isVisible
          && bench.boots.reference?.plan == fingerPlan, "F401 关闭指纹窗口保留对照基准")
    bench.open(.rc522)
    check(await waitUntil { !bench.busy } && bench.probe == .rc522 && bench.reader == .card
          && bench.boots.reference == nil && bench.boots.latest == nil
          && bench.fingerprint == .off && bench.result == nil, "F401 固定卡自检清除指纹场景")
    check(bench.startupImport.example && bench.startupImport.table?.rows.count == 6,
          "F401 更换固件保留独立入口表")
    bench.startupImport.clear()
    comparison.performClose(nil)
    check(await waitUntil { !comparison.isVisible }, "F401 关闭启动对照窗口")
    bench.reader = .absent
    bench.open(.keypad)
    check(await waitUntil { !bench.busy } && bench.probe == .keypad && bench.keypad == .sweep
          && bench.reader == .off && !bench.key1 && bench.result == nil, "F401 键盘自检清除读卡场景")
    bench.keypad = .lesson
    guard let voiceWindow = await checkSmartLockMenu(itemTitle: "F401 语音观察…", windowTitle: "F401 语音观察 · SmartLock")
    else {
        check(false, "F401 语音观察菜单、窗口复用或缩放")
        return
    }
    check(true, "F401 语音观察菜单、窗口复用与缩放")
    do {
        try checkStartupImport()
        check(true, "F401 无效入口表不替换上一份摘要")
        let table = try SmartLockStartupView.sample()
        let grid = SmartLockStartupGrid(table: table).frame(width: 560, height: 312)
        check(table.rows.count == 6 && ImageRenderer(content: grid).cgImage != nil, "F401 入口表合成示例")
        let compare = SmartLockStartupGrid.compare
        check(compare("0.419", "0.420") == "−0.001" && compare("0.421", "0.420") == "+0.001" &&
              compare("0.000", "0.000") == "0.000" && compare("1050.000", "0.000") == "+1050.000",
              "入口差值保留微秒精度")
        check(compare("无符号", "0.400") == "无符号" && compare("未命中", "0.400") == "未命中" &&
              compare("0.400", "无符号") == "已命中，基准无符号" &&
              compare("0.400", "未命中") == "已命中，基准未命中", "入口缺测不按零处理")
        for row in table.rows {
            let relative = SmartLockStartupGrid(table: table, referenceID: row.id).frame(width: 520, height: 312)
            check(ImageRenderer(content: relative).cgImage != nil, "入口表对照 · " + row.id)
        }
    } catch { check(false, "F401 入口表解析") }
    bench.open(.voice)
    check(await waitUntil { !bench.busy } && bench.probe == .voice && bench.voice == .normal
          && bench.keypad == .off && bench.result == nil, "F401 语音自检载入")
    if let path = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_VOICE_RENODE"] {
        do {
            let install = try RenodeInstallation(url: URL(fileURLWithPath: path))
            for mode in [NV400Mode.normal, .inverted, .stuck, .silent] {
                bench.sequence.append(.voice(mode), delay: 250)
                guard bench.prepareInputStep(), bench.voice == mode else { throw LabFailure("时间轴语音输入错误") }
                bench.run(install)
                guard await waitUntil({ !bench.busy }), bench.boots.failure == nil,
                      let run = bench.result, run.voice?.mode == mode else {
                    throw LabFailure("未取得本次 NV400F 启动结果")
                }
                try run.validateVoice()
                guard let feedback = run.voice else { throw LabFailure("缺少反馈") }
                let summary = SmartLockBusyReview(feedback, entries: run.taskObservations)
                let closed = feedback.events.filter { $0.kind == .finish }.count
                check(abs(summary.durationNS - Int64(closed) * 80_000_000) <= Int64(closed) * 1_000, "F401 BUSY 完整时长")
                let view = SmartLockVoiceReadout(run: run, probe: true).frame(width: 472, height: 420)
                check(ImageRenderer(content: view).cgImage != nil, "F401 NV400F 反馈与命令 · " + mode.rawValue)
                let lastBoot = bench.boots.latest?.number ?? 0
                if mode == .normal {
                    bench.startVoiceSteps(install)
                    guard await waitUntil({ bench.inputStep == 0 || !bench.busy }), let session = bench.lesson else {
                        throw LabFailure(bench.message)
                    }
                    session.cancel()
                    guard await waitUntil({ !bench.busy }), bench.boots.latest?.number == lastBoot,
                          bench.boots.failure?.contains("取消") == true, bench.result?.voiceSteps.isEmpty == true
                    else { throw LabFailure("取消观察未保留普通启动报告") }
                }
                bench.startVoiceSteps(install)
                let times = VoiceCheckpoint.times(mode)
                for (index, ms) in times.enumerated() {
                    guard await waitUntil({ bench.inputStep == index || !bench.busy }),
                          let session = bench.lesson, let point = bench.voicePoint,
                          point.sample.milliseconds == ms, point.feedback.mode == mode,
                          !session.submit(index + 1) else { throw LabFailure("未到达语音检查点 · " + bench.message) }
                    print("UI_CHECK 语音暂停", mode.rawValue, point.summary, point.result)
                    bench.confirmInput(index, session: session)
                }
                guard await waitUntil({ !bench.busy }), let guided = bench.result,
                      bench.boots.latest?.number == lastBoot + 1, bench.boots.failure == nil,
                      guided.voiceSteps.count == times.count, guided.samples.map(\.milliseconds) == times + [260],
                      guided.uart1 == run.uart1, guided.voice?.events.map(\.kind) == feedback.events.map(\.kind)
                else { throw LabFailure("分步与普通语音自检不一致 · " + bench.message) }
                try guided.validateVoice()
                guard let category = try PracticeOutcome.validated(guided),
                      bench.progress.observations[category] == guided.samples.map(PracticeProgress.Observation.init)
                else { throw LabFailure("语音分步采样摘要不一致") }
                check(true, "F401 NV400F 分步观察 · " + mode.rawValue)
            }
            bench.sequence = SmartLockInputSequence()
            bench.voice = .normal
            check(bench.progress.count(.voice) == 4 && bench.lastExercise == .silent &&
                  PracticeProgress.Module.voice.categories.allSatisfy { bench.progress.observations[$0]?.isEmpty == false }, "四种语音分步练习独立计数")
            check(bench.result?.voice?.mode == .silent, "F401 语音切换配置不改写上次反馈")
        } catch { check(false, "F401 NV400F 联测 · " + error.localizedDescription) }
    }
    voiceWindow.performClose(nil)
    check(await waitUntil { !voiceWindow.isVisible }, "F401 关闭语音窗口")
    bench.open(.eeprom)
    check(await waitUntil { !bench.busy } && bench.probe == .eeprom && bench.eeprom == .c04
          && !bench.canCutPower && !bench.media.hasCopies, "F401 存储载入 EEPROM 自检")
    bench.eeprom = .protectedC02
    check(SmartLockMedium(bench.eeprom) == .c02 && bench.eeprom.writeProtected,
          "F401 存储切换写保护容量")
    bench.open(.nor)
    check(await waitUntil { !bench.busy } && bench.probe == .nor && bench.eeprom == .off
          && bench.nor == .chip(.w25q64), "F401 存储切换 SPI Flash 自检")
    if let path = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_NOR_RENODE"] {
        do {
            guard ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_RENODE"] == nil
            else { throw LabFailure("请分开运行 EEPROM 和 SPI Flash 联测") }
            let grid = SmartLockStorageGrid(bench: bench, part: .flash(.w25q64))
            check(ImageRenderer(content: grid.frame(width: 472, height: 456)).cgImage != nil,
                  "F401 SPI Flash 扇区导航窄幅渲染")
            try await checkSmartLockNORCPU(bench, renode: URL(fileURLWithPath: path))
            check(true, "F401 SPI Flash 四容量八次启动")
        } catch { check(false, "F401 SPI Flash 联测 · " + error.localizedDescription) }
    } else {
        bench.open(record: .boot)
    }
    check(await waitUntil { !bench.busy } && bench.recordLesson == .boot && bench.eeprom == .c02
          && bench.canCutPower, "F401 开机练习准备")
    do {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try checkSmartLockProject(bench, folder: directory)
        let source = directory.appendingPathComponent("synthetic.bin")
        let copy = directory.appendingPathComponent("copy.bin")
        var sample = Data(repeating: 0xff, count: 256)
        sample[0x20] = 0xa5
        sample[0x21] = 0x5a
        try sample.write(to: source, options: .withoutOverwriting)
        let panels = ProcessInfo.processInfo.environment["STUDIO_CHECK_STORAGE_PANELS"]
        let interactive = panels == "interactive"
        var inputURL = source
        if interactive {
            guard let selected = try checkSmartLockPanel(SmartLockStoragePanels.open(.c02), expected: source, confirm: true)
            else { throw LabFailure("缺少导入路径") }
            inputURL = selected
        }
        bench.readCopy(.c02, from: inputURL)
        check(await waitUntil { !bench.busy } && bench.media[.c02]?.bytes == sample, "F401 导入合成副本")
        for action in [SmartLockRecordLesson.store, .clear] {
            bench.open(record: action)
            check(await waitUntil { !bench.busy } && bench.recordLesson == action
                  && bench.media[.c02]?.bytes == sample, "F401 保留副本 · " + action.rawValue)
        }
        let hexView = SmartLockStorageGrid(bench: bench, part: .c02)
        check(ImageRenderer(content: hexView.frame(width: 472, height: 380)).cgImage != nil,
              "F401 十六进制窗口窄幅渲染")
        bench.media.markReference(.c02)
        try bench.media.editEEPROM(.c02, at: 0x20, hex: "A4")
        check(bench.media.byte(.c02, at: 0x20) == 0xa4 && bench.media.byte(.c02, at: 0x21) == 0x5a,
              "F401 单字节编辑")
        check(bench.media.changes(.c02, containing: 0) == [0x20]
              && bench.media.referenceByte(.c02, at: 0x20) == 0xa5
              && hexView.comparisonSummary == "本屏 64 B 变化 1 处 · 0x000  FF → FF"
              && ImageRenderer(content: hexView.frame(width: 472, height: 436)).cgImage != nil,
              "F401 窄窗显示单字节对照")
        bench.cutEEPROMPower = true
        bench.pulse = true
        check(!bench.canCutPower && !bench.cutEEPROMPower, "F401 掉电与 PA0 互斥")
        bench.pulse = false
        var selectedURL = copy
        if panels == "1" || interactive {
            _ = try checkSmartLockPanel(SmartLockStoragePanels.open(.c02), expected: source, confirm: false)
            check(bench.media.byte(.c02, at: 0x20) == 0xa4 && !bench.busy, "F401 取消导入后保留副本")
            let selected = try checkSmartLockPanel(SmartLockStoragePanels.save(.c02), expected: copy, confirm: interactive)
            check(!FileManager.default.fileExists(atPath: copy.path), "F401 面板不直接写入文件")
            selectedURL = selected ?? copy
        }
        bench.saveCopy(.c02, to: selectedURL)
        let saved = await waitUntil { !bench.busy }
        let snapshot = try Data(contentsOf: copy)
        let original = try Data(contentsOf: source)
        var edited = sample
        edited[0x20] = 0xa4
        check(saved && snapshot == edited && original == sample, "F401 另存副本不改写原文件")
        let truncated = directory.appendingPathComponent("truncated.bin")
        try sample.dropLast().write(to: truncated, options: .withoutOverwriting)
        bench.readCopy(.c02, from: truncated)
        check(await waitUntil { !bench.busy } && bench.media[.c02]?.bytes == edited && bench.message.contains("容量"),
              "F401 拒绝短镜像且保留编辑副本")
        bench.saveCopy(.c02, to: source)
        let refused = await waitUntil { !bench.busy }
        let unchanged = try Data(contentsOf: source)
        check(refused && unchanged == sample && bench.media[.c02]?.bytes == edited, "F401 拒绝覆盖源文件")
        storageWindow.performClose(nil)
        check(await waitUntil { !storageWindow.isVisible }, "F401 关闭存储窗口")
        let reopened = await checkSmartLockMenu()
        check(bench.media.changes(.c02, containing: 0) == [0x20], "F401 重开保留对照")
        check(reopened != nil && bench.media[.c02]?.bytes == edited, "F401 重新打开保留编辑副本")
    } catch { check(false, "F401 存储副本读写 · " + error.localizedDescription) }
    if let path = ProcessInfo.processInfo.environment["STUDIO_SMARTLOCK_RENODE"] {
        do {
            try await checkSmartLockStorageCPU(bench, renode: URL(fileURLWithPath: path))
            let count = bench.eeprom == .c04 ? 9 : 7
            check(true, "F401 窗口与虚拟 CPU \(count) 次冷启动")
        } catch { check(false, "F401 窗口与虚拟 CPU · " + error.localizedDescription) }
    }
    let activePart = SmartLockMedium(bench.eeprom) ?? .c02
    let stored = bench.media[activePart]?.bytes
    let firmware = bench.image?.name
    let mainFirmware = model.firmware?.url
    func showsSmartLock(_ view: NSView) -> Bool {
        if let web = view as? WKWebView, web.url?.lastPathComponent == "BoardViewerSmartLock.html",
           !web.isLoading, !web.isHiddenOrHasHiddenAncestor { return true }
        return view.subviews.contains { showsSmartLock($0) }
    }
    func smartLockVisible() -> Bool {
        NSApp.windows.contains { window in
            guard window.isVisible, let root = window.contentView else { return false }
            return showsSmartLock(root)
        }
    }
    for other in [BoardProfile.mini103, .xyd407] {
        model.switchViewerBoard(nil)
        check(!model.boardReady && model.checkedWires.isEmpty, "F401 清除上一板型就绪标志")
        check(await waitUntil { smartLockVisible() }, "独立板卡窗口显示 F401")
        model.switchViewerBoard(other)
        check(await waitUntil { model.boardReady && !smartLockVisible() }
              && model.viewerBoardProfile == other && !model.inspectingSmartLock,
              "切回三维板型 " + other.rawValue)
        check(bench.image?.name == firmware && bench.media[activePart]?.bytes == stored
              && model.firmware?.url == mainFirmware, "切换板型保留主固件和 F401 副本")
    }
    open(id: "rx-dma-window")
    check(await waitUntil { model.dmaWindowVisible }, "串口 DMA 与 IDLE 窗口")
    check(SerialDMAWindow.checkRendering(), "接收缓冲区、IDLE 时间与 DMA 事件")
    open(id: "rtos-window")
    check(await waitUntil { model.rtosWindowVisible }, "FreeRTOS 任务调度窗口")
    check(Bundle.main.url(forResource: "freertos-demo", withExtension: "elf") != nil, "FreeRTOS 内核示例")
    let taskList = RTOSTaskList(table: .renderingFixture, events: [], state: .constant(nil),
                                search: .constant(""), locate: { _ in })
    check(ImageRenderer(content: taskList.frame(width: 810, height: 368)).cgImage != nil,
          "FreeRTOS 四种状态任务表")
    let stackView = RTOSStackView(report: .renderingFixture, demo: true,
                                  threshold: .constant(25), selected: .constant(nil))
    check(ImageRenderer(content: stackView.frame(width: 960, height: 530)).cgImage != nil,
          "FreeRTOS 任务栈、低余量提醒和地址区间")
    let stats = RTOSRuntimeView(runtime: .renderingFixture, start: .constant(nil),
                                demo: true, stale: false, advance: {}, toggle: {})
    check(ImageRenderer(content: stats.frame(width: 815, height: 470)).cgImage != nil,
          "FreeRTOS CPU 占用率、空闲任务和区间统计")
    let queueView = RTOSQueueView(report: .renderingFixture, selection: .constant(nil),
                                  demo: true, key: { _ in }, timeout: {})
    check(ImageRenderer(content: queueView.frame(width: 815, height: 470)).cgImage != nil,
          "FreeRTOS 消息队列、回绕和发送等待")
    let pointerView = RTOSPointerView(pointers: RTOSStackPointer.renderingFixture)
    check(ImageRenderer(content: pointerView.frame(width: 815, height: 470)).cgImage != nil,
          "FreeRTOS 普通固件保存的栈指针")
    for sampled in [false,true] {
        let addressView = RTOSAddressView(report: .renderingFixture(sampled: sampled),reason: "未解析任务目录",
                                          window: .constant(.standard), sample: {},timeline: {})
        check(ImageRenderer(content: addressView.frame(width: 805,height: 420)).cgImage != nil,
              sampled ? "FreeRTOS 采样地址列表" : "FreeRTOS 当前地址快照")
    }
    let watchView = RTOSTaskWatchView(watch: .renderingFixture, tasks: [], active: true, begin: {})
    check(ImageRenderer(content: watchView.frame(width: 805, height: 365)).cgImage != nil,
          "FreeRTOS PendSV 追踪与同 Tick 切换")
    for timeline in [true, false] {
        let probeView = RTOSProbeView(probe: .renderingFixture, previous: timeline ? .renderingFixture : nil, timeline: timeline, window: .constant(.long), sample: {}, exportComparison: {})
        check(ImageRenderer(content: probeView.frame(width: 815, height: 470)).cgImage != nil,
              timeline ? "FreeRTOS 普通固件采样时间轴" : "FreeRTOS 普通固件 CPU 采样")
    }
    check(Bundle.main.url(forResource: "sync-demo", withExtension: "elf") != nil, "同步实验固件")
    let syncView = RTOSSyncView(report: .renderingFixture, demo: true, key: { _ in }, rearm: {})
    check(ImageRenderer(content: syncView.frame(width: 805, height: 465)).cgImage != nil,
          "FreeRTOS 同步对象、优先级继承、事件位与通知")
    let diagnosis = RTOSDiagnosisView(report: .renderingFixture, demo: true, key: { _ in }, finish: {})
    check(ImageRenderer(content: diagnosis.frame(width: 805, height: 465)).cgImage != nil,
          "FreeRTOS 等待依赖、循环检测与堆分布")
    for mode in [DiagnosisPanel.compare,.heap] {
        let historyView = RTOSHistoryView(history: .renderingFixture,panel: .constant(mode),
                                          start: .constant(nil),end: .constant(nil))
        check(ImageRenderer(content: historyView.frame(width: 805,height: 440)).cgImage != nil,
              "FreeRTOS 诊断历史 · " + mode.rawValue)
    }
    let playback = RTOSPlaybackView(history: .renderingFixture,selection: .constant(nil))
    check(ImageRenderer(content: playback.frame(width: 805,height: 540)).cgImage != nil,
          "FreeRTOS 离线回看与单条导出窗口")
    if let url = RTOSArchiveWindow.example {
        if let history = try? RTOSHistory.open(url) {
            check(history.entries.count == RTOSPlaybackView.steps.count, "离线示例与讲解步数一致")
            for entry in history.entries {
                let page = RTOSPlaybackView(history: history,selection: .constant(entry.id),guided: true)
                check(ImageRenderer(content: page.frame(width: 805,height: 430)).cgImage != nil,
                      "FreeRTOS 内置示例 " + entry.label)
            }
        } else { check(false,"内置诊断记录不可读") }
    }
    let scan = RTOSScanView(rule: .constant(.split),threshold: .constant("7168"),result: nil,run: {})
    check(ImageRenderer(content: scan.frame(width: 804,height: 110)).cgImage != nil,"FreeRTOS 条件暂停控件")
    if let url = Bundle.main.url(forResource: "diagnosis-demo",withExtension: "elf"),
       let image = try? Firmware(url: url) {
        let inspection = RTOSInspectionView(report: RTOSInspection(image))
        check(ImageRenderer(content: inspection.frame(width: 710,height: 490)).cgImage != nil,
              "FreeRTOS 固件符号与调试类型检查")
    } else { check(false,"诊断固件不可读") }
    check(WorkbenchAcceptanceEvaluator.runFullMatrix().allPassed, "Liquid Glass 工作台契约验收")
    check(UserDefaults.standard.string(forKey: "appearance") == savedAppearance, "界面测试不改写用户主题偏好")
    print("UI_CHECK_OK")
    exit(0)
}

// Exercise the same SwiftUI canvas used for PNG export, independently of system appearance.
@MainActor
private func checkPlot(_ theme: WaveTheme, scope: Bool) -> Bool {
    let pin = TraceSource.pins[0]
    var style = ChannelStyle()
    style.color = 1
    let plot = TracePlot(frame: .displayTestPulse(), sources: [pin], window: 0...1000,
                         scope: scope, styles: [pin.id: style], reference: nil, cursors: [],
                         annotations: [], theme: theme)
    let renderer = ImageRenderer(content: plot.frame(width: 480, height: 240))
    renderer.scale = 2
    guard let image = renderer.cgImage else { return false }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let bg = bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB) else { return false }
    if theme == .midnight {
        guard bg.blueComponent < 0.3 else { return false }
    } else if min(bg.redComponent, bg.greenComponent, bg.blueComponent) < 0.98 { return false }
    // Cross the pulse plateau between grid columns, away from the labels.
    for y in 48..<420 {
        guard let c = bitmap.colorAt(x: 505, y: y)?.usingColorSpace(.sRGB) else { continue }
        if theme == .ink {
            if max(c.redComponent, c.greenComponent, c.blueComponent) < 0.1 { return true }
        } else if c.blueComponent - c.redComponent > 0.45 { return true }
    }
    return false
}
