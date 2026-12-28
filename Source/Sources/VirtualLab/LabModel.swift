import AppKit
import AVFoundation
import Foundation
import LabCore
import SwiftUI
import UniformTypeIdentifiers

final class SessionScheduler: @unchecked Sendable {
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "lab.stm32.renode"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var session: LabSession?

    func run<T>(priority: Operation.QueuePriority = .high, _ operation: @escaping (inout LabSession?) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let task = BlockOperation {
                continuation.resume(with: Result { try operation(&self.session) })
            }
            task.queuePriority = priority
            queue.addOperation(task)
        }
    }
}

@MainActor
final class LabModel: ObservableObject {
    enum State: String {
        case empty = "等待导入 AXF / ELF"
        case chosen = "固件已导入"
        case loading = "正在加载平台"
        case ready = "已加载 · 等待运行"
        case running = "运行中"
        case paused = "已暂停"
        case failed = "引擎或固件异常"
    }

    @Published var state = State.empty
    @Published var firmware: Firmware? {
        didSet {
            if oldValue?.sha256 != firmware?.sha256 {
                debugBreakpoints.removeAll()
                debugArray = nil
                debugSource = []
                debugSourceName = ""
                debugSourceFileID = ""
                debugLines = nil
                debugTypes = nil
                debugFunctions = nil
                debugVariables = nil
                debugCallStack = nil
                debugDisassembly = nil
                debugHardFault = nil
                debugMemoryGuard = nil
                selectedDisasmAddress = nil
                selectedSourceLine = nil
                debugSymbols = []
                debugWatches = []
                debugRemapper = firmware.map { SourceIndexCache.shared.remapper(for: $0.sha256) } ?? SourcePathRemapper()
                clearCPU()
            }
        }
    }
    @Published var cpuSnapshot: DebugSnapshot?
    @Published var previousCPU: DebugSnapshot?
    @Published var debugNotice = ""
    @Published var debugBreakpoints: Set<UInt32> = [] {
        didSet {
            if !debugConditions.isEmpty { debugConditions = debugConditions.filter { debugBreakpoints.contains($0.key) } }
        }
    }
    @Published var debugConditions: [UInt32: DebugCondition] = [:]
    @Published var debugArray: DebugArray?
    @Published var debugSource: [String] = []
    @Published var debugSourceName = ""
    @Published var debugSourceFileID = ""
    @Published var debugRemapper = SourcePathRemapper()
    @Published var debugBudget = 128
    @Published var debugRunning = false
    @Published var debugConditionWarning: String?
    var debugCancellation: DebugCancellationToken?
    @Published var freezeOnHit = false
    var debugWindowVisible = false

    func cancelDebugRun() {
        debugCancellation?.cancel()
    }
    var eepromWindowVisible = false
    var norWindowVisible = false
    @Published private(set) var watchingTasks = false
    @Published private(set) var taskWatchError: String?
    @Published var rtosSessionID = UUID()
    var rtosWindowVisible = false
    @Published var rtosFocus = 0
    var dmaWindowVisible = false
    @Published var dmaPort = 1
    @Published var dmaFocus = 0
    @Published var debugFocus = 0
    @Published var debugWatches: [DebugWatch] = []
    @Published var debugVariables: DebugVariableEvaluationResult?
    @Published var debugCallStack: DebugCallStack?
    @Published var debugDisassembly: DebugDisassemblyWindow?
    @Published var debugHardFault: HardFaultReport?
    @Published var debugMemoryGuard: MemoryGuardReport?
    @Published var selectedDisasmAddress: UInt32?
    @Published var selectedSourceLine: Int?
    var debugSymbols: [DebugWatch] = []
    var debugLines: SourceLines?
    var debugTypes: DebugTypeIndex?
    var debugFunctions: DebugFunctionIndex?

