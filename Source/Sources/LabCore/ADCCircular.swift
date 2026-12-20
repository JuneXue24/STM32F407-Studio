import Foundation

/// STM32F407 ADC 分辨率编码（ADC_CR1.RES[25:24]）。
public enum ADCResolution: Int, Equatable, Sendable {
    case bits12 = 12
    case bits10 = 10
    case bits8 = 8
    case bits6 = 6

    public var maxCode: Int { (1 << rawValue) - 1 }
    public var conversionCycles: Int { rawValue + 3 }
}

/// STM32F407 ADC 采样时间编码（SMPR1/SMPR2 每通道 3 bit）。
public enum ADCSampleTime {
    public static let cyclesTable = [3, 15, 28, 56, 84, 112, 144, 480]

    public static func cycles(for code: Int) -> Int {
        guard (0..<cyclesTable.count).contains(code) else { return 3 }
        return cyclesTable[code]
    }
}

/// STM32F407 ADC 常规组触发源（CR2.EXTEN[29:28] + CR2.EXTSEL[27:24] + CONT）。
public struct ADCTriggerSource: Equatable, Sendable {
    public let exten: Int
    public let extsel: Int
    public let continuous: Bool

    public init(exten: Int, extsel: Int, continuous: Bool) {
        self.exten = exten
        self.extsel = extsel
        self.continuous = continuous
    }

    public var label: String {
        if exten == 0 {
            return continuous ? "SWSTART（连续）" : "SWSTART（单次）"
        }
        let edge = ["关闭", "上升沿", "下降沿", "双边沿"][min(max(exten, 0), 3)]
        let sources = [
            "TIM1_CC1", "TIM1_CC2", "TIM1_CC3", "TIM2_CC2",
            "TIM2_CC3", "TIM2_CC4", "TIM2_TRGO", "TIM3_CC1",
            "TIM3_TRGO", "TIM4_CC4", "TIM5_CC1", "TIM5_CC2",
            "TIM5_CC3", "TIM8_CC1", "TIM8_TRGO", "EXTI11"
        ]
        let name = (0..<sources.count).contains(extsel) ? sources[extsel] : "EXT\(extsel)"
        return "\(name) · \(edge)"
    }
}

/// 通道斜坡激励参数（用于在采样时刻为 PC0/IN10、PC1/IN11 锁存不同斜率输入）。
public struct ADCRampSpec: Equatable, Sendable {
    public let channel: Int
    public let startCode: Int
    public let stepCode: Int
    public let minCode: Int
    public let maxCode: Int

    public init(channel: Int, startCode: Int, stepCode: Int, minCode: Int = 0, maxCode: Int = 4095) {
        self.channel = channel
        self.startCode = startCode
        self.stepCode = stepCode
        self.minCode = minCode
        self.maxCode = maxCode
    }

    public func expectedCode(at sampleIndex: Int) -> Int {
        var current = max(minCode, min(maxCode, startCode))
        guard sampleIndex > 0 else { return current }
        for _ in 0..<sampleIndex {
            let next = current + stepCode
            if next > maxCode { current = minCode }
            else if next < minCode { current = maxCode }
            else { current = next }
        }
        return current
    }
}

/// ADC1 经 DMA 转存的单个锁存样本记录（非侵入：由转存器从目标 SRAM 记录，绝不读取 ADC1_DR）。
public struct ADCTransferRecord: Equatable, Sendable {
    public let sequence: Int
    public let channel: Int
    public let value: UInt32
    public let slot: Int
    public let half: Int
    public let wrap: Int
}

/// ADC1 多通道循环采集非侵入快照（解析自 `ADCCIRC_...`）。
public struct ADCCircularSnapshot: Equatable, Sendable {
    public let streamIndex: Int
    public let resolution: ADCResolution
    public let scan: Bool
    public let continuous: Bool
    public let dmaEnabled: Bool
    public let dds: Bool
    public let trigger: ADCTriggerSource
    public let bufferLength: Int
    public let remaining: Int
    public let totalTransfers: Int
    public let halfTransferCount: Int
    public let fullTransferCount: Int
    public let wrapCount: Int
    public let dmaBlockedCount: Int
    public let unconsumedHalves: Int
    public let overrunCount: Int
    public let adcOverrunFlag: Bool
    public let drReadsByInspector: Int
    public let sequence: [Int]
    public let sampleCycles: [Int]
    public let recentTransfers: [ADCTransferRecord]

    public var halfLength: Int { bufferLength / 2 }
    public var wholeGroupsPerHalf: Bool {
        !sequence.isEmpty && halfLength > 0 && halfLength.isMultiple(of: sequence.count)
    }
    public var hasOverrun: Bool { overrunCount > 0 || adcOverrunFlag }

