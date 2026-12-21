import Foundation

/// I²S3 (0x40003C00) 与 DMA1 Stream0 固件级 MMIO/中断/双缓冲诊断快照（解析自 `XYDI2SController.FirmwareDiagnostics()`）。
public struct I2SFirmwareDiagnostics: Equatable, Sendable {
    public let mmioReads: Int
    public let mmioWrites: Int
    public let i2scfgr: UInt16
    public let i2spr: UInt16
    public let cr2: UInt16
    public let sr: UInt16
    public let dmaStreamEnabled: Bool
    public let dmaDoubleBuffer: Bool
    public let dmaCircular: Bool
    public let dmaM0Address: UInt32
    public let dmaM1Address: UInt32
    public let dmaNdtrHalfWords: Int
    public let dmaHalfCount: Int
    public let dmaCompleteCount: Int
    public let irqCount: Int
    public let underrunCount: Int
    public let overrunCount: Int
    public let timerTicks: Int
    public let streaming: Bool

    public init(
        mmioReads: Int,
        mmioWrites: Int,
        i2scfgr: UInt16,
        i2spr: UInt16,
        cr2: UInt16,
        sr: UInt16,
        dmaStreamEnabled: Bool,
        dmaDoubleBuffer: Bool,
        dmaCircular: Bool,
        dmaM0Address: UInt32,
        dmaM1Address: UInt32,
        dmaNdtrHalfWords: Int,
        dmaHalfCount: Int,
        dmaCompleteCount: Int,
        irqCount: Int,
        underrunCount: Int,
        overrunCount: Int,
        timerTicks: Int,
        streaming: Bool
    ) {
        self.mmioReads = mmioReads
        self.mmioWrites = mmioWrites
        self.i2scfgr = i2scfgr
        self.i2spr = i2spr
        self.cr2 = cr2
        self.sr = sr
        self.dmaStreamEnabled = dmaStreamEnabled
        self.dmaDoubleBuffer = dmaDoubleBuffer
        self.dmaCircular = dmaCircular
        self.dmaM0Address = dmaM0Address
        self.dmaM1Address = dmaM1Address
        self.dmaNdtrHalfWords = dmaNdtrHalfWords
        self.dmaHalfCount = dmaHalfCount
        self.dmaCompleteCount = dmaCompleteCount
        self.irqCount = irqCount
        self.underrunCount = underrunCount
        self.overrunCount = overrunCount
        self.timerTicks = timerTicks
        self.streaming = streaming
    }

    public static func parse(_ raw: String) throws -> I2SFirmwareDiagnostics {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("I2SFW_") ? String(trimmed.dropFirst("I2SFW_".count)) : trimmed
        let p = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard p.count >= 19,
              let mmioReads = Int(p[0]),
              let mmioWrites = Int(p[1]),
              let i2scfgr = UInt16(p[2], radix: 16),
              let i2spr = UInt16(p[3], radix: 16),
              let cr2 = UInt16(p[4], radix: 16),
              let sr = UInt16(p[5], radix: 16),
              let dmaM0 = UInt32(p[9], radix: 16),
              let dmaM1 = UInt32(p[10], radix: 16),
              let ndtr = Int(p[11]),
              let ht = Int(p[12]),
              let tc = Int(p[13]),
              let irqs = Int(p[14]),
              let udr = Int(p[15]),
              let ovr = Int(p[16]),
              let ticks = Int(p[17])
        else {
            throw LabFailure("无法解析 I²S 固件诊断快照：\(raw)")
        }
        return I2SFirmwareDiagnostics(
            mmioReads: mmioReads,
            mmioWrites: mmioWrites,
            i2scfgr: i2scfgr,
            i2spr: i2spr,
            cr2: cr2,
            sr: sr,
            dmaStreamEnabled: p[6] == "1",
            dmaDoubleBuffer: p[7] == "1",
            dmaCircular: p[8] == "1",
            dmaM0Address: dmaM0,
            dmaM1Address: dmaM1,
            dmaNdtrHalfWords: ndtr,
            dmaHalfCount: ht,
            dmaCompleteCount: tc,
            irqCount: irqs,
            underrunCount: udr,
            overrunCount: ovr,
            timerTicks: ticks,
            streaming: p[18] == "1"
        )
    }
}

/// `i2s-dma-fft.elf` 写入 SRAM `0x20000000` 的 32 字实时遥测结构。
public struct I2SFFTClientTelemetry: Equatable, Sendable {
    public static let expectedMagic: UInt32 = 0x4932_5346 // "I2SF"
    public static let baseAddress: UInt32 = 0x2000_0000
    public static let mailboxAddress: UInt32 = 0x2000_0100
    public static let wordCount = 32

