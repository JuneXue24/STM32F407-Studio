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
            return
        } catch RTOSCaptureError.switching {
            try lab.advance(milliseconds: 1)
        }
    }
    throw LabFailure("未取得稳定的 FSE1 快照。")
}
