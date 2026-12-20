import LabCore
import Foundation

func checkRTOS(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    // A RunFor boundary may halt inside the switch-in hook. Only this test
    // opts into advancing time, and only for that specific transient condition.
    func capture(stacks: Bool = false, runtime: Bool = false, queues: Bool = false) throws -> RTOSSnapshot {
        for _ in 0..<3 {
            do { return try lab.rtosSnapshot(includeStacks: stacks, includeRuntime: runtime, includeQueues: queues) }
            catch RTOSCaptureError.switching {
                print("FreeRTOS 切换中，验收程序显式推进 1 ms 后重试")
                try lab.advance(milliseconds: 1)
            }
        }
        return try lab.rtosSnapshot(includeStacks: stacks, includeRuntime: runtime, includeQueues: queues)
    }
    let cold = try lab.rtosSnapshot()
    try check(cold.events.isEmpty && cold.current == nil, "FreeRTOS 启动前没有虚构的任务")
    func table(_ sample: RTOSSnapshot) throws -> RTOSTaskTable {
        guard let table = sample.table else {
            throw LabFailure(sample.tableError ?? "任务目录未载入")
        }
        print(table.csv())
        return table
    }
    try lab.advance(milliseconds: 3)
    let early = try table(capture())
    try check(early.tasks.count == 4 && early.tasks.map(\.priority) == [3,2,1,0],
              "任务管理器列出四个任务，按优先级排列")
    try check(early.tasks.first(where: { $0.name == "Beacon" })?.state == .suspended,
              "Beacon 在 K1 按下前保持挂起")
    try check(early.tasks.contains { $0.state == .running } &&
              early.tasks.contains { $0.state == .ready } &&
              early.tasks.contains { $0.state == .blocked && $0.remaining != nil },
              "同一快照区分运行、就绪和限时阻塞")
    try lab.advance(milliseconds: 22)
    let first = try capture()
    print("FreeRTOS", first.csv())
    let tasks = Set(first.events.map(\.name))
    try check(first.taskCount == 4 && first.running == true && first.hz == 1000,
              "FreeRTOS 内核已启动，四个任务，配置为 1000 Hz")
    try check(tasks == Set(["Sensor", "Logger", "IDLE", "Beacon"]), "高低优先级任务和 IDLE 均已运行")
    try check(first.events.contains { $0.name == "Sensor" && $0.priority == 3 }
              && first.events.contains { $0.name == "Logger" && $0.priority == 1 },
              "切入钩子记录了优先级 3 和 1")
    let order = first.events.map(\.name)
    let resumed = order.indices.dropFirst(2).contains { index in
        order[index-2] == "Logger" && order[index-1] == "Sensor" && order[index] == "Logger"
    }
    try check(resumed, "Logger 执行期间 Sensor 抢占，随后恢复 Logger")
    try check(first.currentTask?.tcb == first.current && first.current != nil,
              "最后一次切入与 pxCurrentTCB 一致")
    try check(try lab.inspectPin(Pin("PC4")!).mode == 1 && lab.inspectPin(Pin("PC5")!).mode == 1,
              "LED1 与 LED2 已配置为输出")
    let before = try table(first)
    try check(before.tasks.first(where: { $0.state == .running })?.tcb == first.current,
              "当前任务、TCB 与时间轴对应")
    let watermark = try lab.symbol("studioBeaconWatermark")
    func measure(_ capture: RTOSSnapshot, depth: UInt32) throws -> RTOSStack {
        guard let report = capture.stacks, let row = report.rows.first(where: { $0.task.name == "Beacon" }) else {
            throw LabFailure(capture.stackError ?? "Beacon 栈记录缺失。")
        }
        let native = try lab.readRAMWord(watermark)
        print("STACK depth=\(depth) peak=\(row.peak) freeWords=\(row.freeWords) FreeRTOS=\(native) delta=\(row.pointerUsed ?? -1)")
        try check(report.depth == depth && row.freeWords == Int(native) && row.freeWords > 0,
                  "递归 \(depth) 层与 uxTaskGetStackHighWaterMark 一致")
        return row
    }
    let baseline = try capture(stacks: true)
    guard let report = baseline.stacks else { throw LabFailure(baseline.stackError ?? "没有 FST1") }
    try check(report.rows.count == 4 && report.missing == 0 &&
              report.rows.allSatisfy { $0.capacity == 1024 && $0.initialTop <= $0.lastByte && $0.freeWords > 0 },
              "四个任务均登记 256 字，分配长度包含栈顶对齐空间")
    try check(report.csv(threshold: 25).components(separatedBy: "\r\n").count == 6, "任务栈独立 CSV")
    let initial = try measure(baseline, depth: 0)
    try lab.pulse(Board.keys[0], milliseconds: 8)
    let firstStack = try capture(stacks: true)
    let awake = try table(firstStack)
    let one = try measure(firstStack, depth: 1)
    var prior = one
    try check(prior.peak > initial.peak, "局部数组写入使历史栈水位变化")
    let beacon = awake.tasks.first { $0.name == "Beacon" }
    try check(beacon?.state == .blocked && (beacon?.remaining ?? 0) > 0 &&
              (beacon?.remaining ?? 51) <= 50, "K1 恢复 Beacon 后进入限时阻塞")
    try check(try lab.snapshot().leds[2] == true, "Beacon 等待时 LED3 点亮")
    try lab.advance(milliseconds: 50)
    let afterOne = try capture(stacks: true)
    let parked = try table(afterOne)
    let firstReturn = try measure(afterOne, depth: 1)
    try check(firstReturn.peak == prior.peak && (firstReturn.pointerUsed ?? Int.max) < (prior.pointerUsed ?? 0),
              "第一轮返回后保存的 SP 回升，历史峰值保留")
    try check(parked.tasks.first(where: { $0.name == "Beacon" })?.state == .suspended,
              "Beacon 延时结束后重新挂起")
    try check(try lab.snapshot().leds[2] == false, "Beacon 重新挂起时 LED3 熄灭")
    for depth: UInt32 in [3,5,7] {
        try lab.pulse(Board.keys[0], milliseconds: 8)
        let active = try measure(capture(stacks: true), depth: depth)
        try check(active.peak >= prior.peak + 160 && active.task.state == .blocked,
                  "新增两层递归保留两个 80 B 数组")
        try lab.advance(milliseconds: 50)
        let returned = try measure(capture(stacks: true), depth: depth)
        try check(returned.task.state == .suspended && returned.freeWords <= active.freeWords &&
                  (returned.pointerUsed ?? Int.max) < (active.pointerUsed ?? 0),
                  "递归返回后保存的 SP 回升，历史峰值保留")
        prior = active
    }
    try check(prior.warning(threshold: 30) == nil && prior.warning(threshold: 35) == "高水位余量偏低",
              "7 层后余量介于 30% 与 35% 之间，切换阈值可观察提醒")
    try lab.pulse(Board.keys[0], milliseconds: 8)
    let repeated = try measure(capture(stacks: true), depth: 1)
    try check(repeated.peak == prior.peak && repeated.pointerUsed == one.pointerUsed &&
              repeated.task.state == .blocked, "第五轮从 1 层重新开始且保留 7 层峰值")
    try lab.advance(milliseconds: 50)
    try lab.advance(milliseconds: 130)
    let next = try capture()
    let latest = try table(next)
    try check(!next.events.contains { $0.name == "Beacon" } &&
              latest.tasks.contains { $0.name == "Beacon" && $0.state == .suspended },
              "记录回绕后仍可识别未再切入的挂起任务")
    try check(latest.csv().components(separatedBy: "\r\n").count == 6,
              "任务 CSV 含四个任务，与切入 CSV 独立")
    try check(next.events.count == 32 && next.dropped > 0 &&
              next.events.first?.id == next.dropped + 1 && next.events.last?.id == next.total,
              "调度环回绕后保留最近 32 次切入")
    try check((next.tick ?? 0) > (first.tick ?? 0) && next.csv().components(separatedBy: "\r\n").count == 34,
              "系统 Tick 继续前进，CSV 包含 32 条调度记录")

    func stats() throws -> RTOSRuntime {
        let sample = try capture(runtime: true)
        guard let runtime = sample.runtime else {
            throw LabFailure(sample.runtimeError ?? sample.tableError ?? "缺少 RUS1 运行统计。")
        }
        try check(sample.events.last?.tick == runtime.tick && sample.dropped > 0,
                  "统计截止于最近一次切换，独立于 32 条切入记录的覆盖")
        return runtime
    }

    func experiment(_ work: UInt32) throws -> (busy: Double, logger: Double) {
        let start = try stats()
        try check(start.loggerWork == work && start.hz == 72_000_000, "Logger 工作量和计时频率正确")
        let same = try start.report(since: start)
        try check(same.duration == 0 && same.fraction(0) == nil, "同一快照没有可计算的区间")
        try lab.advance(milliseconds: 200)
        let end = try stats()
        let interval = try end.report(since: start)
        let cumulative = try end.report()
        guard let idle = interval.idle, let busy = interval.busy, let load = interval.fraction(busy),
              let logger = interval.rows.first(where: { $0.task.name == "Logger" }),
              let share = interval.fraction(logger.count) else { throw LabFailure("CPU 统计缺少 Logger 或空闲任务。") }
        let elapsed = interval.milliseconds(interval.duration)
        let ticks = Double(end.tick &- start.tick)
        print("CPU work=\(work) busy=\(load * 100) logger=\(share * 100) duration_ms=\(elapsed) ticks=\(ticks)")
        print(interval.csv())
        try check(interval.rows.count == 4 && interval.unassigned == 0 && cumulative.unassigned == 0 &&
                  interval.rows.map(\.count).reduce(0,+) == interval.duration &&
                  idle > 0 && busy > 0 && idle + busy == interval.duration,
                  "内核总计数等于各任务计数之和，空闲与非空闲时间互补")
        try check(abs(elapsed - ticks) < 1.1 && (190...210).contains(elapsed),
                  "200 ms 区间与时基、最近一次切换 Tick 一致")
        try check(interval.rows.first { $0.task.name == "Beacon" }?.count == 0 &&
                  (cumulative.rows.first { $0.task.name == "Beacon" }?.count ?? 0) > 0,
                  "已挂起 Beacon 区间为零，保留启动以来的运行时间")
        try check(interval.csv().components(separatedBy: "\r\n").count == 6, "CPU 统计独立 CSV")
        return (load, share)
    }

    try check(next.runtime == nil, "普通快照不扫描运行时间计数器")
    let normal = try experiment(4)
    let cpu = try capture(runtime: true)
    if let problem = cpu.cpuWindowError { throw LabFailure(problem) }
    if let window = cpu.cpuWindow {
        let subtotal = window.total(.task) + window.total(.idle) +
                       window.total(.interrupt) + window.total(.unknown)
        let repeated = try capture(runtime: true)
        try checkCase("cpu.window", source: .mixed,
                      window.duration > 0 && subtotal == window.duration &&
                      window.total(.task) > 0 && window.total(.idle) > 0 &&
                      window.total(.interrupt) > 0 && window.overwritten > 0 &&
                      repeated.cpuWindow?.csv() == window.csv(),
                      "任务、空闲、中断及未归属时间之和等于观察窗口，暂停读取不计入时间")
    }
    try lab.pulse(Board.keys[1], milliseconds: 8)
    let light = try experiment(1)
    try check(normal.logger > light.logger + 0.08 && normal.busy > light.busy + 0.08,
              "K2 将忙等从 4 Tick 降至 1 Tick，Logger 和 CPU 占用率下降")
    try lab.pulse(Board.keys[1], milliseconds: 8)
    let restored = try experiment(4)
    try check(abs(restored.busy - normal.busy) < 0.07, "再次按 K2 恢复原负载")

    let countAddress = try lab.symbol("studioQueueCount")
    func queue(_ key: Int?, expected: [UInt32], send: Int = 0, receive: Int = 0) throws -> RTOSQueue {
        if let key { try lab.pulse(Board.keys[key-1], milliseconds: 8) }
        let sample = try capture(queues: true)
        guard let report = sample.queues, let q = report.queues.first else {
            throw LabFailure(sample.queueError ?? sample.tableError ?? "没有 FQU1 记录")
        }
        let used = try lab.readRAMWord(countAddress), free = try lab.readRAMWord(countAddress + 4)
        let values = q.messages.compactMap(\.value)
        print("QUEUE K\(key ?? 0) fifo=\(values) slots=\(q.messages.map(\.id)) send=\(q.sendCount) receive=\(q.receiveCount) events=\(report.total) last=\(q.events.last?.action ?? "-")")
        try check(q.name == "Samples" && q.capacity == 3 && q.width == 4 &&
                  q.messages.count == used && q.available == free && values == expected,
                  "FIFO 与内核消息数和剩余空间一致")
        try check(q.sendCount == send && q.receiveCount == receive &&
                  q.sending.count == send && q.receiving.count == receive,
                  "真实等待列表与任务事件容器对应")
        return q
    }
    try check(next.queues == nil, "普通快照不采集队列内存")
    let idleQueue = try queue(nil, expected: [])
    try check(idleQueue.events.isEmpty, "空队列没有虚构事件")
    let empty = try queue(4, expected: [], receive: 1)
    try check(empty.receiving.first?.name == "Consumer" && (empty.receiving.first?.remaining ?? 0) > 0,
              "空队列阻塞接收方")
    let direct = try queue(3, expected: [])
    try check(direct.events.map(\.action) == ["等待接收","发送","接收"] && direct.events.last?.preview == 101,
              "第一条消息唤醒接收方并被取走")
    _ = try queue(3, expected: [102])
    _ = try queue(3, expected: [102,103])
    let full = try queue(3, expected: [102,103,104])
    try check(full.messages.map(\.id) == [1,2,0], "循环存储回绕后保留 FIFO 顺序")
    let waiting = try queue(3, expected: [102,103,104], send: 1)
    try check(waiting.sending.first?.name == "Producer" && waiting.events.last?.preview == 105,
              "满队列阻塞发送方，待发值尚未入队")
    let workerReport = try capture(stacks: true)
    if let rows = workerReport.stacks?.rows,
       let producer = rows.first(where: { $0.task.name == "Producer" }), producer.capacity != 1024 {
        let consumer = rows.first { $0.task.name == "Consumer" }
        try checkCase("stacks.sizes", source: .mixed,
                      producer.capacity == 192 * 4 && consumer?.capacity == 256 * 4 &&
                      producer.freeWords > 0 && producer.freeWords < 192 &&
                      producer.freeWords * 4 == producer.freeBytes,
                      "静态 Producer 与 Consumer 分别登记 192、256 个 32 位栈元素")
    }
    let replaced = try queue(4, expected: [103,104,105])
    try check(replaced.events.suffix(2).compactMap(\.preview) == [102,105],
              "释放一个槽位后接收最早消息并唤醒发送方")
    _ = try queue(3, expected: [103,104,105], send: 1)
    try lab.advance(milliseconds: 350)
    let timedOut = try queue(nil, expected: [103,104,105])
    try check(timedOut.events.last?.action == "发送失败", "发送超时不覆盖已有消息")
    _ = try queue(4, expected: [104,105])
    _ = try queue(4, expected: [105])
    _ = try queue(4, expected: [])
    _ = try queue(4, expected: [], receive: 1)
    try lab.advance(milliseconds: 350)
    let expired = try queue(nil, expected: [])
    try check(expired.events.last?.action == "接收失败", "接收超时后清除等待")
    let recoveredQueue = try queue(3, expected: [106])
    try check(recoveredQueue.events.count == 16 && recoveredQueue.events.first?.id == 2 &&
              recoveredQueue.events.last?.id == 17, "收发恢复并保留最新 16 条队列事件")
    let final = try capture(queues: true)
    let catalog = try lab.rtosObjects()
    let taskKeys = catalog.entries.filter { $0.kind == "任务" }.compactMap(\.lifetime)
    try check(taskKeys.count == 6 && Set(taskKeys.map(\.generation)).count == 6,
              "教学任务从 StudioRuntime 获得可区分的创建代次")
    let firstState = try lab.rtosSnapshot(includeTaskStates: true)
    let sameState = try lab.rtosSnapshot(includeTaskStates: true)
    try check(firstState.tick == sameState.tick && sameState.taskStates.points.count == 1 &&
              sameState.taskStates.points.first?.generations.count == taskKeys.count &&
              sameState.events.map(\.id) == firstState.events.map(\.id),
              "同一暂停刷新不增加状态记录，不推进时间或增加切入事件")
    let queueKeys = catalog.entries.filter { $0.kind == "消息队列" }.compactMap(\.lifetime)
    try check(!queueKeys.isEmpty && queueKeys.count == final.queues?.queues.count &&
              queueKeys.allSatisfy { key in
                  final.queues?.queues.contains { $0.address == key.address && $0.id == key.generation } == true
              }, "教学队列对象身份包含地址和已登记创建代次")
    try check(final.taskCount == 6 && final.queues?.overwritten == 1 &&
              final.queues?.csv().contains("message,0,2,6A 00 00 00") == true,
              "队列工作任务已登记，独立 CSV 包含消息和物理槽位")
}

