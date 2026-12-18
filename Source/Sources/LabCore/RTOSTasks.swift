import Foundation

public enum RTOSTaskState: String, CaseIterable, Sendable, Encodable {
    case running = "运行"
    case ready = "就绪"
    case blocked = "阻塞"
    case suspended = "挂起"
    case unknown = "未确定"
}

public struct RTOSTask: Identifiable, Sendable, Equatable, Encodable {
    public let tcb: UInt32
    public var id: UInt32 { tcb }
    public let name: String
    public let priority: UInt32
    public let state: RTOSTaskState
    public let detail: String
    public let wake: UInt32?
    public let remaining: UInt32?
}

public struct RTOSTaskTable: Sendable {
    public let tasks: [RTOSTask]
    public let tick: UInt32?
    public let kernelCount: UInt32?

    public var coverage: String {
        guard let count = kernelCount else { return "已登记 \(tasks.count) 个任务" }
        return tasks.count == Int(count) ? "全部 \(count) 个任务" : "仅显示 \(tasks.count) / \(count) 个任务，目录最多 16 个"
    }

    public func csv() -> String {
        var lines = ["snapshot_tick,kernel_tasks,tcb,name,priority,state,detail,wake_tick,remaining_ticks"]
        for task in tasks {
            var fields: [String] = [tick.map { String($0) } ?? "", kernelCount.map { String($0) } ?? ""]
            fields += [hex(task.tcb), RTOSSnapshot.quoted(task.name), String(task.priority),
                       task.state.rawValue, task.detail]
            fields += [task.wake.map { String($0) } ?? "", task.remaining.map { String($0) } ?? ""]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// Decode the FTM1 directory emitted by tasks.c. Never dereference kernel list links.
/// The only reads are bounded fields inside registered TCBs in SRAM or CCM.
struct RTOSDirectory {
    static let slots = 16
    static let wordCount = 20 + slots
    private let layout: [UInt32]
    private let pointers: [UInt32]
    private let offsets: [Int]

    private static func contains(_ base: UInt32, bytes: UInt64) -> Bool {
        base % 4 == 0 && [Board.sram, Board.ccm].contains {
            $0.contains(base) && UInt64(base) + bytes <= UInt64($0.upperBound)
        }
    }

    init(_ words: [UInt32]) throws {
        let invalid = LabFailure("任务目录格式或 RAM 边界无效，请核对 StudioTasks 版本。")
        guard words.count == Self.wordCount else { throw invalid }
        if words[2] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x314D5446, words[1] == Self.slots, words[2] == 0,
              (4...4096).contains(words[3]), words[3] % 4 == 0,
              (1...256).contains(words[5]), words[11] <= 64,
              words[11] == 0 || (1...255).contains(words[19]),
              (4...256).contains(words[13]), words[13] % 4 == 0,
              (1...256).contains(words[14]) else { throw invalid }
        let lists = [words[15], words[16], words[18]] + (words[17] == 0 ? [] : [words[17]])
        let range = UInt64(words[13]) * UInt64(words[14])
        guard Self.contains(words[12], bytes: range),
              lists.allSatisfy({ Self.contains($0, bytes: UInt64(words[13])) }) else { throw invalid }
        let listBases = (lists + [words[12]]).sorted()
        for (a,b) in zip(listBases, listBases.dropFirst()) {
            guard UInt64(b-a) >= (a == words[12] ? range : UInt64(words[13])) else { throw invalid }
        }
        var fields = Set<Int>()
        func add(_ index: Int, bytes: Int, aligned: Bool) throws {
            let offset = Int(words[index])
            guard offset + bytes <= Int(words[3]), !aligned || offset % 4 == 0 else { throw invalid }
            for i in offset..<(offset + bytes) {
                guard fields.insert(i).inserted else { throw invalid }
            }
        }
        try add(4, bytes: Int(words[5]), aligned: false)
        for i in 6...9 { try add(i, bytes: 4, aligned: true) }
        if words[11] != 0 { try add(10, bytes: Int(words[11]), aligned: false) }
        let bases = words.dropFirst(20).filter { $0 != 0 }.sorted()
        guard bases.allSatisfy({ Self.contains($0, bytes: UInt64(words[3])) }) else { throw invalid }
        for (a,b) in zip(bases, bases.dropFirst()) where b-a < words[3] { throw invalid }
        layout = words
        pointers = bases
        offsets = Set(fields.map { $0 / 4 * 4 }).sorted()
    }

    func capture(tick: UInt32?, current: UInt32?, count: UInt32?,
                 read: ([UInt32]) throws -> [UInt32]) throws -> RTOSTaskTable {
        let d = layout
        var tasks: [RTOSTask] = []
        for base in pointers {
            let raw = try read(offsets.map { base + UInt32($0) })
            guard raw.count == offsets.count else { throw LabFailure("任务字段读取不完整。") }
            let memory = Dictionary(uniqueKeysWithValues: zip(offsets, raw))
            func word(_ index: Int) -> UInt32 { memory[Int(d[index])]! }
            func bytes(_ index: Int) -> [UInt8] {
                (0..<Int(d[index+1])).map { i in
                    let offset = Int(d[index]) + i
                    return UInt8(truncatingIfNeeded: memory[offset / 4 * 4]! >> (offset % 4 * 8))
                }
            }
            let priority = word(9)
            guard priority < d[14] else { throw LabFailure("任务优先级超出内核配置范围。") }
            let list = word(6), event = word(7)
            let expectedReady = d[12] + priority * d[13]
            var state: RTOSTaskState
            var detail: String
            var wake: UInt32?
            var remaining: UInt32?
            // Match single-core eTaskGetState, including pending ready and indefinite waits.
            if list == 0 || (base == current && list != expectedReady) {
                throw RTOSCaptureError.switching
            } else if base == current {
                state = .running; detail = "当前任务"
            } else if event == d[18] {
                state = .ready; detail = "等待加入就绪队列"
            } else if list == d[15] || list == d[16] {
                state = .blocked
                detail = event == 0 ? "定时等待" : "事件等待，有超时"
                wake = word(8)
                remaining = tick.map { word(8) &- $0 }
            } else if list == d[17] {
                if event != 0 {
                    state = .blocked; detail = "无限期等待事件"
                } else if d[11] > 0 && bytes(10).contains(UInt8(d[19])) {
                    state = .blocked; detail = "无限期等待通知"
                } else {
                    state = .suspended; detail = "等待恢复"
                }
            } else if list == expectedReady {
                state = .ready; detail = "可参与调度"
            } else {
                state = .unknown; detail = "未识别的状态列表"
            }
            let name = RTOSSnapshot.taskName(bytes(4), fallback: base)
            tasks.append(RTOSTask(tcb: base, name: name, priority: priority, state: state,
                                  detail: detail, wake: wake, remaining: remaining))
        }
        tasks.sort { $0.priority == $1.priority ? $0.tcb < $1.tcb : $0.priority > $1.priority }
        return RTOSTaskTable(tasks: tasks, tick: tick, kernelCount: count)
    }
}

// Only used by the packaged UI smoke test, never a fallback for a live session.
extension RTOSTaskTable {
    package static var renderingFixture: RTOSTaskTable {
        let states: [RTOSTaskState] = [.blocked, .suspended, .running, .ready]
        var rows: [RTOSTask] = []
        for (i, state) in states.enumerated() {
            rows.append(RTOSTask(tcb: 0x20001000 + UInt32(i * 128), name: "Task-\(i)",
                                 priority: UInt32(3-i), state: state, detail: state.rawValue,
                                 wake: i == 0 ? 6 : nil, remaining: i == 0 ? 3 : nil))
        }
        return RTOSTaskTable(tasks: rows, tick: 3, kernelCount: 4)
    }
}
