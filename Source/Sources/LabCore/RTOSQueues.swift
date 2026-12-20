import Foundation

public struct RTOSQueue: Identifiable, Sendable {
    public enum Element: String, Sendable {
        case raw = "原始数据"
        case character = "字符"
        case pointer = "指针"
    }
    public internal(set) var element: Element = .raw

    public struct Message: Identifiable, Sendable {
        public let id: Int // zero-based physical slot
        public let bytes: [UInt8]
        public var hexBytes: String { bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }
        public var value: UInt32? {
            guard bytes.count <= 4 else { return nil }
            return bytes.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
        }
    }

    public struct Event: Identifiable, Sendable {
        public let id: UInt32
        public let tick: UInt32
        public let tcb: UInt32
        public let action: String
        public let before: Int
        public let preview: UInt32?
        public internal(set) var exception: UInt32? = nil
        public var context: String {
            guard let exception else { return tcb == 0 ? "未知任务" : hex(tcb) }
            if exception == 15 { return "SysTick" }
            if exception >= 16 { return "IRQ " + String(exception - 16) }
            return exception == 0 ? "FromISR" : "异常 " + String(exception)
        }
    }

    public let id: UInt32 // creation serial, independent of handle reuse
    public let address: UInt32
    public let name: String
    public let capacity: Int
    public let width: Int
    public let first: Int
    public let write: Int
    public let messages: [Message]
    public let sending: [RTOSTask]
    public let receiving: [RTOSTask]
    public let sendCount: Int
    public let receiveCount: Int
    public let events: [Event]
    public var available: Int { capacity - messages.count }
    public var status: String { messages.isEmpty ? "队列空" : available == 0 ? "队列满" : "可收发" }
}

public struct RTOSQueueReport: Sendable {
    public let tick: UInt32?
    public internal(set) var automatic = false
    public internal(set) var queues: [RTOSQueue]
    public internal(set) var demoReady = false

    mutating func applyKinds(_ words: [UInt32]) {
        guard words.count == 8, !automatic else { return }
        for i in queues.indices {
            let slots = stride(from: 0, to: 8, by: 2).filter { words[$0] == queues[i].id }
            guard slots.count == 1, let slot = slots.first else { continue }
            switch (words[slot + 1], queues[i].width) {
            case (1, 1): queues[i].element = .character
            case (2, 4): queues[i].element = .pointer
            default: break
            }
        }
    }
    public let missed: UInt32
    public let total: UInt32
    public var overwritten: UInt32 { total > 16 ? total - 16 : 0 }

