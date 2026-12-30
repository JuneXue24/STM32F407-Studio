import UniformTypeIdentifiers
import AppKit
import LabCore
import SwiftUI

@MainActor
final class SmartLockBench: ObservableObject {
    @Published private(set) var image: SmartLockImage?
    @Published private(set) var progress = PracticeProgress()
    var lastExercise: PracticeOutcome? { progress.completed.first }
    @Published private(set) var copyHistory = PracticeCopyHistory()
    var verifiedCopy: PracticeEEPROM? { copyHistory.latest?.copy }
    @Published private(set) var copyCategory: PracticeOutcome?
    @Published private(set) var pendingCopyPage = false

    var copySource: PracticeOutcome? {
        guard let copyCategory else { return lastExercise }
        return progress.completed.contains(copyCategory) ? copyCategory : nil
    }

    func chooseCopyCategory(_ item: PracticeOutcome?) {
        guard !busy else { return }
        if let item, !progress.completed.contains(item) { return }
        copyCategory = item
    }

    func requestCopyPage(for item: PracticeOutcome? = nil) {
        guard !busy else { return }
        if let item {
            guard progress.completed.contains(item) else { return }
            chooseCopyCategory(item)
        }
        pendingCopyPage = true
    }

    func markCopyExported(_ number: Int) {
        copyHistory.markExported(number)
    }

    func didShowCopyPage() { pendingCopyPage = false }

    var practiceComparison: PracticeComparison? {
        verifiedCopy.map { PracticeComparison(latest: lastExercise, verified: $0.outcome) }
    }

    @Published private(set) var practiceStatus = ""
    @Published private(set) var copyWorker: Task<Data, Error>?

    func verifyCopy(_ copy: PracticeEEPROM, install: RenodeInstallation, write: Bool) {
        guard !busy else { return }
        busy = true
        practiceStatus = write ? "正在写入独立副本并冷启动核对…" : "正在冷启动回读…"
        let worker = Task.detached(priority: .userInitiated) {
            let seed = write ? try copy.checkedBoot(install, writing: true) : copy.bytes
            return try copy.checkedBoot(install, writing: false, seed: seed)
        }
        copyWorker = worker
        Task {
            defer { copyWorker = nil; busy = false }
            do {
                let data = try await worker.value
                guard !worker.isCancelled else { throw CancellationError() }
                let verified = try PracticeEEPROM(bytes: data)
                guard verified == copy else { throw LabFailure("核对结果与所选副本不同。") }
                copyHistory.accept(verified, written: write)
                practiceStatus = write ? "写入及冷启动核对通过，可另存文件。" : "冷启动回读通过，未执行写入。"
            } catch {
                let outcome = worker.isCancelled ? "已取消" : "核对失败 · " + error.localizedDescription
                let retained = copyHistory.latest.map { "保留上次成功的副本 #\($0.number)。" } ?? "尚无已核对副本。"
                practiceStatus = outcome + "。" + retained
            }
        }
    }

    @Published private(set) var savedScript: SmartLockInputSequence?

    func rememberSavedScript(_ snapshot: SmartLockInputSequence) {
        savedScript = snapshot
    }

    var scriptStatus: String {
        if let savedScript {
            return savedScript.steps == sequence.steps ? "与最近完整快照一致" : "有未另存更改"
        }
        return sequence.steps.isEmpty ? "空时间轴" : "仅本次会话"
    }

    private var previousScripts: [SmartLockInputSequence] = []
    private var followingScripts: [SmartLockInputSequence] = []
    private var restoringScript = false
    @Published var sequence = SmartLockInputSequence() {
        didSet {
            guard !restoringScript, oldValue.steps != sequence.steps else { return }
            previousScripts.append(oldValue)
            if previousScripts.count > 32 { previousScripts.removeFirst() }
            followingScripts.removeAll()
        }
    }

    var canUndoScript: Bool { !previousScripts.isEmpty }
    var canRedoScript: Bool { !followingScripts.isEmpty }

    func undoScript() {
        guard let previous = previousScripts.popLast() else { return }
        followingScripts.append(sequence)
        restoringScript = true
        defer { restoringScript = false }
        sequence = previous
    }

    func redoScript() {
        guard let following = followingScripts.popLast() else { return }
        previousScripts.append(sequence)
        restoringScript = true
        defer { restoringScript = false }
        sequence = following
    }

    enum Probe: Equatable {
        case gpio, lcd, voice, nor, eeprom, keypad, rc522, mg200
        case signals(SmartLockSignalProbe)

        var asset: String {
            switch self {
            case .gpio: "SmartLockProbe"
            case .lcd: "SmartLockLCDProbe"
            case .voice: "SmartLockVoiceProbe"
            case .nor: "SmartLockNORProbe"
            case .eeprom: "SmartLockEEPROMProbe"
            case .keypad: "SmartLockKeypadProbe"
            case .rc522: "SmartLockRC522Probe"
            case .mg200: "SmartLockMG200Probe"
            case .signals(let mode): mode.asset
            }
        }
    }

