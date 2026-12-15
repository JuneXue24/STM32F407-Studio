import Foundation
import LabCore

func checkTransmitGate(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    try lab.advance(milliseconds: 3)
    let blocked = try lab.serialTransmit(1)
    let fixed = try lab.serialTransmit(2)
    let initial = try lab.snapshot()
    try check(try lab.readRAMWord(0x20000000) == 1 && blocked.phase == .active &&
              blocked.enabled && !blocked.dmat && blocked.remaining == 4 && blocked.bytes.isEmpty &&
              initial.uart[0].isEmpty && blocked.issues.contains { $0.contains("DMAT") },
              "DMAT 关闭时保留 EN 和 NDTR，USART1 等待请求")
    try check(fixed.phase == .done && fixed.initialControl & 1024 == 0 &&
              fixed.bytes == Data("BBBB".utf8) && initial.uart[1] == fixed.bytes,
              "USART2 固定源地址独立发送四次 B")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let done = try lab.serialTransmit(1)
    let first = try lab.snapshot()
    try check(try lab.readRAMWord(0x20000000) == 2 && done.phase == .done && done.dmat &&
              done.remaining == 0 && done.flags & 32 != 0 && !done.enabled &&
              done.bytes == Data("DMAT".utf8) && first.uart[0] == done.bytes,
              "第 1 次 K1 放行 DMA，输出 DMAT 并保留 TCIF")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let bad = try lab.serialTransmit(1)
    let second = try lab.snapshot()
    try check(try lab.readRAMWord(0x20000000) == 3 && bad.phase == .error && bad.channel == 3 &&
              bad.flags & 8 != 0 && bad.flags & 32 == 0 && bad.moved == 0 && bad.bytes.isEmpty &&
              second.uart[0].isEmpty, "第 2 次 K1 改为错误通道，模型报告 TEIF 且没有写入 DR")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let recovered = try lab.serialTransmit(1)
    let third = try lab.snapshot()
    try check(try lab.readRAMWord(0x20000000) == 4 && recovered.phase == .done &&
              recovered.channel == 4 && recovered.flags & 8 == 0 && recovered.flags & 32 != 0 &&
              recovered.bytes == Data("OK\r\n".utf8) && third.uart[0] == recovered.bytes,
              "第 3 次 K1 纠正 CH4 并重新装载，错误清除且输出 OK")
    let actions = try lab.dmaFlow().events.filter { $0.stream == blocked.stream }.map(\.action)
    try check(actions == ["ARM","REQUEST","HT","TC","ERROR","ARM","REQUEST","HT","TC"],
              "DMAT 等待、通道错误和恢复对应同一条发送时间轴")
    try lab.pulse(Board.keys[0], milliseconds: 2)
    let again = try lab.serialTransmit(1)
    try check(try lab.readRAMWord(0x20000000) == 1 && again.enabled && !again.dmat &&
              again.moved == 0 && again.flags & 0x38 == 0, "第 4 次 K1 回到初始等待，记录和标志已重新装载")
    let history = try lab.transmitHistory(1)
    let control = try lab.transmitHistory(2)
    try check(history.attempts.map(\.phase) == [.done,.error,.done,.active] &&
              history.attempts.map(\.channel) == [4,3,4,4] &&
              history.attempts.map(\.bytes) == [done.bytes,Data(),recovered.bytes,Data()] &&
              (history.attempts.first?.waitNS ?? 0) >= 3_000_000 &&
              history.csv().contains(",error,3,1,") && history.attempts.last?.first == nil,
              "清除标志并重装后仍能查看等待时间、错误通道和两次完整输出")
    try check(control.attempts.count == 1 && control.attempts.first?.bytes == fixed.bytes &&
              control.attempts.first?.increment == false, "固定地址的 USART2 历史与 USART1 独立")
    // Three new arms per four key cycles. 4 initial + 30 new = 34.
    for _ in 0..<40 { try lab.pulse(Board.keys[0], milliseconds: 1) }
    let wrapped = try lab.transmitHistory(1)
    let isolated = try lab.transmitHistory(2)
    try check(wrapped.attempts.count == 32 && wrapped.dropped == 2 &&
              wrapped.attempts.first?.id == 3 && wrapped.attempts.first?.bytes == recovered.bytes &&
              wrapped.attempts.last?.id == 34 && wrapped.attempts.last?.phase == .active &&
              wrapped.attempts.filter { $0.phase == .error }.count == 10 &&
              isolated.csv() == control.csv(),
              "连续重试 34 次启动，按串口只保留最近 32 次，另一端历史保持原样")
}
