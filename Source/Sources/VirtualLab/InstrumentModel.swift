import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class InstrumentModel: ObservableObject {
    enum Face: String, CaseIterable, Identifiable {
        case scope = "示波器", logic = "逻辑分析仪"
        var id: Self { self }
    }
    struct Capture: Identifiable {
        let id = UUID()
        let sessionID: UUID
        let firmwareHash: String
        let config: TraceConfig
        let frame: TraceFrame
        let archive: TraceArchive
        let face: Face
    }

    @Published var inspected: TraceAnnotation?
    @Published var settings = InstrumentSettings() {
        didSet {
            guard inspected != nil else { return }
            if oldValue.logic != settings.logic || oldValue.decoder != settings.decoder ||
                oldValue.decoderPins != settings.decoderPins || oldValue.spiMode != settings.spiMode ||
                oldValue.msb != settings.msb || oldValue.csHigh != settings.csHigh ||
                oldValue.baud != settings.baud || oldValue.bits != settings.bits ||
                oldValue.stops != settings.stops || oldValue.parity != settings.parity ||
                oldValue.canBitrate != settings.canBitrate || oldValue.i2sWordBits != settings.i2sWordBits ||
                oldValue.i2sPhilipsDelay != settings.i2sPhilipsDelay || oldValue.i2sSwapChannels != settings.i2sSwapChannels {
                inspected = nil
            }
        }
    }
    @Published private(set) var activeConfig: TraceConfig?
    @Published private(set) var frame: TraceFrame? { didSet { if inspected != nil { inspected = nil } } }
    /// 当前固定采集批次编号；切换批次或新采集时自动更新，丢弃过期异步重算结果。
    @Published private(set) var captureBatchID = UUID()
    @Published private(set) var fullRawReady = false
    @Published private(set) var recomputingRaw = false
    private var fullRawFrames: [UUID: TraceFrame] = [:]
    @Published private(set) var history: [Capture] = []
    @Published private(set) var frozen: Capture?
    @Published var reference: TraceFrame?
    @Published var persistence = false {
        didSet { if !persistence { trails.removeAll() } }
    }
    @Published private(set) var trails: [TraceFrame] = []
    @Published var comparisons: Set<UUID> = []
    @Published var alignTriggers = true
    /// v0.41.1 多仪器同步触发协调对象与最新冻结快照。
    let syncCoordinator = SyncCaptureCoordinator(
        configuration: SyncTriggerConfiguration(
            source: .analogThreshold(sourceID: SyncMotorStallScenario.scopeCurrentSourceID, instrument: .oscilloscope),
            condition: .risingThreshold(1_200),
            windowDurationNS: 10_000_000,
            preTriggerNS: 3_000_000,
            endPolicy: .freezeSingle
        )
    )
    @Published private(set) var syncState: SyncCoordinatorState = .idle
    @Published private(set) var latestSyncCapture: SyncTriggerFrozenCapture?
    /// v0.41.2 离线只读波形回放状态（显式区分「离线波形回放」与「固件重新执行」）。
    @Published private(set) var executionMode: ReplayExecutionMode = .liveFirmwareExecution
    @Published private(set) var offlineReplay: OfflineReplaySession?
    @Published private(set) var replayPlayheadNS: Int64 = 0
    @Published var replayRate: Double = 1.0 {
        didSet { offlineReplay?.setPlaybackRate(replayRate) }
    }

    func saveCaptureBundle() {
        guard let capture = frozen, !collecting, !busy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "stm32cap") ?? .data]
        panel.nameFieldStringValue = "STM32F407-capture.stm32cap"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sources = capture.config.sources
        let origin = CaptureDataOrigin(
            sourceKind: latestSyncCapture != nil ? .syncTriggerCapture : .liveCapture,
            boardName: "STM32F407VET6",
            firmwareHash: capture.firmwareHash
        )
        let attens = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, probeAttenuation(for: $0)) })
        let syncCap = latestSyncCapture
        run {
            try await Task.detached(priority: .utility) {
                _ = try capture.archive.saveCaptureBundle(
                    sources: sources,
                    origin: origin,
                    probeAttenuations: attens,
                    syncCapture: syncCap,
                    to: url
                )
            }.value
        }
    }

    func openCaptureBundle() {
        guard !collecting, !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "stm32cap") ?? .data,
            UTType(filenameExtension: "bin") ?? .data
        ]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let session = try OfflineReplaySession(url: url)
            session.setPlaybackRate(replayRate)
            offlineReplay = session
            executionMode = .offlineWaveformReplay
            replayPlayheadNS = session.playheadNS
            clearTrails()
            captureBatchID = UUID()
            var loadedConfig = TraceConfig(sources: session.bundle.sources.isEmpty ? config.sources : session.bundle.sources)
            loadedConfig.windowNS = max(10_000, session.bundle.frame.end - session.bundle.frame.start)
            activeConfig = loadedConfig
            frame = session.bundle.frame
            fullRawReady = true
            recomputingRaw = false
            focus = loadedConfig.sources.first
            scale = 0
            offset = 0
            error = nil
        } catch {
            report(error)
        }
    }

    func exitOfflineReplay() {
        offlineReplay = nil
        executionMode = .liveFirmwareExecution
        replayPlayheadNS = 0
    }

    func seekReplay(to timeNS: Int64) {
        guard let session = offlineReplay else { return }
        replayPlayheadNS = session.seek(toTimeNS: timeNS)
        jumpToTime(replayPlayheadNS)
    }

    func jumpReplayToTrigger() {
        guard let session = offlineReplay else { return }
        replayPlayheadNS = session.jumpToTrigger()
        jumpToTime(replayPlayheadNS)
    }

    func stepOfflineReplay(realDeltaMS: Double = 1.0) {
        guard let session = offlineReplay else { return }
        session.setPlaybackRate(replayRate)
        replayPlayheadNS = session.stepPlayback(realDeltaMS: realDeltaMS)
        jumpToTime(replayPlayheadNS)
    }

    func armSyncTrigger() {
        let winNS = UInt64(max(10_000, config.windowNS))
        let preNS = (winNS * UInt64(settings.syncPreTriggerPercent)) / 100
        var nextCfg = syncCoordinator.configuration
        nextCfg.windowDurationNS = winNS
        nextCfg.preTriggerNS = preNS
        nextCfg.endPolicy = settings.syncEndPolicy
        do {
            try syncCoordinator.arm(configuration: nextCfg)
            syncState = syncCoordinator.state
            error = nil
        } catch {
            report(error)
        }
    }

    func cancelSyncTrigger() {
        syncCoordinator.cancel()
        syncState = syncCoordinator.state
    }

    func runMotorStallSyncDemo() {
        do {
            let result = try SyncMotorStallScenario.run()
            latestSyncCapture = result.capture
            syncState = .frozen
            error = nil
        } catch {
            report(error)
        }
    }

    func clearTrails() { trails.removeAll() }

    private func rememberSweep() {
        guard persistence, armedFace == .scope, let frame, frame.omitted == 0,
              frame.end > frame.start, frame.end != trails.first?.end else { return }
        trails.insert(frame, at: 0)
        if trails.count > 5 { trails.removeLast() }
    }

    var comparisonShots: [Capture] {
        history.filter { shot in
            shot.face == .scope && shot.id != frozen?.id && shot.frame.omitted == 0 &&
                shot.config.sources.contains { shownSources.contains($0) }
        }
    }

    var overlays: [ScopeOverlay] {
        guard face == .scope, let frame, frame.omitted == 0 else { return [] }
        var result: [ScopeOverlay] = []
        for (i, trail) in trails.enumerated() {
            result.append(ScopeOverlay(frame: trail, sources: shownSources, opacity: 0.38 - 0.065 * Double(i), number: nil))
        }
        for shot in comparisonShots where comparisons.contains(shot.id) {
            let index = history.firstIndex { $0.id == shot.id } ?? 0
            result.append(ScopeOverlay(frame: shot.frame, sources: shot.config.sources, opacity: 0.76, number: index + 1))
        }
        return result
    }
    @Published private(set) var collecting = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published var focus: TraceSource?
    @Published var offset = 1.0
    @Published var snap = true
    var generatorVisible = false
    @Published var visible = 0
    private var timer: Task<Void, Never>?
    private var generation = UUID()
    private var sessionID = UUID()
    private var hash = ""
    private var armedFace: Face = .scope

    var face: Face {
        get { settings.logic ? .logic : .scope }
        set { settings.logic = newValue == .logic; focus = nil }
    }
    var config: TraceConfig {
        get { settings.logic ? settings.logicConfig : settings.scopeConfig }
        set { if settings.logic { settings.logicConfig = newValue } else { settings.scopeConfig = newValue } }
    }
    var scale: Int {
        get { settings.logic ? settings.logicZoom : settings.scopeZoom }
        set { if settings.logic { settings.logicZoom = newValue } else { settings.scopeZoom = newValue } }
    }
    var cursorA: Double {
        get { settings.logic ? settings.logicCursors[0] : settings.scopeCursors[0] }
        set { if settings.logic { settings.logicCursors[0] = newValue } else { settings.scopeCursors[0] = newValue } }
    }
    var cursorB: Double {
        get { settings.logic ? settings.logicCursors[1] : settings.scopeCursors[1] }
        set { if settings.logic { settings.logicCursors[1] = newValue } else { settings.scopeCursors[1] = newValue } }
    }
    var channel: Int { (focus ?? shownSources.first)?.id ?? 0 }
    var style: ChannelStyle {
        get { settings.styles[channel] ?? ChannelStyle() }
        set { settings.styles[channel] = newValue }
    }
    var shownSources: [TraceSource] {
        let sources = activeConfig?.sources ?? config.sources
        return face == .scope ? Array(sources.filter { !$0.isBus }.prefix(4)) : sources.filter { !$0.isAnalog }
    }

    /// 优先返回当前批次的完整无省略原始帧，避免直接拿预览省略帧当精确测量依据。
    var analysisFrame: TraceFrame? {
        fullRawFrames[captureBatchID] ?? frame
    }

    /// 固定测量窗口始终锚定当前采集批次的起止区间，不受显示缩放、平移或视图宽度影响。
    var lockedMeasurementWindow: ClosedRange<Int64>? {
        guard let current = analysisFrame, current.end > current.start else { return nil }
        return current.start...current.end
    }

    func probeAttenuation(for source: TraceSource) -> Double {
        let value = settings.styles[source.id]?.probeAttenuation ?? 1.0
        return (value.isFinite && value > 0) ? value : 1.0
    }

    func scopeMeasurement(for source: TraceSource) -> ScopeMeasurement? {
        guard let current = analysisFrame else { return nil }
        return current.measureScope(
            source,
            window: lockedMeasurementWindow,
            probeAttenuation: probeAttenuation(for: source)
        )
    }

    /// 逻辑分析仪 2.0 16 路位掩码与时间块索引视图。
    var logicStore: LogicCaptureStore? {
        guard let current = analysisFrame else { return nil }
        let digital = shownSources.filter(\.isDigital)
        guard !digital.isEmpty else { return nil }
        return LogicCaptureStore(frame: current, sources: digital)
    }

    var shownWindow: ClosedRange<Int64> {
        let current = analysisFrame
        let start = current?.start ?? 0
        let end = max(start + 1, current?.end ?? config.windowNS)
        let full = end - start
        let width = max(1, full >> scale)
        let left = start + Int64(Double(full - width) * offset)
        return left...(left + width)
    }

    /// 定位到指定虚拟时间戳（用于边沿搜索、多条件触发与总线切换快速跳转）。
    func jumpToTime(_ timeNS: Int64, spanNS: Int64? = nil) {
        guard !collecting, let current = analysisFrame, timeNS >= current.start, timeNS <= current.end else { return }
        let full = max(1, current.end - current.start)
        let target = spanNS.map { max(1, $0) } ?? max(1, full / 16)
        var zoom = 0
        while zoom < 12 && full >> (zoom + 1) >= target { zoom += 1 }
        scale = zoom
        let width = max(1, full >> zoom)
        let travel = full - width
        let left = min(travel, max(0, timeNS - current.start - width / 2))
        offset = Double(left) / Double(max(1, travel))
        cursorA = cursorPosition(timeNS)
    }

    func inspectFrame(_ item: TraceAnnotation) {
        guard !collecting, face == .logic, let current = analysisFrame, item.time >= current.start, item.end <= current.end else { return }
        let full = max(1, current.end - current.start)
        let duration = max(0, item.end - item.time)
        let target = duration > 0 ? duration + max(2, duration / 2) : max(1, full / 16)
        var zoom = 0
        while zoom < 12 && full >> (zoom + 1) >= target { zoom += 1 }
        scale = zoom
        let width = max(1, full >> zoom)
        let travel = full - width
        let left = min(travel, max(0, item.time - current.start - (width - duration) / 2))
        offset = Double(left) / Double(max(1, travel))
        cursorA = cursorPosition(item.time)
        cursorB = cursorPosition(item.end)
        inspected = item
    }

    func cursorPosition(_ time: Int64) -> Double {
        let window = shownWindow
        return max(0, min(1, Double(time - window.lowerBound) / Double(window.upperBound - window.lowerBound)))
    }

    func snapCursor(_ fraction: Double) -> Double {
        guard snap, let frame, let source = focus ?? shownSources.first else { return fraction }
        let window = shownWindow
        let span = Double(window.upperBound - window.lowerBound)
        let target = window.lowerBound + Int64(span * fraction)
        guard let edge = frame.series(source).events.filter({ window.contains($0.time) })
            .min(by: { abs($0.time - target) < abs($1.time - target) }) else { return fraction }
        return Double(edge.time - window.lowerBound) / span
    }

    func autoScale() {
        guard let current = analysisFrame, let source = focus ?? shownSources.first else { return }
        let measurement = current.measureScope(
            source,
            window: lockedMeasurementWindow,
            probeAttenuation: probeAttenuation(for: source)
        )
        let peak = max(abs(measurement.maxVolts ?? 3.3), abs(measurement.minVolts ?? 0))
        style.volts = [0.2, 0.5, 1, 2, 5, 10].first { $0 * 6 >= peak } ?? 10
        style.shift = 0
        scale = 0
        if measurement.integrity.isComplete, let period = measurement.periodNS, period > 0 {
            scale = min(12, max(0, Int(log2(max(1, Double(current.end - current.start) / (3 * Double(period)))))))
        }
        offset = 1
    }

    func add(_ source: TraceSource) {
        guard !config.sources.contains(source), config.sources.count < (settings.logic ? 16 : 4) else { return }
        config.sources.append(source)
        focus = source
    }

    func clear() {
        generation = UUID()
        sessionID = UUID()
        captureBatchID = UUID()
        fullRawFrames.removeAll()
        fullRawReady = false
        recomputingRaw = false
        timer?.cancel()
        timer = nil
        collecting = false
        busy = false
        frame = nil
        activeConfig = nil
        history = []
        comparisons.removeAll()
        clearTrails()
        reference = nil
        frozen = nil
        focus = nil
        error = nil
    }

    func arm(_ lab: LabModel) {
        guard lab.available, !lab.busy, !busy, !collecting else { return }
        let settings = config
        let ticket = generation
        let worker = lab.worker
        armedFace = face
        hash = lab.firmware?.sha256 ?? ""
        run {
            try await worker.run { session in
                guard let session else { throw LabFailure("请先加载固件。") }
                try session.armTrace(settings)
            }
            guard self.generation == ticket else { return }
            self.clearTrails()
            self.captureBatchID = UUID()
            self.fullRawReady = false
            self.recomputingRaw = false
            self.frame = nil
            self.frozen = nil
            self.focus = settings.sources.first
            self.activeConfig = settings
            self.collecting = true
            self.startPolling(lab)
        }
    }

    private func retain(_ final: TraceFrame, _ archive: TraceArchive, _ config: TraceConfig) {
        let shot = Capture(sessionID: sessionID, firmwareHash: hash, config: config, frame: final, archive: archive, face: armedFace)
        frozen = shot
        history.insert(shot, at: 0)
        if history.count > 4 {
            let dropped = history.removeLast()
            fullRawFrames.removeValue(forKey: dropped.id)
        }
        comparisons.formIntersection(Set(history.map(\.id)))
        captureBatchID = shot.id
        frame = final
        fullRawReady = (final.omitted == 0)
        if final.omitted > 0 {
            recomputeFullRaw(for: shot)
        } else {
            recomputingRaw = false
        }
    }

    func recall(_ shot: Capture) {
        guard !collecting, !busy else { return }
        clearTrails()
        face = shot.face
        activeConfig = shot.config
        frozen = shot
        captureBatchID = shot.id
        frame = shot.frame
        focus = shot.config.sources.first
        fullRawReady = (shot.frame.omitted == 0 || fullRawFrames[shot.id] != nil)
        if shot.frame.omitted > 0 && fullRawFrames[shot.id] == nil {
            recomputeFullRaw(for: shot)
        } else {
            recomputingRaw = false
        }
    }

    /// 当预览帧存在 omitted > 0 时，从同批次归档的完整原始记录异步恢复全量帧；切换批次时自动丢弃过期结果。
    private func recomputeFullRaw(for shot: Capture) {
        let targetBatch = shot.id
        let ticket = generation
        let expectedStart = shot.frame.start
        let expectedEnd = shot.frame.end
        let archive = shot.archive
        recomputingRaw = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = try? archive.fullFrame()
            await MainActor.run { [weak self] in
                guard let self, self.generation == ticket, self.captureBatchID == targetBatch else { return }
                self.recomputingRaw = false
                if let loaded, loaded.omitted == 0, loaded.start == expectedStart, loaded.end == expectedEnd {
                    self.fullRawFrames[targetBatch] = loaded
                    self.fullRawReady = true
                }
            }
        }
    }

    func stop(_ lab: LabModel) {
        guard !busy, collecting else { return }
        run { try await self.finish(lab) }
    }

    func finish(_ lab: LabModel) async throws {
        guard collecting, let config = activeConfig else { return }
        timer?.cancel()
        collecting = false
        let ticket = generation
        let result = try await lab.worker.run { session -> (TraceFrame, TraceArchive) in
            guard let session else { throw LabFailure("当前没有会话。") }
            try session.stopTrace()
            guard let final = try session.traceFrame() else { throw LabFailure("采集记录不可用。") }
            return (final, try session.archiveTrace())
        }
        if ticket == generation { retain(result.0, result.1, config) }
    }

    func export(_ format: TraceExportFormat) {
        guard let capture = frozen, !collecting, !busy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        panel.nameFieldStringValue = "STM32F407-trace.\(format.rawValue)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run {
            try await Task.detached(priority: .utility) {
                try capture.archive.export(format, sources: capture.config.sources, to: url)
            }.value
        }
    }

    /// v0.41.3 只读导出自动测量与实验报告套件（Markdown + JSON + CSV/VCD/PNG），默认去除本机私有路径，绝不推进 MCU 或修改原捕获。
    func exportExperimentReport(firmwareName: String, firmwareHash: String, pngData: Data? = nil) {
        guard let currentFrame = analysisFrame, !collecting, !busy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "STM32F407-experiment-report.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let dir = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent
        let sources = activeConfig?.sources ?? config.sources
        let effectiveFirmwareName = firmwareName.isEmpty ? "firmware.elf" : firmwareName
        let effectiveHash = firmwareHash.isEmpty ? (frozen?.firmwareHash ?? offlineReplay?.bundle.origin.firmwareHash ?? "") : firmwareHash
        let truncated = offlineReplay?.bundle.isTruncated ?? false
        let currentConfig = activeConfig ?? config
        let triggerSummary = ExperimentTriggerSummary(
            mode: currentConfig.mode.label,
            source: currentConfig.primary?.name ?? sources.first?.name ?? "默认通道",
            condition: currentConfig.trigger.label,
            preTriggerText: "\(currentConfig.pretrigger)%",
            triggerTimeNS: currentFrame.trigger,
            masterTriggerEventID: latestSyncCapture?.masterTriggerEventID
        )
        let expectations: [MeasurementExpectation] = sources.filter { !$0.isBus }.flatMap { src -> [MeasurementExpectation] in
            let atten = probeAttenuation(for: src)
            return [
                MeasurementExpectation(
                    id: "vpp-\(src.id)",
                    label: "\(src.name) 峰峰值",
                    sourceID: src.id,
                    sourceName: src.name,
                    metric: .peakToPeakVolts,
                    probeAttenuation: atten
                ),
                MeasurementExpectation(
                    id: "freq-\(src.id)",
                    label: "\(src.name) 频率",
                    sourceID: src.id,
                    sourceName: src.name,
                    metric: .frequencyHz,
                    probeAttenuation: atten
                )
            ]
        }
        let firmware = ExperimentFirmwareSummary(
            firmwareName: effectiveFirmwareName,
            sha256: effectiveHash,
            boardName: offlineReplay?.bundle.origin.boardName ?? "STM32F407VET6",
            buildNote: executionMode.title
        )
        let wiring = sources.map {
            ExperimentWiringItem(id: "wire-\($0.id)", netName: $0.name, endpoints: [$0.name, face.rawValue], note: $0.origin.rawValue)
        }
        run {
            try await Task.detached(priority: .utility) {
                _ = try ExperimentReportExporter.exportSuite(
                    title: "STM32F407 Studio 自动测量与实验报告",
                    frame: currentFrame,
                    sources: sources,
                    expectations: expectations,
                    firmware: firmware,
                    wiring: wiring,
                    trigger: triggerSummary,
                    bundleTruncated: truncated,
                    stripPrivatePaths: true,
                    includeCSV: true,
                    includeVCD: sources.contains(where: \.isDigital),
                    pngData: pngData,
                    toDirectory: dir,
                    baseName: baseName
                )
            }.value
        }
    }

    func report(_ error: Error) { self.error = error.localizedDescription }

    private func run(operation: @escaping () async throws -> Void) {
        let ticket = generation
        busy = true
        error = nil
        Task {
            defer { if generation == ticket { busy = false } }
            do { try await operation() }
            catch { if generation == ticket { report(error) } }
        }
    }

    private func startPolling(_ lab: LabModel) {
        let ticket = generation
        timer?.cancel()
        timer = Task { [weak self, weak lab] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(self?.visible == 0 ? 350 : 100))
                guard let self, let lab, !Task.isCancelled, generation == ticket else { return }
                guard !busy, !lab.busy, lab.available, let settings = activeConfig else { continue }
                let repeating = settings.mode != .single && settings.trigger != .off
                do {
                    let result = try await lab.worker.run(priority: .low) { session -> (TraceFrame, TraceArchive?)? in
                        guard let session, let next = try session.traceFrame() else { return nil }
                        let archive = next.state == .complete ? try session.archiveTrace() : nil
                        if repeating && next.state == .complete { try session.rearmTrace() }
                        return (next, archive)
                    }
                    guard !Task.isCancelled, generation == ticket, !busy else { continue }
                    guard let (next, archive) = result else { continue }
                    if archive != nil || next.state != .waiting || settings.mode == .auto { rememberSweep() }
                    if let archive { retain(next, archive, settings) }
                    else if next.state != .waiting || settings.mode == .auto { frame = next }
                    if next.state == .complete && !repeating { collecting = false; return }
                } catch {
                    guard generation == ticket, !Task.isCancelled else { return }
                    collecting = false
                    report(error)
                    return
                }
            }
        }
    }
}