    @Published private(set) var probe: Probe?
    @Published private(set) var recordHistory = SmartLockRecordHistory()
    @Published private(set) var recordLesson: SmartLockRecordLesson?
    @Published var voice = NV400Mode.off {
        didSet { if voice != .off { raisePC4 = false } }
    }
    @Published var nor = SmartNORMode.off
    @Published var eeprom = SmartEEPROMMode.off {
        didSet { if !canCutPower { cutEEPROMPower = false } }
    }
    @Published private(set) var edits: [(SmartLockMedium, SmartLockStorage.Copy?)] = []
    @Published var media = SmartLockStorage() { didSet { edits = []; projectComparison = nil } }
    @Published private(set) var projectBaseline: SmartLockProjectBaseline?
    @Published private(set) var projectComparison: [SmartLockProjectBaseline.Comparison]?
    @Published var cutEEPROMPower = false
    @Published private(set) var mediaReport = ""
    var canCutPower: Bool {
        probe == nil && eeprom.capacity != nil && !pulse && !raisePC4 && !key1
    }
    @Published var keypad = KeypadMode.off
    @Published var reader = RC522Mode.off { didSet { if reader == .off { key1 = false } } }
    @Published var key1 = false {
        didSet { if !canCutPower { cutEEPROMPower = false } }
    }
    @Published var fingerprint = MG200Mode.off
    @Published private(set) var busy = false
    @Published private(set) var result: SmartLockRun?
    @Published var voiceDraft = SmartLockVoiceDraft()
    @Published var boots = SmartLockBootHistory()
    // Independent local teaching files survive firmware changes and tool-window dismissal.
    @Published var traceImport = SmartLockRTOSImport()
    @Published var startupImport = SmartLockStartupImport()
    @Published private(set) var message = "打开 AXF、ELF、HEX，或选择内置自检。"
    @Published var index = 0
    @Published var pulse = false {
        didSet { if !canCutPower { cutEEPROMPower = false } }
    }
    @Published var raisePC4 = false {
        didSet { if !canCutPower { cutEEPROMPower = false } }
    }
    @Published var observeIO = false
    @Published var observeTasks = false
    static let durations = [1, 5, 7, 10, 40, 100, 500, 1000]
    @Published var duration = 1000
    @Published var showLCD = false

    var sample: SmartLockSample? {
        guard let rows = result?.samples, rows.indices.contains(index) else { return nil }
        return rows[index]
    }

