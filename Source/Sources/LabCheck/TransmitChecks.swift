import Foundation
import LabCore

func checkTransmitGate(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 3)
    let blocked = try lab.serialTransmit(1)
    let blockedDiagnosis = try lab.transmitDiagnosis(1)
    let fixed = try lab.serialTransmit(2)
    let fixedDiagnosis = try lab.transmitDiagnosis(2)
    let initial = try lab.snapshot()
    try checkCase("txgate.dmat_off_blocks_usart1", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 1 && blockedDiagnosis.rule == "CR3.DMAT" && blockedDiagnosis.status == .waiting &&
                  blocked.phase == .active &&
                  blocked.enabled && !blocked.dmat && blocked.remaining == 4 && blocked.bytes.isEmpty &&
                  initial.uart[0].isEmpty && blocked.issues.contains { $0.contains("DMAT") },
                  "DMAT 关闭时保留 EN 和 NDTR，USART1 等待请求")
    try checkCase("txgate.usart2_fixed_src_independent", source: .firmware,
                  fixedDiagnosis.rule == "TC" && fixedDiagnosis.status == .completed &&
                  fixed.phase == .done && fixed.initialControl & 1024 == 0 &&
                  fixed.bytes == Data("BBBB".utf8) && initial.uart[1] == fixed.bytes,
                  "USART2 固定源地址独立发送四次 B")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let done = try lab.serialTransmit(1)
    let doneDiagnosis = try lab.transmitDiagnosis(1)
    let first = try lab.snapshot()
    try checkCase("txgate.k1_release_dmat_outputs_frame", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 2 && doneDiagnosis.rule == "TC" && doneDiagnosis.status == .completed &&
                  done.phase == .done && done.dmat &&
                  done.remaining == 0 && done.flags & 32 != 0 && !done.enabled &&
                  done.bytes == Data("DMAT".utf8) && first.uart[0] == done.bytes,
                  "第 1 次 K1 放行 DMA，输出 DMAT 并保留 TCIF")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let bad = try lab.serialTransmit(1)
    let badDiagnosis = try lab.transmitDiagnosis(1)
    let second = try lab.snapshot()
    try checkCase("txgate.k1_wrong_channel_raises_teif", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 3 && badDiagnosis.rule == "SxCR.CHSEL" && badDiagnosis.status == .failed &&
                  bad.phase == .error && bad.channel == 3 &&
                  bad.flags & 8 != 0 && bad.flags & 32 == 0 && bad.moved == 0 && bad.bytes.isEmpty &&
                  second.uart[0].isEmpty,
                  "第 2 次 K1 改为错误通道，模型报告 TEIF 且没有写入 DR")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let recovered = try lab.serialTransmit(1)
    let recoveredDiagnosis = try lab.transmitDiagnosis(1)
    let third = try lab.snapshot()
    try checkCase("txgate.k1_recover_ch4_outputs_ok", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 4 && recoveredDiagnosis.rule == "TC" && recoveredDiagnosis.status == .completed &&
                  recovered.phase == .done &&
                  recovered.channel == 4 && recovered.flags & 8 == 0 && recovered.flags & 32 != 0 &&
                  recovered.bytes == Data("OK\r\n".utf8) && third.uart[0] == recovered.bytes,
                  "第 3 次 K1 纠正 CH4 并重新装载，错误清除且输出 OK")
    let actions = try lab.dmaFlow().events.filter { $0.stream == blocked.stream }.map(\.action)
    try checkCase("txgate.timeline_matches_lifecycle", source: .firmware,
                  actions == ["ARM","REQUEST","HT","TC","ERROR","ARM","REQUEST","HT","TC"],
                  "DMAT 等待、通道错误和恢复对应同一条发送时间轴")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let again = try lab.serialTransmit(1)
    try checkCase("txgate.k1_rearm_initial_wait", source: .firmware,
                  try lab.readRAMWord(0x20000000) == 1 && again.enabled && !again.dmat &&
                  again.moved == 0 && again.flags & 0x38 == 0,
                  "第 4 次 K1 回到初始等待，记录和标志已重新装载")
    let history = try lab.transmitHistory(1)
    let control = try lab.transmitHistory(2)
    try checkCase("txgate.history_preserves_wait_and_error", source: .derived,
                  history.attempts.map(\.phase) == [.done,.error,.done,.active] &&
                  history.attempts.map(\.channel) == [4,3,4,4] &&
                  history.attempts.map(\.bytes) == [done.bytes,Data(),recovered.bytes,Data()] &&
                  (history.attempts.first?.waitNS ?? 0) >= 3_000_000 &&
                  history.csv().contains(",error,3,1,") && history.attempts.last?.first == nil,
                  "清除标志并重装后仍能查看等待时间、错误通道和两次完整输出")
    try checkCase("txgate.usart2_history_isolated", source: .derived,
                  control.attempts.count == 1 && control.attempts.first?.bytes == fixed.bytes &&
                  control.attempts.first?.increment == false,
                  "固定地址的 USART2 历史与 USART1 独立")
    // Three new arms per four key cycles. 4 initial + 30 new = 34.
    for _ in 0..<40 { try lab.pulse(Board.keys[0], milliseconds: 1) }
    let wrapped = try lab.transmitHistory(1)
    let isolated = try lab.transmitHistory(2)
    try checkCase("txgate.history_ring_keeps_latest_32", source: .derived,
                  wrapped.attempts.count == 32 && wrapped.dropped == 2 &&
                  wrapped.attempts.first?.id == 3 && wrapped.attempts.first?.bytes == recovered.bytes &&
                  wrapped.attempts.last?.id == 34 && wrapped.attempts.last?.phase == .active &&
                  wrapped.attempts.filter { $0.phase == .error }.count == 10 &&
                  isolated.csv() == control.csv(),
                  "连续重试 34 次启动，按串口只保留最近 32 次，另一端历史保持原样")
}

