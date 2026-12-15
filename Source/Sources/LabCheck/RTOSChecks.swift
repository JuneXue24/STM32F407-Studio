import LabCore
import Foundation

func checkRTOS(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    // A RunFor boundary may halt inside the switch-in hook. Only this test
    // opts into advancing time, and only for that specific transient condition.
    func capture() throws -> RTOSSnapshot {
        for _ in 0..<3 {
            do { return try lab.rtosSnapshot() }
            catch RTOSCaptureError.switching {
                print("FreeRTOS 切换中，验收程序显式推进 1 ms 后重试")
                try lab.advance(milliseconds: 1)
            }
        }
        return try lab.rtosSnapshot()
    }
    let cold = try lab.rtosSnapshot()
    try check(cold.events.isEmpty && cold.current == nil, "FreeRTOS 启动前没有虚构的任务")
    try lab.advance(milliseconds: 25)
    let first = try capture()
    print("FreeRTOS", first.csv())
    let tasks = Set(first.events.map(\.name))
    try check(first.taskCount == 3 && first.running == true && first.hz == 1000,
              "FreeRTOS 内核已启动，三个任务，配置为 1000 Hz")
    try check(tasks == Set(["Sensor", "Logger", "IDLE"]), "高低优先级任务和 IDLE 均已运行")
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
    try lab.advance(milliseconds: 130)
    let next = try capture()
    try check(next.events.count == 32 && next.dropped > 0 &&
              next.events.first?.id == next.dropped + 1 && next.events.last?.id == next.total,
              "调度环回绕后保留最近 32 次切入")
    try check((next.tick ?? 0) > (first.tick ?? 0) && next.csv().components(separatedBy: "\r\n").count == 34,
              "系统 Tick 继续前进，CSV 包含 32 条调度记录")
}