    func open(_ selected: Probe? = nil, record: SmartLockRecordLesson? = nil) {
        guard !busy else { return }
        let url: URL?
        let continuing = recordLesson != nil && record != nil
        if let record {
            guard selected == nil else { return }
            url = Board.asset(record.asset, "elf")
        } else if let selected {
            url = Board.asset(selected.asset, "elf")
        } else {
            let panel = NSOpenPanel()
            panel.title = "打开 STM32F401RET6 的 Flash 启动固件"
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        if !continuing && probe == nil && media.hasCopies {
            let alert = NSAlert()
            alert.messageText = "切换固件会清空所有型号的存储副本"
            alert.informativeText = "如需保留，请取消后在「F401 存储」中另存。已导入的原文件不会改变。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "切换固件")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        busy = true
        message = "检查向量和加载范围…"
        Task {
            defer { busy = false }
            do {
                guard let url else { throw LabFailure("未找到 F401 自检固件。") }
                let loaded = try await Task.detached { try SmartLockImage(url: url) }.value
                showLCD = false
                key1 = false
                raisePC4 = false
                observeIO = false
                observeTasks = false
                pulse = false
                result = nil
                boots = SmartLockBootHistory()
                voiceDraft = SmartLockVoiceDraft()
                index = 0
                if !continuing {
                    projectBaseline = nil
                    media = SmartLockStorage()
                    recordHistory = SmartLockRecordHistory()
                }
                recordLesson = record
                mediaReport = ""
                cutEEPROMPower = false
                self.image = loaded
                self.probe = selected
                if case .signals = selected { observeIO = true }
                voice = selected == .voice ? .normal : .off
                if !continuing {
                    nor = selected == .nor ? .chip(.w25q64) : .off
                    eeprom = record != nil ? .c02 : (selected == .eeprom ? .c04 : .off)
                    duration = record != nil ? 40 : 1000
                }
                keypad = selected == .keypad ? .sweep : .off
                reader = selected == .rc522 ? .card : .off
                fingerprint = selected == .mg200 ? .normal : .off
                message = "映像校验通过，尚未运行。"
            } catch { message = error.localizedDescription }
        }
    }

    var bootPlan: SmartLockBootPlan {
        let ms: Int
        switch probe {
        case .voice: ms = 260
        case .nor: ms = 60
        case .eeprom: ms = 40
        case .keypad: ms = keypad.probeDurationMS
        case .gpio: ms = 35
        case .lcd, .signals: ms = 1000
        case .mg200, .rc522: ms = 100
        case nil: ms = duration
        }
        var plan = SmartLockBootPlan(milliseconds: ms, finger: fingerprint, reader: reader, keypad: keypad,
                                 voice: voice, key1: key1 && reader != .off && probe == nil,
                                 pulse: probe == .gpio || pulse, manualPC4: probe == nil && raisePC4,
                                 io: observeIO, tasks: probe == nil && observeTasks,
                                 eeprom: eeprom, nor: nor, cutEEPROMPower: cutEEPROMPower && canCutPower)
        if lesson != nil {
            switch probe {
            case .mg200: plan.input = .touches
            case .rc522: plan.input = .cards
            case .voice: plan.input = .voice
            case .keypad:
                if let practiceKey { plan.input = .keys(practiceKey) }
            default: break
            }
        }
        return plan
    }

    @Published private(set) var lesson: SmartLockInputSession?
    @Published private(set) var inputStep: Int?

    func confirmInput(_ step: Int, session: SmartLockInputSession) {
        guard lesson === session, inputStep == step, session.submit(step) else { return }
        inputStep = nil
        voicePoint = nil
    }

    @Published private(set) var practiceKey: KeypadPractice?

    @Published private(set) var voicePoint: VoiceCheckpoint?

    func startVoiceSteps(_ install: RenodeInstallation) {
        guard !busy, image != nil, probe == .voice, voice != .off else { return }
        lesson = SmartLockInputSession()
        run(install)
    }

    func startKeys(_ install: RenodeInstallation, key: KeypadPractice) {
        guard !busy, image != nil, probe == .keypad else { return }
        keypad = .sweep
        practiceKey = key
        lesson = SmartLockInputSession()
        run(install)
    }

    func startCards(_ install: RenodeInstallation) {
        guard !busy, image != nil, probe == .rc522 else { return }
        reader = .card
        lesson = SmartLockInputSession()
        run(install)
    }

    func startTouches(_ install: RenodeInstallation) {
        guard !busy, image != nil, probe == .mg200 else { return }
        fingerprint = .normal
        let session = SmartLockInputSession()
        lesson = session
        run(install)
    }

    func run(_ install: RenodeInstallation) {
        dispatchBoot(install, timeline: nil)
    }

    func runStep(_ install: RenodeInstallation, step: SmartLockInputSequence.Step) {
        guard image != nil, lesson == nil, sequence.current == step, prepareInputStep() else { return }
        dispatchBoot(install, timeline: step)
    }

    private func dispatchBoot(_ install: RenodeInstallation, timeline: SmartLockInputSequence.Step?) {
        guard let image, !busy else { return }
        let voiceInput: (@Sendable (Int, VoiceCheckpoint) throws -> Void)?
        if let session = lesson, probe == .voice {
            voiceInput = { [weak self] step, point in
                try session.wait(step) { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.lesson === session else { session.cancel(); return }
                        self.voicePoint = point
                        self.inputStep = step
                    }
                }
            }
        } else { voiceInput = nil }
        let input: (@Sendable (Int) throws -> Void)?
        if let session = lesson, probe != .voice {
            input = { [weak self] step in
                try session.wait(step) { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.lesson === session else { session.cancel(); return }
                        self.inputStep = step
                    }
                }
            }
        } else { input = nil }
        let practice = practiceKey
        let cards = probe == .rc522 && lesson != nil
        let plan: SmartLockBootPlan = {
            var captured = bootPlan
            if let timeline { captured.input = .timeline(timeline) }
            return captured
        }()
        let ms = plan.milliseconds, inject = plan.pulse
        let mode = plan.finger, rf = plan.reader, keys = plan.keypad, sound = plan.voice
        let storage = plan.eeprom, flash = plan.nor
        let copies = media
        let baseline = projectBaseline
        let action = recordLesson
        let selfTest = probe != nil
        let cut = plan.cutEEPROMPower
        cutEEPROMPower = false
        busy = true
        message = "Renode 冷启动 · \(ms) ms" + (inject ? "，随后输入 PA0 脉冲" : "")
        Task {
            var sampled: SmartLockRun?
            var validatedExercise: PracticeOutcome?
            var validationFailed = false
            defer {
                voicePoint = nil
                practiceKey = nil
                lesson = nil
                inputStep = nil
                if let run = sampled {
                    let fields = SmartLockBootHistory.observations(run, probe: probe)
                    let fault = run.samples.contains { (3...6).contains($0.exception) }
                    let hasIssue = validationFailed || fault || !run.warnings.isEmpty
                    boots.record(plan, status: message, hasIssue: hasIssue,
                                 fields: fields, evidence: SmartLockBootEvidence(plan: plan, run: run))
                    if let action, let report = boots.latest {
                        recordHistory.append(action: action, plan: plan, before: copies, after: media,
                                             run: run, accepted: !validationFailed && !fault, hasIssue: hasIssue,
                                             report: .init(session: boots.session, number: report.number))
                    }
                    if let validatedExercise, !hasIssue, let report = boots.latest {
                        let link = PracticeProgress.ReportLink(session: boots.session, number: report.number)
                        progress.record(validatedExercise, samples: run.samples, report: link, preset: plan.input.title)
                    }
                }
                busy = false
            }
            do {
                let (run, observed) = try await Task.detached(priority: .userInitiated) {
                    let eepromSeed = copies.seed(SmartLockMedium(storage), selfTest: selfTest)
                    let norSeed = copies.seed(SmartLockMedium(flash), selfTest: selfTest)
                    var observed = baseline
                    if !selfTest {
                        observed?.observe(SmartLockMedium(storage), seed: eepromSeed)
                        observed?.observe(SmartLockMedium(flash), seed: norSeed)
                    }
                    let capture = try SmartLockRun(install: install, image: image, milliseconds: ms, pulsePA0: inject,
                                     raisePC4: plan.manualPC4, fingerprint: mode, reader: rf, key1: plan.key1,
                                     keypadMode: keys, eepromMode: storage, norMode: flash, voiceMode: sound,
                                     observeTasks: plan.tasks, observeIO: plan.io,
                                     eepromSeed: eepromSeed,
                                     norSeed: norSeed,
                                     cutEEPROMPower: cut, touchInput: cards || practice != nil ? nil : input,
                                     cardInput: cards ? input : nil, practice: practice,
                                     keyInput: practice == nil ? nil : input, voiceInput: voiceInput)
                    return (capture, observed)
                }.value
                projectBaseline = observed
                sampled = run
                mediaReport = ""
                index = 0
                result = run
                if probe != nil { validatedExercise = try PracticeOutcome.validated(run) }
                @MainActor func acceptMedia() throws {
                    try self.media.accept(eeprom: storage, eepromImage: run.eepromImage,
                                     nor: flash, norImage: run.norImage)
                    self.mediaReport = selfTest ? "内置自检每次从空白开始，结果可另存。" : "完成的写入保留在工作副本中，原文件未改变。"
                }
                if case .signals(let mode) = probe {
                    try mode.validate(run)
                    message = "双定时器自检通过 · " + mode.title
                    return
                }
                if probe == .gpio { try run.validateFixture() }
                if probe == .voice {
                    try run.validateVoice()
                    message = "NV400F 合成探针符合预期 · " + sound.title
                    return
                }
                if probe == .nor {
                    guard let report = run.nor, let row = run.samples.last else { throw LabFailure("缺少 SPI Flash 记录。") }
                    try report.validateProbe(row, warnings: run.warnings)
                    try acceptMedia()
                    message = "SPI Flash 自检符合预期 · " + flash.title
                    return
                }
                if probe == .eeprom {
                    guard let report = run.eeprom, let row = run.samples.last else { throw LabFailure("缺少 EEPROM 记录。") }
                    try report.validateProbe(row, warnings: run.warnings)
                    try acceptMedia()
                    message = "EEPROM 自检符合预期 · " + storage.title
                    return
                }
                if probe == .keypad {
                    guard let report = run.keypad, let row = run.samples.last else { throw LabFailure("缺少键盘记录。") }
                    try report.validateProbe(row, warnings: run.warnings)
                    message = "键盘自检符合预期 · " + report.scenario
                    return
                }
                if probe == .rc522 {
                    guard let report = run.rfid, let row = run.samples.last else { throw LabFailure("缺少读卡记录。") }
                    try report.validateProbe(row, warnings: run.warnings)
                    message = "MFRC522 自检符合预期 · " + report.scenario
                    return
                }
                if probe == .mg200 {
                    try run.validateMG200()
                    message = run.manualTouches ? "MG200 三次手动按放通过 · 其余自动" : "MG200 自检符合预期 · " + mode.title
                    return
                }
                if probe == .lcd {
                    guard let row = run.samples.last, row.exception == 0, run.warnings.isEmpty else {
                        throw LabFailure("LCD 自检存在异常或告警，见详情。")
                    }
                    try row.lcd.validateBars()
                    message = "LCD 六色条自检通过 · 57,600 像素"
                    return
                }
                let fault = run.samples.contains(where: { (3...6).contains($0.exception) })
                if storage.capacity != nil || flash.capacity != nil {
                    if fault { mediaReport = "发现处理器故障，保留启动前的副本。" }
                    else { try acceptMedia() }
                }
                if fault {
                    message = "采样发现处理器故障，请查看异常号和 PC。"
                } else if run.pc4Injected {
                    message = "已手动向 PC4 输入高电平。" + (run.warnings.isEmpty ? "" : "存在告警，见详情。")
                } else if !run.warnings.isEmpty {
                    message = "采样完成，存在 Renode 告警。"
                } else {
                    message = probe == .gpio ? "时钟、节拍、EXTI0 和 LED 自检通过。" : "采样完成，仅反映启动窗口。"
                }
            } catch {
                if sampled == nil {
                    if action != nil { recordHistory.interrupt(storage) }
                    boots.fail(error.localizedDescription)
                    message = "启动失败，" + (result == nil ? "无采样。" : "保留上次采样。") + error.localizedDescription
                } else {
                    validationFailed = true
                    message = "本次已有采样，检查失败。" + error.localizedDescription
                }
            }
        }
    }