    private func clearCPU() {
        cpuSnapshot = nil
        previousCPU = nil
        debugVariables = nil
        debugCallStack = nil
        debugDisassembly = nil
        debugHardFault = nil
        debugMemoryGuard = nil
        selectedDisasmAddress = nil
        selectedSourceLine = nil
        debugNotice = ""
    }
    @Published private(set) var snapshot: BoardSnapshot?
    @Published private(set) var history = RegisterHistory()
    @Published var registerChip: BoardProfile = .xyd407
    @Published private(set) var lastRegisterRefresh: RegisterRefreshPlan?
    var registers: [UInt32: UInt32] { history.values }
    var changedRegisters: Set<UInt32> { history.changed }
    /// 与寄存器中文位域说明联动的当前时钟树（优先解析已采样的 RCC 寄存器，否则回退当前芯片默认时钟树）。
    var currentClockTree: ClockTree {
        if registerChip == .xyd407,
           let pllcfgr = registers[0x4002_3804],
           let cfgr = registers[0x4002_3808] {
            if let cr = registers[0x4002_3800] {
                return ClockTree(cr: cr, pllcfgr: pllcfgr, cfgr: cfgr)
            }
            return ClockTree(configuration: cfgr, pll: pllcfgr)
        }
        return RegisterBitfieldCatalog.defaultClockTree(for: registerChip)
    }
    var watchedRegister: Register?
    var watchedRegistersByWindow: [String: [UInt32]] = [:]
    @Published var registerPin: Pin?
    @Published var registerFocus = 0
    func locateRegister(_ pin: Pin) {
        registerPin = pin
        select(.debug)
        registerFocus += 1
    }
    @Published var adcFocus = 0
    @Published var irqFocus = 0
    @Published var serialDock = false
    @Published var terminals = [SerialFields(), SerialFields()]
    var lastWorkspaceTab = WorkspaceTab.modules
    var lastWorkspaceLayout: WorkspaceLayout?
    var visibleTerminals = [UUID: Int]()
    @Published var serialLog = [[SerialEntry](), [SerialEntry]()]
    @Published var sendHistory = [[String](), [String]()]
    @Published private(set) var serial = [Data(), Data()]
    @Published private(set) var sent = [0, 0]
    @Published private(set) var received = [0, 0]
    @Published private(set) var outputLog: [String] = []
    @Published private(set) var errorText: String?
    @Published var busy = false
    @Published private(set) var engineVersion: String?
    @Published private(set) var install: RenodeInstallation?
    @Published var runtime = ModuleRuntimeState()
    @Published var recoveryError: String?
    @Published var boardNetwork = BoardNetwork()
    @Published var networkReport = ""
    @Published var industrialReport = ""
    @Published var projectURL: URL?
    @Published var notes = ""
    @Published var selectedModule: UUID?
    @Published var workspace = WorkspaceSettings()
    @Published var mute = true { didSet { syncSound() } }