    public func csv() -> String {
        var lines = ["tick,queue_id,handle,name,capacity,item_bytes,used,send_waiters,receive_waiters,kind,fifo_index,slot,data_hex,task_tcb,remaining_ticks,sequence,event_tick,action,count_before,preview_le"]
        for q in queues {
            let common = [tick.map { String($0) } ?? "", String(q.id), hex(q.address), RTOSSnapshot.quoted(q.name),
                          String(q.capacity), String(q.width), String(q.messages.count),
                          String(q.sendCount), String(q.receiveCount)]
            func add(_ kind: String, _ values: [String] = []) {
                let fields = common + [kind] + values + Array(repeating: "", count: 10 - values.count)
                lines.append(fields.joined(separator: ","))
            }
            add("queue")
            for (index, item) in q.messages.enumerated() {
                add("message", [String(index), String(item.id), item.hexBytes])
            }
            for (kind, tasks) in [("send_wait", q.sending), ("receive_wait", q.receiving)] {
                for task in tasks {
                    add(kind, ["", "", "", hex(task.id), task.remaining.map { String($0) } ?? ""])
                }
            }
            for event in q.events {
                add("event", ["", "", "", event.exception == nil ? hex(event.tcb) : "", "", String(event.id), String(event.tick),
                              event.exception == nil ? event.action : event.action + " (" + event.context + ")",
                              String(event.before), event.preview.map(hex) ?? ""])
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// FQU1. Only the compiler describes Queue_t. Never follow an event-list link.
/// Match a task's event container by address, then cross-check the actual list count.
struct RTOSQueueLayout {
    static let wordCount = 16 + 4 * 8 + 16 * 6
    private static let actions = ["", "发送", "接收", "等待发送", "等待接收", "发送失败", "接收失败", "插到队首", "覆盖",
                                  "窥视", "窥视失败", "ISR 发送", "ISR 发送失败", "ISR 接收", "ISR 接收失败",
                                  "ISR 窥视", "ISR 窥视失败"]
    private static let invalid = LabFailure("队列目录、消息区或指针无效，请检查 StudioQueues 配置。")
    private struct Entry {
        let base: UInt32
        let storage: UInt32
        let capacity: Int
        let width: Int
        let id: UInt32
        let name: String
    }
    private let entries: [Entry]
    private let words: [UInt32]
    private let directory: [UInt32]

    static func unpack(_ data: Data) throws -> [UInt32] {
        guard data.count % 4 == 0 else { throw invalid }
        return data.withUnsafeBytes { buffer in
            stride(from: 0, to: data.count, by: 4).map {
                UInt32(littleEndian: buffer.loadUnaligned(fromByteOffset: $0, as: UInt32.self))
            }
        }
    }

    init(_ words: [UInt32], directory: [UInt32]) throws {
        _ = try RTOSDirectory(directory)
        let invalid = Self.invalid
        guard words.count == Self.wordCount else { throw invalid }
        if words[1] == 1 { throw RTOSCaptureError.switching }
        guard words[0] == 0x31555146, words[1] == 0, words[2] != .max,
              (4...4096).contains(words[4]), words[4] % 4 == 0,
              words[13] % 4 == 0, UInt64(words[13]) + 4 <= UInt64(directory[13]) else { throw invalid }
        var occupied = Set<Int>()
        for index in [5,6,7,8,9,10,11,12,15] {
            let offset = Int(words[index]), size = [11,12].contains(index) ? Int(directory[13]) : 4
            guard offset % 4 == 0, offset + size <= Int(words[4]) else { throw invalid }
            for i in offset..<(offset+size) {
                guard occupied.insert(i).inserted else { throw invalid }
            }
        }
        var ranges = directory.dropFirst(20).filter { $0 != 0 }.map { $0..<($0 + directory[3]) }
        func reserve(_ start: UInt32, _ count: Int) throws {
            guard FlashComparison.validBuffer(start, count: count) else { throw invalid }
            let range = start..<(start + UInt32(count))
            guard !ranges.contains(where: { $0.overlaps(range) }) else { throw invalid }
            ranges.append(range)
        }
        var rows: [Entry] = []
        for i in stride(from: 16, to: 48, by: 8) {
            let base = words[i], storage = words[i+1], id = words[i+4]
            if base == 0 {
                guard words[i..<(i+8)].allSatisfy({ $0 == 0 }) else { throw invalid }
                continue
            }
            let capacity = Int(words[i+2]), width = Int(words[i+3])
            guard base % 4 == 0, (1...256).contains(capacity), (1...64).contains(width),
                  capacity * width <= 4096, id > 0, id <= words[3],
                  !rows.contains(where: { $0.id == id }) else { throw invalid }
            try reserve(base, Int(words[4]))
            try reserve(storage, capacity * width)
            let bytes = words[(i+5)..<(i+8)].flatMap { w in
                (0..<4).map { UInt8(truncatingIfNeeded: w >> ($0 * 8)) }
            }
            rows.append(Entry(base: base, storage: storage, capacity: capacity, width: width,
                              id: id, name: RTOSSnapshot.taskName(bytes, fallback: base)))
        }
        self.words = words
        self.directory = directory
        entries = rows
    }

    private func history(_ entry: Entry) throws -> [RTOSQueue.Event] {
        let total = Int(words[2])
        var events: [RTOSQueue.Event] = []
        for n in max(0, total-16)..<total {
            let i = 48 + n % 16 * 6
            guard words[i+3] == entry.id else { continue }
            let op = Int(words[i+1]), tcb = words[i+2], before = Int(words[i+5])
            let fromISR = op >= 11
            guard (1..<Self.actions.count).contains(op),
                  fromISR ? tcb < 512 : (tcb == 0 || DebugWatch.valid(tcb)),
                  before <= entry.capacity else { throw Self.invalid }
            // ISR 钩子在数据复制前触发，只有上下文和计数证据，不伪造预览值。
            let hasPreview = !fromISR && ![4, 6, 10].contains(op)
            events.append(.init(id: UInt32(n+1), tick: words[i], tcb: fromISR ? 0 : tcb,
                                action: Self.actions[op], before: before,
                                preview: hasPreview ? words[i+4] : nil, exception: fromISR ? tcb : nil))
        }
        return events
    }

    func capture(_ table: RTOSTaskTable, read: ([UInt32]) throws -> [UInt32],
                 bytes: (UInt32,Int) throws -> Data) throws -> RTOSQueueReport {
        let tasks = table.tasks
        guard Set(tasks.map(\.id)) == Set(directory.dropFirst(20).filter { $0 != 0 }) else { throw Self.invalid }
        let containers = try read(tasks.map { $0.id + directory[7] })
        guard containers.count == tasks.count else { throw Self.invalid }
        var queues: [RTOSQueue] = []
        for entry in entries {
            let raw = try bytes(entry.base, Int(words[4]))
            guard raw.count == Int(words[4]) else { throw Self.invalid }
            let fields = try Self.unpack(raw)
            func field(_ i: Int) -> UInt32 { fields[Int(words[i])/4] }
            let width = entry.width, capacity = entry.capacity, storage = entry.storage
            let end = storage + UInt32(width * capacity)
            guard field(5) == storage, field(15) == end, field(9) == capacity,
                  field(10) == width, field(8) <= capacity else { throw Self.invalid }
            func slot(_ address: UInt32) throws -> Int {
                guard (storage..<end).contains(address), Int(address-storage) % width == 0 else {
                    throw RTOSCaptureError.switching
                }
                return Int(address-storage)/width
            }
            let first = (try slot(field(7)) + 1) % capacity
            let write = try slot(field(6)), count = Int(field(8))
            guard write == (first + count) % capacity else { throw RTOSCaptureError.switching }
            func waiting(_ index: Int) throws -> ([RTOSTask],Int) {
                let list = entry.base + words[index]
                let size = Int(fields[Int(words[index] + words[13])/4])
                let found = tasks.indices.filter { containers[$0] == list }.map { tasks[$0] }
                guard found.count <= size, (table.kernelCount != UInt32(tasks.count) || found.count == size),
                      found.allSatisfy({ $0.state == .blocked }) else { throw RTOSCaptureError.switching }
                return (found, size)
            }
            let send = try waiting(11), receive = try waiting(12)
            var messages: [RTOSQueue.Message] = []
            // Read just the live part of the ring, in at most two contiguous chunks.
            while messages.count < count {
                let begin = (first + messages.count) % capacity
                let length = min(count - messages.count, capacity - begin)
                let chunk = try bytes(storage + UInt32(begin * width), length * width)
                guard chunk.count == length * width else { throw Self.invalid }
                let buffer = Array(chunk)
                for i in 0..<length {
                    messages.append(.init(id: begin + i, bytes: Array(buffer[(i*width)..<((i+1)*width)])))
                }
            }
            queues.append(.init(id: entry.id, address: entry.base, name: entry.name,
                capacity: capacity, width: width, first: first, write: write, messages: messages,
                sending: send.0, receiving: receive.0, sendCount: send.1, receiveCount: receive.1,
                events: try history(entry)))
        }
        return RTOSQueueReport(tick: table.tick, queues: queues, missed: words[14], total: words[2])
    }
}

extension RTOSQueueReport {
    package static var renderingFixture: Self {
        let producer = RTOSTask(tcb: 0x20001200, name: "Producer", priority: 2, state: .blocked,
            detail: "事件等待", wake: 401, remaining: 281)
        let queue = RTOSQueue(id: 1, address: 0x20001000, name: "Samples", capacity: 3,
            width: 4, first: 1, write: 1,
            messages: [.init(id: 1, bytes: [102,0,0,0]), .init(id: 2, bytes: [103,0,0,0]),
                       .init(id: 0, bytes: [104,0,0,0])],
            sending: [producer], receiving: [], sendCount: 1, receiveCount: 0,
            events: [.init(id: 6, tick: 101, tcb: producer.id, action: "等待发送", before: 3, preview: 105)])
        return Self(tick: 120, queues: [queue], missed: 0, total: 6)
    }
}

public extension LabSession {
    /// 只在用户或验收程序显式选择实验时按键。读取队列不触发此方法。
    func startQueueExamples() throws {
        let symbols = try rtosSymbols.get()
        guard !running, let demo = symbols.queueDemo, symbols.queueKinds != nil,
              try readRAMWord(demo) == 0 else { throw LabFailure("请暂停并载入未运行过扩展队列实验的新教学固件。") }
        try key(Board.keys[2], pressed: true)
        do {
            try key(Board.keys[3], pressed: true)
            try advance(milliseconds: 15)
            try key(Board.keys[3], pressed: false)
            try key(Board.keys[2], pressed: false)
        } catch {
            try? key(Board.keys[3], pressed: false)
            try? key(Board.keys[2], pressed: false)
            throw error
        }
        try advance(milliseconds: 10)
        guard try readRAMWord(demo) == 2 else { throw LabFailure("队列实验尚未完成，请检查调度器和 SysTick。") }
    }
}
