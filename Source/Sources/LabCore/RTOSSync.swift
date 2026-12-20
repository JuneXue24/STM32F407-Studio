import Foundation

public struct RTOSSyncReport: Sendable {
    public struct Wait: Identifiable, Sendable {
        public let task: RTOSTask
        public var id: UInt32 { task.id }
        public let mask: UInt32
        public let all: Bool
        public let clear: Bool

        init(task: RTOSTask, flags: UInt32? = nil) {
            self.task = task
            let raw = flags ?? 0
            mask = raw & 0x00ff_ffff
            all = raw & 0x0400_0000 != 0
            clear = raw & 0x0100_0000 != 0
        }
    }

    public struct Object: Identifiable, Sendable {
        public let id: UInt32
        public let name: String
        public let kind: String
        public let value: UInt32
        public let capacity: UInt32?
        public let holder: RTOSTask?
        public let basePriority: UInt32?
        public let waits: [Wait]
        public var inherited: Bool {
            guard let holder, let basePriority else { return false }
            return holder.priority > basePriority
        }
    }

    public struct Notification: Identifiable, Sendable {
        public let task: RTOSTask
        public let slot: Int
        public let value: UInt32
        public let state: String
        public var id: String { "\(task.id)/\(slot)" }
    }

    public let tick: UInt32?
    public let objects: [Object]
    public let notifications: [Notification]
    public let warnings: [String]
    public internal(set) var semaphoreTrace: RTOSSemaphoreTrace? = nil
    public internal(set) var semaphoreTraceError: String? = nil
    public internal(set) var lockStudy: RTOSLockStudy? = nil
    public internal(set) var lockStudyError: String? = nil
    public internal(set) var signalTrace: RTOSSignalTrace? = nil
    public internal(set) var signalTraceError: String? = nil

