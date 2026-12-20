import Foundation
import LabCore

/// v0.25.0 (Build 108) DMA1、DMA2 通用传输真机（Renode）验收套件。
func checkDMAGeneral(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.advance(milliseconds: 2)

    func sendCmd(_ cmd: UInt32, arg: UInt32 = 0, waitMs: Int = 2) throws {
        let prevAck = try session.readRAMWord(0x2000_0008)
        try session.writeRAMWord(0x2000_0004, value: arg)
        try session.writeRAMWord(0x2000_0000, value: cmd)
        try session.advance(milliseconds: waitMs)
        let newAck = try session.readRAMWord(0x2000_0008)
        guard newAck > prevAck else {
            throw LabFailure("DMA 固件未响应命令 \(cmd)（ack=\(newAck)）")
        }
    }

    // 1. 寄存器写入顺序（先 CR 后 PAR/M0AR/NDTR）+ 显式 CH0/PL0 覆盖 + 普通 32 位 M2M + 哨兵值 + HT/TC/LIFCR
    let phaseDone = try session.readRAMWord(0x2000_0018)
    let crReadback = try session.readRAMWord(0x2000_000C)
    let lisrBefore = try session.readRAMWord(0x2000_0010)
    let lisrAfter = try session.readRAMWord(0x2000_0014)
    let srcLeft = try session.readRAMWord(0x2000_0100)
    let srcRight = try session.readRAMWord(0x2000_0114)
    let dstLeft = try session.readRAMWord(0x2000_0200)
    let dstRight = try session.readRAMWord(0x2000_0214)
    let dstWords = [
        try session.readRAMWord(0x2000_0204),
        try session.readRAMWord(0x2000_0208),
        try session.readRAMWord(0x2000_020C),
        try session.readRAMWord(0x2000_0210)
    ]
    let dma2Phase1 = try session.dmaControllerSnapshot(2)
    guard let s0 = dma2Phase1.stream(0) else { throw LabFailure("缺少 DMA2_S0 快照") }

    let ch0Pl0Cleared = ((crReadback >> 25) & 7) == 0 && ((crReadback >> 16) & 3) == 0
    let normalCopied = dstWords == [0x1122_3344, 0x5566_7788, 0x99AA_BBCC, 0xDDEE_FF00]
    let normalSentinels = srcLeft == 0xDEAD_BEEF && srcRight == 0xCAFE_BABE
        && dstLeft == 0xA5A5_A5A5 && dstRight == 0x5A5A_5A5A
    let normalFlagsOk = (lisrBefore & 0x38) == 0x30 && (lisrAfter & 0x3D) == 0
    let s0MetaOk = !s0.enabled && s0.channel == 0 && s0.priority == 0
        && s0.direction == .m2m && s0.workMode == .normal
        && s0.pathOwnership == .managedCopy
        && s0.htCount == 1 && s0.tcCount == 1 && s0.teCount == 0
    try checkCase(
        "dma.general.write_order_ch0_pl0_normal",
        source: .firmware,
        phaseDone == 1 && ch0Pl0Cleared && normalCopied && normalSentinels && normalFlagsOk && s0MetaOk,
        "CR 先行顺序下显式 CH0/PL0 清除了旧路由，普通 M2M 4 字搬运与两侧哨兵完整，HT/TC=1/1 且 LIFCR 清零"
    )

    // 2. 反向写入顺序（PAR/M0AR/NDTR -> CR+EN）+ 循环 M2M + 传输中关闭 EN
    try sendCmd(1, waitMs: 2)
    let dma2Circ = try session.dmaControllerSnapshot(2)
    guard let s1Active = dma2Circ.stream(1) else { throw LabFailure("缺少 DMA2_S1 快照") }
    let circWords = [
        try session.readRAMWord(0x2000_0304),
        try session.readRAMWord(0x2000_0308)
    ]
    let circSentinels = try (session.readRAMWord(0x2000_0300) == 0x1357_9BDF
        && session.readRAMWord(0x2000_030C) == 0x2468_ACE0)
    let circRunningOk = s1Active.enabled && s1Active.workMode == .circular
        && s1Active.channel == 1 && s1Active.priority == 2
        && s1Active.htCount >= 2 && s1Active.tcCount >= 2
        && circWords == [0x1122_3344, 0x5566_7788] && circSentinels

    try sendCmd(2, waitMs: 1)
    let dma2Abort = try session.dmaControllerSnapshot(2)
    guard let s1Stopped = dma2Abort.stream(1) else { throw LabFailure("缺少 DMA2_S1 中止后快照") }
    let circSentinelsAfter = try (session.readRAMWord(0x2000_0300) == 0x1357_9BDF
        && session.readRAMWord(0x2000_030C) == 0x2468_ACE0)
    try checkCase(
        "dma.general.reverse_order_circular_and_abort",
        source: .firmware,
        circRunningOk && !s1Stopped.enabled && s1Stopped.abortCount >= 1
            && s1Stopped.lastError == .midTransferDisable && circSentinelsAfter,
        "循环 M2M 连续完成多轮（HT=\(s1Active.htCount)/TC=\(s1Active.tcCount)），传输中清 EN 正确中止并保护哨兵"
    )

    // 3. 双缓冲 M2M（DBM=1, M0AR/M1AR 切换与四侧哨兵）
    try sendCmd(3, waitMs: 2)
    try sendCmd(4, waitMs: 1)
    let dma2Dbm = try session.dmaControllerSnapshot(2)
    guard let s2 = dma2Dbm.stream(2) else { throw LabFailure("缺少 DMA2_S2 快照") }
    let dbm0Words = [try session.readRAMWord(0x2000_0404), try session.readRAMWord(0x2000_0408)]
    let dbm1Words = [try session.readRAMWord(0x2000_0424), try session.readRAMWord(0x2000_0428)]
    let dbmSentinels = try (session.readRAMWord(0x2000_0400) == 0x1111_2222
        && session.readRAMWord(0x2000_040C) == 0x3333_4444
        && session.readRAMWord(0x2000_0420) == 0x5555_6666
        && session.readRAMWord(0x2000_042C) == 0x7777_8888)
    try checkCase(
        "dma.general.double_buffer_m0_m1_sentinels",
        source: .firmware,
        !s2.enabled && s2.workMode == .doubleBuffer
            && s2.memory0Address == 0x2000_0404 && s2.memory1Address == 0x2000_0424
            && s2.switchCount >= 2 && s2.tcCount >= 2
            && dbm0Words == [0x1122_3344, 0x5566_7788]
            && dbm1Words == [0x1122_3344, 0x5566_7788]
            && dbmSentinels,
        "双缓冲 DBM=1 自动在 M0AR/M1AR 间切换（switch=\(s2.switchCount)/TC=\(s2.tcCount)），两缓冲内容与四侧哨兵完好"
    )

    // 4. 错误处理：DMA1 禁止 M2M + CCM 0x10000000 越界拒绝
    try sendCmd(5, waitMs: 1)
    let dma1Err = try session.dmaControllerSnapshot(1)
    let dma2Err = try session.dmaControllerSnapshot(2)
    guard let d1s0 = dma1Err.stream(0),
          let d2s3 = dma2Err.stream(3),
          let d2s7 = dma2Err.stream(7) else {
        throw LabFailure("缺少错误测试数据流快照")
    }
    let dma1M2mRejected = !d1s0.enabled && d1s0.teif && d1s0.teCount >= 1 && d1s0.lastError == .dma1M2MUnsupported
    let ccmOobRejected = !d2s3.enabled && d2s3.teif && d2s3.teCount >= 1 && d2s3.lastError == .outOfBounds
    try checkCase(
        "dma.general.error_dma1_m2m_and_oob",
        source: .firmware,
        dma1M2mRejected && ccmOobRejected,
        "DMA1 M2M（\(d1s0.lastError.rawValue)）与 CCM 越界（\(d2s3.lastError.rawValue)）均置 TEIF 并立即停流"
    )

    // 5. 非法通道（USART1 TX 配 CH3 而非 CH4）拒绝且禁止静默修正通道
    let uart1Out = try session.snapshot().uart[0]
    let illegalChRejected = !d2s7.enabled && d2s7.channel == 3
        && d2s7.teif && d2s7.teCount >= 1
        && d2s7.lastError == .invalidChannel
        && d2s7.requestSource == "USART1_TX(CH3!)"
        && uart1Out.isEmpty
    try checkCase(
        "dma.general.illegal_channel_no_silent_fix",
        source: .firmware,
        illegalChRejected,
        "USART1 TX 非法通道 CH3 置 TEIF 拒绝且不静默改通道，USART1 线路零误发"
    )

    // 6. LIFCR/HIFCR 错误标志清除 + 16 路流盘点与静态校验一致性
    try sendCmd(6, waitMs: 1)
    let all = try session.allDMAStreams()
    let d1s0Cleared = all.first { $0.controller == 1 && $0.index == 0 }
    let d2s3Cleared = all.first { $0.controller == 2 && $0.index == 3 }
    let d2s7Cleared = all.first { $0.controller == 2 && $0.index == 7 }
    let allCleared = all.count == 16
        && d1s0Cleared?.teif == false && d1s0Cleared?.statusFlags == 0
        && d2s3Cleared?.teif == false && d2s3Cleared?.statusFlags == 0
        && d2s7Cleared?.teif == false && d2s7Cleared?.statusFlags == 0
    let validatorMatches = DMATransferValidator.validate(
            controller: 1, stream: 0, cr: 0x0000_5681, ndtr: 4, par: 0x2000_0104, m0ar: 0x2000_0204
        ) == .dma1M2MUnsupported
        && DMATransferValidator.validate(
            controller: 2, stream: 0, cr: (1 << 25) | 0x0000_0401, ndtr: 4, par: 0x4001_204C, m0ar: 0x2000_0204
        ) == .invalidChannel
        && DMATransferValidator.validate(
            controller: 2, stream: 0, cr: 0x0000_0401, ndtr: 4, par: 0x4001_204C, m0ar: 0x2000_0204
        ) == .none
    try checkCase(
        "dma.general.flag_clear_and_ownership_audit",
        source: .mixed,
        allCleared && validatorMatches,
        "LIFCR/HIFCR 清除 DMA1/DMA2 全部 TEIF，16 路流盘点与外设通道合法性校验一致"
    )
}
