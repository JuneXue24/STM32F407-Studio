import Foundation

/// Adapt compiler metadata to the same bounded directory decoder as FTM1.
/// No writes to the target and no dependence on a particular TCB byte layout.
extension RTOSDebugInfo {
    struct Layout {
        let words: [UInt32]
        let heads: [UInt32]
        let state, container, owner, next, count, end, link: UInt32
    }

    func automaticLayout() throws -> Layout {
        let t = try record("tskTaskControlBlock"), item = try record("xLIST_ITEM")
        let list = try record("xLIST")
        let mini = (try? record("xMINI_LIST_ITEM")) ?? item
        let invalid = LabFailure("没有完整的内核链表或字段信息。请保留 tasks.c 的局部符号和调试类型。")
        func field(_ r: Record, _ name: String) throws -> UInt32 {
            let n = try r.offset(name)
            guard n % 4 == 0, n + 4 <= r.size else { throw invalid }
            return UInt32(n)
        }
        func listAddress(_ name: String) throws -> UInt32 {
            guard let obj = object(name), obj.size == list.size else { throw invalid }
            return obj.address
        }
        guard let ready = object("pxReadyTasksLists"), ready.size % list.size == 0,
              (1...256).contains(ready.size/list.size),
              let length = t.lengths["pcTaskName"], (1...256).contains(length) else { throw invalid }
        let state = try field(t,"xStateListItem"), event = try field(t,"xEventListItem")
        let container = try field(item, item.offsets["pxContainer"] == nil ? "pvContainer" : "pxContainer")
        let owner = try field(item,"pvOwner"), next = try field(item,"pxNext")
        let count = try field(list,"uxNumberOfItems"), end = try field(list,"xListEnd")
        let link = try field(mini,"pxNext")
        guard Int(end)+mini.size <= list.size, Int(state)+item.size <= t.size,
              Int(event)+item.size <= t.size else { throw invalid }
        let levels = ready.size/list.size
        var d = [UInt32](repeating: 0, count: RTOSDirectory.wordCount)
        d[0] = 0x314D5446
        d[1] = UInt32(RTOSDirectory.slots)
        d[3] = UInt32(t.size)
        d[4] = UInt32(try t.offset("pcTaskName"))
        d[5] = UInt32(length)
        d[6] = state + container
        d[7] = event + container
        d[8] = state + (try field(item,"xItemValue"))
        d[9] = try field(t,"uxPriority")
        if let off = t.offsets["ucNotifyState"], let n = t.lengths["ucNotifyState"], (1...64).contains(n) {
            d[10] = UInt32(off); d[11] = UInt32(n); d[19] = 1
        }
        d[12] = ready.address; d[13] = UInt32(list.size); d[14] = UInt32(levels)
        d[15] = try listAddress("xDelayedTaskList1")
        d[16] = try listAddress("xDelayedTaskList2")
        if object("xSuspendedTaskList") != nil { d[17] = try listAddress("xSuspendedTaskList") }
        d[18] = try listAddress("xPendingReadyList")
        _ = try RTOSDirectory(d)
        var heads = (0..<levels).map { ready.address + UInt32($0 * list.size) }
        heads += d[15...17].filter { $0 != 0 }
        return Layout(words: d,heads: heads,state: state,container: container,owner: owner,
                      next: next,count: count,end: end,link: link)
    }

    func directory(current: UInt32, read: ([UInt32]) throws -> [UInt32]) throws -> [UInt32] {
        let layout = try automaticLayout()
        var d = layout.words
        let heads = layout.heads, state = layout.state, levels = Int(d[14])
        let invalid = LabFailure("任务链表指针无效，无法确认所属任务。")
        let counts = try read(heads.map { $0+layout.count })
        guard counts.count == heads.count, counts.reduce(UInt64(0), { $0+UInt64($1) }) <= UInt64(RTOSDirectory.slots)
        else { throw LabFailure("自动任务目录最多支持 16 个任务，请检查内核列表计数。") }
        var seen = Set<UInt32>()
        for (index, head) in heads.enumerated() where counts[index] > 0 {
            let sentinel = head + layout.end
            guard var node = try read([sentinel + layout.link]).first else { throw invalid }
            for _ in 0..<counts[index] {
                guard node >= state, node != sentinel, node % 4 == 0,
                      FlashComparison.validBuffer(node-state, count: Int(d[3])) else { throw invalid }
                let tcb = node-state
                let data = try read([node+layout.next,node+layout.owner,node+layout.container,tcb+d[9]])
                guard data.count == 4, data[1] == tcb, data[2] == head,
                      index >= levels || data[3] == UInt32(index),
                      seen.insert(tcb).inserted else { throw RTOSCaptureError.switching }
                d[19+seen.count] = tcb
                node = data[0]
            }
            guard node == sentinel else { throw RTOSCaptureError.switching }
        }
        guard seen.contains(current) else { throw RTOSCaptureError.switching }
        _ = try RTOSDirectory(d)
        return d
    }