    public func csv() -> String {
        var rows = ["tick,kind,name,address,value,capacity,holder,base_priority,effective_priority,waiter,mask,wait_all,clear_on_exit,slot,notification_state"]
        let time = tick.map { String($0) } ?? ""
        let quote = RTOSSnapshot.quoted
        for o in objects {
            let common = [time, o.kind, quote(o.name), hex(o.id), String(o.value),
                          o.capacity.map { String($0) } ?? "", o.holder.map { quote($0.name) } ?? "",
                          o.basePriority.map { String($0) } ?? "", o.holder.map { String($0.priority) } ?? ""]
            if o.waits.isEmpty { rows.append(common.joined(separator: ",") + ",,,,,,") }
            for w in o.waits {
                let bits = w.mask == 0 ? ["","",""] : [hex(w.mask),String(w.all),String(w.clear)]
                rows.append((common + [quote(w.task.name)] + bits + ["",""]).joined(separator: ","))
            }
        }
        for n in notifications {
            let fields = [time,"任务通知",quote(n.task.name),hex(n.task.id),String(n.value)]
            rows.append((fields + Array(repeating: "", count: 8) + [String(n.slot),n.state]).joined(separator: ","))
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}

// Decode little-endian fields only within the compiler-reported object.
private struct SyncBytes {
    let bytes: [UInt8]
    static let invalid = LabFailure("同步对象的字段或等待列表不一致，请推进 1 ms 后重试。")
    init(_ address: UInt32, _ size: Int, _ read: (UInt32,Int) throws -> Data) throws {
        guard address % 4 == 0, (1...4096).contains(size),
              FlashComparison.validBuffer(address, count: size) else { throw Self.invalid }
        bytes = Array(try read(address,size))
        guard bytes.count == size else { throw Self.invalid }
    }
    func byte(_ i: Int) throws -> UInt8 {
        guard bytes.indices.contains(i) else { throw Self.invalid }
        return bytes[i]
    }
    func word(_ i: Int) throws -> UInt32 {
        guard i >= 0, i % 4 == 0, i+4 <= bytes.count else { throw Self.invalid }
        var v: UInt32 = 0
        for j in 0..<4 { v |= UInt32(bytes[i+j]) << (8*j) }
        return v
    }
}

extension RTOSDebugInfo {
    func synchronization(_ table: RTOSTaskTable, bytes: (UInt32,Int) throws -> Data) throws -> RTOSSyncReport {
        typealias Report = RTOSSyncReport
        let t = try record("tskTaskControlBlock"), item = try record("xLIST_ITEM"), list = try record("xLIST")
        let event = try t.offset("xEventListItem")
        let container = try item.offset(item.offsets["pxContainer"] == nil ? "pvContainer" : "pxContainer")
        let flag = try item.offset("xItemValue")
        let count = try list.offset("uxNumberOfItems")
        let invalid = SyncBytes.invalid
        var objects: [Report.Object] = [], notes: [Report.Notification] = [], warnings: [String] = []
        var tasks: [(RTOSTask,SyncBytes)] = []
        let slots = t.lengths["ucNotifyState"] ?? 0
        let states = ["未等待","等待中","已收到"]
        for task in table.tasks {
            let b = try SyncBytes(task.id,t.size,bytes)
            tasks.append((task,b))
            guard (1...64).contains(slots), t.lengths["ulNotifiedValue"] == slots,
                  let state = t.offsets["ucNotifyState"], let value = t.offsets["ulNotifiedValue"] else { continue }
            for index in 0..<slots {
                let s = Int(try b.byte(state+index))
                guard states.indices.contains(s) else { throw invalid }
                notes.append(.init(task: task, slot: index, value: try b.word(value+index*4), state: states[s]))
            }
        }
        func waiters(_ base: UInt32, _ data: SyncBytes, _ offset: Int, group: Bool) throws -> [Report.Wait] {
            guard offset+list.size <= data.bytes.count, count+4 <= list.size,
                  event+item.size <= t.size, max(container,flag)+4 <= item.size else { throw invalid }
            var found: [Report.Wait] = []
            for (task,b) in tasks where try b.word(event+container) == base+UInt32(offset) {
                let flags = group ? try b.word(event+flag) : 0
                if group && (flags & 0x00ff_ffff == 0 || flags & 0xfa00_0000 != 0x8000_0000) { throw invalid }
                found.append(.init(task: task, flags: flags))
            }
            guard try data.word(offset+count) == UInt32(found.count) else { throw invalid }
            return found
        }
        var seen = Set<UInt32>()
        let names = semaphoreHandles.union(eventHandles).sorted()
        if names.count > 32 { warnings.append("只检查名称排序靠前的 32 个句柄。") }
        for name in names.prefix(32) {
            guard let symbol = object(name), symbol.size == 4 else { continue }
            do {
                let base = try SyncBytes(symbol.address,4,bytes).word(0)
                guard base != 0, !seen.contains(base) else { continue }
                if eventHandles.contains(name) {
                    guard !semaphoreHandles.contains(name) else { throw invalid }
                    let g = try record("EventGroupDef_t")
                    let b = try SyncBytes(base,g.size,bytes)
                    let bits = try b.word(g.offset("uxEventBits"))
                    guard bits <= 0x00ff_ffff else { throw invalid }
                    let waits = try waiters(base,b,g.offset("xTasksWaitingForBits"),group: true)
                    objects.append(.init(id: base,name: name,kind: "事件组",value: bits,capacity: nil,
                                         holder: nil,basePriority: nil,waits: waits))
                } else {
                    let q = try record("QueueDefinition")
                    let b = try SyncBytes(base,q.size,bytes)
                    let head = try b.word(q.offset("pcHead"))
                    let n = try b.word(q.offset("uxMessagesWaiting")), cap = try b.word(q.offset("uxLength"))
                    guard try b.word(q.offset("uxItemSize")) == 0, cap > 0, n <= cap else { throw invalid }
                    let code = try q.offsets["ucQueueType"].map { try b.byte($0) }
                    var holder: RTOSTask?, priority: UInt32?
                    let kind: String
                    if head == 0 {
                        guard cap == 1, code == nil || code == 1 || code == 4 else { throw invalid }
                        kind = code == 4 ? "递归互斥锁" : "互斥锁"
                        let off = try q.offset("u") + record("SemaphoreData").offset("xMutexHolder")
                        let address = try b.word(off)
                        guard (address == 0) == (n == 1) else { throw invalid }
                        if address != 0 {
                            guard let pair = tasks.first(where: { $0.0.id == address }) else { throw invalid }
                            holder = pair.0
                            if let index = t.offsets["uxBasePriority"] {
                                priority = try pair.1.word(index)
                                guard (priority ?? 0) <= pair.0.priority else { throw invalid }
                            }
                        }
                    } else {
                        guard head == base, code == nil || code == 2 || (code == 3 && cap == 1) else { throw invalid }
                        kind = code == 3 ? "二值信号量" : code == 2 || cap > 1 ? "计数信号量" : "信号量"
                    }
                    let waits = try waiters(base,b,q.offset("xTasksWaitingToReceive"),group: false)
                    objects.append(.init(id: base,name: name,kind: kind,value: n,capacity: cap,
                                         holder: holder,basePriority: priority,waits: waits))
                }
                seen.insert(base)
            } catch { warnings.append("\(name) 暂不可读。\(error.localizedDescription)") }
        }
        return Report(tick: table.tick,objects: objects,notifications: notes,warnings: warnings)
    }
}

extension RTOSSyncReport {
    package static var renderingFixture: Self {
        let tasks = RTOSTaskTable.renderingFixture.tasks
        let lock = Object(id: 0x20000100, name: "busLock", kind: "互斥锁", value: 0, capacity: 1,
                          holder: tasks[0], basePriority: 1, waits: [Wait(task: tasks[1])])
        let group = Object(id: 0x20000200, name: "inputs", kind: "事件组", value: 4, capacity: nil,
                           holder: nil, basePriority: nil, waits: [Wait(task: tasks[2],flags: 0x85000044)])
        let token = Object(id: 0x20000300, name: "tokens", kind: "计数信号量", value: 2, capacity: 3,
                           holder: nil, basePriority: nil, waits: [])
        return Self(tick: 23,objects: [lock,group,token],
                    notifications: [.init(task: tasks[0],slot: 0,value: 2,state: "已收到")],warnings: [])
    }
}
