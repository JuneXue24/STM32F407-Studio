import Foundation
import LabCore

func checkFlow(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.recordIRQ(true)
    try lab.advance(milliseconds: 1)
    let mid = try lab.serialTransmit(1)
    let early = try lab.serialTransmit(2)
    try checkCase("flow.mid_transfer_non_destructive", source: .firmware,
                  mid.phase == .active && mid.moved > 0 && mid.remaining > 0 && mid.moved + mid.remaining == 16
                  && mid.bytes == Data("ABCDEFGHIJKLMNOP".utf8.prefix(mid.moved)) &&
                  early.phase == .done && early.bytes == Data("ABCD".utf8),
                  "1 ms 时 USART1 部分搬运，USART2 已完成，查看发送记录不消耗串口输出")
    try lab.advance(milliseconds: 4)
    let output = try lab.snapshot()
    let complete = try lab.serialTransmit(1)
    try checkCase("flow.usart1_dr_matches_wire", source: .firmware,
                  complete.phase == .done && complete.origin == 0x20000200 && complete.remaining == 0 &&
                  complete.bytes == output.uart[0] && complete.moved == 16 && complete.issues.isEmpty,
                  "USART1 DMA 写入 DR 的记录与独立串口输出一致")
    let initial = try lab.dmaFlow()
    print("DMA setup", output.pc, output.uart, initial.events.map { "\($0.stream.irq)/\($0.action)@\($0.time)" })
    try checkCase("flow.dual_uart_independent_output", source: .firmware,
                  output.uart == [Data("ABCDEFGHIJKLMNOP".utf8), Data("ABCD".utf8)],
                  "SRAM 复制结果经 USART1 发出，USART2 同时发送独立数据")
    try checkCase("flow.sram_copy_and_sentinel", source: .firmware,
                  try lab.readRAMWord(0x20000200) == 0x44434241 && lab.readRAMWord(0x2000020c) == 0x504f4e4d &&
                  lab.readRAMWord(0x20000210) == 0x12345678,
                  "复制首尾与边界哨兵正确")
    for irq in [57,70] {
        let events = initial.events.filter { $0.stream.irq == irq }
        let progress = events.filter { $0.mode != "IRQ" }
        try checkCase("flow.irq\(irq).stream_progress", source: .firmware,
                      progress.map(\.action) == ["ARM","REQUEST","HT","TC"] &&
                      progress.map(\.remaining) == [16,16,8,0] && progress[2].time < progress[3].time,
                      "IRQ \(irq) 对应数据流按仿真时间依次搬运、半传输、完成")
        try checkCase("flow.irq\(irq).ht_tc_isr", source: .firmware,
                      events.filter { $0.mode == "IRQ" }.map(\.action) == ["ENTER","EXIT","ENTER","EXIT"],
                      "IRQ \(irq) 的 HT 与 TC 各触发一次固件中断")
    }
    try checkCase("flow.isr_counts_and_usart2_no_irq", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 1 && lab.readRAMWord(0x20000004) == 1 &&
                  lab.readRAMWord(0x20000010) == 1 && lab.readRAMWord(0x20000014) == 1 &&
                  !initial.events.contains { $0.stream.controller == 1 && $0.mode == "IRQ" },
                  "DMA 复制与发送 ISR 计数正确，未开启中断的 USART2 无 ISR")
    let input = Data("0123456789ABCDEFGHIJ".utf8)
    try lab.send(input, uart: 1)
    try lab.advance(milliseconds: 5)
    let rx = try lab.serialDMA(1)
    let flow = try lab.dmaFlow()
    let events = flow.events.filter { $0.stream.irq == 58 }
    print("DMA RX", rx, events.map { $0.action })
    try checkCase("flow.rx_double_buffer_layout", source: .firmware,
                  rx.isDouble && rx.warnings.isEmpty && rx.wraps == 2 && rx.bank == 0 && rx.remaining == 4 &&
                  rx.bytes == Data("GHIJ4567".utf8) && rx.secondBytes == Data("89ABCDEF".utf8) &&
                  rx.frames.first?.bytes == input,
                  "双缓冲两次切换，M0、M1 物理布局与 IDLE 原始帧正确")
    try checkCase("flow.rx_idle_matches_bank_and_ndtr", source: .firmware,
                  events.last?.action == "IDLE" && events.last?.bank == 0 &&
                  events.last?.remaining == 4 && events.last?.time == rx.frames.first?.time,
                  "双缓冲切换后 IDLE 对应当前 M0 与剩余长度")
    try checkCase("flow.rx_timeline_switch_ht_tc_irq", source: .firmware,
                  events.filter { $0.action == "SWITCH" }.map(\.bank) == [1,0] &&
                  events.filter { $0.action == "HT" }.count == 3 &&
                  events.filter { $0.action == "TC" }.count == 2 &&
                  events.filter { $0.action == "ENTER" }.count == 5,
                  "接收时间轴记录三次 HT、两次 TC 和五次中断")
    try checkCase("flow.rx_isr_counts_and_sentinels", source: .firmware,
                  try lab.readRAMWord(0x20000008) == 3 && lab.readRAMWord(0x2000000c) == 2 &&
                  lab.readRAMWord(0x20000308) == 0x13579bdf && lab.readRAMWord(0x20000408) == 0x2468ace0,
                  "接收 ISR 计数与双缓冲边界正确")
    guard let completed = rx.frames.first else { throw LabFailure("双缓冲没有产生 IDLE 帧。") }
    let interval = try IdleTimeline(uart: 1, frame: completed, flow: flow)
    try checkCase("flow.rx_frame_interval_isolation", source: .derived,
                  !interval.partial && interval.events.map(\.id) == events.map(\.id)
                  && interval.count("SWITCH") == 2 && interval.count("ENTER") == 5,
                  "按帧定位双缓冲事件，保留同流中断且排除其他控制器")
    let writes = completed.writes
    try checkCase("flow.rx_byte_writes_match_banks", source: .derived,
                  writes.count == 20 && writes[0].address == 0x20000300 && writes[0].replacedBy == 16 &&
                  writes[8].address == 0x20000400 && writes[19].address == 0x20000303 &&
                  writes.filter { $0.replacedBy == nil }.allSatisfy { write in
                      let bank = write.bank == 0 ? rx.bytes : rx.secondBytes
                      return bank.indices.contains(write.index) && bank[write.index] == write.value
                  },
                  "双缓冲帧内覆盖与 M0、M1 的全部 16 个物理字节一致")
}
