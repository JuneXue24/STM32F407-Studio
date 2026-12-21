import Foundation

/// STM32F407 编码器 A/B 引脚到硬件定时器 TI1/TI2 (CH1/CH2) 的自动路由表。
public struct MotorEncoderTimerRoute: Equatable, Sendable {
    public let timerDevice: String
    public let timerInstance: Int
    public let channelA: Int
    public let channelB: Int

    public init(timerDevice: String, timerInstance: Int, channelA: Int, channelB: Int) {
        self.timerDevice = timerDevice
        self.timerInstance = timerInstance
        self.channelA = channelA
        self.channelB = channelB
    }

    /// 匹配 STM32F407VET6 定时器的 CH1/CH2 编码器引脚对（支持正序与反序 A/B 接线）。
    public static func resolve(pinA: String, pinB: String) -> MotorEncoderTimerRoute? {
        let a = pinA.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let b = pinB.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pairs: [(ch1: String, ch2: String, dev: String, inst: Int)] = [
            ("PB4", "PB5", "timer3", 3),
            ("PA6", "PA7", "timer3", 3),
            ("PC6", "PC7", "timer3", 3),
            ("PE9", "PE11", "timer1", 1),
            ("PA8", "PA9", "timer1", 1),
            ("PA15", "PB3", "timer2", 2),
            ("PA5", "PB3", "timer2", 2),
            ("PA0", "PA1", "timer5", 5),
            ("PB6", "PB7", "timer4", 4),
            ("PD12", "PD13", "timer4", 4)
        ]
        for pair in pairs {
            if a == pair.ch1 && b == pair.ch2 {
                return MotorEncoderTimerRoute(timerDevice: pair.dev, timerInstance: pair.inst, channelA: 0, channelB: 1)
            }
            if a == pair.ch2 && b == pair.ch1 {
                return MotorEncoderTimerRoute(timerDevice: pair.dev, timerInstance: pair.inst, channelA: 1, channelB: 0)
            }
        }
        return nil
    }
}

/// 固件 PID 单步采样记录（由 MCU 在 10 ms 定时中断写入 SRAM 追踪缓冲区）。
public struct MotorPIDSample: Equatable, Sendable {
    /// 固件定时中断序号（每拍 10 ms）。
    public let tick: Int
    /// 目标转速（deci-RPM，例如 1500 = 150.0 RPM）。
    public let targetDeciRPM: Int
    /// 固件由硬件定时器编码器计数换算的实测转速（deci-RPM）。
    public let measuredDeciRPM: Int
    /// 固件输出的有符号 PWM 占空比（-1000..+1000 ‰）。
    public let dutyPermille: Int

    public init(tick: Int, targetDeciRPM: Int, measuredDeciRPM: Int, dutyPermille: Int) {
        self.tick = tick
        self.targetDeciRPM = targetDeciRPM
        self.measuredDeciRPM = measuredDeciRPM
        self.dutyPermille = dutyPermille
    }

    public var targetRPM: Double { Double(targetDeciRPM) / 10.0 }
    public var measuredRPM: Double { Double(measuredDeciRPM) / 10.0 }
    public var errorRPM: Double { targetRPM - measuredRPM }

    public var direction: TB6612ChannelMode {
        if dutyPermille > 0 { return .cw }
        if dutyPermille < 0 { return .ccw }
        return .brake
    }
}

/// 阶跃或负载扰动响应的定量指标。
public struct MotorPIDStepMetrics: Equatable, Sendable {
    public let sampleCount: Int
    public let targetRPM: Double
    public let steadyStateRPM: Double
    public let steadyStateErrorRPM: Double
    public let peakRPM: Double
    public let minRPM: Double
    public let overshootPercent: Double
    public let settlingTimeMS: Int?
    public let finalDutyPermille: Int
    public let finalDirection: TB6612ChannelMode
    public let maxDipFromTargetRPM: Double