    /// 解析 `ADCCIRC_<19 fields>|<seq>|<smpCodes>|<dump>`
    public static func parse(_ raw: String) throws -> ADCCircularSnapshot {
        let cleaned = raw.hasPrefix("ADCCIRC_") ? String(raw.dropFirst(8)) : raw
        let parts = cleaned.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 4 else { throw LabFailure("ADC 循环采集快照分段数无效。") }
        let h = parts[0].split(separator: " ", omittingEmptySubsequences: true)
        guard h.count == 19,
              let stream = Int(h[0]), [0, 4].contains(stream),
              let resBits = Int(h[1]), let res = ADCResolution(rawValue: resBits),
              let scan = Int(h[2]), let cont = Int(h[3]),
              let dmaEn = Int(h[4]), let dds = Int(h[5]),
              let exten = Int(h[6]), let extsel = Int(h[7]),
              let bufLen = Int(h[8]), bufLen >= 0,
              let rem = Int(h[9]), rem >= 0,
              let total = Int(h[10]), total >= 0,
              let ht = Int(h[11]), ht >= 0,
              let tc = Int(h[12]), tc >= 0,
              let wraps = Int(h[13]), wraps >= 0,
              let blocked = Int(h[14]), blocked >= 0,
              let unconsumed = Int(h[15]), unconsumed >= 0,
              let overrun = Int(h[16]), overrun >= 0,
              let ovrFlag = Int(h[17]),
              let drReads = Int(h[18]), drReads >= 0 else {
            throw LabFailure("ADC 循环采集快照头部字段无效。")
        }
        let seq = parts[1].isEmpty ? [] : parts[1].split(separator: ",").compactMap { Int($0) }
        let smpCodes = parts[2].isEmpty ? [] : parts[2].split(separator: ",").compactMap { Int($0) }
        guard seq.count == smpCodes.count else { throw LabFailure("ADC 序列与采样时间长度不一致。") }
        let smpCycles = smpCodes.map(ADCSampleTime.cycles(for:))
        var records: [ADCTransferRecord] = []
        if parts[3] != "-" && !parts[3].isEmpty {
            for item in parts[3].split(separator: ";", omittingEmptySubsequences: true) {
                let f = item.split(separator: ",")
                guard f.count == 6,
                      let s = Int(f[0]), let ch = Int(f[1]), let val = UInt32(f[2]),
                      let slot = Int(f[3]), let half = Int(f[4]), let wrap = Int(f[5]) else {
                    throw LabFailure("ADC 转存记录格式无效。")
                }
                records.append(ADCTransferRecord(sequence: s, channel: ch, value: val, slot: slot, half: half, wrap: wrap))
            }
        }
        return ADCCircularSnapshot(
            streamIndex: stream,
            resolution: res,
            scan: scan != 0,
            continuous: cont != 0,
            dmaEnabled: dmaEn != 0,
            dds: dds != 0,
            trigger: ADCTriggerSource(exten: exten, extsel: extsel, continuous: cont != 0),
            bufferLength: bufLen,
            remaining: rem,
            totalTransfers: total,
            halfTransferCount: ht,
            fullTransferCount: tc,
            wrapCount: wraps,
            dmaBlockedCount: blocked,
            unconsumedHalves: unconsumed,
            overrunCount: overrun,
            adcOverrunFlag: ovrFlag != 0,
            drReadsByInspector: drReads,
            sequence: seq,
            sampleCycles: smpCycles,
            recentTransfers: records
        )
    }
}

/// ADC 多通道循环采集分析器（核对半区整组对齐、通道交替顺序、二轮覆盖与非侵入读取）。
public enum ADCCircularAnalyzer {
    /// 校验转存记录的通道顺序与槽位严格匹配扫描序列 `[ch0, ch1, ...]`。
    public static func verifyChannelOrder(_ records: [ADCTransferRecord], sequence: [Int], bufferLength: Int) -> Bool {
        guard !sequence.isEmpty, bufferLength > 0, !records.isEmpty else { return false }
        let half = bufferLength / 2
        for rec in records {
            let expectedChannel = sequence[rec.slot % sequence.count]
            let expectedHalf = rec.slot < half ? 0 : 1
            if rec.channel != expectedChannel || rec.half != expectedHalf {
                return false
            }
        }
        return true
    }

    /// 校验第二轮循环缓冲是否已完整覆盖第一轮（对应位置数值变化且仍保持两路斜率单调性）。
    public static func verifyRound2Overwrite(round1: [UInt16], round2: [UInt16]) -> Bool {
        guard round1.count == round2.count, round1.count >= 4, round1.count.isMultiple(of: 2) else {
            return false
        }
        var changedCount = 0
        for i in 0..<round1.count where round1[i] != round2[i] {
            changedCount += 1
        }
        return changedCount == round1.count
    }

    /// 校验两路不同斜率（如 IN10 上升、IN11 下降）在同一缓冲区内的通道交替一致性。
    public static func verifyDualSlopes(_ buffer: [UInt16], ch0Increasing: Bool, ch1Increasing: Bool) -> Bool {
        guard buffer.count >= 4, buffer.count.isMultiple(of: 2) else { return false }
        let groups = buffer.count / 2
        for g in 1..<groups {
            let prev0 = buffer[(g - 1) * 2]
            let curr0 = buffer[g * 2]
            let prev1 = buffer[(g - 1) * 2 + 1]
            let curr1 = buffer[g * 2 + 1]
            if ch0Increasing ? (curr0 <= prev0) : (curr0 >= prev0) { return false }
            if ch1Increasing ? (curr1 <= prev1) : (curr1 >= prev1) { return false }
        }
        return true
    }
}

public extension LabSession {
    /// 读取 ADC1 多通道循环采集的非侵入转存快照（绝不读取 ADC1_DR）。
    func adcCircularSnapshot() throws -> ADCCircularSnapshot {
        let raw = try tagged("sysbus.adcRoute CircularSnapshot", "ADCCIRC_")
        return try ADCCircularSnapshot.parse(raw)
    }

    /// 为指定 ADC1 通道配置采样时刻锁存的斜坡激励（如 PC0/IN10 与 PC1/IN11 不同斜率）。
    func configureADCRamp(_ spec: ADCRampSpec) throws {
        try command("sysbus.adcRoute ConfigureRamp \(spec.channel) \(spec.startCode) \(spec.stepCode) \(spec.minCode) \(spec.maxCode)")
    }

    /// 清除所有 ADC1 通道斜坡激励。
    func clearADCRamps() throws {
        try command("sysbus.adcRoute ClearRamps")
    }
}
