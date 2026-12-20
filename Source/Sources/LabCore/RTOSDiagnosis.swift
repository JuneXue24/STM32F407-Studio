import Foundation

public struct RTOSDiagnosis: Sendable, Equatable, Codable {
    public struct Edge: Identifiable, Sendable, Equatable, Codable {
        public let task: RTOSTask
        public let reason: String
        public let resource: String
        public let address: UInt32?
        public let owner: RTOSTask?
        public var id: UInt32 { task.id }
    }
    public struct Cycle: Identifiable, Sendable, Equatable, Codable {
        public let edges: [Edge]
        public var id: UInt32 { edges[0].id }
        public var timed: Bool { edges.contains { $0.task.wake != nil || $0.task.remaining != nil } }
        public var path: String {
            (edges.map { "\($0.task.name) → \($0.resource)" } + [edges[0].task.name]).joined(separator: " → ")
        }
    }
    public struct Experiment: Sendable, Equatable, Codable {
        public let mode: UInt32
        public let binaryTicks: UInt32
        public let mutexTicks: UInt32
        public internal(set) var cycleState: UInt32? = nil
        public internal(set) var allocationProbes: UInt32? = nil
    }
    public let tick: UInt32?
    public let rows: [Edge]
    public let cycles: [Cycle]
    public let warnings: [String]
    public let heap: RTOSHeap?
    public let heapError: String?
    public let experiment: Experiment?

    // An RTOS task can be on at most one object wait list. Exclude ambiguous
    // edges before following owner chains. A tail leading into a cycle isn't in it.
    static func findCycles(_ edges: [Edge]) -> [Cycle] {
        let unique = Dictionary(grouping: edges, by: \.id).compactMapValues { $0.count == 1 ? $0.first : nil }
        var finished = Set<UInt32>(), result: [Cycle] = []
        for start in unique.keys.sorted() where !finished.contains(start) {
            var position = [UInt32:Int](), path = [Edge](), current = start
            while !finished.contains(current), let e = unique[current],
                  e.task.state == .blocked, let owner = e.owner {
                if let i = position[current] {
                    result.append(Cycle(edges: Array(path[i...])))
                    break
                }
                position[current] = path.count
                path.append(e)
                current = owner.id
            }
            finished.formUnion(position.keys)
        }
        return result
    }

    init(table: RTOSTaskTable?, sync: RTOSSyncReport?, queues: RTOSQueueReport?,
         issues: [String], heap: RTOSHeap?, heapError: String?, experiment: Experiment?, tick: UInt32?) {
        self.tick = tick
        self.heap = heap
        self.heapError = heapError
        self.experiment = experiment
        var notices = issues + (sync?.warnings ?? [])
        var matches: [UInt32:[Edge]] = [:]
        func add(_ task: RTOSTask, _ reason: String, _ name: String, _ address: UInt32?, _ owner: RTOSTask? = nil) {
            matches[task.id, default: []].append(Edge(task: task, reason: reason, resource: name,
                                                      address: address, owner: owner))
        }
        for o in sync?.objects ?? [] {
            for w in o.waits {
                let reason = w.mask == 0 ? "获取" + o.kind : "等待\(w.all ? "全部" : "任一")位 " + hex(w.mask)
                let mutex = o.kind == "互斥锁" || o.kind == "递归互斥锁"
                add(w.task,reason,o.name,o.id,mutex ? o.holder : nil)
            }
        }
        for n in sync?.notifications ?? [] where n.state == "等待中" {
            add(n.task,"等待任务通知","槽 \(n.slot)",nil)
        }
        for q in queues?.queues ?? [] {
            for t in q.sending { add(t,"等待可写槽位",q.name,q.address) }
            for t in q.receiving { add(t,"等待接收消息",q.name,q.address) }
        }
        var list: [Edge] = []
        for task in table?.tasks ?? [] {
            let candidates = matches[task.id] ?? []
            if candidates.count == 1, task.state == .blocked {
                list.append(candidates[0])
            } else {
                if !candidates.isEmpty { notices.append("\(task.name) 的等待状态不一致，已排除这条依赖。") }
                list.append(Edge(task: task,reason: task.detail,resource: "",address: nil,owner: nil))
            }
        }
        if let table, let count = table.kernelCount, Int(count) != list.count { notices.append(table.coverage) }
        rows = list
        warnings = notices
        cycles = Self.findCycles(list)
    }

    public func csv() -> String {
        let quote = RTOSSnapshot.quoted
        let time = tick.map { String($0) } ?? ""
        var lines = ["tick,task,tcb,priority,state,reason,resource,address,owner,owner_tcb,remaining_ticks,cycle"]
        for e in rows {
            let cycle = cycles.first { c in c.edges.contains { $0.id == e.id } }
            var fields = [time,quote(e.task.name),hex(e.id),String(e.task.priority),e.task.state.rawValue]
            fields += [quote(e.reason),quote(e.resource),e.address.map(hex) ?? ""]
            fields += [e.owner.map { quote($0.name) } ?? "",e.owner.map { hex($0.id) } ?? ""]
            fields += [e.task.remaining.map { String($0) } ?? "",cycle.map { $0.timed ? "timed" : "indefinite" } ?? ""]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

extension RTOSDebugInfo {
    func experiment(read: ([UInt32]) throws -> [UInt32]) throws -> RTOSDiagnosis.Experiment? {
        let fields = ["diagMode","diagBinaryTicks","diagMutexTicks"].compactMap { object($0) }
        guard fields.count == 3, fields.allSatisfy({ $0.size == 4 }) else { return nil }
        let data = try read(fields.map(\.address))
        guard data.count == 3, data[0] <= 2 else { return nil }
        var result = RTOSDiagnosis.Experiment(mode: data[0],binaryTicks: data[1],mutexTicks: data[2])
        if let field = object("diagCycleState"), field.size == 4,
           let value = try read([field.address]).first, value <= 15 {
            result.cycleState = value
        }
        if let field = object("diagAllocProbes"), field.size == 4,
           let value = try read([field.address]).first, value == 0 || (4...7).contains(value) {
            result.allocationProbes = value
        }
        return result
    }
}

extension RTOSDiagnosis {
    package static var renderingFixture: Self {
        let tasks = ["Alpha","Beta"].enumerated().map { i, name in
            RTOSTask(tcb: 0x20001000 + UInt32(256*i),name: name,priority: 5,state: .blocked,
                     detail: "无限期等待事件",wake: nil,remaining: nil)
        }
        let objects = tasks.indices.map { i in
            RTOSSyncReport.Object(id: 0x20002000 + UInt32(128*i),name: i == 0 ? "lockA" : "lockB",
                                  kind: "互斥锁",value: 0,capacity: 1,holder: tasks[i],basePriority: 5,
                                  waits: [.init(task: tasks[1-i])])
        }
        let heap = RTOSHeap(blocks: [.init(id: 0x20004000,size: 8192,free: false),
                                    .init(id: 0x20006000,size: 4096,free: true)],
                            capacity: 12288,free: 4096,minimumFree: 3000)
        return Self(table: RTOSTaskTable(tasks: tasks,tick: 128,kernelCount: 2),
                    sync: RTOSSyncReport(tick: 128,objects: objects,notifications: [],warnings: []),queues: nil,
                    issues: [],heap: heap,heapError: nil,experiment: .init(mode: 0,binaryTicks: 107,mutexTicks: 32),tick: 128)
    }
}
