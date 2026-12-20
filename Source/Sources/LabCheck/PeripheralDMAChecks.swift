import Foundation
import LabCore

/// v0.25.2 (Build 110) UART、SPI、I²C 联动 DMA 真机（Renode）验收套件。
func checkPeripheralDMA(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.advance(milliseconds: 5)

    func sendCmd(_ cmd: UInt32, arg: UInt32 = 0, waitMs: Int = 20) throws {
        let prevAck = try session.readRAMWord(0x2000_0008)
        try session.writeRAMWord(0x2000_0004, value: arg)
        try session.writeRAMWord(0x2000_0000, value: cmd)
        try session.advance(milliseconds: waitMs)
        let newAck = try session.readRAMWord(0x2000_0008)
        guard newAck > prevAck else {
            throw LabFailure("总线 DMA 联动固件未响应命令 \(cmd)（ack=\(newAck)）")
        }
    }

    // 1. 串口不定长收包（IDLE 分帧）、双串口隔离与独立 TX / 线路完成
    let u1Payload = Data("VARLEN1".utf8)
    let u2Payload = Data("ISO2!".utf8)
    try session.send(u1Payload, uart: 1)
    try session.send(u2Payload, uart: 2)
    try session.advance(milliseconds: 15)

    let u1Idle = try session.readRAMWord(0x2000_0010)
    let u1Len = try session.readRAMWord(0x2000_0014)
    let u1Last = try session.readRAMWord(0x2000_0018)
    let u2Idle = try session.readRAMWord(0x2000_001C)
    let u2Len = try session.readRAMWord(0x2000_0020)
    let u2Last = try session.readRAMWord(0x2000_0024)

    try sendCmd(1, waitMs: 25)
    let wireAfterTx = try session.snapshot().uart
    let u1TxTC = try session.readRAMWord(0x2000_0028)
    let j2AfterUart = try session.busDMAJournal(2)
    let uartOk = u1Idle == 1 && u1Len == 7 && u1Last == 0x31
        && u2Idle == 1 && u2Len == 5 && u2Last == 0x21
        && u1TxTC == 1
        && wireAfterTx[0] == Data("U1DMA!".utf8)
        && wireAfterTx[1].isEmpty
        && BusDMACorrelator.verifyBufferAndLastByte(j2AfterUart.entries, bus: .usart1, phase: "TX_TC", expectedLength: 6, expectedLastByte: 0x21)
        && BusDMACorrelator.verifyBufferAndLastByte(j2AfterUart.entries, bus: .usart1, phase: "LINE_TC", expectedLength: 6, expectedLastByte: 0x21)
        && BusDMACorrelator.verifyExactCompletions(j2AfterUart.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC", expectedCount: 1)
    try checkCase(
        "busdma.uart.varlen_idle_isolation_and_line_tc",
        source: .firmware,
        uartOk,
        "双串口不定长 IDLE 分帧严格隔离（U1=\(u1Len)B/0x\(String(u1Last, radix: 16)), U2=\(u2Len)B/0x\(String(u2Last, radix: 16))），USART1 TX 与线路完成独立关联"
    )

    // 2. SPI1 全双工 DMA 对齐与 W25Q64 256 字节页边界（0x0000FC..0x000103）
    try sendCmd(2, waitMs: 40)
    let spiOkFlag = try session.readRAMWord(0x2000_0050)
    let spiRxTC = try session.readRAMWord(0x2000_002C)
    let spiTxTC = try session.readRAMWord(0x2000_0030)
    let j2AfterSpi = try session.busDMAJournal(2)
    let spiOk = spiOkFlag == 1
        && spiRxTC == 5 && spiTxTC == 5
        && BusDMACorrelator.verifyBufferAndLastByte(j2AfterSpi.entries, bus: .spi1, phase: "SPI_RX_TC", expectedLength: 12, expectedLastByte: 0xA8)
        && BusDMACorrelator.verifyExactCompletions(j2AfterSpi.entries, bus: .spi1, stream: 0, tcPhase: "SPI_RX_TC", expectedCount: 5)
    try checkCase(
        "busdma.spi1.w25q64_page_boundary_full_duplex",
        source: .firmware,
        spiOk,
        "W25Q64 跨 256B 页边界全双工 DMA 收发与片选边界对齐（RX/TX TC=\(spiRxTC)/\(spiTxTC), 末字节 0xA8）"
    )

    // 3. I²C1 DMA：AT24C02 8 字节分页写、忙等待、重复 START、尾字节 LAST/NACK 与 STOP
    try sendCmd(3, waitMs: 50)
    let eeOkFlag = try session.readRAMWord(0x2000_0054)
    let i2c1TxTC = try session.readRAMWord(0x2000_0034)
    let i2c1RxTC = try session.readRAMWord(0x2000_0038)
    let j1AfterEe = try session.busDMAJournal(1)
    let hasRegPtr = j1AfterEe.entries.contains { $0.bus == .i2c1 && $0.phase == "REG_PTR" }
    let hasTailNack = j1AfterEe.entries.contains { $0.bus == .i2c1 && $0.phase == "TAIL_NACK" }
    let eeOk = eeOkFlag == 1
        && i2c1TxTC == 2 && i2c1RxTC == 1
        && hasRegPtr && hasTailNack
        && BusDMACorrelator.verifyBufferAndLastByte(j1AfterEe.entries, bus: .i2c1, phase: "I2C_RX_TC", expectedLength: 8, expectedLastByte: 0xB8)
    try checkCase(
        "busdma.i2c1.at24c02_page_busy_and_rep_start_last",
        source: .firmware,
        eeOk,
        "AT24C02 跨 8B 页边界写、忙等待与重复 START/LAST 读回一致（末字节 0xB8）"
    )

    // 4. I²C2 DMA：TMP102 1 字节半读 + STOP，再执行 2 字节完整重读
    try sendCmd(4, waitMs: 40)
    let i2c2RxTC = try session.readRAMWord(0x2000_003C)
    let halfByte = try session.readRAMWord(0x2000_0058)
    let fullWord = try session.readRAMWord(0x2000_005C)
    let j1AfterTmp = try session.busDMAJournal(1)
    let tmpOk = i2c2RxTC == 2
        && fullWord > 0
        && halfByte == ((fullWord >> 8) & 0xFF)
        && BusDMACorrelator.verifyExactCompletions(j1AfterTmp.entries, bus: .i2c2, stream: 2, tcPhase: "I2C_RX_TC", expectedCount: 2)
    try checkCase(
        "busdma.i2c2.tmp102_half_read_and_reread",
        source: .firmware,
        tmpOk,
        "TMP102 半读 1B 后 STOP 复位指针，再次 2B 完整重读匹配（高字节 0x\(String(halfByte, radix: 16)), 全字 0x\(String(fullWord, radix: 16))）"
    )

    // 5. 错误映射检查（SPI1 TX 错通道 CH0 与 I2C1 TX 错通道 CH4 触发 TEIF）
    try sendCmd(5, waitMs: 10)
    let teIrqCount = try session.readRAMWord(0x2000_0040)
    let inv2 = try session.dmaControllerSnapshot(2)
    let inv1 = try session.dmaControllerSnapshot(1)
    let errMapOk = teIrqCount == 2
        && inv2.stream(3)?.lastError == .invalidChannel
        && inv1.stream(6)?.lastError == .invalidChannel
    try checkCase(
        "busdma.error_mapping.invalid_channel_teif",
        source: .firmware,
        errMapOk,
        "SPI1 TX 与 I2C1 TX 错误通道映射均被显式拒绝并触发 TE 中断（teIrq=\(teIrqCount)）"
    )

    // 6. 中途撤销请求与防重复完成中断核对 + 同序号关联单调性
    try sendCmd(6, waitMs: 25)
    let revokeRem = try session.readRAMWord(0x2000_0044)
    let tcBefore = try session.readRAMWord(0x2000_0048)
    let tcAfter = try session.readRAMWord(0x2000_004C)
    let finalJ1 = try session.busDMAJournal(1)
    let finalJ2 = try session.busDMAJournal(2)
    let revokeOk = revokeRem > 0
        && tcAfter == tcBefore
        && BusDMACorrelator.verifyMidTransferRevoke(finalJ2.entries, bus: .usart1, stream: 7, tcPhase: "TX_TC")
        && BusDMACorrelator.verifyMonotonicSequences(finalJ1.entries)
        && BusDMACorrelator.verifyMonotonicSequences(finalJ2.entries)
    try checkCase(
        "busdma.revoke.mid_transfer_no_duplicate_tc",
        source: .mixed,
        revokeOk,
        "传输中途撤销保留剩余计数（rem=\(revokeRem)）且未产生重复完成中断，双控制器事务与 DMA 序号严格单调关联"
    )
}
