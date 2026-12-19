import Foundation

/// Only changes of pxCurrentTCB observed during PendSV, in bus callback order.
/// The timestamp refers to the pointer write, not the first instruction in a task.
public struct RTOSTaskWatch: Sendable {
    public struct Change: Identifiable, Sendable {
        public let id: Int
        public let time: Int64
        public let tick: UInt32?
        public let from, to, pc: UInt32
        public let inSwitchRoutine: Bool
    }

    public let recording: Bool
    public let lost, ignored, unchanged: Int
    public let start, end: Int64
    public let changes: [Change]

    init(_ data: String, routine: Range<UInt32>? = nil) throws {
        let invalid = LabFailure("PendSV 追踪记录无效，可停止追踪后重新开始或使用定时采样。")
        guard data.utf8.count <= 16384 else { throw invalid }
        let lines = data.split(whereSeparator: \.isNewline)
        let header = lines.first?.split(separator: ",", omittingEmptySubsequences: false) ?? []
        guard header.count == 7, header[0] == "TS1", ["0","1"].contains(header[1]),
              let lost = Int(header[2]), (0...(Int.max - 128)).contains(lost),
              let ignored = Int(header[3]), ignored >= 0,
              let unchanged = Int(header[4]), unchanged >= 0,
              let start = Int64(header[5]), start >= 0, let end = Int64(header[6]), end >= start,
              lines.count <= 129, lost == 0 || lines.count == 129 else { throw invalid }
        recording = header[1] == "1"
        self.lost = lost
        self.ignored = ignored
        self.unchanged = unchanged
        self.start = start
        self.end = end
        var events: [Change] = []
        for line in lines.dropFirst() {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == 5, let time = Int64(fields[0]),
                  time >= (events.last?.time ?? start), time <= end,
                  let rawTick = Int64(fields[1]), rawTick >= -1, rawTick <= Int64(UInt32.max),
                  let from = UInt32(fields[2]), DebugWatch.valid(from),
                  let to = UInt32(fields[3]), DebugWatch.valid(to), from != to,
                  let pc = UInt32(fields[4]), pc & 1 == 0,
                  ignored > 0 || events.last == nil || events.last?.to == from else { throw invalid }
            events.append(Change(id: lost + events.count + 1, time: time, tick: UInt32(exactly: rawTick),
                                 from: from, to: to, pc: pc, inSwitchRoutine: routine?.contains(pc) == true))
        }
        changes = events
    }

    public func csv() -> String {
        var lines = ["sequence,virtual_ns,offset_ns,tick,from_tcb,to_tcb,pc,source,function,lost,ignored,unchanged"]
        for event in changes {
            let tick = event.tick.map { String($0) } ?? ""
            let fields: [String] = [
                String(event.id), String(event.time), String(event.time - start), tick,
                hex(event.from), hex(event.to), hex(event.pc), "PendSV",
                event.inSwitchRoutine ? "vTaskSwitchContext" : "",
                String(lost), String(ignored), String(unchanged)
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    package static var renderingFixture: Self {
        try! Self("TS1,1,0,0,1,1000000,2000000\n1100000,8,536872400,536874560,134219452\n1100800,8,536874560,536875184,134219452",
                  routine: 0x080006b0..<0x0800070c)
    }
}

extension LabSession {
    public func recordTaskWatch(_ enable: Bool) throws {
        guard !running else { throw LabFailure("请暂停仿真后再更改任务追踪。") }
        guard enable else {
            _ = try tagged("sysbus.trace StopTaskWatch", "TASK_OFF")
            return
        }
        let map = try rtosSymbols.get()
        guard map.trace == nil else { throw LabFailure("该固件已有 StudioTrace，请使用内核切入记录。") }
        guard try map.running.map({ try readRAMWord($0) != 0 }) ?? true,
              DebugWatch.valid(try readRAMWord(map.current)) else {
            throw LabFailure("请在调度器启动后再开始追踪。")
        }
        _ = try tagged("sysbus.trace StartTaskWatch \(hex(map.current)) \(hex(map.tick ?? 0))", "TASK_ON")
        hasTaskWatch = true
    }

    public func taskWatchSnapshot() throws -> RTOSTaskWatch {
        guard !running, hasTaskWatch else { throw LabFailure("请开始任务追踪并暂停后再查看。") }
        _ = try tagged("sysbus.trace TaskSnapshot", "TASK_OK")
        let url = directory.appendingPathComponent("trace.tasks")
        return try RTOSTaskWatch(String(contentsOf: url, encoding: .utf8), routine: switchRoutine)
    }
}