    public let magic: UInt32
    public let phase: UInt32
    public let cmdSeq: UInt32
    public let cmdDone: UInt32
    public let lastError: UInt32
    public let sampleRateHz: UInt32
    public let fftSize: UInt32
    public let wm8978Writes: UInt32
    public let wm8978R52: UInt32
    public let i2scfgr: UInt32
    public let i2spr: UInt32
    public let cr2: UInt32
    public let dmaHtCount: UInt32
    public let dmaTcCount: UInt32
    public let irqCount: UInt32
    public let activeBuffer: UInt32
    public let dominantFreqHz: UInt32
    public let peakBin: UInt32
    public let peakMagnitude: UInt32
    public let secondaryFreqHz: UInt32
    public let secondaryMagnitude: UInt32
    public let leftRms: UInt32
    public let rightRms: UInt32
    public let leftPeak: UInt32
    public let rightPeak: UInt32
    public let udrCount: UInt32
    public let ovrCount: UInt32
    public let fftRuns: UInt32
    public let stoppedTicks: UInt32
    public let lastSampleL: Int16
    public let lastSampleR: Int16
    public let statusFlags: UInt32

    public var isReady: Bool { magic == Self.expectedMagic && phase >= 1 }
    public var binResolutionHz: Double {
        guard fftSize > 0 else { return 0 }
        return Double(sampleRateHz) / Double(fftSize)
    }

    public static func decode(words w: [UInt32]) throws -> I2SFFTClientTelemetry {
        guard w.count >= wordCount else {
            throw LabFailure("I²S FFT 固件遥测不足 32 字（实际 \(w.count)）。")
        }
        return I2SFFTClientTelemetry(
            magic: w[0],
            phase: w[1],
            cmdSeq: w[2],
            cmdDone: w[3],
            lastError: w[4],
            sampleRateHz: w[5],
            fftSize: w[6],
            wm8978Writes: w[7],
            wm8978R52: w[8],
            i2scfgr: w[9],
            i2spr: w[10],
            cr2: w[11],
            dmaHtCount: w[12],
            dmaTcCount: w[13],
            irqCount: w[14],
            activeBuffer: w[15],
            dominantFreqHz: w[16],
            peakBin: w[17],
            peakMagnitude: w[18],
            secondaryFreqHz: w[19],
            secondaryMagnitude: w[20],
            leftRms: w[21],
            rightRms: w[22],
            leftPeak: w[23],
            rightPeak: w[24],
            udrCount: w[25],
            ovrCount: w[26],
            fftRuns: w[27],
            stoppedTicks: w[28],
            lastSampleL: Int16(truncatingIfNeeded: w[29]),
            lastSampleR: Int16(truncatingIfNeeded: w[30]),
            statusFlags: w[31]
        )
    }
}

/// I²S + DMA 双缓冲 + 片上 FFT 与外设频谱仪/WM8978/INMP441 端到端交叉审计报告。
public struct I2SDMAFFTAuditReport: Equatable, Sendable {
    public let passed: Bool
    public let issues: [String]
    public let firmwareDominantHz: Double
    public let analyzerDominantHz: Double
    public let freqDeltaHz: Double
    public let allowedToleranceHz: Double
    public let channelSeparationRatio: Double
}