    public var summaryText: String {
        let settle = settlingTimeMS.map { "\($0) ms" } ?? "未稳定"
        return String(
            format: "目标=%.1f 稳态=%.1f 误差=%+.1f RPM 超调=%.1f%% 稳定时间=%@ 占空比=%d‰ 方向=%@",
            targetRPM, steadyStateRPM, steadyStateRPM - targetRPM, overshootPercent, settle, finalDutyPermille, finalDirection.shortLabel
        )
    }
}

/// 固件 PID 闭环响应分析器（纯函数，可用于离线测试与 Renode 固件回归）。
public enum MotorPIDAnalyzer {
    /// 分析一段等间隔（默认 10 ms）PID 追踪样本的稳态误差、超调量、稳定时间、方向与占空比。
    /// - Parameters:
    ///   - samples: 按时间递增的采样序列。
    ///   - targetRPM: 该段的目标转速（RPM）。
    ///   - periodMS: 采样周期（默认 10 ms）。
    ///   - settlingBandRPM: 稳定误差带（默认 ±15.0 RPM，与 v0.33.1 验收基线一致）。
    ///   - steadyWindowSamples: 计算稳态均值的尾部样本数（默认取最后 10 拍 = 100 ms）。
    public static func analyzeStep(
        samples: [MotorPIDSample],
        targetRPM: Double,
        periodMS: Int = 10,
        settlingBandRPM: Double = 15.0,
        steadyWindowSamples: Int = 10
    ) -> MotorPIDStepMetrics {
        guard !samples.isEmpty else {
            return MotorPIDStepMetrics(
                sampleCount: 0,
                targetRPM: targetRPM,
                steadyStateRPM: 0,
                steadyStateErrorRPM: abs(targetRPM),
                peakRPM: 0,
                minRPM: 0,
                overshootPercent: 0,
                settlingTimeMS: nil,
                finalDutyPermille: 0,
                finalDirection: .stop,
                maxDipFromTargetRPM: abs(targetRPM)
            )
        }

        let rpms = samples.map(\.measuredRPM)
        let peakRPM = rpms.max() ?? 0
        let minRPM = rpms.min() ?? 0
        let tailCount = max(1, min(steadyWindowSamples, samples.count))
        let tail = rpms.suffix(tailCount)
        let steadyRPM = tail.reduce(0, +) / Double(tailCount)
        let steadyErr = abs(steadyRPM - targetRPM)

        let overshootPercent: Double
        if targetRPM > 0.1 {
            overshootPercent = max(0, (peakRPM - targetRPM) / targetRPM * 100.0)
        } else if targetRPM < -0.1 {
            overshootPercent = max(0, (targetRPM - minRPM) / abs(targetRPM) * 100.0)
        } else {
            overshootPercent = 0
        }

        let maxDip: Double
        if targetRPM >= 0 {
            maxDip = max(0, targetRPM - minRPM)
        } else {
            maxDip = max(0, peakRPM - targetRPM)
        }

        var settlingTimeMS: Int? = nil
        let startTick = samples[0].tick
        for idx in 0..<samples.count {
            let remaining = rpms[idx...]
            if remaining.allSatisfy({ abs($0 - targetRPM) <= settlingBandRPM }) {
                settlingTimeMS = max(0, (samples[idx].tick - startTick) * max(1, periodMS))
                break
            }
        }

        let last = samples[samples.count - 1]
        return MotorPIDStepMetrics(
            sampleCount: samples.count,
            targetRPM: targetRPM,
            steadyStateRPM: steadyRPM,
            steadyStateErrorRPM: steadyErr,
            peakRPM: peakRPM,
            minRPM: minRPM,
            overshootPercent: overshootPercent,
            settlingTimeMS: settlingTimeMS,
            finalDutyPermille: last.dutyPermille,
            finalDirection: last.direction,
            maxDipFromTargetRPM: maxDip
        )
    }
}