    @Published var lessonClock=LessonClock(rawValue:UserDefaults.standard.string(forKey:"lesson-clock") ?? "") ?? .course {
        didSet { if projectURL == nil { UserDefaults.standard.set(lessonClock.rawValue, forKey: "lesson-clock") } }
    }
    @Published var lessonReadings:[UUID:LessonReading] = [:]
    @Published var waves = [UUID: WaveSettings]()
    @Published var analogLevels: [UUID: Int] = [:]
    @Published var rangeOverrides:[UUID:(Int,Bool)] = [:]
    @Published var modules: [ModuleSpec] = []
    @Published var boot: BoardBoot = .flash
    @Published var romURL: URL?
    @Published var battery = true
    @Published var cardInserted = true
    @Published var cardSPI = false
    @Published var sdCapacity: MicroSDCapacity = .mb32
    @Published var mediaRevision = 0
    @Published var storageChip: MediaChip = .eeprom
    @Published var eepromAddress = 0x50
    @Published var eepromDelay = false
    @Published var eepromWPHigh = false
    @Published var norWPLow = false
    @Published var norModel: NORFlashModel = .w25q64
    @Published var moduleFocus=0
    @Published var circuitFocus=0
    @Published var instrumentFocus = 0
    @Published var boardProbeMode = false
    let instruments = InstrumentModel()
    @Published var circuit: Circuit?
    @Published var powered = true
    @Published var bridgeTX = true
    @Published var bridgeRX = true
    @Published var detached = false
    @Published var duration = 60
    @Published var panelImage: NSImage?
    var lastRX=Date.distantPast, lastTX=Date.distantPast
    @Published var cameraAction = ""
    @Published var cameraRevision = 0
    // The independent F401 runner never changes the workbench firmware target.
    let smartLock = SmartLockBench()
    @Published private(set) var inspectingSmartLock = false
    @Published var viewerBoardProfile: BoardProfile = .xyd407
    @Published var viewerPinSearch = ""
    var boardViewerState = Board3DViewerState(profile: .xyd407)
    func switchViewerBoard(_ choice: BoardProfile?) {
        let inspecting = choice == nil
        if inspecting != inspectingSmartLock {
            boardReady = false
            checkedWires = ""
            inspectingSmartLock = inspecting
        }
        guard let profile = choice, profile != viewerBoardProfile else { return }
        boardViewerState.switchProfile(to: profile)
        viewerBoardProfile = profile
        savedCamera = nil
        boardReady = false
        checkedWires = ""
        viewerPinSearch = ""
        if profile != .xyd407 { circuit = nil }
        cameraAction = "立体"
        cameraRevision += 1
    }
    @Published var showJumpers = false
    var jumperModule: ModuleSpec? {
        guard showJumpers, viewerBoardProfile == .xyd407 else { return nil }
        return modules.first { $0.enabled && $0.id == selectedModule } ?? modules.first { $0.enabled }
    }
    var checkedWires = ""
    @Published var showPins = false
    @Published var highlightPins = true
    @Published var searching = false
    @Published var shortcuts = ProjectManifest().shortcuts
    @Published var embedFirmware = true
    @Published var recent = (UserDefaults.standard.stringArray(forKey: "recentLabs") ?? []).map { URL(fileURLWithPath: $0) }
    var restored = false
    var lastSaved: Data?
    var boardReady = false
    var savedCamera: String?
    var frameRevision = -1
    let worker = SessionScheduler()
    private let buzzer = BuzzerAudio()
    private var timer: Task<Void, Never>?
    private var polling = false
    private var count = 0
    private var diagnostic = ""