func checkPlainRTOS(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    func capture() throws -> RTOSSnapshot {
        for _ in 0..<5 {
            do { return try lab.rtosSnapshot(includeStacks: true, includeQueues: true) }
            catch RTOSCaptureError.switching { try lab.advance(milliseconds: 1) }
        }
        throw LabFailure("普通固件没有稳定的调度快照")
    }
    try lab.advance(milliseconds: 23)
    let sample = try capture()
    guard sample.automatic, let table = sample.table else { throw LabFailure(sample.tableError ?? "任务解析失败") }
    print("PLAIN tasks", table.csv())
    try check(table.tasks.map(\.name) == ["Task1","Task2","IDLE"] && table.tasks.map(\.priority) == [3,2,0],
              "无钩子 V10.5.1 解析任务名称和优先级")
    try check(table.tasks.contains { $0.state == .blocked && $0.remaining != nil } &&
        table.tasks.first(where: { $0.state == .running })?.id == sample.current,
        "就绪与延时链表对应当前任务")
    try check(sample.pointers.count == 3 && sample.pointers.allSatisfy { $0.saved != nil } &&
              sample.stacks == nil, "仅报告可验证的栈指针")
    guard let q = sample.queues?.queues.first else { throw LabFailure(sample.queueError ?? "无队列") }
    let catalog = try lab.rtosObjects()
    let plainQueue = catalog.entries.first { $0.kind == "消息队列" && $0.address == q.address }
    try check(plainQueue != nil && plainQueue?.lifetime == nil && catalog.tick == sample.tick &&
              catalog.entries.filter { $0.kind == "任务" }.count == table.tasks.count,
              "普通固件保留队列与任务布局证据，临时编号不冒充创建代次")
    try check(q.name == "xQueue1" && q.capacity == 5 && q.messages.first?.value == 407 &&
              q.events.isEmpty, "直接解析全局队列句柄和内容")
    let before = try lab.readRAMWord(lab.symbol("xTickCount"))
    _ = try capture()
    try check(try lab.readRAMWord(lab.symbol("xTickCount")) == before, "普通刷新不推进时间")
    try check(sample.queues?.automatic == true && RTOSStackPointer.csv(sample.pointers).contains("saved_sp"),
              "区分全局句柄快照和事件记录，导出保存的 SP")
    try lab.sampleRTOS(tasks: table.tasks)
    let after = try capture()
    guard let probe = after.probe, let busy = probe.busy else { throw LabFailure("采样缺少空闲任务句柄") }
    print("PLAIN samples=\(probe.samples.count) unique=\(Set(probe.samples).count) busy=\(busy)")
    try check(probe.samples.count == 80 && Set(probe.samples) == Set(table.tasks.map(\.id)) &&
              probe.names.count == 3 && probe.csv().contains("20000,0x") &&
              busy > 0 && busy < 1 && after.events.isEmpty && after.total == nil,
              "20 ms 采样覆盖应用任务与空闲任务，不混入内核事件")
    try check(after.addresses == nil, "完整任务表优先于地址模式")
    try check(after.previousProbe == nil && after.comparison == nil, "首次采样无跨会话对照")
    var start = try lab.readRAMWord(lab.symbol("xTickCount"))
    for window in [RTOSProbeWindow.detail, .medium, .long, .long] {
        try lab.sampleRTOS(tasks: table.tasks, window: window)
        let end = try lab.readRAMWord(lab.symbol("xTickCount"))
        let state = try capture()
        guard let current = state.probe else { throw LabFailure("未取得采样窗口") }
        let lastOffset = String(window.rawValue * 1000) + ",0x"
        try check(current.window == window && current.samples.count == 80 &&
                  current.csv().contains(lastOffset) && current.tick == end &&
                  (end &- start) == UInt32(window.rawValue),
                  "普通 AXF 采样 \(window.title) 的 Tick 和偏移一致")
        if window.staggered {
            try check(Set(current.samples) == Set(table.tasks.map(\.id)),
                      "错开取样命中两个周期任务及空闲任务")
        }
        if state.previousProbe?.window == window {
            guard let result = state.comparison else { throw LabFailure("缺少相邻采样对照") }
            try check(result.rows.reduce(0) { $0 + $1.before } == 80 &&
                      result.rows.reduce(0) { $0 + $1.after } == 80 &&
                      result.csv().contains("25000,80,") && state.events.isEmpty,
                      "前后样本各 80 点，导出对照不产生切入事件")
        } else {
            try check(state.comparison == nil, "不同采样时长不做对照")
        }
        start = try lab.readRAMWord(lab.symbol("xTickCount"))
    }

    try checkTaskWatch(lab, tasks: table.tasks)

    // Hide only the debug section name in a temporary copy. Keep the executable
    // segments and kernel symbols identical to the three-task AXF above.
    var data = try Data(contentsOf: firmware.url)
    guard let match = data.range(of: Data(".debug_info".utf8)) else { throw LabFailure("普通固件缺少调试段") }
    data[match.lowerBound] = 95
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".axf")
    try data.write(to: copy,options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: copy) }
    let plain = try LabSession(install: install,firmware: Firmware(url: copy))
    try plain.advance(milliseconds: 23)
    let first = try plain.rtosSnapshot()
    guard let one = first.addresses else { throw LabFailure("无法读取当前任务地址") }
    try check(first.previousProbe == nil && first.probe == nil, "新会话不沿用上次采样")
    try check(first.table == nil && one.kernelCount == 3 && one.rows.count == 1 &&
              one.rows.first?.id == first.current && one.sampleCount == 0,
              "缺少调试类型时保留真实当前地址，不虚构另两个任务")
    try check(try plain.rtosSnapshot().tick == first.tick,"地址视图刷新保持暂停")
    try plain.sampleRTOS()
    let sampled = try plain.rtosSnapshot()
    guard let report = sampled.addresses else { throw LabFailure("采样后地址模式丢失") }
    try check(report.observed == 3 && report.rows.reduce(0) { $0 + $1.hits } == 80 &&
              Set(report.rows.map(\.id)) == Set(table.tasks.map(\.id)) &&
              report.rows.first?.id == sampled.current && report.sampleTick == sampled.tick &&
              report.csv().contains("20000"), "无类型信息的 AXF 实采 80 点，三个地址与完整任务表一致")
    try plain.recordTaskWatch(true)
    try plain.advance(milliseconds: 25)
    try plain.recordTaskWatch(false)
    let tracked = try plain.rtosSnapshot(includeWatch: true)
    try check(tracked.watch?.changes.isEmpty == false && tracked.events.isEmpty && tracked.table == nil &&
              tracked.probe?.csv() == sampled.probe?.csv(),
              "缺少调试类型时仍可按地址追踪，独立保留上次采样")
}

