import Foundation

/// Bounded summaries from compare-smartlock-startup.py --scheduler. No raw console logs.
public struct SmartLockStartupTable: Sendable {
    public struct Row: Sendable, Identifiable, Equatable {
        public let id: String
        public let pin, commands, feedback: String
        public let entries: [String]
    }

    public static let functions = ["vTaskStartScheduler", "xPortStartScheduler", "Start_TaskFunction",
                                   "NV400_SendCMD", "Task1", "Task2"]
    private static let modes = ["off", "manual", "normal", "inverted", "stuck", "silent"]
    private static let limit = 16 * 1024
    public let rows: [Row]

    public init(url: URL) throws {
        let invalid = LabFailure("请选择本地 16 KiB 以内的普通 .tsv 入口表。")
        guard url.isFileURL, url.pathExtension.lowercased() == "tsv" else { throw invalid }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size > 0, size <= Self.limit else { throw invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: Self.limit + 1), data.count == size else { throw invalid }
        try self.init(data: data)
    }

    public init(data: Data) throws {
        let schema = LabFailure("需要 --scheduler 输出的十列 UTF-8 入口表，最多六个场景、16 KiB。")
        guard data.count <= Self.limit, var text = String(data: data, encoding: .utf8) else { throw schema }
        if text.first == "\u{feff}" { text.removeFirst() }
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        while lines.last == "" { lines = lines.dropLast() }
        let preface = ["两份 Flash 镜像一致。首次入口以 ms 计，采样在 1000 ms，manual 另采 1050 ms。",
                       "仅观测函数首次进入，不能单凭调用调度器判定调度成功、任务阻塞原因或业务完成。"]
        if lines.starts(with: preface) { lines = lines.dropFirst(2) }
        let header = ["场景", "PC4 采样", "PC5 解出 0x12/总数", "模型启动/结束"] + Self.functions
        guard lines.first == header.joined(separator: "\t"), (2...7).contains(lines.count) else { throw schema }
        var parsed = [Row]()
        for (index, line) in lines.dropFirst().enumerated() {
            let invalid = LabFailure("第 \(index + 1) 个场景重复，或采样、计数、入口时间不符。")
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 10, Self.modes.contains(fields[0]),
                  !parsed.contains(where: { $0.id == fields[0] }) else { throw invalid }
            let manual = fields[0] == "manual"
            let pins = manual ? ["0→0", "0→1", "1→0", "1→1"] : ["0", "1"]
            guard pins.contains(fields[1]),
                  let counts = fields[2].wholeMatch(of: #/(0|[1-9][0-9]?)/(0|[1-9][0-9]?)(（仅前 32 条）)?/#),
                  let hits = Int(counts.1), let total = Int(counts.2), hits <= total, total <= 32,
                  (counts.3 != nil) == (total == 32) else { throw invalid }
            if manual || fields[0] == "off" {
                guard fields[3] == "未接入" else { throw invalid }
            } else {
                guard let pair = fields[3].wholeMatch(of: #/(0|[1-9][0-9]{0,9})/(0|[1-9][0-9]{0,9})(（与末态不同）)?/#),
                      let starts = UInt32(pair.1), let ends = UInt32(pair.2), ends <= starts else { throw invalid }
            }
            let entries = Array(fields.dropFirst(4))
            guard entries.contains(where: { $0 != "无符号" }) else { throw invalid }
            for hit in entries where hit != "无符号" && hit != "未命中" {
                guard hit.wholeMatch(of: #/(0|[1-9][0-9]{0,3})\.[0-9]{3}/#) != nil,
                      let time = Double(hit), time <= (manual ? 1050 : 1000) else { throw invalid }
            }
            parsed.append(Row(id: fields[0], pin: fields[1], commands: fields[2], feedback: fields[3], entries: entries))
        }
        rows = parsed
    }
}
