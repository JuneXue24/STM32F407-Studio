import Foundation

public enum RTOSObjectStorage: String, Sendable {
    case staticObject = "静态对象"
    case heap = "动态堆 ucHeap"
    case unknown = "分配方式未知"

    static func classify(_ address: UInt32, size: Int, heap: RTOSDebugInfo.Object?,
                         staticMatches: Int) -> Self {
        guard size > 0 else { return .unknown }
        if let heap, contains(address, size: size, in: heap.address, length: heap.size) { return .heap }
        return staticMatches == 1 ? .staticObject : .unknown
    }

    static func contains(_ address: UInt32, size: Int, in base: UInt32, length: Int) -> Bool {
        guard address >= base, size > 0, size <= length else { return false }
        let limit = UInt64(UInt32.max) + 1
        return UInt64(base) + UInt64(length) <= limit &&
            UInt64(address) + UInt64(size) <= UInt64(base) + UInt64(length)
    }
}

/// 只有创建代次可核实时才允许跨暂停关联。会话或固件变化后地址与序号均可能重复。
public struct RTOSObjectKey: Hashable, Sendable {
    public let firmware: String
    public let session: UUID
    public let kind: String
    public let address: UInt32
    public let generation: UInt32

    package init?(firmware: String, session: UUID, kind: String, address: UInt32, generation: UInt32?) {
        guard let generation, generation > 0, DebugWatch.valid(address), !firmware.isEmpty else { return nil }
        self.firmware = firmware
        self.session = session
        self.kind = kind
        self.address = address
        self.generation = generation
    }
}

public struct RTOSObjectCatalog: Sendable {
    public struct Entry: Identifiable, Sendable {
        /// 仅作本次列表排版使用，历史关联必须使用 lifetime。
        public let id: Int
        public let kind, name: String
        public let address: UInt32
        public let storage: RTOSObjectStorage
        public let evidence: String
        public let lifetime: RTOSObjectKey?
        public let candidate: Bool
    }

    public let firmware: String
    public let tick: UInt32?
    public let entries: [Entry]
    public let warnings: [String]

    init(snapshot: RTOSSnapshot, firmware: String, session: UUID, info: RTOSDebugInfo?,
         taskNumbers: [UInt32: UInt32]) {
        self.firmware = firmware
        tick = snapshot.tick
        var rows: [Entry] = []
        func add(_ kind: String, _ name: String, _ address: UInt32, _ layout: String,
                 _ source: String, generation: UInt32? = nil, candidate: Bool = false) {
            let key = RTOSObjectKey(firmware: firmware, session: session, kind: kind,
                                    address: address, generation: generation)
            rows.append(Entry(id: rows.count, kind: kind, name: name, address: address,
                              storage: candidate ? .unknown : info?.storageEvidence(at: address, layout: layout) ?? .unknown,
                              evidence: source, lifetime: candidate ? nil : key, candidate: candidate))
        }
        if let table = snapshot.table {
            for task in table.tasks {
                let source = snapshot.automatic ? "TCB 与内核链表" : "StudioTasks 目录"
                // StudioRuntime 与 StudioTasks 共享并校验槽位，比单独读取 TCB 字段更可靠。
                let registered = snapshot.runtime?.counters.first { $0.task.tcb == task.tcb }?.generation
                let number = registered ?? taskNumbers[task.tcb]
                let origin = registered != nil ? " · StudioRuntime" : (number == nil ? "" : " · uxTCBNumber")
                add("任务", task.name, task.tcb, "tskTaskControlBlock", source + origin, generation: number)
            }
        }
        if let current = snapshot.current, snapshot.table?.tasks.contains(where: { $0.tcb == current }) != true {
            add("任务候选", "pxCurrentTCB", current, "tskTaskControlBlock", "仅有当前任务地址", candidate: true)
        }
        if let report = snapshot.queues {
            for queue in report.queues {
                // 普通 AXF 的队列编号由解析器临时生成，不能当成内核创建序号。
                add("消息队列", queue.name, queue.address, "QueueDefinition",
                    report.automatic ? "句柄与队列布局" : "StudioQueues 创建序号",
                    generation: report.automatic ? nil : queue.id)
            }
        }
        for object in snapshot.syncReport?.objects ?? [] {
            add(object.kind, object.name, object.id, object.kind == "事件组" ? "EventGroupDef_t" : "QueueDefinition",
                "同步对象布局与等待链表")
        }
        entries = rows
        warnings = [snapshot.tableError, snapshot.queueError, snapshot.syncError].compactMap { $0 } +
            (snapshot.syncReport?.warnings ?? [])
    }
}

public extension LabSession {
    /// 显式打开对象清单时才读队列、同步对象和可选的任务创建序号。
    func rtosObjects() throws -> RTOSObjectCatalog {
        let sample = try rtosSnapshot(includeRuntime: true, includeQueues: true, includeSync: true)
        return RTOSObjectCatalog(snapshot: sample, firmware: firmwareSHA256, session: rtosSessionID,
                                 info: try? rtosDebug.get(), taskNumbers: taskGenerations(sample))
    }

    internal func taskGenerations(_ sample: RTOSSnapshot) -> [UInt32: UInt32] {
        if let runtime = sample.runtime {
            return Dictionary(uniqueKeysWithValues: runtime.counters.map { ($0.task.tcb, $0.generation) })
        }
        let info = try? rtosDebug.get()
        var numbers: [UInt32: UInt32] = [:]
        if sample.automatic, let table = sample.table, let layout = try? info?.record("tskTaskControlBlock"),
           let offset = try? layout.offset("uxTCBNumber"), offset.isMultiple(of: 4), offset + 4 <= layout.size {
            let tasks = table.tasks.filter { FlashComparison.validBuffer($0.tcb, count: layout.size) }
            let addresses = tasks.map { $0.tcb + UInt32(offset) }
            if !addresses.isEmpty, let values = try? readWords(addresses), values.count == tasks.count {
                for (task, value) in zip(tasks, values) where value > 0 && values.filter({ $0 == value }).count == 1 {
                    numbers[task.tcb] = value
                }
            }
        }
        return numbers
    }
}