// --spl-tx accepts the original Keil DMA demo. --spl-dual uses an independent
// assembly fixture that also exercises USART2 without publishing a user AXF.
func checkSPLTransmit(install: RenodeInstallation, firmware: Firmware, dual: Bool) throws {
    let lab = try LabSession(install: install,firmware: firmware)
    try lab.advance(milliseconds: 2)
    let expected = Data([0x48,0x65,0x6c,0x6c,0x6f,0x21,0])
    let output = try lab.snapshot()
    let flow = try lab.dmaFlow()
    for port in 1...(dual ? 2 : 1) {
        let tx = try lab.serialTransmit(port)
        let cr: UInt32 = port == 1 ? 0x08020441 : 0x08010441
        try checkCase("spltx.usart\(port).cr_par_dmat_retained", source: .firmware,
                      tx.initialControl == cr && tx.control == (cr & ~1) && tx.dmat &&
                      tx.channel == 4 && tx.priority == (port == 1 ? 2 : 1),
                      "SPL USART\(port) 配置 CR 后再写 PAR，读改写 EN 保留 CH4、PL 和半字 DMAT")
        try checkCase("spltx.usart\(port).dr_and_wire_match", source: .firmware,
                      tx.phase == .done && tx.total == 7 && tx.moved == 7 && tx.remaining == 0 &&
                      tx.flags & 0x28 == 0x20 && tx.bytes == expected && tx.issues.isEmpty &&
                      output.uart[port-1] == expected,
                      "SPL USART\(port) 写 DR 与串口独立回读均为 48656C6C6F2100")
        let events = flow.events.filter { $0.stream == tx.stream && $0.mode == "TX" }
        try checkCase("spltx.usart\(port).events_and_ndtr", source: .firmware,
                      events.map(\.action) == ["ARM","REQUEST","HT","TC"] &&
                      events.map(\.remaining) == [7,7,3,0],
                      "SPL USART\(port) 发送事件与 NDTR")
    }
    let rx = try lab.serialDMA(1)
    try checkCase("spltx.usart1.rx_unconfigured_clean", source: .derived,
                  rx.unconfigured && rx.warnings.isEmpty,
                  "USART1 仅使用发送 DMA 时接收页无配置告警")
    if dual {
        try lab.send(Data("ABC".utf8),uart: 2)
        try lab.advance(milliseconds: 3)
        let received = try lab.serialDMA(2)
        try checkCase("spltx.usart2.dual_dmar_dmat_idle", source: .firmware,
                      received.cr3 & 0xc0 == 0xc0 && received.priority == 3 && received.channel == 4 && received.remaining == 5 &&
                      received.frames.count == 1 && received.frames.first?.bytes == Data("ABC".utf8),
                      "USART2 同时保留 DMAR 与 DMAT，半字 SR/DR 只记录一次 IDLE")
    }
}
