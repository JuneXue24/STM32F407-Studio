import Foundation

public enum TraceExportFormat: String, Sendable {
    case csv, vcd
}

extension LabSession {
    public func exportTrace(_ format: TraceExportFormat, sources: [TraceSource], to url: URL) throws {
        guard let recording = try traceRecording(limit: 0), recording.state == .complete else {
            throw LabFailure("请先停止采集，再导出完整记录。")
        }
        try TraceArchive.write(recording, format: format, sources: sources, to: url)
    }

    public func archiveTrace() throws -> TraceArchive {
        guard let recording = try traceRecording(limit: 0), recording.state == .complete else {
            throw LabFailure("未取得完整采集记录。")
        }
        return try TraceArchive(source: directory.appendingPathComponent("trace.bin"))
    }
}

// Keep the full binary batch independent of the session's reusable trace.bin.
public final class TraceArchive: @unchecked Sendable {
    private let file: URL
    fileprivate init(source: URL) throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("studio-trace-" + UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: file)
    }
    deinit { try? FileManager.default.removeItem(at: file) }

    public func export(_ format: TraceExportFormat, sources: [TraceSource], to url: URL) throws {
        try Self.write(TraceRecording(url: file), format: format, sources: sources, to: url)
    }

    /// 从归档的完整原始二进制批次构建无预览省略的 TraceFrame，供示波器 2.0 精确重算使用。
    public func fullFrame() throws -> TraceFrame {
        try TraceRecording(url: file).frame
    }

    /// 返回当前归档中的原始事件总数，便于与预览帧的 omitted 计数交叉核对。
    public func rawEventCount() throws -> Int {
        try TraceRecording(url: file).count
    }

    /// 将当前归档的完整原始记录以 v2 分块捕获包格式（.stm32cap）原子落盘，供关闭 Renode 后离线回放。
    @discardableResult
    public func saveCaptureBundle(
        sources: [TraceSource],
        origin: CaptureDataOrigin = CaptureDataOrigin(),
        eventsPerChunk: Int = CaptureBundleWriter.defaultEventsPerChunk,
        probeAttenuations: [Int: Double] = [:],
        syncCapture: SyncTriggerFrozenCapture? = nil,
        to url: URL
    ) throws -> LoadedCaptureBundle {
        let frame = try fullFrame()
        return try CaptureBundleWriter.write(
            frame: frame,
            sources: sources,
            origin: origin,
            eventsPerChunk: eventsPerChunk,
            probeAttenuations: probeAttenuations,
            syncCapture: syncCapture,
            to: url
        )
    }

    /// 直接从只读 TraceFrame 导出 CSV 或 VCD 文件（不推进 MCU、不修改原捕获，供离线回放与实验报告复用）。
    public static func exportFrame(
        _ frame: TraceFrame,
        format: TraceExportFormat,
        sources: [TraceSource],
        to url: URL
    ) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".trace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw LabFailure("无法创建导出文件。")
        }
        let file = try FileHandle(forWritingTo: temporary)
        do {
            let writer = TraceWriter(file)
            if format == .csv { try writer.csv(frame, sources: sources) }
            else { try writer.vcd(frame, sources: sources) }
            try writer.flush()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temporary) }
        else { try fm.moveItem(at: temporary, to: url) }
    }

    fileprivate static func write(_ recording: TraceRecording, format: TraceExportFormat, sources: [TraceSource], to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".trace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw LabFailure("无法创建导出文件。")
        }
        let file = try FileHandle(forWritingTo: temporary)
        do {
            let writer = TraceWriter(file)
            if format == .csv { try writer.csv(recording, sources: sources) }
            else { try writer.vcd(recording, sources: sources) }
            try writer.flush()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temporary) }
        else { try fm.moveItem(at: temporary, to: url) }
    }
}

private final class TraceWriter {
    private let file: FileHandle
    private var buffer = Data()

    init(_ file: FileHandle) { self.file = file }

