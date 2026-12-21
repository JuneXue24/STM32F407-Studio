import Foundation
import LabCore

/// v0.38.1 多 MCU UART 时序 Renode 回归检查：
/// 1. 保留 F103-F407-USART1.stm32lab 与 F103-F407-USART2.stm32lab 默认字节流模式双向通信；
/// 2. 开启可选帧时序模式（.timedFrame）完成 USART1 双向通信并核验 MULTIUART_TIMED 快照；
/// 3. 注入错接（TX→TX / 断线）与改连 USART2（不转发 USART1），确认无非法回包且固件所用外设不被接线改变。
func checkMultiMCUUartTiming(install: RenodeInstallation, examplesDir: URL) throws {
    let usart1URL = examplesDir.appendingPathComponent("F103-F407-USART1.stm32lab")
    let usart2URL = examplesDir.appendingPathComponent("F103-F407-USART2.stm32lab")
    let doc1 = try ProjectDocument.read(usart1URL)
    let doc2 = try ProjectDocument.read(usart2URL)

    try checkCase(
        "multiuart.legacy.defaults", source: .model,
        doc1.network.uartTimingMode == .byteStream && doc2.network.uartTimingMode == .byteStream,
        "旧示例工程 F103-F407-USART1/2.stm32lab 默认保持 byteStream 字节流模式向后兼容"
    )

    // 1. 旧字节流模式保留双向通信
    let legacy1 = try doc1.network.run(install: install, milliseconds: 25)
    try checkCase(
        "multiuart.legacy.usart1", source: .firmware,
        legacy1.map(\.reply) == [0x5A, 0xA5] && legacy1.allSatisfy { $0.led == true },
        "F103-F407-USART1.stm32lab 默认字节流模式保持双向通信（0xA5/0x5A）与双板点灯"
    )

    let legacy2 = try doc2.network.run(install: install, milliseconds: 25)
    try checkCase(
        "multiuart.legacy.usart2", source: .firmware,
        legacy2.map(\.reply) == [0x5A, 0xA5] && legacy2.allSatisfy { $0.led == true },
        "F103-F407-USART2.stm32lab 默认字节流模式保持双向通信（0xA5/0x5A）与双板点灯"
    )

    // 2. 可选帧时序模式（.timedFrame）双向通信
    var timedNet = doc1.network
    timedNet.uartTimingMode = .timedFrame
    let timed1 = try timedNet.runMultiUartTimingTrial(install: install, milliseconds: 25, miswired: false)
    try checkCase(
        "multiuart.timed.usart1", source: .mixed,
        timed1.readings.map(\.reply) == [0x5A, 0xA5]
            && timed1.readings.allSatisfy { $0.led == true }
            && timed1.snapshot.deliveredFrames >= 2
            && timed1.snapshot.baudErrors == 0
            && timed1.snapshot.parityErrors == 0
            && timed1.snapshot.framingErrors == 0,
        "帧时序模式 USART1 双向通信成功，投递 \(timed1.snapshot.deliveredFrames) 帧且零波特率/校验/帧错误"
    )

    // 3. 错接测试：帧时序模式下注入错接，两端零回包且记录 miswiredDrops
    let miswiredRes = try timedNet.runMultiUartTimingTrial(install: install, milliseconds: 25, miswired: true)
    try checkCase(
        "multiuart.timed.miswired", source: .mixed,
        miswiredRes.readings.allSatisfy { $0.reply == 0 } && miswiredRes.snapshot.miswiredDrops >= 1,
        "帧时序模式错接拦截：两端无回包（miswiredDrops=\(miswiredRes.snapshot.miswiredDrops)）"
    )

    // 4. 只改接线到 USART2，绝不改变固件所用的 USART1 外设，也不跨口转发
    var rewiredNet = timedNet
    rewiredNet.link = .uart2
    let rewiredRes = try rewiredNet.runMultiUartTimingTrial(install: install, milliseconds: 25, miswired: false)
    try checkCase(
        "multiuart.timed.port_isolation", source: .mixed,
        rewiredRes.readings.allSatisfy { $0.reply == 0 } && rewiredRes.snapshot.deliveredFrames == 0,
        "将 USART1 固件工程改接至 USART2 不改变固件外设且不转发 USART1 报文"
    )
}
