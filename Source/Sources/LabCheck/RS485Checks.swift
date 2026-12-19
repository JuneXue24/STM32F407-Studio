import Foundation
import LabCore

func checkRS485(install: RenodeInstallation, firmware: Firmware) throws {
    var options = BoardOptions()
    options.rs485 = [.template(.rs485)]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    try lab.advance(milliseconds: 2)
    let boot = try lab.snapshot()
    try check(boot.uart[1] == Data([0xff]) && boot.rs485[2]?.sent == 0 && boot.rs485[2]?.blockedTX == 1,
              "RS485 低 DE 阻断 FF，同时保留 USART2 原始输出")
    try lab.send(Data([0x42]), uart: 2)
    try lab.advance(milliseconds: 2)
    let response = try lab.snapshot()
    guard let status = response.rs485[2] else { throw LabFailure("未找到 RS485 状态") }
    try check(status.preview == "A5 42" && status.sent == 2 && status.delivered == 1 &&
              status.de == 0 && status.nre == 0 && status.echoes == 0 && response.uart[1] == Data([0xa5, 0x42]),
              "RS485 方向切换，真实固件应答后释放总线")
    let again = try lab.snapshot()
    try check(again.rs485[2]?.preview == "A5 42" && again.uart[1].isEmpty && again.rs485[1] == nil,
              "重复刷新保留总线预览，不重放串口输出")
}