    func flush() throws {
        try file.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    private func write(_ line: String) throws {
        buffer.append(contentsOf: line.utf8)
        buffer.append(10)
        if buffer.count >= 64 * 1024 { try flush() }
    }

    func csv(_ recording: TraceRecording, sources: [TraceSource]) throws {
        let lookup = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
        try write("time_ns,source,origin,kind,value,overwritten_events")
        let start = max(recording.start, recording.availableFrom)
        for source in sources where !source.isBus && recording.initial[source.id] != Int32.min {
            try write("\(start),\(source.name),\(source.origin),baseline,\(recording.initial[source.id]),\(recording.overwritten)")
        }
        if let marker = recording.trigger {
            try write("\(marker),,,trigger,,\(recording.overwritten)")
        }
        for index in 0..<recording.count {
            let event = recording[index]
            guard let source = lookup[event.source] else { continue }
            let kind = source.isAnalog ? "mV" : source.isDigital ? "level" : "transaction"
            let value = source.isBus ? source.busLabel(event.value) : String(event.value)
            try write("\(event.time),\(source.name),\(source.origin),\(kind),\(value),\(recording.overwritten)")
        }
    }

    func csv(_ frame: TraceFrame, sources: [TraceSource]) throws {
        let lookup = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
        try write("time_ns,source,origin,kind,value,overwritten_events")
        let start = max(frame.start, frame.availableFrom)
        for source in sources where !source.isBus && source.id < frame.initial.count && frame.initial[source.id] != Int32.min {
            try write("\(start),\(source.name),\(source.origin),baseline,\(frame.initial[source.id]),\(frame.overwritten)")
        }
        if let marker = frame.trigger {
            try write("\(marker),,,trigger,,\(frame.overwritten)")
        }
        for event in frame.events {
            guard let source = lookup[event.source] else { continue }
            let kind = source.isAnalog ? "mV" : source.isDigital ? "level" : "transaction"
            let value = source.isBus ? source.busLabel(event.value) : String(event.value)
            try write("\(event.time),\(source.name),\(source.origin),\(kind),\(value),\(frame.overwritten)")
        }
    }

    func vcd(_ recording: TraceRecording, sources: [TraceSource]) throws {
        let digital = sources.filter(\.isDigital)
        guard !digital.isEmpty else { throw LabFailure("VCD 导出至少需要一个数字通道。") }
        let ids = Dictionary(uniqueKeysWithValues: digital.map { ($0.id, "p\($0.id)") })
        try write("$version STM32F407 Studio $end")
        try write("$timescale 1ns $end")
        try write("$comment overwritten=\(recording.overwritten) trigger_ns=\(recording.trigger ?? -1) $end")
        try write("$scope module gpio $end")
        for source in digital { try write("$var wire 1 \(ids[source.id]!) \(source.name) $end") }
        try write("$upscope $end")
        try write("$enddefinitions $end")
        var time = max(recording.start, recording.availableFrom)
        try write("#\(time)")
        try write("$dumpvars")
        for source in digital {
            let value = recording.initial[source.id]
            try write("\(value == Int32.min ? "x" : String(value))\(ids[source.id]!)")
        }
        try write("$end")
        for index in 0..<recording.count {
            let event = recording[index]
            guard let id = ids[event.source] else { continue }
            if event.time != time {
                time = event.time
                try write("#\(time)")
            }
            try write("\(event.value)\(id)")
        }
        if recording.end > time { try write("#\(recording.end)") }
    }

    func vcd(_ frame: TraceFrame, sources: [TraceSource]) throws {
        let digital = sources.filter(\.isDigital)
        guard !digital.isEmpty else { throw LabFailure("VCD 导出至少需要一个数字通道。") }
        let ids = Dictionary(uniqueKeysWithValues: digital.map { ($0.id, "p\($0.id)") })
        try write("$version STM32F407 Studio $end")
        try write("$timescale 1ns $end")
        try write("$comment overwritten=\(frame.overwritten) trigger_ns=\(frame.trigger ?? -1) $end")
        try write("$scope module gpio $end")
        for source in digital { try write("$var wire 1 \(ids[source.id]!) \(source.name) $end") }
        try write("$upscope $end")
        try write("$enddefinitions $end")
        var time = max(frame.start, frame.availableFrom)
        try write("#\(time)")
        try write("$dumpvars")
        for source in digital {
            let value = source.id < frame.initial.count ? frame.initial[source.id] : Int32.min
            try write("\(value == Int32.min ? "x" : String(value))\(ids[source.id]!)")
        }
        try write("$end")
        for event in frame.events {
            guard let id = ids[event.source] else { continue }
            if event.time != time {
                time = event.time
                try write("#\(time)")
            }
            try write("\(event.value)\(id)")
        }
        if frame.end > time { try write("#\(frame.end)") }
    }
}
