import Foundation
import LabCore

/// v0.25.1 (Build 109) ADC 多通道循环采集真机（Renode）验收套件。
func checkADCCircular(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.advance(milliseconds: 2)

    func sendCmd(_ cmd: UInt32, arg: UInt32 = 0, waitMs: Int = 2) throws {
        let prevAck = try session.readRAMWord(0x2000_0008)
        try session.writeRAMWord(0x2000_0004, value: arg)
        try session.writeRAMWord(0x2000_0000, value: cmd)
        try session.advance(milliseconds: waitMs)
        let newAck = try session.readRAMWord(0x2000_0008)
        guard newAck > prevAck else {
            throw LabFailure("ADC 循环采集固件未响应命令 \(cmd)（ack=\(newAck)）")
        }
    }

    func readHalfwords(base: UInt32, count: Int) throws -> [UInt16] {
        let wordCount = (count + 1) / 2
        let words = try (0..<wordCount).map { try session.readRAMWord(base + UInt32($0 * 4)) }
        var out: [UInt16] = []
        out.reserveCapacity(count)
        for word in words {
            out.append(UInt16(word & 0xFFFF))
            if out.count < count {
                out.append(UInt16((word >> 16) & 0xFFFF))
            }
        }
        return out
    }

    // 1. 配置 PC0/IN10（正向斜率 +40）与 PC1/IN11（负向斜率 -60）并启动 12 位 2 通道 16 半字循环采集
    let ramp10 = ADCRampSpec(channel: 10, startCode: 400, stepCode: 40, minCode: 200, maxCode: 3800)
    let ramp11 = ADCRampSpec(channel: 11, startCode: 3600, stepCode: -60, minCode: 200, maxCode: 3800)
    try session.configureADCRamp(ramp10)
    try session.configureADCRamp(ramp11)
    try sendCmd(1, waitMs: 60)

    let snap = try session.adcCircularSnapshot()
    let htISR = try session.readRAMWord(0x2000_0010)
    let tcISR = try session.readRAMWord(0x2000_0014)
    let ndtrAtHT = try session.readRAMWord(0x2000_0018)
    let guardLeft = try session.readRAMWord(0x2000_0100)
    let guardRight = try session.readRAMWord(0x2000_0124)

    let configOk = snap.resolution == .bits12 && snap.scan && snap.continuous && snap.dmaEnabled && snap.dds
        && snap.sequence == [10, 11] && snap.sampleCycles == [56, 84]
        && snap.bufferLength == 16 && snap.halfLength == 8 && snap.wholeGroupsPerHalf
    let boundariesOk = snap.totalTransfers >= 32 && snap.halfTransferCount >= 2 && snap.fullTransferCount >= 2
        && snap.wrapCount >= 2 && htISR >= 2 && tcISR >= 2 && ndtrAtHT == 8
        && guardLeft == 0xA5A5_5A5A && guardRight == 0x5A5A_A5A5
    try checkCase(
        "adc.circular.boundaries_8_16_and_groups",
        source: .firmware,
        configOk && boundariesOk,
        "12 位两通道 16 半字循环缓冲整组对齐，第 8 次半传输（NDTR=\(ndtrAtHT)）与第 16 次全传输边界及哨兵完好"
    )

    // 2. 通道顺序（IN10/IN11 交替）与不同斜率校验
    let round1 = try readHalfwords(base: 0x2000_0200, count: 16)
    let orderOk = ADCCircularAnalyzer.verifyChannelOrder(snap.recentTransfers, sequence: [10, 11], bufferLength: 16)
    let slopesOk = ADCCircularAnalyzer.verifyDualSlopes(round1, ch0Increasing: true, ch1Increasing: false)
    try checkCase(
        "adc.circular.channel_order_and_dual_slopes",
        source: .firmware,
        orderOk && slopesOk,
        "PC0/IN10 正斜率与 PC1/IN11 负斜率按槽位严格交替（round1[0..3]=\(round1.prefix(4))）"
    )

    // 3. 第二轮完整覆盖第一轮缓冲
    let round2 = try readHalfwords(base: 0x2000_0220, count: 16)
    let overwriteOk = ADCCircularAnalyzer.verifyRound2Overwrite(round1: round1, round2: round2)
        && ADCCircularAnalyzer.verifyDualSlopes(round2, ch0Increasing: true, ch1Increasing: false)
    try checkCase(
        "adc.circular.round2_overwrite",
        source: .firmware,
        overwriteOk,
        "循环缓冲第二轮完整覆盖全部 16 半字且保持双路斜率连续性"
    )

    // 4. 慢消费时检查覆盖/溢出报告
    try sendCmd(2, waitMs: 60)
    let slowSnap = try session.adcCircularSnapshot()
    try checkCase(
        "adc.circular.slow_consumer_overrun_report",
        source: .firmware,
        slowSnap.hasOverrun && slowSnap.overrunCount >= 1 && slowSnap.unconsumedHalves >= 3,
        "慢消费屏蔽中断后准确上报覆盖/溢出（overrun=\(slowSnap.overrunCount), unconsumed=\(slowSnap.unconsumedHalves)）"
    )

    // 5. 关闭 ADC1_CR2.DMA 请求后 SRAM 停止变动
    try sendCmd(3, waitMs: 5)
    let frozenBefore = try readHalfwords(base: 0x2000_0104, count: 16)
    let beforeSnap = try session.adcCircularSnapshot()
    try session.advance(milliseconds: 40)
    let frozenAfter = try readHalfwords(base: 0x2000_0104, count: 16)
    let afterSnap = try session.adcCircularSnapshot()
    let sramFrozen = !afterSnap.dmaEnabled
        && frozenBefore == frozenAfter
        && afterSnap.totalTransfers == beforeSnap.totalTransfers
        && afterSnap.dmaBlockedCount > beforeSnap.dmaBlockedCount
    try checkCase(
        "adc.circular.dma_off_freezes_sram",
        source: .firmware,
        sramFrozen,
        "关闭 ADC1_CR2.DMA 后 SRAM 16 半字保持静止（拦截 \(afterSnap.dmaBlockedCount - beforeSnap.dmaBlockedCount) 次转换）"
    )

    // 6. 禁止刷新面板读取 ADC1_DR（静态寄存器白名单 + 运行期 drReadsByInspector == 0）且恢复采集正常
    try sendCmd(4, waitMs: 30)
    let panelSnap = try session.adcDiagnostics()
    let recovered = try session.adcCircularSnapshot()
    let noDRRead = !ADCSnapshot.inspectedADCRegisters.contains(ADCSnapshot.adcDataRegisterAddress)
        && recovered.drReadsByInspector == 0
        && panelSnap.isADC && panelSnap.sequence == [10, 11]
        && recovered.dmaEnabled && recovered.totalTransfers > afterSnap.totalTransfers
    try checkCase(
        "adc.circular.no_panel_dr_read_and_recover",
        source: .mixed,
        noDRRead,
        "刷新面板绝不读取 ADC1_DR（drReads=0），且重新使能 DMA 后循环采集恢复"
    )
}