    func readCopy(_ part: SmartLockMedium, from url: URL) {
        guard !busy, image != nil, probe == nil else { return }
        busy = true
        message = "正在读取 " + part.name + " 教学镜像…"
        Task {
            defer { busy = false }
            do {
                let bytes = try await Task.detached { try part.read(from: url) }.value
                try media.replace(part, bytes: bytes, origin: .imported)
                message = "已导入 " + part.name + " 副本，下一次冷启动使用。"
            } catch { message = error.localizedDescription }
        }
    }

    func saveCopy(_ part: SmartLockMedium, to url: URL) {
        guard !busy, let bytes = media[part]?.bytes else { return }
        busy = true
        message = "正在保存副本…"
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try part.saveCopy(bytes, to: url) }.value
                message = "已另存 " + part.name + " 副本。"
            } catch { message = error.localizedDescription }
        }
    }

    func save() {
        guard let result else { return }
        let panel = NSSavePanel()
        panel.title = "导出 PB8 / PB9 / PC5 · 可用 .stm32cap、.csv 或 .vcd"
        panel.nameFieldStringValue = "SmartLock.stm32cap"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try result.saveTrace(to: url) }
        catch { NSAlert(error: error).runModal() }
    }

    func saveMux(_ io: SmartLockIO) {
        let panel = NSSavePanel()
        panel.title = "导出 PB4 / PB3 复用记录"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "SmartLock-GPIOB.csv"
        let mux = io.mux
        let retained = UInt64(mux.events.count)
        let scope = mux.count == 0 ? "无变化，仅导出末态和汇总。" :
            mux.count > retained ? "保留最近 \(retained) 次，已省略前 \(mux.count - retained) 次。" :
            "包含全部 \(mux.count) 次变化。"
        panel.message = "本次冷启动 \(io.milliseconds) ms。\(scope)累计时间覆盖整个观测窗口。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try io.muxCSV.write(to: url, options: .atomic) }
        catch { NSAlert(error: error).runModal() }
    }

    var report: String {
        var lines = ["STM32F401RET6 · Flash 512 KB · SRAM 96 KB", message]
        if let image {
            lines += [image.name + " · " + image.format + " · \(image.count) B",
                      "MSP \(hex(image.initialSP)) · Reset \(hex(image.reset))"]
        }
        if let result {
            if let latest = boots.latest {
                lines.append("采样报告 #\(latest.number) · " + latest.status)
                if let reason = boots.failure { lines.append("最近一次冷启动失败，仍显示上述报告。" + reason) }
                let changes = bootPlan.changes(from: latest.plan)
                if !changes.isEmpty { lines.append("待用参数已有改动 · " + changes.joined(separator: "、")) }
            }
            lines.append(result.version)
            lines += result.internalIO?.lines ?? []
            lines += result.taskObservations.map(\.summary)
            if result.key1Injected { lines.append("人工输入 PC13 高，启动采样后 PA0 高 50 ms，释放 350 ms。") }
            if let feedback = result.voice {
                lines.append(feedback.summary)
                lines.append("模拟时间每次 80 ms，不输出音频。实板极性与时长待核。")
                lines += feedback.events.map(\.summary)
                if probe == .voice, let row = result.samples.last {
                    lines.append("探针结果 \(hex(row.ram0)) · PC4 采样位 \(row.ram4) · 合成任务标记 \(row.ram18)")
                }
            }
            if let recordLesson { lines.append(recordLesson.summary(result)) }
            if !mediaReport.isEmpty { lines.append(mediaReport) }
            if let flash = result.nor {
                lines += [flash.summary, flash.details, "U10 实物型号待核。"]
                if probe == .nor, let row = result.samples.last {
                    lines.append("固件结果 \(hex(row.ram0)) · 读回 JEDEC \(hex(row.ram4)) · 边界校验 \(hex(row.ram18))")
                }
            }
            if let storage = result.eeprom {
                lines.append(storage.summary)
                if let cut = result.eepromCut { lines.append("EEPROM 掉电 · " + cut.summary) }
                if probe == .eeprom, let row = result.samples.last {
                    lines.append("固件结果 \(hex(row.ram0)) · 页首 \(hex(row.ram4)) · 跨界 \(hex(row.ram18))")
                }
            }
            if let keys = result.keypad {
                lines.append(keys.summary)
                if probe == .keypad, let row = result.samples.last {
                    lines.append("固件结果 \(hex(row.ram0)) · 顺序校验 \(hex(row.ram4)) · 释放 \(row.ram18) 次")
                }
            }
            if let rf = result.rfid {
                lines.append(rf.summary)
                lines += rf.details
                if probe == .rc522, let row = result.samples.last {
                    lines.append("固件结果 \(hex(row.ram0)) · UID \(hex(row.ram4)) · 轮询 \(row.ram18) 次")
                }
            }
            if let mg = result.mg200 {
                lines.append(mg.summary)
                lines += mg.transitions
                if probe == .mg200, let sample = result.samples.last {
                    lines.append("固件结果 \(hex(sample.ram0)) · RXNE 接收 \(sample.ram4) B · IDLE \(sample.ram18) 次")
                }
            }
            if result.pc4Injected { lines.append("启动后手动拉高 PC4，先推进 50 ms，随后保持高电平，未模拟语音模块应答。") }
            if result.trace.overwritten > 0 || result.trace.omitted > 0 { lines.append("波形存在覆盖或缺失，跳过命令解码。") }
            lines += result.voiceCommands.prefix(32).map(\.summary)
            for row in result.samples {
                lines.append(row.summary)
                lines.append(row.lcd.summary)
                if probe == .gpio { lines.append("节拍 \(row.ram0) · EXTI0 次数 \(row.ram4)") }
            }
            for (port,data) in [(1,result.uart1),(6,result.uart6)] {
                lines.append("USART\(port) TX · \(data.count) B（最多预览 256 B）")
                if !data.isEmpty {
                    lines.append(String(decoding: data.prefix(256), as: UTF8.self))
                    lines.append(data.prefix(256).map { String(format: "%02X", $0) }.joined(separator: " "))
                }
            }
            if !result.warnings.isEmpty { lines.append(result.warnings) }
        }
        lines.append("V2.51 实板 / V2.3 图纸。SysTick 固定 84 MHz。串口为 MCU 端收集，SPI Flash、EEPROM、键盘、MG200 和 MFRC522 为可选教学模型，未接锁体。每次运行重新启动，不改变主工作台目标。")
        return lines.joined(separator: "\n")
    }
}

