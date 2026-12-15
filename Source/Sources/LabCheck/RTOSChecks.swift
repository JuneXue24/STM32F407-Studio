import LabCore
import Foundation

func checkRTOS(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    // A RunFor boundary may halt inside the switch-in hook. Only this test
    // opts into advancing time, and only for that specific transient condition.
    func capture(stacks: Bool = false, runtime: Bool = false) throws -> RTOSSnapshot {
        for _ in 0..<3 {
            do { return try lab.rtosSnapshot(includeStacks: stacks, includeRuntime: runtime) }
            catch RTOSCaptureError.switching {
                print("FreeRTOS 切换中，验收程序显式推进 1 ms 后重试")
                try lab.advance(milliseconds: 1)
            }
        }
        return try lab.rtosSnapshot(includeStacks: stacks, includeRuntime: runtime)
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
    try lab.pulse(Board.keys[1], milliseconds: 8)
    let light = try experiment(1)
    try check(normal.logger > light.logger + 0.08 && normal.busy > light.busy + 0.08,
              "K2 将忙等从 4 Tick 降至 1 Tick，Logger 和 CPU 占用率下降")
    try lab.pulse(Board.keys[1], milliseconds: 8)
    let restored = try experiment(4)
    try check(abs(restored.busy - normal.busy) < 0.07, "再次按 K2 恢复原负载")
}