private func checkTaskWatch(_ lab: LabSession, tasks: [RTOSTask]) throws {
    let before = try lab.rtosSnapshot()
    try lab.recordIRQ(true)
    try lab.recordTaskWatch(true)
    let empty = try lab.taskWatchSnapshot()
    try check(empty.recording && empty.changes.isEmpty && empty.start == empty.end,
              "PendSV 启动不推进仿真，不补造初始事件")
    try lab.advance(milliseconds: 25)
    let live = try lab.taskWatchSnapshot()
    let ids = Set(tasks.map(\.id))
    try check(live.changes.count >= 8 && live.changes.first?.from == before.current &&
              Set(live.changes.map(\.to)) == ids && live.changes.allSatisfy { $0.inSwitchRoutine && $0.tick != nil },
              "普通 AXF 追踪三个任务，写入 PC 在 vTaskSwitchContext 内")
    let irq = try lab.irqTimeline()
    // Only the return row carries duration. Match its reconstructed start
    // against the independent entry row before checking the task write.
    let pendSV = irq.events.filter { $0.vector == 14 }
    let entries = Set(pendSV.filter { $0.duration == nil }.map(\.time))
    let spans = pendSV.compactMap { exit -> ClosedRange<Int64>? in
        guard let elapsed = exit.duration else { return nil }
        let begin = exit.time - elapsed
        guard entries.contains(begin) else { return nil }
        return begin...exit.time
    }
    try check(live.changes.allSatisfy { event in
        spans.contains { $0.contains(event.time) }
    }, "逐条核对任务地址写入均落在独立 PendSV 中断记录内")
    try lab.recordTaskWatch(false)
    let frozen = try lab.taskWatchSnapshot()
    try lab.advance(milliseconds: 5)
    let later = try lab.taskWatchSnapshot()
    try check(!later.recording && frozen.end == later.end && live.csv() == later.csv() &&
              later.csv().contains("PendSV,vTaskSwitchContext"), "停止追踪后事件和时间边界冻结，CSV 记录来源")
    try check(try lab.irqTimeline().events.count > irq.events.count, "停止任务追踪不影响中断记录")
    try lab.recordIRQ(false)
    try lab.recordTaskWatch(true)
    let restarted = try lab.taskWatchSnapshot()
    try check(restarted.changes.isEmpty && restarted.lost == 0, "重新追踪清空旧事件")
    try lab.advance(milliseconds: 10)
    try lab.recordTaskWatch(false)
    try check(try lab.taskWatchSnapshot().changes.first?.id == 1, "重新追踪从第一条开始")
}