    init() {
        do { modules = try ModuleMigration.load(defaults: .standard) }
        catch {
            recoveryError = "模块配置未加载，原数据已保留。请在我的模块中修复。 " + error.localizedDescription
            report(LabFailure(recoveryError!))
        }
        if let saved = UserDefaults.standard.string(forKey: "renodePath") {
            install = try? RenodeInstallation(url: URL(fileURLWithPath: saved))
        }
        if install == nil { install = RenodeInstallation.discover() }
        layout(WorkspaceLayout(rawValue: UserDefaults.standard.string(forKey: "defaultLayout") ?? "") ?? .linked)
        let buffer = UserDefaults.standard.integer(forKey: "buffer")
        if [32,64,128].contains(buffer) {
            instruments.settings.scopeConfig.bufferMiB = buffer
            instruments.settings.logicConfig.bufferMiB = buffer
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                let ms = UserDefaults.standard.integer(forKey: "refreshPeriod")
                try? await Task.sleep(for: .milliseconds([100,160,320].contains(ms) ? ms : 160))
                guard let self, !Task.isCancelled else { return }
                self.poll()
            }
        }
    }

    var available: Bool { [.ready, .running, .paused].contains(state) }
    var isRunning: Bool { state == .running }

    func probe(_ pin: Pin) {
        guard !instruments.collecting, !instruments.busy else { return }
        let source = TraceSource.gpio(pin)
        if instruments.face == .scope && instruments.config.sources.count >= 4 && !instruments.config.sources.contains(source) { instruments.face = .logic }
        instruments.add(source)
        instrumentFocus += 1
    }

    func chooseEngine() {
        let panel = NSOpenPanel()
        panel.title = "选择 Renode.app 或 renode 可执行文件"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            install = try RenodeInstallation(url: url)
            UserDefaults.standard.set(url.path, forKey: "renodePath")
            errorText = nil
            record("已选择 Renode。")
        } catch { report(error) }
    }

    func chooseFirmware() {
        let panel = NSOpenPanel()
        panel.title = "导入 Keil5 AXF 或 ARM ELF"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFirmware(url)
    }

    func importFirmware(_ url: URL) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let image = try await Task.detached { try Firmware(url: url) }.value
                _ = try await worker.run { $0 = nil }
                firmware = image
                clearSnapshots()
                errorText = nil
                state = .chosen
                record("已导入 \(url.lastPathComponent)，向量表 \(hex(image.vectorAddress))。")
            } catch { report(error) }
        }
    }

    var isFlowDemo: Bool { matchesExample(.flow) }

    func matchesExample(_ example: Example) -> Bool {
        guard let firmware, let url = Bundle.main.url(forResource: example.files.0, withExtension: "elf"),
              let demo = try? Firmware(url: url) else { return false }
        return firmware.loadBytes == demo.loadBytes && firmware.sha256 == demo.sha256
    }

    func load(start: Bool = false, fresh: Bool = false) {
        guard !busy, let firmware else { return }
        if let recoveryError { report(LabFailure(recoveryError)); return }
        guard powered else { report(LabFailure("请在供电面板接通 J3。")); return }
        guard let install else { report(LabFailure("请先安装或选择 Apple Silicon 版 Renode。")); return }
        if available && !fresh {
            if start { run() }
            return
        }
        busy = true
        state = .loading
        clearSnapshots(preserveRegisterHistory: fresh)
        errorText = nil
        let boardOptions = options
        // Embedding an experiment renames the ELF and users can edit the notes.
        let autoIRQ = isFlowDemo
        let inputs = modules
        Task {
            defer { busy = false }
            do {
                let result = try await worker.run { session -> (String, BoardSnapshot, ModuleRuntimeState) in
                    session = nil
                    let initialized = try LabSession(install: install, firmware: firmware, options: boardOptions)
                    let runtime = try initialized.initializeInputs(inputs)
                    if autoIRQ { try initialized.recordIRQ(true) }
                    if start { try initialized.start() }
                    let view = try initialized.snapshot()
                    session = initialized
                    return (initialized.version, view, runtime)
                }
                runtime = result.2
                engineVersion = result.0
                accept(result.1)
                state = start ? .running : .ready
                record("\(start ? "启动" : "已加载") \(firmware.url.lastPathComponent) · \(result.0)")
                syncSound()
            } catch {
                state = .failed
                report(error)
            }
        }
    }

    func run() {
        if !available { load(start: true) }
        else { perform { try $0.start(); return .running } }
    }

    func pause() { perform { try $0.pause(); return .paused } }
    func step() { perform { try $0.step(); return .paused } }

    func stop() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            while instruments.busy { try? await Task.sleep(for: .milliseconds(30)) }
            do { try await instruments.finish(self) } catch { report(error) }
            _ = try? await worker.run { $0 = nil }
            state = firmware == nil ? .empty : .chosen
            runtime = ModuleRuntimeState()
            rangeOverrides = [:]
            lessonReadings = [:]
            analogLevels = [:]
            waves = [:]
            snapshot = nil
            clearCPU()
            history = RegisterHistory()
            syncSound()
            record("已停止。")
        }
    }

    func stopForQuit() async { _ = try? await worker.run { $0 = nil } }

    func pulse(_ device: Device, milliseconds: Int) {
        perform { session in try session.pulse(device, milliseconds: milliseconds); return nil }
    }

    func setInput(_ module: ModuleSpec, active: Bool) {
        guard module.enabled, let pin = Pin(module.encoder?.switchPin ?? module.pin) else { return }
        let polarity = module.encoder?.switchActiveHigh ?? module.activeHigh
        perform(onSuccess: { self.runtime.active[module.id] = active }) { session in
            try session.drive(pin, high: active == polarity)
            return nil
        }
    }

    func obstruct(_ module: ModuleSpec, milliseconds: Int) {
        guard module.enabled, module.kind == .infraredSensor, let pin = Pin(module.pin) else { return }
        perform(onSuccess: { self.runtime.active[module.id] = false }) { session in
            try session.obstruct(pin, activeHigh: module.activeHigh, milliseconds: milliseconds)
            return nil
        }
    }

    func turn(_ module: ModuleSpec, clockwise: Bool, count: Int) {
        guard module.enabled, let config = module.encoder else { return }
        perform(onSuccess: {
            self.runtime.turns[module.id, default: 0] += clockwise != config.reversed ? count : -count
        }) { session in
            try session.rotate(clockwise: clockwise, config: config, count: count)
            return nil
        }
    }

    func probeModule(_ module: ModuleSpec) {
        guard !instruments.collecting, !instruments.busy else { return }
        let signals = module.assignments.map { TraceSource.gpio($0.pin) }
        guard Set(signals + instruments.settings.logicConfig.sources).count <= 16 else {
            report(LabFailure("探针总数超过 16，请先移除部分通道。")); return
        }
        instruments.face = .logic
        for signal in signals { instruments.add(signal) }
        instruments.focus = signals.first
        instrumentFocus += 1
    }

    func send(_ text: String, uart: Int, hexMode: Bool, ending: LineEnding, advanceForIdle: Bool = false) {
        let initialize = state == .ready
        if advanceForIdle && isRunning { return }
        do {
            guard uart != 1 || bridgeTX else { throw LabFailure("J8 的 CH340 TX 跳帽已断开。") }
            let bytes = try ending.encode(text, hexMode: hexMode, codec: terminals[uart-1].codec)
            guard !bytes.isEmpty else { return }
            perform(onSuccess: {
                self.sent[uart - 1] += bytes.count
                if uart == 1 { self.lastTX = Date() }
                self.logSerial(bytes, index: uart - 1, outgoing: true)
                let history = self.sendHistory[uart-1].filter { $0 != text }
                self.sendHistory[uart-1] = Array(([text] + history).prefix(30))
            }) { session in
                if advanceForIdle && initialize { try session.advance(milliseconds: 2) }
                // Sample after initialization, even when UI refresh is off or the last
                // snapshot was taken before firmware changed BRR.
                let timing = advanceForIdle ? try session.serialTiming(uart) : nil
                try session.send(bytes, uart: uart)
                if advanceForIdle {
                    let plan = SerialAdvance(byteCount: bytes.count, settings: timing)
                    try session.advance(milliseconds: plan.milliseconds)
                    return .paused
                }
                return nil
            }
        } catch { report(error) }
    }

    private func logSerial(_ bytes: Data, index: Int, outgoing: Bool) {
        serialLog[index].append(SerialEntry(outgoing: outgoing, data: bytes))
        var total = 0
        for (offset, item) in serialLog[index].reversed().enumerated() {
            total += item.data.count
            if offset >= 500 || (offset > 0 && total > SerialBytes.capacity) {
                serialLog[index].removeFirst(serialLog[index].count - offset)
                break
            }
        }
    }

    func clearSerial(_ uart: Int) {
        serialLog[uart - 1] = []
        serial[uart - 1].removeAll()
        sent[uart - 1] = 0
        received[uart - 1] = 0
    }

    func exportSerial(_ uart: Int) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "USART\(uart).bin"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try serial[uart - 1].write(to: url, options: .atomic) }
        catch { report(error) }
    }

    func inspect(_ group: [Register]) {
        guard available, !busy else { return }
        perform(onSuccess: nil, capture: group) { _ in nil }
    }

    func exportRegisterHistory(csv: Bool, address: UInt32?, filter: RegisterHistoryFilter) {
        let catalog = RegisterCatalogIndex.catalog(for: registerChip)
        let regName = address.flatMap { catalog.register(at: $0)?.name } ?? "registers"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(regName)-history.\(csv ? "csv" : "json")"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var effective = filter
        if let address { effective.address = address }
        do {
            if csv {
                let text = history.exportCSV(catalog: catalog, filter: effective)
                try Data(text.utf8).write(to: url, options: .atomic)
            } else {
                let data = try history.exportJSON(catalog: catalog, filter: effective)
                try data.write(to: url, options: .atomic)
            }
            record("已导出寄存器变化历史：\(url.lastPathComponent)")
        } catch {
            report(error)
        }
    }

    func inspectDescriptors(_ descriptors: [RegisterDescriptor], windowID: String = "register-pane") {
        guard available, !busy, !descriptors.isEmpty else { return }
        let chip = registerChip
        let mirror = history.values
        var requests = [RegisterRefreshRequest(windowID: windowID, registers: descriptors)]
        for (wid, addrs) in watchedRegistersByWindow where !addrs.isEmpty {
            requests.append(RegisterRefreshRequest(windowID: wid, addresses: addrs))
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await worker.run { session -> (BoardSnapshot, RegisterRefreshResult) in
                    guard let session else { throw LabFailure("当前没有有效的 Renode 会话。") }
                    let batch = try session.readRegisterBatch(requests: requests, chip: chip, mirror: mirror)
                    return (try session.snapshot(), batch)
                }
                accept(result.0)
                lastRegisterRefresh = result.1.plan
                if !result.1.freshValues.isEmpty { history.record(result.1.freshValues) }
                errorText = nil
            } catch {
                state = .failed
                syncSound()
                report(error)
            }
        }
    }

    func scanRTOS(_ rule: RTOSScanRule, threshold: Int) {
        guard !isRunning else { return }
        perform { session in
            try session.scanRTOS(rule,threshold: threshold)
            return .paused
        }
    }

    // A failed optional recorder must not terminate an otherwise usable session.
    func watchTasks(_ enable: Bool) {
        guard available, !busy, !isRunning else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await worker.run { session in
                    guard let session else { throw LabFailure("没有有效的仿真会话。") }
                    try session.recordTaskWatch(enable)
                }
                watchingTasks = enable
                taskWatchError = nil
            } catch {
                taskWatchError = error.localizedDescription
            }
        }
    }

    func sampleRTOS(_ tasks: [RTOSTask], window: RTOSProbeWindow) {
        guard !isRunning else { return }
        perform { session in
            try session.sampleRTOS(tasks: tasks, window: window)
            return .paused
        }
    }

    func advanceFirmware(milliseconds: Int) {
        guard !isRunning else { return }
        perform { session in
            try session.advance(milliseconds: milliseconds)
            return .paused
        }
    }

    func dismissError() { errorText = nil }

    private func perform(onSuccess: (() -> Void)? = nil, capture: [Register] = [],
                         _ operation: @escaping (LabSession) throws -> State?) {
        guard available, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await worker.run { session -> (State?, BoardSnapshot, [UInt32: UInt32]) in
                    guard let session else { throw LabFailure("当前没有有效的 Renode 会话。") }
                    let next = try operation(session)
                    return (next, try session.snapshot(), try session.read(capture))
                }
                if let next = result.0 {
                    state = next
                    if next == .running, let old = cpuSnapshot { previousCPU = old.markedReadOnly() }
                    cpuSnapshot = nil
                }
                accept(result.1)
                if !result.2.isEmpty { history.record(result.2) }
                onSuccess?()
                errorText = nil
            } catch {
                state = .failed
                syncSound()
                report(error)
            }
        }
    }

    private func poll() {
        guard available, !busy, !polling else { return }
        polling = true
        count += 1
        let watched = watchedRegister
        let extraWindows = watchedRegistersByWindow
        let chip = registerChip
        let mirror = history.values
        let refreshClocks = count % 8 == 1 && (workspace.inspector || page == .debug)
        let refreshLessons = page == .modules || page == .instruments || instruments.visible > 0
        Task {
            defer { polling = false }
            do {
                let result = try await worker.run(priority: .normal) { session -> (BoardSnapshot, RegisterRefreshResult?, String,[UUID:LessonReading])? in
                    guard let session else { return nil }
                    var requests: [RegisterRefreshRequest] = []
                    if refreshClocks {
                        requests.append(RegisterRefreshRequest(windowID: "clock-poll", addresses: [0x40023804, 0x40023808]))
                    }
                    if let watched {
                        requests.append(RegisterRefreshRequest(windowID: "watched-register", addresses: [watched.address]))
                    }
                    for (wid, addrs) in extraWindows where !addrs.isEmpty {
                        requests.append(RegisterRefreshRequest(windowID: wid, addresses: addrs))
                    }
                    let batch = requests.isEmpty ? nil : try session.readRegisterBatch(requests: requests, chip: chip, mirror: mirror)
                    return (try session.snapshot(), batch, session.log, refreshLessons ? try session.lessonReadings() : [:])
                }
                guard let result, available, !busy else {
                    // UART drains shouldn't occur while loading or stopping.
                    if let result, state == .paused || state == .running { accept(result.0) }
                    return
                }
                accept(result.0)
                if !result.3.isEmpty {lessonReadings=result.3}
                if let batch = result.1 {
                    lastRegisterRefresh = batch.plan
                    if !batch.freshValues.isEmpty { history.record(batch.freshValues) }
                }
                if result.2 != diagnostic {
                    let new = result.2.hasPrefix(diagnostic) ? result.2.dropFirst(diagnostic.count) : Substring(result.2)
                    for line in new.split(whereSeparator: \.isNewline).suffix(12) { record(String(line)) }
                    diagnostic = result.2
                }
            } catch {
                if available && !busy {
                    state = .failed
                    syncSound()
                    report(error)
                }
            }
        }
    }

    private func syncSound() {
        buzzer.update(playing: !mute && isRunning && snapshot?.buzzer == true)
    }

    func accept(_ value: BoardSnapshot) {
        snapshot = value
        for (index, data) in value.uart.enumerated() where !data.isEmpty && (index != 0 || bridgeRX) {
            if index == 0 { lastRX=Date() }
            let lost = value.uartLost[index]
            // Keep only the contiguous tail after a dropped chunk.
            if lost > 0 { serial[index] = Data(); serialLog[index] = [] }
            received[index] += data.count + lost
            logSerial(data, index: index, outgoing: false)
            serial[index].append(data)
            if serial[index].count > SerialBytes.capacity { serial[index] = Data(serial[index].suffix(SerialBytes.capacity)) }
        }
        syncSound()
    }

    func clearSnapshots(preserveRegisterHistory: Bool = false) {
        watchingTasks = false
        taskWatchError = nil
        rtosSessionID = UUID()
        instruments.clear()
        snapshot = nil
        clearCPU()
        if preserveRegisterHistory {
            history.beginResetSegment(reason: "芯片复位")
        } else {
            history = RegisterHistory()
        }
        lessonReadings=[:];rangeOverrides=[:];analogLevels=[:];waves=[:]
        frameRevision = -1; panelImage = nil; runtime = ModuleRuntimeState()
        diagnostic = ""
        serialLog = [[], []]
        sendHistory = [[], []]
        serial = [Data(), Data()]
        received = [0, 0]
        sent = [0, 0]
        syncSound()
    }

    private func record(_ message: String) {
        outputLog.append(message)
        if outputLog.count > 120 { outputLog.removeFirst(outputLog.count - 120) }
    }

    func report(_ error: Error) {
        errorText = error.localizedDescription
        record(error.localizedDescription)
    }
}

private final class BuzzerAudio {
    private var player: AVAudioPlayer?

    func update(playing: Bool) {
        guard playing else { player?.stop(); return }
        if player == nil {
            player = try? AVAudioPlayer(data: Self.wave())
            player?.numberOfLoops = -1
            player?.volume = 0.12
        }
        if player?.isPlaying == false { player?.play() }
    }

    private static func wave() -> Data {
        let rate: UInt32 = 24_000
        let samples: UInt32 = 2_400
        var data = Data()
        func tag(_ word: String) { data.append(contentsOf: word.utf8) }
        func append<T: FixedWidthInteger>(_ number: T) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        tag("RIFF"); append(36 + samples * 2); tag("WAVE"); tag("fmt ")
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1)); append(rate)
        append(rate * 2); append(UInt16(2)); append(UInt16(16)); tag("data"); append(samples * 2)
        for i in 0..<samples { append(Int16(6_300 * sin(2 * .pi * 2_000 * Double(i) / Double(rate)))) }
        return data
    }
}