extension InstrumentModel {
    func captureBurst(_ lab: LabModel, pin: Pin, idleHigh: Bool, width: Int, gap: Int, count: Int) {
        guard lab.available, !lab.busy, !busy, !collecting else { return }
        lab.boardAction({ session in
            try session.captureBurst(pin: pin, idleHigh: idleHigh, widthUS: width, gapUS: gap, count: count)
        }) { result in
            let (captured, final, archive) = result
            self.error = nil
            self.face = .logic
            self.armedFace = .logic
            self.hash = lab.firmware?.sha256 ?? ""
            self.activeConfig = captured
            self.focus = captured.sources.first
            self.scale = 0
            self.offset = 1
            self.retain(final, archive, captured)
            lab.select(.instruments)
        }
    }
}

// Isolated display fixture for the signed app's workspace check.
extension InstrumentModel {
    static func checkFrameNavigation() -> Bool {
        let test = InstrumentModel()
        test.face = .logic
        test.frame = .displayTestPulse()
        test.inspectFrame(TraceAnnotation(time: 600, end: 700, text: "byte"))
        guard test.shownWindow.contains(600), test.shownWindow.contains(700),
              test.scale == 2, test.cursorA < test.cursorB, test.inspected != nil else { return false }
        test.settings.spiMode = 2
        guard test.inspected == nil else { return false }
        test.inspectFrame(TraceAnnotation(time: 1000, end: 1000, text: "STOP"))
        return test.shownWindow.upperBound == 1000 && test.cursorA == 1 && test.cursorB == 1
    }
}