func checkSyncRTOS(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    func sample(_ key: Int? = nil) throws -> RTOSSyncReport {
        if let key { try lab.pulse(Board.keys[key-1], milliseconds: 8) }
        for _ in 0..<5 {
            do {
                let s = try lab.rtosSnapshot(includeSync: true)
                guard let r = s.syncReport else { throw LabFailure(s.syncError ?? s.tableError ?? "缺少同步信息") }
                print("SYNC",r.csv(),r.warnings)
                if r.warnings.isEmpty { return r }
            } catch RTOSCaptureError.switching {}
            try lab.advance(milliseconds: 1)
        }
        throw LabFailure("同步信息持续不可读")
    }
    func object(_ r: RTOSSyncReport, _ name: String) throws -> RTOSSyncReport.Object {
        guard let o = r.objects.first(where: { $0.name == name }) else { throw LabFailure("未找到 \(name)") }
        return o
    }
    func low(_ r: RTOSSyncReport) -> RTOSSyncReport.Notification? {
        r.notifications.first(where: { $0.task.name == "Low" })
    }
    try lab.advance(milliseconds: 25)
    let initial = try sample()
    if initial.objects.contains(where: { $0.name == "countProbe" }) {
        guard let log = initial.semaphoreTrace else {
            throw LabFailure(initial.semaphoreTraceError ?? "新同步固件缺少 FSM1 信号量操作记录")
        }
        let counter = try object(initial,"countProbe"), binary = try object(initial,"binaryProbe")
        let counts = log.events.filter { $0.address == counter.id }
        let waits = log.events.filter { $0.address == binary.id }
        try checkCase("semaphores.count", source: .firmware,
                      log.initial[counter.id] == 2 && counter.capacity == 5 && counter.value == 5 &&
                      counts.compactMap(\.count) == [1,0,0,0,1,2,3,4,5,5] &&
                      counts.compactMap(\.success) == [true,true,false,false,true,true,true,true,true,false] &&
                      counts[3].operation == .timedTake && counts[3].tick &- counts[2].tick >= 3,
                      "计数信号量初值 2，耗尽后立即失败及等待超时，连续释放至 5 后再释放失败")
        try checkCase("semaphores.wake", source: .firmware,
                      log.initial[binary.id] == 0 && binary.capacity == 1 && binary.value == 0 &&
                      waits.map(\.operation) == [.wait, .interruptGive, .switchIn, .takeResult] &&
                      waits[1].higherPriorityWoken == true && waits[1].success == true &&
                      waits[2].success == nil && waits[3].success == true,
                      "空二值信号量等待、SysTick 释放、High 切入和获取返回逐条验证")
        let again = try sample()
        try checkCase("semaphores.read_only", source: .mixed,
                      again.tick == initial.tick && again.semaphoreTrace?.csv() == log.csv(),
                      "读取信号量历史不推进时间或消费令牌")
    }
    if let problem = initial.signalTraceError { throw LabFailure(problem) }
    if let log = initial.signalTrace {
        let notices = log.events.filter { !$0.action.group && $0.target == 1 }
        try checkCase("signals.notification", source: .firmware,
                      notices.map(\.action) == [.increment,.increment,.bits,.noOverwrite,.overwrite,.notification,.notification] &&
                      notices.compactMap(\.after) == [1,2,0x42,0x42,0x45,1,1] &&
                      notices.compactMap(\.success) == [true,true,true,false,true,true,false] &&
                      notices[5].value == 0x45,
                      "High 索引 1 计数累积、置位、不覆盖失败、覆盖成功、退出清位及等待超时")
        try checkCase("signals.any", source: .firmware,
                      log.events.contains { $0.action == .anyResult && $0.value == 4 && $0.after == 0 && $0.success == true } &&
                      log.events.contains { $0.action == .allResult && $0.success == false && $0.value == 0 },
                      "任一满足时返回 bit2，退出清位，等待全部位时可超时")
    }
    if let problem = initial.lockStudyError { throw LabFailure(problem) }
    if let study = initial.lockStudy {
        try checkLockStudy(study)
        let again = try sample()
        try checkCase("locks.read_only", source: .mixed,
                      again.tick == initial.tick && again.lockStudy?.csv() == study.csv(),
                      "读取锁对照记录不改变调度状态")
    }
    let lock = try object(initial,"busLock"), gate = try object(initial,"startHigh")
    try check(lock.holder?.name == "Low" && lock.basePriority == 1 && !lock.inherited &&
              gate.kind == "二值信号量" && gate.waits.first?.task.name == "High", "Low 持锁，High 等待二值信号量")
    try lab.recordTaskWatch(true)
    let competing = try object(sample(1),"busLock")
    try lab.recordTaskWatch(false)
    let watch = try lab.taskWatchSnapshot()
    let adjacent = zip(watch.changes, watch.changes.dropFirst())
    try check(adjacent.contains { first, second in
        first.tick != nil && first.tick == second.tick && first.to == second.from && first.id < second.id
    }, "同步实验同一 Tick 内的地址切换逐条保留")
    try check(competing.inherited && competing.holder?.priority == 4 &&
              competing.waits.first?.task.name == "High", "K1 争锁，Low 从 1 继承到 4")
    let partialReport = try sample(3)
    let partial = try object(partialReport,"inputs")
    let w = partial.waits.first
    try check(partial.value == 4 && w?.task.name == "Events" && w?.mask == 0x44 &&
              w?.all == true && w?.clear == true, "K3 单独置位，Events 仍等待全部位并请求清位")
    let complete = try sample(4)
    if let initialLog = initial.signalTrace {
        let oldCount = initialLog.events.filter { $0.action == .allResult }.count
        let partialCount = partialReport.signalTrace?.events.filter { $0.action == .allResult }.count
        let last = complete.signalTrace?.events.last { $0.action == .allResult }
        try checkCase("signals.all", source: .firmware,
                      partialCount == oldCount && last?.operand == 0x44 && last?.value == 0x44 &&
                      last?.success == true && last?.after == 0,
                      "K3 单独置位不返回，K4 后返回快照 0x44，再读取时两个事件位均已清零")
    }
    try check(try object(complete,"inputs").value == 0 && object(complete,"tokens").value == 1 &&
              low(complete)?.value == 1 && low(complete)?.state == "已收到", "K4 满足条件，清位并累积通知")
    for _ in 0..<3 { try lab.pulse(Board.keys[2],milliseconds: 8); try lab.pulse(Board.keys[3],milliseconds: 8) }
    let full = try sample()
    try check(try object(full,"tokens").value == 3 && low(full)?.value == 3, "计数达到上限后不再增加通知")
    let released = try sample(2)
    try check(try object(released,"busLock").holder == nil && low(released)?.task.priority == 1 &&
              low(released)?.value == 0 && object(released,"tokens").value == 0, "K2 释放，恢复优先级并清空通知和计数")
    try lab.advance(milliseconds: 120)
    try check(try object(sample(),"busLock").holder?.name == "Low", "Low 再次持锁，可重复实验")
}

