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

    let response = IdleFrame.longResponse
    try lab.send(response, uart: 1)
    try lab.advance(milliseconds: 10)
    let partial = try lab.serialDMA(1)
    try check(partial.pending > 0 && partial.pending < response.count && partial.frames.count == 2,
              "推进 10 ms 时长帧仍在搬运，尚未新增 IDLE 帧")
    try lab.advance(milliseconds: IdleFrame.suggestedAdvanceMS(byteCount: response.count) - 10)
    let longRX = try lab.serialDMA(1)
    print("IDLE long response", longRX)
    try check(longRX.frames.first?.bytes == response && longRX.frames.first?.crc == .valid(0x8aa4)
              && longRX.received == 283 && longRX.remaining == 5 && longRX.wraps == 17,
              "255 B 响应跨越 16 次循环重装，校验原始帧和 NDTR")
    try lab.send(response + Data([0, 1]), uart: 1)
    try lab.send(Data([1,3,0,0,0,2,0xc4,0x0a]), uart: 2)
    try lab.advance(milliseconds: IdleFrame.suggestedAdvanceMS(byteCount: response.count + 2))
    let overflow = try lab.serialDMA(1)
    let damaged = try lab.serialDMA(2)
    let errors = damaged.idleCSV(matching: .mismatch)
    try check(overflow.frames.first?.crc == .truncated && overflow.frames.first?.bytes.count == 256
              && overflow.frames.first?.count == 257 && overflow.idleCSV().contains(",truncated,,,"),
              "超长帧只保留 256 B，不对截断数据计算整帧 CRC")
    try check(errors.contains(",mismatch,0x0AC4,0x0BC4,01 03 00 00 00 02 C4 0A")
              && damaged.frames.first?.rejectedRequests == 0 && !errors.contains(",ok,"),
              "USART2 独立筛选 CRC 错误并导出收到值和计算值")
    try check(try lab.readRAMWord(0x20000110) == 0x12345678 && lab.readRAMWord(0x20000208) == 0xa5a5a5a5,
              "长帧与截断帧未破坏两个 SRAM 缓冲区的边界")
    guard let longFrame = longRX.frames.first, let badFrame = damaged.frames.first else {
        throw LabFailure("缺少长帧或错误帧。")
    }
    let timeline = try lab.dmaFlow()
    let span = try IdleTimeline(uart: 1, frame: longFrame, flow: timeline)
    let other = try IdleTimeline(uart: 2, frame: badFrame, flow: timeline)
    try check(!span.partial && span.count("TC") == 16 && span.count("HT") == 16 &&
              span.count("IDLE") == 1 && span.events.allSatisfy { $0.stream == longRX.stream } &&
              other.count("TC") == 1 && other.events.allSatisfy { $0.stream == damaged.stream },
              "按帧隔离双串口事件，长帧跨 16 次重装，错误帧保留独立的时间轴")
    let writes = longFrame.writes
    try check(writes.count == 255 && writes[0].index == 12 && writes[0].replacedBy == 16 &&
              writes[4].index == 0 && writes[254].index == 10 &&
              writes.filter { $0.replacedBy == nil }.allSatisfy { write in
                  longRX.bytes.indices.contains(write.index) && longRX.bytes[write.index] == write.value
              }, "非零起点跨尾写入，最后 16 个字节逐一对应接收完成时的 SRAM")
    try checkIdleRollover(lab, before: overflow, previous: longFrame)
}

private func checkIdleRollover(_ lab: LabSession, before: SerialDMAState, previous: IdleFrame) throws {
    let bytes = IdleFrame.stressBurst
    let plan = SerialAdvance(byteCount: bytes.count, settings: try lab.serialTiming(1))
    try lab.send(bytes, uart: 1)
    try lab.advance(milliseconds: plan.milliseconds)
    let after = try lab.serialDMA(1)
    let flow = try lab.dmaFlow()
    guard let frame = after.frames.first, let cursor = after.cursor else { throw LabFailure("缺少覆盖实验的 IDLE 帧或写指针。") }
    let tail = try IdleTimeline(uart: 1, frame: frame, flow: flow)
    let expired = try? IdleTimeline(uart: 1, frame: previous, flow: flow)
    try check(after.wraps == before.wraps + 128 && after.remaining == before.remaining &&
              frame.count == 2048 && frame.crc == .truncated && frame.bytes == bytes.prefix(256) &&
              frame.writes.count == 256 && frame.writes.allSatisfy { $0.replacedBy == $0.id + 16 },
              "2048 B 回绕 128 次，帧预览保留首段，所有预览字节在本帧内已被覆盖")
    let ring = Data(after.bytes.dropFirst(cursor)) + Data(after.bytes.prefix(cursor))
    try check(ring == bytes.suffix(16) && tail.partial && tail.events.count == 256 &&
              tail.events.last?.action == "IDLE" && expired == nil &&
              tail.csv().contains(",2048,") && after.frames.contains { $0.id == previous.id },
              "SRAM 保留末段，时间轴只剩 256 条，旧帧字节仍在但其事件已全部被覆盖")
    try check(try lab.readRAMWord(0x20000110) == 0x12345678 && lab.readRAMWord(0x20000208) == 0xa5a5a5a5,
              "连续回绕没有越过双串口缓冲边界")
}

func checkRates(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 2)
    let slow = try lab.serialTiming(1)
    let fast = try lab.serialTiming(2)
    let bytes = Data("0123456789ABCDEFGHIJ".utf8)
    let a = SerialAdvance(byteCount: bytes.count, settings: slow)
    let b = SerialAdvance(byteCount: bytes.count, settings: fast)
    print("USART timing", slow, fast, a, b)
    try check(slow.divider == 8750 && fast.divider == 364 && slow.format == "8N1" &&
              fast.format == "8N1" && !a.fallback && !b.fallback &&
              a.milliseconds == 30 && b.milliseconds == 10, "同一份 20 B 按两个串口的实际分频分别估算")
    for port in 1...2 { try lab.send(bytes, uart: port) }
    try lab.advance(milliseconds: b.milliseconds)
    let partial = try lab.serialDMA(1)
    let complete = try lab.serialDMA(2)
    try check(partial.frames.isEmpty && (1..<bytes.count).contains(partial.pending) &&
              complete.frames.first?.bytes == bytes && complete.remaining == 4,
              "10 ms 时 USART2 已完成，USART1 仍在接收")
    _ = try lab.serialTiming(1)
    try lab.advance(milliseconds: a.milliseconds - b.milliseconds)
    let final = try lab.serialDMA(1)
    try check(final.frames.first?.bytes == bytes && final.remaining == 12 &&
              final.frames.count == 1 && final.wraps == 1, "30 ms 时 USART1 已完整接收，途中读取时序没有额外分帧")
    try check(try lab.readRAMWord(0x20000000) == 1 && lab.readRAMWord(0x20000004) == 1,
              "两路固件各进入一次 IDLE 中断")
}