extension InstrumentModel {
    func captureSPI(_ lab: LabModel) {
        guard lab.available, !lab.isRunning, !lab.busy, !collecting, !busy else { return }
        let config = SPICapture.config
        lab.boardAction({ session -> (TraceFrame,TraceArchive,BoardSnapshot) in
            try session.armTrace(config)
            do {
                try session.advance(milliseconds: 15)
                try session.stopTrace()
                guard let frame = try session.traceFrame() else { throw LabFailure("没有可用的 SPI 采集记录。") }
                return (frame, try session.archiveTrace(), try session.snapshot())
            } catch {
                try? session.stopTrace()
                throw error
            }
        }) { result in
            let (frame, archive, board) = result
            lab.cpuSnapshot = nil
            lab.state = .paused
            lab.accept(board)
            self.error = nil
            self.face = .logic
            self.armedFace = .logic
            self.hash = lab.firmware?.sha256 ?? ""
            self.activeConfig = config
            self.focus = config.sources.first
            self.scale = 0
            self.offset = 1
            self.retain(frame, archive, config)
            lab.dismissError()
        }
    }

    func spiTiming(_ record: NORTransaction) -> TimingSelection {
        let capture = history.lazy.filter { $0.face == .logic && $0.sessionID == self.sessionID }
            .compactMap { SPICapture(record, frame: $0.frame, config: $0.config) }.first
        return TimingSelection(record: record, capture: capture)
    }
}