func checkDiagnosis(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    func sample(_ key: Int? = nil, advance: Int = 0) throws -> RTOSDiagnosis {
        if let key { try lab.pulse(Board.keys[key-1], milliseconds: 8) }
        if advance > 0 { try lab.advance(milliseconds: advance) }
        for _ in 0..<5 {
            do {
                let snap = try lab.rtosSnapshot(includeDiagnosis: true)
                guard let r = snap.diagnosis, let x = r.experiment else { throw LabFailure("缺少诊断符号") }
                print("DIAG",r.csv(),r.warnings,r.heapError ?? "")
                if let h = r.heap, r.warnings.isEmpty {
                    print("BENCH mode=\(x.mode) binary=\(x.binaryTicks) mutex=\(x.mutexTicks) heap=\(h.free) min=\(h.minimumFree) blocks=\(h.freeCount) largest=\(h.largest)")
                    return r
                }
            } catch RTOSCaptureError.switching {}
            try lab.advance(milliseconds: 1)
        }
        throw LabFailure("未读到完整诊断快照")
    }
    let initial = try sample(advance: 25)
    guard let baseline = initial.heap else { throw LabFailure("缺少堆") }
    try check(initial.rows.count == 7 && initial.cycles.isEmpty && baseline.freeCount == 1, "七个任务，初始空闲区连续")
    let first = try sample(1)
    let gate = first.rows.first { $0.task.name == "High" }
    try check(gate?.resource == "guardBinary" && gate?.owner == nil && first.cycles.isEmpty,
              "二值信号量只标注等待者，不推断持有者")
    let binary = try sample(advance: 130)
    let second = try sample(2)
    let lock = second.rows.first { $0.task.name == "High" }
    try check(lock?.owner?.name == "Low" && lock?.owner?.priority == 4, "互斥锁依赖和持有者优先级")
    let comparison = try sample(advance: 130)
    guard let a = binary.experiment, let b = comparison.experiment else { throw LabFailure("缺少测量") }
    try check(a.binaryTicks > b.mutexTicks + 50 && b.mutexTicks >= 30 && b.mode == 0, "优先级继承缩短 High 的等待时间")
    let deadlock = try sample(3)
    try check(deadlock.cycles.count == 1 && deadlock.cycles.first?.timed == false &&
              Set(deadlock.cycles[0].edges.map { $0.resource }) == ["lockA","lockB"], "双锁循环等待")
    let fragmented = try sample(4)
    guard let h = fragmented.heap else { throw LabFailure("缺少堆块") }
    try check(h.freeCount == 2 && h.free < baseline.free && h.largest < h.free &&
              h.minimumFree < h.free && fragmented.cycles.count == 1, "死锁后按键仍能产生两个空闲块")
    if let results = fragmented.experiment?.allocationProbes {
        try checkCase("heap.allocation", source: .mixed,
                      results == 7 && h.allocation(for: 7168) == .fragmented &&
                      h.allocation(for: 8192) == .insufficient,
                      "两次 pvPortMalloc 均失败，7168 B 受连续空间限制，8192 B 受总量限制")
    }
    let recovered = try sample(4)
    if let results = recovered.experiment?.allocationProbes {
        try check(results == 0 && recovered.heap?.allocation(for: 7168) == .fits,
                  "释放相邻块后清除本轮结果，合并后的连续块可容纳 7168 B")
    }
    try check(recovered.heap?.free == baseline.free && recovered.heap?.freeCount == 1 &&
              recovered.heap?.minimumFree == h.minimumFree && recovered.csv().contains("indefinite"),
              "回收后空闲块合并，保留历史低水位与循环等待")
    let history = try lab.rtosSnapshot(includeDiagnosis: true).history
    try check(history.entries.count == 8 && history.entries.first?.report == initial &&
              history.entries.last?.report == recovered, "诊断历史按暂停顺序保留八次采集，重复刷新不增加记录")
    let diff = RTOSHistory.compare(fragmented,recovered)
    try check(diff.freeDelta == baseline.free-h.free && diff.largestDelta == baseline.largest-h.largest &&
              diff.cycleDelta == 0, "对照堆回收前后的空闲量与最大连续块")
    let graph = RTOSHistory.compare(comparison,deadlock)
    try check(graph.cycleDelta == 1 && graph.changes.contains { $0.name == "Alpha" } &&
              graph.changes.contains { $0.name == "Beta" }, "诊断对照定位新等待环与两个变化任务")
    let json = try JSONSerialization.jsonObject(with: history.json()) as? [String:Any]
    try check((json?["entries"] as? [Any])?.count == 8, "完整导出历史 JSON")
    let offline = try RTOSHistory.restore(history.json())
    try check(offline.entries.map(\.report) == history.entries.map(\.report),
              "真实诊断历史离线往返保留依赖、等待环、对照测量和堆块")
    if let output = ProcessInfo.processInfo.environment["STUDIO_DIAG_EXPORT"] {
        try check(h.free > 7168 && h.largest < 7168 &&
                  initial.rows.contains { $0.task.name == "Low" && $0.task.priority == 1 },
                  "内置示例的初始优先级与 7168 B 碎片对照符合讲解")
        let file = URL(fileURLWithPath: output)
        try history.json().write(to: file,options: .withoutOverwriting)
        let saved = try RTOSHistory.open(file)
        try check(saved.entries.map(\.report) == [initial, first, binary, second, comparison, deadlock, fragmented, recovered],
                  "离线示例读回后八步顺序与 Renode 采集结果一致")
    }
    let immediate = try lab.scanRTOS(.circular)
    try check(immediate.matched && immediate.elapsedMS == 0 && immediate.tick == recovered.tick,
              "已存在等待环时条件暂停不推进仿真")
    _ = try sample(4)
    let split = try lab.scanRTOS(.split,threshold: 7168)
    try check(split.matched && split.elapsedMS == 0,"总空闲足够但连续空间不足时立即命中")
    let limit = try lab.scanRTOS(.lowFree,threshold: 1)
    try check(!limit.matched && limit.elapsedMS == 120,"未命中堆阈值时有界停止")
    let again = try lab.scanRTOS(.contention)
    try check(again.matched && again.elapsedMS == 0,"当前存在锁争用")
    if recovered.experiment?.cycleState != nil {
        guard let cycle = recovered.cycles.first,
              case .persistent = recovered.evidence(for: cycle, history: offline) else {
            throw LabFailure("多次采集未保留双锁等待证据")
        }
        let cleared = try sample(3)
        let trace = try lab.rtosSnapshot(includeDiagnosis: true).history
        try checkCase("locks.recovery", source: .mixed,
                      cleared.experiment?.cycleState == 0 && cleared.cycles.isEmpty &&
                      cleared.resolvedCycles(history: trace).count == 1 &&
                      trace.entries.contains { !$0.report.cycles.isEmpty },
                      "K3 取消等待后原持有者释放锁，当前告警撤销且历史仍保留")
        let repeated = try sample(3)
        let ended = try sample(3)
        try checkCase("locks.repeat", source: .firmware,
                      repeated.cycles.count == 1 && ended.experiment?.cycleState == 0 && ended.cycles.isEmpty,
                      "同一会话可再次建立与解除双锁等待环")
    }
    let fresh = try LabSession(install: install,firmware: firmware)
    try fresh.advance(milliseconds: 25)
    try fresh.pulse(Board.keys[1],milliseconds: 8)
    let resolved = try fresh.scanRTOS(.resolved)
    try check(resolved.matched && resolved.elapsedMS > 0 && resolved.elapsedMS < 120,
              "K2 争用解除后提前暂停")
    print("SCAN elapsed=\(resolved.elapsedMS) skipped=\(resolved.skipped)")
    let last = try fresh.rtosSnapshot(includeDiagnosis: true)
    try check(last.lastScan?.matched == true && last.history.entries.count > 1 &&
              last.history.entries.count < 24 && last.diagnosis?.cycles.isEmpty == true,
              "新会话清空旧等待环并保留检查轨迹")
}

