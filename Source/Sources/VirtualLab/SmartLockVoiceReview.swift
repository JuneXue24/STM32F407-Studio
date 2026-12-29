import Foundation
import LabCore

/// Independent timestamps. A matching command byte does not establish a causal link.
struct SmartLockVoiceTimeline {
    struct Row {
        let ns: Int64
        let command: UInt8?
        let source: String
        let detail: String
    }

    let rows: [Row]
    let commands: [UInt8]

    init(decoded: [SmartLockVoice], events: [NV400Report.Event], entries: [SmartLockEntry]) {
        var all = decoded.map {
            Row(ns: $0.startNS, command: $0.command, source: "PC5", detail: "命令起点 · 起始低 \($0.leadNS) ns")
        }
        for event in events {
            let label: String = switch event.kind {
            case .start: "模型启动"
            case .finish: "模型结束"
            case .rejected: "忙时拒绝"
            case .silent: "无应答"
            }
            all.append(Row(ns: event.timeNS, command: event.command, source: "NV400F", detail: label))
        }
        for entry in entries {
            guard let ns = entry.timeNS else { continue }
            all.append(Row(ns: ns, command: nil, source: "CPU 入口", detail: entry.name))
        }
        // Swift sort is stable. Preserve the original order within each source at equal times.
        rows = all.sorted { $0.ns < $1.ns }
        commands = Set(rows.compactMap(\.command)).sorted()
    }

    func filtered(command: UInt8?, includeEntries: Bool) -> [Row] {
        rows.filter { row in
            guard let byte = row.command else { return includeEntries }
            return command == nil || byte == command
        }
    }
}

/// A session-local note only. No path, bookmark, audio bytes or playback authority.
struct SmartLockVoiceDraft {
    struct Candidate: Equatable {
        let name: String
        let bytes: Int
    }

    private(set) var notes: [UInt8: Candidate] = [:]
    private(set) var notice = ""

    mutating func remove(_ command: UInt8) {
        notes.removeValue(forKey: command)
        notice = ""
    }

    mutating func choose(_ url: URL, for command: UInt8) {
        do {
            let invalid = LabFailure("请选择非空的本地教学 WAV 或 AIFF 普通文件。")
            guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
                  ["wav", "aiff", "aif"].contains(url.pathExtension.lowercased()) else { throw invalid }
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                  size > 0 else { throw invalid }
            notes[command] = Candidate(name: url.lastPathComponent, bytes: size)
            notice = ""
        } catch {
            notice = ((error as? LabFailure)?.localizedDescription ?? "无法读取文件属性。")
                + (notes[command] == nil ? "" : " 已保留原候选。")
        }
    }
}

/// Only closed, matching model intervals count toward measured BUSY time.
struct SmartLockBusyReview {
    var lines: [String] = []
    private(set) var durationNS: Int64 = 0
    init(_ report: NV400Report, entries: [SmartLockEntry]) {
        var start: NV400Report.Event?
        var total: Int64 = 0
        var count = 0
        for event in report.events {
            switch event.kind {
            case .start: start = event
            case .finish:
                guard let first = start, first.command == event.command,
                      first.timeNS <= event.timeNS else { continue }
                total += event.timeNS - first.timeNS
                count += 1
                let hits = entries.filter {
                    guard let t = $0.timeNS else { return false }
                    return t >= first.timeNS && t < event.timeNS
                }.map(\.name)
                lines.append(String(format: "0x%02X · %lld–%lld ns", first.command, first.timeNS, event.timeNS)
                             + (hits.isEmpty ? "" : " · 首次入口 " + hits.joined(separator: "、")))
                start = nil
            case .silent, .rejected: break
            }
        }
        durationNS = total
        let level = report.mode == .inverted ? "低" : "高"
        lines.insert("PC4 \(level)忙 · 完整区间 \(count) 段 · 共 \(total) ns", at: 0)
        if let start { lines.append("自 \(start.timeNS) ns 起未见结束，不计入总时长。") }
    }
}
