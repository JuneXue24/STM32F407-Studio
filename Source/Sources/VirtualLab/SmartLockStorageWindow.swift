import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

/// A second view of the board's bench. It never creates a Renode session of its own.
struct SmartLockStorageWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @StudioState private var flash = false
    @StudioState private var showLessonHistory = false

    private var part: SmartLockMedium? {
        flash ? SmartLockMedium(bench.nor) : SmartLockMedium(bench.eeprom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("F401 存储", systemImage: "memorychip").font(.title2.bold())
                Spacer()
                Menu("载入固件") {
                    Button("打开教学 AXF / ELF / HEX…") { bench.open() }
                    Button("首次开机练习") { bench.open(record: .boot) }
                    Button("EEPROM 自检") { bench.open(.eeprom) }
                    Button("SPI Flash 自检") { bench.open(.nor) }
                }.fixedSize()
                if let install = model.install {
                    Button("冷启动") { bench.run(install) }.disabled(bench.image == nil)
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
            }
            Text(bench.image?.name ?? "请先载入 F401 教学固件或存储自检。")
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Picker("存储设备", selection: $flash) {
                Text("AT24C02 / C04A").tag(false)
                Text("W25Q 系列").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !flash {
                            PracticeCopyView(bench: bench, install: model.install)
                                .id("practice-copy")
                                .task(id: bench.pendingCopyPage) {
                                    guard bench.pendingCopyPage, !Task.isCancelled else { return }
                                    proxy.scrollTo("practice-copy", anchor: .top)
                                    bench.didShowCopyPage()
                                }
                        }
                        SmartLockBootNotice(bench: bench)
                        if bench.probe == nil && bench.image != nil {
                            projectButtons
                            if let baseline = bench.projectBaseline {
                                projectReview(baseline)
                            }
                            Picker("启动时长", selection: $bench.duration) {
                                ForEach(SmartLockBench.durations, id: \.self) { Text("\($0) ms").tag($0) }
                            }
                        }
                        if let lesson = bench.recordLesson {
                            lessonControls(lesson)
                            experiments
                        }
                        configuration
                        if let part {
                            workingCopy(part)
                            SmartLockStorageGrid(bench: bench, part: part).id(part)
                        } else {
                            Text("当前未接入存储芯片。选择型号后可查看该芯片的工作副本。")
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        Text(bench.probe == nil
                             ? "各型号独立保存到内存。冷启动沿用工作副本。切换固件或退出前请另存，原文件不会自动更新。"
                             : "内置自检每次从空白开始。可另存结果。要导入副本，请先打开教学固件。")
                            .font(.callout).foregroundStyle(.secondary)
                        if bench.result != nil { Text("上次冷启动").font(.headline) }
                        if let report = bench.result?.eeprom { Text(report.summary) }
                        if let cut = bench.result?.eepromCut { Text("EEPROM 掉电 · " + cut.summary) }
                        if let report = bench.result?.nor { Text(report.summary) }
                        if bench.boots.latest?.fields[.storage] != nil {
                            SmartLockBootComparison(bench: bench, section: .storage)
                        }
                        if !bench.mediaReport.isEmpty { Text(bench.mediaReport) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
                }
            }
            Divider()
            HStack {
                if bench.busy { ProgressView().controlSize(.small) }
                Text(bench.message).lineLimit(3).help(bench.message).textSelection(.enabled)
            }
        }
        .padding(18)
        .disabled(bench.busy)
        .overlay {
            if let worker = bench.copyWorker {
                VStack(spacing: 12) {
                    ProgressView(bench.practiceStatus)
                    Button("取消核对") { worker.cancel() }
                }.padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .sheet(isPresented: $showLessonHistory) {
            SmartLockRecordHistoryView(bench: bench)
        }
        .onDisappear { bench.copyWorker?.cancel() }
        .onAppear {
            if bench.pendingCopyPage { flash = false } else { selectProbe() }
        }
        .onChange(of: bench.pendingCopyPage) { _, requested in
            if requested { flash = false }
        }
        .onChange(of: bench.recordLesson) { _, item in if item != nil { flash = false } }
        .onChange(of: bench.probe) { _, _ in selectProbe() }
    }

    private func lessonControls(_ lesson: SmartLockRecordLesson) -> some View {
        GroupBox("首次开机练习") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("下一次操作", selection: Binding(
                    get: { lesson },
                    set: { choice in if choice != lesson { bench.open(record: choice) } }
                )) {
                    ForEach(SmartLockRecordLesson.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }.pickerStyle(.segmented).labelsHidden()
                Text("选择操作后点「冷启动」。切换操作会保留工作副本。清除只改动两项合成记录。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("使用工程工作副本，与分步练习的独立 EEPROM 副本分开。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("查看开机练习历史…") { showLessonHistory = true }
                    .disabled(bench.recordHistory.entries.isEmpty)
                if let snapshot = SmartLockRecordSnapshot(bench.media, mode: bench.eeprom) {
                    Text("未中断时预期 · " + lesson.predict(snapshot, mode: bench.eeprom).label)
                        .font(.callout)
                    Text("当前副本 · " + snapshot.description)
                        .foregroundStyle(snapshot.state == .inconsistent ? Color.orange : Color.primary)
                    Text(String(format: "标志 0x%03X  %02X %02X    记录 0x%03X  %02X %02X",
                                snapshot.flagAddress, snapshot.flag >> 8, snapshot.flag & 255,
                                snapshot.recordAddress, snapshot.record >> 8, snapshot.record & 255))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                } else {
                    Text("当前未接入可用的 EEPROM。").foregroundStyle(.secondary)
                }
                if let run = bench.result {
                    Text("上次冷启动 · " + (run.eeprom?.mode.title ?? "未接入 EEPROM"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(lesson.summary(run)).font(.headline).textSelection(.enabled)
                    if let latest = bench.recordHistory.entries.first, latest.action == lesson {
                        Text(latest.verdict)
                        if let link = latest.continuity { Text(link.summary).font(.caption)
                                .foregroundStyle(link.differenceCount > 0 ? Color.orange : Color.secondary) }
                    }
                }
            }.padding(6)
        }
    }

    private func selectProbe() {
        if bench.probe == .nor { flash = true }
        if bench.probe == .eeprom { flash = false }
    }

    @ViewBuilder private var configuration: some View {
        if flash {
            Picker("下一次冷启动", selection: $bench.nor) {
                ForEach(SmartNORMode.allCases.filter { $0 != .off || bench.probe != .nor }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .nor))
            if bench.cutEEPROMPower { Text("下次冷启动同时模拟 EEPROM 掉电。").foregroundStyle(.orange) }
            Text("U10 具体型号待核。这里只选择模拟容量。").font(.caption)
        } else {
            Picker("下一次冷启动", selection: $bench.eeprom) {
                ForEach(SmartEEPROMMode.allCases.filter { $0 != .off || bench.probe != .eeprom }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .eeprom))
            Toggle("下次冷启动结束时模拟 EEPROM 掉电一次", isOn: $bench.cutEEPROMPower)
                .disabled(!bench.canCutPower)
            Text("掉电会丢弃尚未完成的页写。限教学固件和首次开机练习，需关闭 PA0、手动 PC4 和 KEY1。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func workingCopy(_ part: SmartLockMedium) -> some View {
        let copy = bench.media[part]
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(part.name) · \(part.capacity) B · " + (copy?.origin.rawValue ?? "空白 FF"))
                    .monospacedDigit()
                HStack {
                    Button("导入副本…") { chooseCopy(part) }.disabled(bench.probe != nil)
                    Button("另存副本…") { saveCopy(part) }.disabled(copy == nil)
                    Spacer()
                    Button("恢复空白…") {
                        guard confirmReplace(part) else { return }
                        bench.media.clear(part)
                    }.disabled(copy == nil || bench.probe != nil)
                }
            }.padding(6)
        }
    }

    private func confirmReplace(_ part: SmartLockMedium) -> Bool {
        guard bench.media[part] != nil else { return true }
        let alert = NSAlert()
        alert.messageText = "替换 " + part.name + " 当前工作副本？"
        alert.informativeText = "未另存的更改将丢失。其他型号和原文件不变。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "替换副本")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func chooseCopy(_ part: SmartLockMedium) {
        let panel = SmartLockStoragePanels.open(part)
        guard panel.runModal() == .OK, let url = panel.url, confirmReplace(part) else { return }
        bench.readCopy(part, from: url)
    }

    private func saveCopy(_ part: SmartLockMedium) {
        let panel = SmartLockStoragePanels.save(part)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        bench.saveCopy(part, to: url)
    }
}

@MainActor
enum SmartLockStoragePanels {
    static func open(_ part: SmartLockMedium) -> NSOpenPanel {
        let panel = binaryFilePanel()
        panel.title = "导入 " + part.name + " 教学副本"
        panel.message = "请选择容量为 \(part.capacity) B 的合成 .bin 镜像。仅导入副本。"
        return panel
    }

    static func practice() -> NSOpenPanel {
        let panel = binaryFilePanel()
        panel.title = "选择独立练习副本"
        panel.message = "请选择另存的 256 B 或 512 B 分步练习 .bin 文件。冷启动只读核对。"
        panel.prompt = "回读"
        return panel
    }

    private static func binaryFilePanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        return panel
    }

    static func save(_ part: SmartLockMedium) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.title = "另存工作副本"
        panel.message = "请使用新文件名。已有文件不会被覆盖。"
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.nameFieldStringValue = "SmartLock-" + part.name + ".bin"
        panel.isExtensionHidden = false
        return panel
    }
}


private extension SmartLockStorageWindow {
    var projectButtons: some View {
        HStack {
            Button("另存存储工程…") {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "F401.slstore"
                panel.message = "请选择新文件，保留已有版本。仅保存本地合成副本与接入型号。"
                if panel.runModal() == .OK, let url = panel.url { bench.project(at: url, saving: true) }
            }
            Button("恢复存储工程…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                panel.resolvesAliases = false
                panel.allowedContentTypes = [UTType(filenameExtension: "slstore") ?? .data]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let alert = NSAlert()
                alert.messageText = "恢复全部存储型号？"
                alert.informativeText = "将替换内存副本，清除编辑历史和启动对照。原文件不变。"
                alert.addButton(withTitle: "取消")
                alert.addButton(withTitle: "恢复工程")
                if alert.runModal() == .alertSecondButtonReturn { bench.project(at: url, saving: false) }
            }
        }
    }

    func projectReview(_ baseline: SmartLockProjectBaseline) -> some View {
        DisclosureGroup(baseline.restored ? "恢复工程后核对" : "另存工程后核对") {
            VStack(alignment: .leading, spacing: 6) {
                Text("各型号首次取得采样时，核对传入的完整副本。未保存的型号按全 FF 计算。输入一致不代表程序读取了全部字节。")
                    .foregroundStyle(.secondary)
                if baseline.firstInputs.isEmpty { Text("尚无启动输入。") }
                ForEach(SmartLockProject.parts, id: \.self) { part in
                    if let result = baseline.firstInputs[part] {
                        Text("首次输入 · " + result.summary)
                            .foregroundStyle(result.differences == 0 ? Color.primary : Color.orange)
                    }
                }
                Button("核对当前工作副本") { bench.compareProject() }.disabled(bench.busy)
                if let checks = bench.projectComparison {
                    if checks.isEmpty { Text("工程与工作区均无存储副本。") }
                    ForEach(checks, id: \.part) { result in
                        Text("当前 · " + result.summary)
                            .foregroundStyle(result.differences == 0 ? Color.primary : Color.orange)
                    }
                }
            }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }
    }

    var experiments: some View {
        DisclosureGroup("写周期与异常 · 5 ms 页写模型") {
            VStack(alignment: .leading, spacing: 6) {
                Text("先选操作，再选预设并冷启动。时间从启动起算，写周期从页写开始起算。")
                Menu("设置下次实验") {
                    Button("正常 · 40 ms") { bench.experiment(.normal) }
                    Button("写保护") { bench.experiment(.protect) }
                    Button("无应答") { bench.experiment(.absent) }
                    Button("1 ms 掉电 · 登记时测试") { bench.experiment(.early) }
                    Button("7 ms 掉电 · 清除时测试") { bench.experiment(.late) }
                }.disabled(!bench.canCutPower)
                Text("无应答后从型号菜单重新接入。掉电只执行一次，时长保持至下次修改。")
                if let snap = SmartLockRecordSnapshot(bench.media, mode: bench.eeprom) {
                    switch snap.state {
                    case .blank:
                        Button("准备首次开机 · 初始化默认标志") { bench.prepareLesson(.boot) }
                    case .stored, .initialized:
                        Button("准备恢复默认 · 清除两项记录") { bench.prepareLesson(.clear) }
                        Text("冷启动完成清除后，再准备首次开机并冷启动。其他地址保留。")
                    case .inconsistent:
                        Text("记录异常。请检查标志与记录，或恢复已保存的存储工程。").foregroundStyle(.orange)
                    }
                }
            }.disabled(!bench.canCutPower).font(.callout)
        }
    }
}