private func checkLockStudy(_ study: RTOSLockStudy) throws {
    for scenario in RTOSLockStudy.Scenario.allCases {
        let events = study.events.filter { $0.scenario == scenario }
        guard let held = events.first(where: { $0.step == .held }),
              let wait = events.first(where: { $0.step == .competing }),
              let medium = events.first(where: { $0.step == .medium }),
              let release = events.first(where: { $0.step == .releasing }),
              let returned = events.first(where: { $0.step == .returned }),
              let acquired = events.first(where: { $0.step == .acquired }) else {
            throw LabFailure("缺少完整锁操作记录：" + scenario.label)
        }
        try check(held.id < wait.id && wait.id < release.id && release.id < acquired.id &&
                  held.effective == study.base && !held.available, "同条件竞争顺序 · " + scenario.label)
        switch scenario {
        case .mutex:
            try checkCase("locks.inherit", source: .firmware,
                          held.owner == study.low && acquired.owner == study.high &&
                          release.effective == study.highPriority && release.id < medium.id &&
                          returned.effective == study.base, "单锁优先级提升，Low 先于 Events 执行释放")
        case .binary:
            try checkCase("locks.binary", source: .firmware,
                          release.effective == study.base && medium.id < release.id &&
                          events.allSatisfy { $0.owner == nil }, "二值信号量无持有者和优先级继承，Events 先运行")
        case .nested:
            guard let last = events.first(where: { $0.step == .lastReturned }) else {
                throw LabFailure("缺少末次释放记录")
            }
            try checkCase("locks.nested", source: .firmware,
                          returned.otherOwner == study.low && returned.effective == study.highPriority &&
                          last.otherOwner == nil && last.effective == study.base,
                          "V10.5.1 首次释放后仍持第二把锁，末次释放后恢复基础优先级")
        }
    }
}
