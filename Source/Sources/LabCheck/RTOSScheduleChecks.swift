import Foundation
import LabCore

func checkSchedule(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 25)
    for _ in 0..<6 {
        do {
            let first = try lab.rtosSnapshot(includeTaskStates: true)
            guard let data = first.schedule, !data.rows.isEmpty else {
                if first.scheduleError != nil { try lab.advance(milliseconds: 1); continue }
                throw LabFailure("教学固件没有 FSE1 任务事件。")
            }
            let next = try lab.rtosSnapshot(includeTaskStates: true)
            let running = data.rows.filter { $0.action == .running }
            let ready = data.rows.filter { $0.action == .ready }
            try checkCase("schedule.order", source: .firmware,
                          !running.isEmpty && running.last?.task == first.current &&
                          running.allSatisfy { $0.generation != nil && $0.line > 0 } &&
                          zip(data.rows, data.rows.dropFirst()).allSatisfy { $0.id + 1 == $1.id },
                          "切入记录具有任务代次、内核行号和连续序号")
            try checkCase("schedule.origin", source: .firmware,
                          !ready.isEmpty && data.rows.contains { $0.action == .delay } &&
                          ready.contains { $0.exception != 0 || $0.actor != nil },
                          "任务就绪与延时请求分别保留执行上下文")
            try checkCase("schedule.read_only", source: .mixed,
                          next.tick == first.tick && next.schedule?.csv() == data.csv(),
                          "连续读取任务事件不推进 Tick 或改变记录")
            try checkQueueExamples(lab)
            return
        } catch RTOSCaptureError.switching {
            try lab.advance(milliseconds: 1)
        }
    }
    throw LabFailure("未取得稳定的 FSE1 快照。")
}

private func checkQueueExamples(_ lab: LabSession) throws {
    try lab.startQueueExamples()
    func capture() throws -> RTOSQueueReport {
        for _ in 0..<6 {
            do {
                let sample = try lab.rtosSnapshot(includeQueues: true)
                guard let queues = sample.queues else { throw LabFailure(sample.queueError ?? "队列缺失") }
                return queues
            } catch RTOSCaptureError.switching { try lab.advance(milliseconds: 1) }
        }
        throw LabFailure("未获得稳定的队列状态。")
    }
    let report = try capture()
    guard let chars = report.queues.first(where: { $0.name == "Chars" }),
          let pointers = report.queues.first(where: { $0.name == "Pointers" }),
          let box = report.queues.first(where: { $0.name == "Mailbox" }) else {
        throw LabFailure("扩展队列未登记。")
    }
    try checkCase("queues.character", source: .firmware,
        chars.element == .character && chars.messages.compactMap(\.value) == [67, 68] &&
        chars.messages.map(\.id) == [1, 0] && chars.events.contains { $0.action == "窥视" && $0.preview == 65 } &&
        chars.events.contains { $0.action == "发送失败" && $0.before == 2 } &&
        chars.events.contains { $0.action == "插到队首" },
        "字符队列头插、窥视、满时零等待失败、环形回绕后仍按 C D 排列")
    let values = pointers.messages.compactMap(\.value)
    try checkCase("queues.pointers", source: .firmware,
        pointers.element == .pointer && values.count == 2 && values[0] != 0 && values[1] == 0 &&
        pointers.events.last?.preview == values[0], "指针队列保留原始地址和 NULL，窥视不消费消息")
    try checkCase("queues.isr", source: .firmware,
        box.messages.first?.value == 3 && box.events.filter { $0.action == "覆盖" }.count == 2 &&
        box.events.suffix(3).map(\.action) == ["ISR 窥视", "ISR 接收", "ISR 发送"] &&
        box.events.suffix(3).allSatisfy { $0.exception == 15 && $0.preview == nil },
        "覆盖队列由 SysTick 窥视、接收和发送，保留真实异常号")
    let again = try capture()
    try checkCase("queues.read_only", source: .mixed, report.csv() == again.csv(),
                  "重复读取队列不改变 Tick、顺序和消息数量")
    try lab.advance(milliseconds: 25)
    let snapshot = try lab.rtosSnapshot(includeRuntime: true)
    if let problem = snapshot.wakeStudyError { throw LabFailure(problem) }
    if let study = snapshot.wakeStudy {
        print("WAKE",study.csv())
        let repeated = try lab.rtosSnapshot(includeRuntime: true)
        try checkCase("irq.wake", source: .mixed,
                      study.rows.map(\.explicitYield) == [true,false] && study.rows.allSatisfy { $0.paired } &&
                      study.rows.allSatisfy { ($0.response ?? 0) >= ($0.readyToSwitch ?? UInt32.max) } &&
                      repeated.wakeStudy?.csv() == study.csv(),
                      "两轮 SysTick FromISR 均完成就绪、PendSV 切入和任务恢复，只有首轮显式请求切换")
    }
}