    func queueLayout(directory: [UInt32], read: ([UInt32]) throws -> [UInt32]) throws -> RTOSQueueLayout {
        let q = try record("QueueDefinition"), p = try record("QueuePointers")
        let list = try record("xLIST")
        var w = [UInt32](repeating: 0, count: RTOSQueueLayout.wordCount)
        w[0] = 0x31555146
        w[4] = UInt32(q.size)
        let union = try q.offset("u")
        for (i,name) in [(5,"pcHead"),(6,"pcWriteTo"),(8,"uxMessagesWaiting"),(9,"uxLength"),
                         (10,"uxItemSize"),(11,"xTasksWaitingToSend"),(12,"xTasksWaitingToReceive")] {
            w[i] = UInt32(try q.offset(name))
        }
        w[7] = UInt32(union + (try p.offset("pcReadFrom")))
        w[15] = UInt32(union + (try p.offset("pcTail")))
        w[13] = UInt32(try list.offset("uxNumberOfItems"))
        _ = try RTOSQueueLayout(w, directory: directory)
        var seen = Set<UInt32>()
        for name in handles.sorted().prefix(64) {
            guard let symbol = object(name), symbol.size == 4,
                  let base = try read([symbol.address]).first, base % 4 == 0,
                  FlashComparison.validBuffer(base, count: q.size), seen.insert(base).inserted else { continue }
            let fields = try read([base+w[5],base+w[9],base+w[10]])
            guard fields.count == 3, fields[2] != 0 else { continue }
            guard w[3] < 4 else { w[14] += 1; continue }
            let i = 16+Int(w[3])*8
            w[3] += 1
            w[i] = base; w[i+1] = fields[0]; w[i+2] = fields[1]; w[i+3] = fields[2]; w[i+4] = w[3]
            for (j,c) in name.utf8.prefix(12).enumerated() { w[i+5+j/4] |= UInt32(c) << (8*(j%4)) }
        }
        return try RTOSQueueLayout(w,directory: directory)
    }

    func stackPointers(_ table: RTOSTaskTable, read: ([UInt32]) throws -> [UInt32]) throws -> [RTOSStackPointer] {
        let t = try record("tskTaskControlBlock")
        let low = try t.offset("pxStack"), saved = try t.offset("pxTopOfStack")
        guard low % 4 == 0, saved % 4 == 0, max(low,saved)+4 <= t.size else { return [] }
        return try table.tasks.compactMap { task in
            let values = try read([task.id+UInt32(low),task.id+UInt32(saved)])
            guard values.count == 2, DebugWatch.valid(values[0]) else { return nil }
            let sp = values[1]
            let ok = sp >= values[0] && sp % 4 == 0 &&
                FlashComparison.validBuffer(values[0], count: Int(sp-values[0])+4)
            return RTOSStackPointer(task: task, low: values[0], saved: ok ? sp : nil)
        }
    }
}

public struct RTOSStackPointer: Identifiable, Sendable {
    public let task: RTOSTask
    public let low: UInt32
    public let saved: UInt32?
    public var id: UInt32 { task.id }
}

public struct RTOSProbe: Sendable {
    public internal(set) var window: RTOSProbeWindow = .standard
    public var names: [UInt32:String] = [:]
    public let samples: [UInt32]
    public let idle: UInt32?
    public let tick: UInt32?
    public var busy: Double? {
        guard let idle, !samples.isEmpty else { return nil }
        return Double(samples.filter { $0 != idle }.count) / Double(samples.count)
    }
    public func csv() -> String {
        var lines = ["offset_us,current_tcb,idle_tcb"]
        for (i,tcb) in samples.enumerated() {
            lines.append("\(window.offsetUS(at: i)),\(hex(tcb)),\(idle.map(hex) ?? "")")
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

extension LabSession {
    /// Only the explicit sample command advances virtual time. No hooks or writes.
    public func sampleRTOS(tasks: [RTOSTask] = [], window: RTOSProbeWindow = .standard) throws {
        guard !running else { throw LabFailure("请暂停后再采样。") }
        let map = try rtosSymbols.get()
        guard try map.running.map({ try readRAMWord($0) != 0 }) ?? true,
              DebugWatch.valid(try readRAMWord(map.current)) else {
            throw LabFailure("请等待调度器启动后再采样。")
        }
        let idle = try map.idle.map { try readRAMWord($0) }
        var samples: [UInt32] = []
        var elapsed = 0
        for i in 0..<RTOSProbeWindow.points {
            let offset = window.offsetUS(at: i)
            try advanceUS(offset - elapsed)
            elapsed = offset
            let pointer = try readRAMWord(map.current)
            guard DebugWatch.valid(pointer) else { throw LabFailure("当前任务地址无效，请等待调度器启动。") }
            samples.append(pointer)
        }
        let names = Dictionary(tasks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let next = RTOSProbe(window: window, names: names, samples: samples,
                             idle: idle.flatMap { DebugWatch.valid($0) ? $0 : nil },
                             tick: try map.tick.map { try readRAMWord($0) })
        // Publish together only after every read succeeds.
        previousRTOSProbe = rtosProbe
        rtosProbe = next
    }
}

extension RTOSStackPointer {
    package static func csv(_ rows: [Self]) -> String {
        var lines = ["tcb,stack_low,saved_sp"]
        lines += rows.map { "\(hex($0.id)),\(hex($0.low)),\($0.saved.map(hex) ?? "")" }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    package static var renderingFixture: [Self] {
        RTOSTaskTable.renderingFixture.tasks.enumerated().map { index, task in
            let low = UInt32(0x20008000 + 1024 * index)
            return Self(task: task, low: low, saved: low + 512)
        }
    }
}

extension RTOSProbe {
    package static var renderingFixture: Self {
        let points: [UInt32] = (0..<80).map { $0 % 4 == 0 ? 0x20001238 : 0x20002000 }
        return Self(names: [0x20001238: "Task1", 0x20002000: "IDLE"],
                    samples: points, idle: 0x20002000, tick: 3375)
    }
}
