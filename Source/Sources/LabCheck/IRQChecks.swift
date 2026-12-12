import Foundation
import LabCore

func checkIRQ(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.recordIRQ(true)
    try session.advance(milliseconds: 2)
    let trace = try session.irqTimeline()
    let first = Array(trace.events.prefix(4))
    print("IRQ trace", first)
    try check(trace.recording && first.map(\.vector) == [22,23,23,22], "EXTI1 抢占 EXTI0 后依次退出")
    try check(first.map(\.depth) == [1,2,2,1] && first.map { $0.duration == nil } == [true,true,false,false],
              "中断进入与返回层级配对")
    try check(first[3].duration == first[3].time - first[0].time && first[3].time > first[0].time,
              "外层中断的虚拟耗时包含抢占时间")
    try session.recordIRQ(false)
    try session.advance(milliseconds: 2)
    let stopped = try session.irqTimeline()
    try check(!stopped.recording && stopped.events.count == trace.events.count, "停止后保留中断事件")
    try session.recordIRQ(true)
    try check(try session.irqTimeline().events.isEmpty, "重新记录清空时间轴")
}
