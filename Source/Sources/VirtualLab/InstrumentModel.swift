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

    @Published var face: Face = .scope
    @Published var config = TraceConfig(sources: [TraceSource.gpio(Pin("PC4")!), TraceSource.gpio(Pin("PA0")!)])
    @Published private(set) var activeConfig: TraceConfig?
    @Published private(set) var frame: TraceFrame?
    @Published private(set) var collecting = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published var focus: TraceSource?
    @Published var scale = 0
    @Published var offset = 1.0
    @Published var cursorA = 0.3
    @Published var cursorB = 0.7
    @Published var voltsPerDiv = 1.0

    private var timer: Task<Void, Never>?
    private var generation = UUID()

    var shownSources: [TraceSource] {
        let sources = activeConfig?.sources ?? config.sources
        return face == .scope ? Array(sources.filter { !$0.isBus }.prefix(4)) : sources.filter { !$0.isAnalog }
    }

    var shownWindow: ClosedRange<Int64> {
        let start = frame?.start ?? 0
        let end = max(start + 1, frame?.end ?? config.windowNS)
        let full = end - start
        let width = max(1, full >> scale)
        let left = start + Int64(Double(full - width) * offset)
        return left...(left + width)
    }

    func add(_ source: TraceSource) {
        guard !config.sources.contains(source), config.sources.count < 16 else { return }
        config.sources.append(source)
        focus = source
    }

    func clear() {
        generation = UUID()
        timer?.cancel()
        timer = nil
        collecting = false
        busy = false
        frame = nil
        activeConfig = nil
        error = nil
    }

    func arm(_ lab: LabModel) {
        guard lab.available, !lab.busy, !busy, !collecting else { return }
        let settings = config
        let ticket = generation
        let worker = lab.worker
        run {
            _ = try await worker.run { session in
                guard let session else { throw LabFailure("请先加载固件。") }
                try session.armTrace(settings)
            }
            guard self.generation == ticket else { return }
            self.frame = nil
            self.activeConfig = settings
            self.collecting = true
            self.startPolling(lab)
        }
    }

    func stop(_ lab: LabModel) {
        guard !busy, collecting else { return }
        let worker = lab.worker
        let ticket = generation
        run {
            let final = try await worker.run { session -> TraceFrame? in
                guard let session else { return nil }
                try session.stopTrace()
                return try session.traceFrame()
            }
            guard self.generation == ticket else { return }
            self.timer?.cancel()
            self.timer = nil
            self.collecting = false
            if let final { self.frame = final }
        }
    }

    func export(_ format: TraceExportFormat, lab: LabModel) {
        guard let sources = activeConfig?.sources, frame?.state == .complete, !collecting, !busy, lab.available else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .plainText]
        panel.nameFieldStringValue = "STM32F407-trace.\(format.rawValue)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let worker = lab.worker
        run {
            _ = try await worker.run { session in
                guard let session else { throw LabFailure("会话已关闭。") }
                try session.exportTrace(format, sources: sources, to: url)
            }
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
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let lab, !Task.isCancelled, generation == ticket else { return }
                guard !busy, !lab.busy, lab.available, let settings = activeConfig else { continue }
                let repeating = settings.mode != .single && settings.trigger != .off
                do {
                    let next = try await lab.worker.run { session -> TraceFrame? in
                        guard let session, let next = try session.traceFrame() else { return nil }
                        // Normal holds the last completed shot while it waits for the next trigger.
                        if repeating && next.state == .complete { try session.rearmTrace() }
                        return next
                    }
                    guard !Task.isCancelled, generation == ticket, !busy else { continue }
                    guard let next else { clear(); return }
                    if next.state != .waiting || settings.mode == .auto {
                        frame = next
                    }
                    if next.state == .complete && !repeating {
                        collecting = false
                        return
                    }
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
