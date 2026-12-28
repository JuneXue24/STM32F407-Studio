import Foundation
import LabCore

/// Local teaching exports only. Never mix an imported trace with the current bench session.
struct SmartLockRTOSImport {
    struct Switch {
        let tick: Int
        let task: String
        let priority: Int
    }

    struct Scenario {
        let mode: String
        var rows: [Switch] = []
    }

    enum Trace {
        case schedule([Scenario])
    }

    private(set) var trace: Trace?
    private(set) var notice = ""
    private(set) var revision = 0

    mutating func load(_ url: URL) {
        do {
            let invalid = LabFailure("请选择本地普通 CSV 文件，最大 256 KiB。")
            guard url.isFileURL, url.pathExtension.lowercased() == "csv" else { throw invalid }
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                  (1...Self.limit).contains(size) else { throw invalid }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: Self.limit + 1), data.count == size else { throw invalid }
            trace = try Self.decode(data)
            revision += 1
            notice = ""
        } catch {
            notice = ((error as? LabFailure)?.localizedDescription ?? "读取教学跟踪失败。")
                + (trace == nil ? "" : " 已保留上一份记录。")
        }
    }

    private static let limit = 256 * 1024

    static func decode(_ data: Data) throws -> Trace {
        let invalid = LabFailure("需要教学脚本导出的完整 UTF-8 CSV。")
        guard data.count <= limit, var text = String(data: data, encoding: .utf8) else { throw invalid }
        if text.first == "\u{feff}" { text.removeFirst() }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        while lines.last == "" { lines.removeLast() }
        guard (2...4737).contains(lines.count) else { throw invalid }
        let header = lines.removeFirst()
        let rows = lines.map { $0.components(separatedBy: ",") }
        switch header {
        case "mode,sequence,tick_5000hz,task,priority":
            return .schedule(try schedule(rows))
        default: throw invalid
        }
    }

    private static func number(_ field: String, max: Int) -> Int? {
        guard let value = Int(field), (0...max).contains(value), String(value) == field else { return nil }
        return value
    }

    private static func schedule(_ rows: [[String]]) throws -> [Scenario] {
        let priorities = ["Start": 3, "First": 2, "Second": 1, "IDLE": 0]
        var groups: [Scenario] = []
        for (index, f) in rows.enumerated() {
            let invalid = LabFailure("第 \(index + 2) 行的场景、切入序号、节拍或优先级无效。")
            guard f.count == 5, ["normal", "inverted", "silent", "stuck"].contains(f[0]),
                  let tick = number(f[2], max: 740), let priority = priorities[f[3]],
                  f[4] == String(priority) else { throw invalid }
            if groups.last?.mode != f[0] {
                guard !groups.contains(where: { $0.mode == f[0] }) else { throw invalid }
                groups.append(Scenario(mode: f[0]))
            }
            let i = groups.count - 1
            let sequence = groups[i].rows.count + 1
            guard sequence <= 37 * 32, f[1] == String(sequence),
                  tick >= (groups[i].rows.last?.tick ?? 0) else { throw invalid }
            groups[i].rows.append(Switch(tick: tick, task: f[3], priority: priority))
        }
        for group in groups {
            let names = group.rows.map(\.task)
            let invalid = LabFailure("任务切入与教学场景不符，或缺少首尾记录。")
            guard names.first == "Start", names.last == "IDLE" else { throw invalid }
            if group.mode == "normal" || group.mode == "inverted" {
                guard let a = names.firstIndex(of: "First"), let b = names.firstIndex(of: "Second"),
                      a < b else { throw invalid }
            } else if names.contains("First") || names.contains("Second") {
                throw invalid
            }
        }
        return groups
    }
}