public enum I2SDMAFFTAudit {
    /// 校验固件配置、DMA 双缓冲中断、片上 FFT 与频谱仪主频一致性及声道分离。
    public static func evaluate(
        telemetry: I2SFFTClientTelemetry,
        diagnostics: I2SFirmwareDiagnostics,
        wm8978: WM8978Snapshot,
        spectrum: SpectrumAnalyzerSnapshot,
        expectedPrimaryHz: Double,
        expectedSecondaryHz: Double? = nil,
        requireLeftDominant: Bool = false
    ) -> I2SDMAFFTAuditReport {
        var issues: [String] = []

        if telemetry.magic != I2SFFTClientTelemetry.expectedMagic {
            issues.append("固件遥测魔数异常（期望 0x49325346）")
        }
        if telemetry.lastError != 0 {
            issues.append("固件报告错误码 0x\(String(telemetry.lastError, radix: 16))")
        }
        if wm8978.i2cWrites < 4 {
            issues.append("WM8978 未收到固件 I²C2 配置写入（i2cWrites=\(wm8978.i2cWrites)）")
        }
        if diagnostics.mmioWrites < 3 {
            issues.append("I²S3 未检测到固件 MMIO 配置写入")
        }
        if !diagnostics.dmaDoubleBuffer && !diagnostics.dmaCircular {
            issues.append("DMA1 Stream0 未启用循环或双缓冲模式")
        }
        if telemetry.dmaHtCount == 0 || telemetry.dmaTcCount == 0 || diagnostics.dmaHalfCount == 0 || diagnostics.dmaCompleteCount == 0 {
            issues.append("DMA 半传输 (HT) / 全传输 (TC) 未交替完成")
        }
        if telemetry.irqCount < 2 || diagnostics.irqCount < 2 {
            issues.append("I²S3/DMA 中断计数不足（fw=\(telemetry.irqCount), dev=\(diagnostics.irqCount)）")
        }
        if telemetry.fftRuns == 0 || telemetry.peakMagnitude == 0 {
            issues.append("片上 FFT 未产生有效频谱峰值")
        }

        let binHz = max(1.0, telemetry.binResolutionHz)
        let toleranceHz = max(binHz * 1.5, 100.0)
        let fwHz = Double(telemetry.dominantFreqHz)
        let specHz = spectrum.dominantFreqHz
        var freqDelta = abs(fwHz - specHz)

        if let secHz = expectedSecondaryHz {
            // 等幅双音在定点 FFT 和加窗频谱仪上的峰值次序可能相反。
            // 配对两个实际测量的峰，逐一核对声源与两端偏差，缺任一峰都失败。
            let expected = [expectedPrimaryHz, secHz].sorted()
            let firmware = [fwHz, Double(telemetry.secondaryFreqHz)].sorted()
            let measured = spectrum.topPeaks.prefix(2).map(\.freqHz).sorted()
            if measured.count != 2 || telemetry.secondaryMagnitude == 0 {
                issues.append("双音信号缺少第二个有效峰值")
            } else {
                freqDelta = max(abs(firmware[0] - measured[0]), abs(firmware[1] - measured[1]))
                for i in expected.indices {
                    if abs(firmware[i] - expected[i]) > toleranceHz || abs(measured[i] - expected[i]) > toleranceHz {
                        issues.append("双音峰值偏离，固件 \(firmware[i]) Hz，频谱仪 \(measured[i]) Hz，预期 \(expected[i]) Hz")
                    }
                }
            }
        } else {
            if abs(fwHz - expectedPrimaryHz) > toleranceHz {
                issues.append("固件 FFT 主频 \(Int(fwHz)) Hz 偏离声源基准 \(Int(expectedPrimaryHz)) Hz（容差 ±\(Int(toleranceHz)) Hz）")
            }
            if abs(specHz - expectedPrimaryHz) > toleranceHz {
                issues.append("频谱仪主频 \(Int(specHz)) Hz 偏离声源基准 \(Int(expectedPrimaryHz)) Hz")
            }
        }
        if freqDelta > toleranceHz {
            issues.append("固件 FFT 与频谱仪对应峰值最大偏差 \(freqDelta) Hz 超过容差")
        }

        let ratio: Double
        if telemetry.rightRms == 0 {
            ratio = telemetry.leftRms > 0 ? 100.0 : 1.0
        } else {
            ratio = Double(telemetry.leftRms) / Double(telemetry.rightRms)
        }
        if requireLeftDominant && (telemetry.leftRms < 100 || ratio < 4.0) {
            issues.append("左右声道隔离不足（L_RMS=\(telemetry.leftRms), R_RMS=\(telemetry.rightRms)）")
        }

        return I2SDMAFFTAuditReport(
            passed: issues.isEmpty,
            issues: issues,
            firmwareDominantHz: fwHz,
            analyzerDominantHz: specHz,
            freqDeltaHz: freqDelta,
            allowedToleranceHz: toleranceHz,
            channelSeparationRatio: ratio
        )
    }

    /// 校验停止 I²S/DMA 后外设与固件计数均保持零自行更新。
    public static func verifyStoppedGuard(
        beforeTelemetry: I2SFFTClientTelemetry,
        afterTelemetry: I2SFFTClientTelemetry,
        beforeDiag: I2SFirmwareDiagnostics,
        afterDiag: I2SFirmwareDiagnostics
    ) -> [String] {
        var issues: [String] = []
        if afterDiag.streaming {
            issues.append("停止后 I²S3 仍处于 streaming 状态")
        }
        if afterDiag.dmaHalfCount != beforeDiag.dmaHalfCount || afterDiag.dmaCompleteCount != beforeDiag.dmaCompleteCount {
            issues.append("停止后外设 DMA HT/TC 计数仍在增长（\(beforeDiag.dmaHalfCount)/\(beforeDiag.dmaCompleteCount) -> \(afterDiag.dmaHalfCount)/\(afterDiag.dmaCompleteCount)）")
        }
        if afterDiag.timerTicks != beforeDiag.timerTicks {
            issues.append("停止后硬件 DMA 定时器仍在触发（\(beforeDiag.timerTicks) -> \(afterDiag.timerTicks)）")
        }
        if afterTelemetry.dmaHtCount != beforeTelemetry.dmaHtCount
            || afterTelemetry.dmaTcCount != beforeTelemetry.dmaTcCount
            || afterTelemetry.fftRuns != beforeTelemetry.fftRuns {
            issues.append("停止后固件 DMA/FFT 遥测仍在增长")
        }
        return issues
    }
}