struct SmartLockPanel: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench
    @Environment(\.openWindow) private var openWindow


    var body: some View {
        VStack(spacing: 5) {
            SmartLockScene(sample: bench.sample).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Menu("F401 固件") {
                    Button("打开 AXF / ELF / HEX…") { bench.open() }
                    Toggle("启动后手动拉高 PC4（+50 ms）", isOn: $bench.raisePC4)
                        .disabled(bench.probe != nil || bench.voice != .off)
                    Toggle("只读观测 TIM3、TIM2、PB4/PB3 与 USART2", isOn: $bench.observeIO)
                        .disabled(bench.probe != nil || bench.image == nil)
                    Toggle("只读观测课程函数入口", isOn: $bench.observeTasks)
                        .disabled(bench.probe != nil || bench.image?.taskEntries.isEmpty != false)
                    Menu("载入双定时器与串口自检") {
                        ForEach(SmartLockSignalProbe.allCases, id: \.self) { mode in
                            Button(mode.title) { bench.open(.signals(mode)) }
                        }
                    }
                    Button("F401 启动对照…") { openWindow(id: "smartlock-boots") }
                    Button("F401 GPIO 复用…") { openWindow(id: "smartlock-mux") }
                    Button("F401 MG200 指纹…") { openWindow(id: "smartlock-mg200") }
                    Button("F401 MFRC522 读卡…") { openWindow(id: "smartlock-rc522") }
                    Button("F401 触摸键盘…") { openWindow(id: "smartlock-keypad") }
                    Button("F401 输入时间轴…") { openWindow(id: "smartlock-sequence") }
                    Button("F401 FreeRTOS 观察…") { openWindow(id: "smartlock-tasks") }
                    Button("F401 语音观察…") { openWindow(id: "smartlock-voice") }
                    Button("载入 NV400F 语音自检") { bench.open(.voice) }
                    Menu("NV400F 忙闲反馈") {
                        Picker("下一次冷启动", selection: $bench.voice) {
                            ForEach(NV400Mode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .voice))
                    Button("载入内置自检") { bench.open(.gpio) }
                    Button("载入 LCD 六色条自检") { bench.open(.lcd) }
                    Button("载入 MG200 指纹自检") { bench.open(.mg200) }
                    Menu("MG200 场景") {
                        Picker("下一次冷启动", selection: $bench.fingerprint) {
                            ForEach(MG200Mode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .mg200))
                    Button("载入 MFRC522 读卡自检") { bench.open(.rc522) }
                    Menu("MFRC522 场景") {
                        Picker("下一次冷启动", selection: $bench.reader) {
                            ForEach(RC522Mode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .rc522))
                    Toggle("模拟读卡按键（PC13 高，PA0 按下 50 ms，释放 350 ms）", isOn: $bench.key1)
                        .disabled(bench.probe != nil || bench.reader == .off || bench.pulse)
                    Divider()
                    Button("载入 I²C1 键盘自检") { bench.open(.keypad) }
                    Menu("触摸键盘场景") {
                        Picker("下一次冷启动", selection: $bench.keypad) {
                            ForEach(KeypadMode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .keypad))
                    Button("触摸键盘实验（离线）…") {
                        guard let url = Board.asset("SmartLock-Keypad", "html"),
                              NSWorkspace.shared.open(url) else {
                            let alert = NSAlert()
                            alert.messageText = "无法打开键盘实验页，请检查应用资源和 HTML 默认浏览器。"
                            alert.runModal()
                            return
                        }
                    }
                    Divider()
                    Button("首次开机练习…") {
                        bench.open(record: .boot)
                        openWindow(id: "smartlock-storage")
                    }
                    Button("F401 存储…") { openWindow(id: "smartlock-storage") }
                    Button("载入 EEPROM 自检") { bench.open(.eeprom) }
                    Menu("EEPROM 场景") {
                        Picker("下一次冷启动", selection: $bench.eeprom) {
                            ForEach(SmartEEPROMMode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .eeprom))
                    Button("载入 SPI Flash 自检") { bench.open(.nor) }
                    Menu("SPI Flash 场景（U10 型号待核）") {
                        Picker("下一次冷启动", selection: $bench.nor) {
                            ForEach(SmartNORMode.allCases.filter { $0 != .off || bench.probe == nil }, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                    }.disabled(bench.image == nil || (bench.probe != nil && bench.probe != .nor))
                    Button("选择 Renode…") { model.chooseEngine() }
                }.fixedSize()
                if bench.probe == nil {
                    Picker("时长", selection: $bench.duration) {
                        ForEach(SmartLockBench.durations, id: \.self) { Text("\($0) ms").tag($0) }
                    }.labelsHidden().fixedSize()
                    Toggle("PA0", isOn: $bench.pulse).disabled(bench.key1 && bench.reader != .off).help("启动后拉高 10 ms，再释放 10 ms")
                }
                Spacer(minLength: 0)
                if bench.busy { ProgressView().controlSize(.small) }
                if let install = model.install {
                    Button("冷启动") { bench.run(install) }.disabled(bench.image == nil)
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
            }.disabled(bench.busy)
            HStack {
                Text((bench.raisePC4 && bench.probe == nil ? "PC4 手动 · " : "") + bench.message).lineLimit(2).help(bench.message)
                Spacer(minLength: 0)
                if let rf = bench.result?.rfid {
                    Button("读卡 CSV") {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.commaSeparatedText]
                        panel.nameFieldStringValue = "MFRC522-" + rf.mode.rawValue + ".csv"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try rf.csv.write(to: url, options: .atomic) }
                        catch { NSAlert(error: error).runModal() }
                    }
                }
                if let mg = bench.result?.mg200 {
                    Button("指纹 CSV") {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.commaSeparatedText]
                        panel.nameFieldStringValue = "MG200-" + mg.mode.rawValue + ".csv"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try mg.csv.write(to: url, options: .atomic) }
                        catch { NSAlert(error: error).runModal() }
                    }
                }
                if bench.result != nil { Button("波形") { bench.save() } }
                if let lcd = bench.sample?.lcd, lcd.commands > 0 {
                    Button("LCD") { bench.showLCD.toggle() }
                        .popover(isPresented: $bench.showLCD) {
                            VStack(spacing: 10) {
                                Text("LCD 显存 · 240 × 240").font(.headline)
                                if let frame = lcd.image {
                                    Image(decorative: frame, scale: 1).resizable().interpolation(.none)
                                        .frame(width: 240, height: 240)
                                }
                                Text(lcd.summary).font(.caption)
                                Button("导出 PNG…") {
                                    let panel = NSSavePanel()
                                    panel.nameFieldStringValue = "SmartLock-LCD.png"
                                    panel.allowedContentTypes = [.png]
                                    guard panel.runModal() == .OK, let url = panel.url else { return }
                                    do { try lcd.png().write(to: url, options: .atomic) }
                                    catch { NSAlert(error: error).runModal() }
                                }.disabled(lcd.writes == 0)
                            }.padding()
                        }
                }
                Button("详情") {
                    let alert = NSAlert()
                    alert.messageText = "SmartLock · 启动记录"
                    let scroll = NSScrollView(frame: NSRect(x: 0,y: 0,width: 490,height: 290))
                    let text = NSTextView(frame: scroll.bounds)
                    text.isEditable = false
                    text.isVerticallyResizable = true
                    text.textContainer?.widthTracksTextView = true
                    text.string = bench.report
                    scroll.documentView = text
                    scroll.hasVerticalScroller = true
                    alert.accessoryView = scroll
                    let io = bench.result?.internalIO
                    alert.addButton(withTitle: "关闭")
                    if io != nil { alert.addButton(withTitle: "导出复用 CSV…") }
                    if alert.runModal() == .alertSecondButtonReturn, let io {
                        bench.saveMux(io)
                    }
                }
            }
            if let io = bench.result?.internalIO {
                HStack {
                    Text("末态 · PB4 \(io.pb4.status.rawValue) · PB3 \(io.pb3.status.rawValue)")
                        .lineLimit(2).textSelection(.enabled)
                        .help("仅检查 GPIOB 配置，未测引脚电平。详情中可查看 MODER、AFRL 与目标通道。")
                    Spacer(minLength: 0)
                    Button("查看复用…") { openWindow(id: "smartlock-mux") }
                    Button("复用 CSV…") { bench.saveMux(io) }
                        .help("导出本次冷启动最近 32 次配置变化、末态和全程汇总。")
                }
                Text(io.mux.summary)
                    .monospacedDigit().lineLimit(3).textSelection(.enabled)
                    .help("详情按写入顺序列出最近 32 次变化。统计覆盖全程，仅表示复用配置与内部通道高电平重合的时间。")
                Text("TIM3 CH1 \(io.tim3ch1.edges) 次边沿 · TIM2 CH2 \(io.tim2ch2.edges) 次边沿 · USART2 \(io.usart2Bytes) B")
                    .monospacedDigit().lineLimit(2).textSelection(.enabled)
            }
            if let mg = bench.result?.mg200 {
                Text(mg.summary).lineLimit(2).textSelection(.enabled)
            }
            if let rf = bench.result?.rfid {
                Text(rf.summary).lineLimit(2).textSelection(.enabled)
            }
            if let feedback = bench.result?.voice {
                Text(feedback.summary).lineLimit(2).textSelection(.enabled)
            }
            if bench.voice != (bench.result?.voice?.mode ?? .off) {
                Text("下一次冷启动 · NV400F " + bench.voice.title).foregroundStyle(.secondary)
            }
            if bench.cutEEPROMPower && bench.canCutPower {
                Text("下次冷启动结束时模拟 EEPROM 掉电").foregroundStyle(.orange)
            }
            if let cut = bench.result?.eepromCut {
                Text("EEPROM 掉电 · " + cut.summary)
            }
            if let flash = bench.result?.nor {
                Text(flash.summary).lineLimit(2).textSelection(.enabled)
            }
            if bench.nor != (bench.result?.nor?.mode ?? .off) {
                Text("下一次冷启动 · SPI Flash " + bench.nor.title).foregroundStyle(.secondary)
            }
            if let storage = bench.result?.eeprom {
                Text(storage.summary).lineLimit(2).textSelection(.enabled)
            }
            if bench.eeprom != (bench.result?.eeprom?.mode ?? .off) {
                Text("下一次冷启动 · EEPROM " + bench.eeprom.title).foregroundStyle(.secondary)
            }
            if let keys = bench.result?.keypad {
                Text(keys.summary).lineLimit(2).textSelection(.enabled)
            }
            if bench.keypad != (bench.result?.keypad?.mode ?? .off) {
                Text("下一次冷启动 · 键盘 " + bench.keypad.title).foregroundStyle(.secondary)
            }
            if bench.reader != (bench.result?.rfid?.mode ?? .off) {
                Text("下一次冷启动 · MFRC522 " + bench.reader.title).foregroundStyle(.secondary)
            }
            if bench.fingerprint != (bench.result?.mg200?.mode ?? .off) {
                Text("下一次冷启动 · MG200 " + bench.fingerprint.title).foregroundStyle(.secondary)
            }
            if let image = bench.image {
                Text("\(image.name) · \(image.count) B · Reset \(hex(image.reset))")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            if let run = bench.result, let sample = bench.sample {
                if run.samples.count > 1 {
                    Picker("采样", selection: $bench.index) {
                        ForEach(run.samples.indices, id: \.self) { i in
                            Text("\(run.samples[i].milliseconds) ms").tag(i)
                        }
                    }.pickerStyle(.segmented)
                }
                if let cmd = run.voiceCommands.last { Text(cmd.summary).monospacedDigit() }
                Text(sample.summary).monospacedDigit().textSelection(.enabled).lineLimit(3)
            }
        }.font(.caption).controlSize(.small).padding(.horizontal, 9).padding(.bottom, 7)
    }
}

extension SmartLockBench {
    func compareProject() {
        guard !busy, let baseline = projectBaseline else { return }
        let snapshot = media
        busy = true
        Task {
            defer { busy = false }
            projectComparison = await Task.detached(priority: .userInitiated) {
                baseline.check(snapshot)
            }.value
        }
    }

    func project(at url: URL, saving: Bool) {
        guard !busy, probe == nil, let image else { return }
        let key = SmartLockProject.key(recordLesson == nil ? image.bytes : nil)
        let snapshot = SmartLockProject(media: media, eeprom: eeprom, flash: nor)
        busy = true
        message = saving ? "正在保存存储工程…" : "正在校验存储工程…"
        Task {
            defer { busy = false }
            do {
                let restored = try await Task.detached(priority: .userInitiated) {
                    if saving {
                        try snapshot.save(url, key: key)
                        return snapshot
                    }
                    return try SmartLockProject.load(url, key: key)
                }.value
                if !saving {
                    recordHistory = SmartLockRecordHistory()
                    media = restored.media
                    eeprom = restored.eeprom
                    nor = restored.flash
                    cutEEPROMPower = false
                    result = nil
                    boots = SmartLockBootHistory()
                    index = 0
                    mediaReport = ""
                }
                projectBaseline = SmartLockProjectBaseline(project: restored, restored: !saving)
                projectComparison = nil
                message = (saving ? "已另存工程 · " : "已恢复工程 · ") + url.lastPathComponent
            } catch { message = "存储工程未变更 · " + error.localizedDescription }
        }
    }

    func patch(_ part: SmartLockMedium, at address: Int, text: String) throws {
        guard !busy, probe == nil, image != nil, SmartLockMedium(eeprom) == part,
              !eeprom.writeProtected, text.utf8.count <= 2048 else { throw LabFailure("当前不可编辑或输入过长。") }
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty, address >= 0, address + words.count <= part.capacity
        else { throw LabFailure("输入为空或超出芯片末尾，未写入。") }
        var next = media
        for (i, word) in words.enumerated() {
            try next.editEEPROM(eeprom, at: address + i, hex: String(word))
        }
        let history = Array(edits.suffix(15)) + [(part, media[part])]
        media = next
        edits = history
    }

    func undoPatch(_ part: SmartLockMedium) throws {
        guard !busy, probe == nil, SmartLockMedium(eeprom) == part, !eeprom.writeProtected,
              let last = edits.last, last.0 == part else { return }
        let remaining = Array(edits.dropLast())
        if let old = last.1 {
            try media.replace(part, bytes: old.bytes, origin: old.origin)
        } else { media.clear(part) }
        edits = remaining
    }
}

extension SmartLockBench {
    enum Experiment { case normal, protect, absent, early, late }

    func experiment(_ choice: Experiment) {
        guard !busy, recordLesson != nil, canCutPower else { return }
        let small = SmartLockMedium(eeprom) == .c02
        cutEEPROMPower = false
        duration = 40
        eeprom = small ? .c02 : .c04
        switch choice {
        case .normal: break
        case .protect: eeprom = small ? .protectedC02 : .protected
        case .absent: eeprom = .absent
        case .early, .late:
            duration = choice == .early ? 1 : 7
            cutEEPROMPower = true
        }
    }

    func prepareLesson(_ action: SmartLockRecordLesson) {
        guard !busy, recordLesson != nil, canCutPower else { return }
        experiment(.normal)
        open(record: action)
    }
}
