import Foundation
import LabCore

func checkIdle(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 2)
    let a = try lab.serialDMA(1)
    let b = try lab.serialDMA(2)
    print("Idle setup", a, b)
    try check(a.capacity == 16 && b.capacity == 8 && a.circular && b.circular &&
              a.warnings.isEmpty && b.warnings.isEmpty, "双 USART CH4、DMAR、IDLEIE 与独立容量")
    let request = Data([1,3,0,0,0,2,0xc4,0x0b])
    try lab.send(request, uart: 1)
    try lab.send(Data("ABC".utf8), uart: 2)
    try lab.advance(milliseconds: 5)
    let first = try lab.serialDMA(1)
    let second = try lab.serialDMA(2)
    let irq1 = try lab.readRAMWord(0x20000000)
    let irq2 = try lab.readRAMWord(0x20000004)
    print("Idle frame", first, second, irq1, irq2)
    try check(first.remaining == 8 && first.bytes.prefix(8) == request &&
              second.remaining == 5 && second.bytes.prefix(3) == Data("ABC".utf8), "USART1 / USART2 独立 DMA 搬运与 NDTR")
    try check(irq1 == 1 && irq2 == 1 && first.frames.first?.bytes == request &&
              second.frames.first?.count == 3 && first.frames.first?.modbus.contains("CRC 正确") == true,
              "两个固件 ISR 分别确认 IDLE 并解析 Modbus RTU")
    try check(try lab.readRAMWord(0x20000008) == 8 && lab.readRAMWord(0x2000000c) == 5,
              "中断保存的 NDTR 与调试窗口一致")
    let flow = try lab.dmaFlow()
    for state in [first, second] {
        let events = flow.events.filter { $0.stream == state.stream }
        let idle = events.filter { $0.action == "IDLE" }
        try check(idle.count == 1 && idle.first?.time == state.frames.first?.time &&
                  idle.first?.remaining == state.remaining && (state.frames.first?.observationDelay ?? 0) > 0 &&
                  !events.contains { $0.action == "TC" },
                  "USART\(state.uart) 未写满缓冲区也能读到 IDLE，帧时间与 DMA 时间轴吻合")
    }
    let payload = Data("0123456789ABCDEFGHIJ".utf8)
    try lab.send(payload, uart: 1)
    try lab.send(Data("DEFGH".utf8), uart: 2)
    try lab.advance(milliseconds: 5)
    let last = try lab.serialDMA(1)
    let full = try lab.serialDMA(2)
    print("Idle wrap", last, full)
    try check(last.wraps == 1 && last.received == 28 && last.remaining == 4 &&
              last.bytes == Data("89ABCDEFGHIJ4567".utf8) && last.frames.first?.bytes == payload &&
              last.frames.count == 2 && last.frames[0].time > last.frames[1].time,
              "20 B 跨尾写入，SRAM 回绕且 IDLE 数据保持时间顺序")
    try check(full.wraps == 1 && full.remaining == 8 && full.cursor == 0 && full.bytes == Data("ABCDEFGH".utf8) &&
              full.frames.first?.count == 5, "恰好写满时重装 NDTR，下一位置回到 0")
    try check(try lab.readRAMWord(0x20000110) == 0x12345678 && lab.readRAMWord(0x20000208) == 0xa5a5a5a5 &&
              lab.readRAMWord(0x20000000) == 2 && lab.readRAMWord(0x20000004) == 2, "双缓冲区边界哨兵及两次空闲中断计数正确")
    let recorded = try lab.dmaFlow()
    let uart2 = recorded.events.filter { $0.stream == full.stream }
    let csv = recorded.csv(stream: full.stream)
    try check(uart2.suffix(2).map(\.action) == ["TC","IDLE"] &&
              csv.components(separatedBy: ",IDLE,").count == 3 && !csv.contains(",2,2,RX,") &&
              csv.contains(",IDLE,8,0,"), "USART2 写满后先 TC 后 IDLE，CSV 只保留选中流并记录重装后的 NDTR")
}
