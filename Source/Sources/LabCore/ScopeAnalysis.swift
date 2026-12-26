import Foundation

public struct ScopeSpectrum: Sendable {
    public let amplitudes: [Double]
    public let spacingHz: Double
    public let meanVolts: Double
    public var peak: Int? {
        guard let index = amplitudes.indices.dropFirst().max(by: { amplitudes[$0] < amplitudes[$1] }),
              amplitudes[index] > 1e-8 else { return nil }
        return index
    }
}

public struct VoltagePair: Equatable, Sendable {
    public let x: Double
    public let y: Double
}

public extension TraceFrame {
    private func checkWindow(_ interval: ClosedRange<Int64>) throws {
        guard omitted == 0, interval.lowerBound >= max(start, availableFrom), interval.upperBound <= end else {
            throw LabFailure("窗口含缺失数据，请缩短采集时间或增大缓冲区。")
        }
        guard interval.upperBound > interval.lowerBound else { throw LabFailure("请选择有效时间窗口。") }
    }

    /// Integrate each held level over its exact share of a uniform sample interval.
    func spectrum(_ source: TraceSource, window: ClosedRange<Int64>) throws -> ScopeSpectrum {
        try checkWindow(window)
        let count = 2048
        let duration = window.upperBound - window.lowerBound
        guard !source.isBus, duration >= Int64(count) else { throw LabFailure("请选择电压通道，窗口至少为 2.048 µs。") }
        let signal = series(source)
        guard var level = signal.value(at: window.lowerBound) else { throw LabFailure("缺少起始电平。") }
        let step = Double(duration) / Double(count)
        let factor = source.isAnalog ? 0.001 : 3.3
        var real = [Double](repeating: 0, count: count)
        var position = 0
        var elapsed = 0.0
        while position < signal.events.count && signal.events[position].time <= window.lowerBound { position += 1 }
        for i in 0..<count {
            let boundary = Double(i+1) * step
            var area = 0.0
            while position < signal.events.count {
                let event = signal.events[position]
                let next = Double(event.time - window.lowerBound)
                if next >= boundary { break }
                area += Double(level) * (next - elapsed)
                elapsed = next
                guard event.value != Int32.min else { throw LabFailure("信号中断，无法计算频谱。") }
                level = event.value
                position += 1
            }
            real[i] = (area + Double(level) * (boundary - elapsed)) * factor / step
            elapsed = boundary
        }
        let mean = real.reduce(0, +) / Double(count)
        for i in real.indices {
            let hann = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(count))
            real[i] = (real[i] - mean) * hann
        }
        // Iterative radix-2 FFT. The periodic Hann window has coherent gain 1/2.
        var imag = [Double](repeating: 0, count: count)
        var reversed = 0
        for i in 1..<count {
            var bit = count >> 1
            while reversed & bit != 0 { reversed ^= bit; bit >>= 1 }
            reversed ^= bit
            if i < reversed { real.swapAt(i, reversed) }
        }
        var length = 2
        while length <= count {
            let half = length / 2
            for j in 0..<half {
                let phase = -2 * Double.pi * Double(j) / Double(length)
                let c = cos(phase), s = sin(phase)
                for a in stride(from: j, to: count, by: length) {
                    let b = a + half
                    let re = c * real[b] - s * imag[b]
                    let im = s * real[b] + c * imag[b]
                    real[b] = real[a] - re
                    imag[b] = imag[a] - im
                    real[a] += re
                    imag[a] += im
                }
            }
            length *= 2
        }
        var bins = (0...count/2).map { hypot(real[$0], imag[$0]) * 4 / Double(count) }
        bins[0] = 0
        bins[count/2] *= 0.5
        return ScopeSpectrum(amplitudes: bins, spacingHz: 1e9 / Double(duration), meanVolts: mean)
    }

    /// Pair the held X and Y values at the union of both channels' transition times.
    func xy(_ x: TraceSource, _ y: TraceSource, window: ClosedRange<Int64>) throws -> [VoltagePair] {
        try checkWindow(window)
        guard x != y, !x.isBus, !y.isBus else { throw LabFailure("请添加两路不同的电压探针。") }
        let a = series(x), b = series(y)
        var result: [VoltagePair] = []
        func append(_ time: Int64) throws {
            guard let vx = a.value(at: time), let vy = b.value(at: time) else { throw LabFailure("两路信号缺少同步电平。") }
            let point = VoltagePair(x: Double(vx) * (x.isAnalog ? 0.001 : 3.3),
                                    y: Double(vy) * (y.isAnalog ? 0.001 : 3.3))
            if result.last != point { result.append(point) }
        }
        try append(window.lowerBound)
        var previous = window.lowerBound
        for event in events where event.source == x.id || event.source == y.id {
            if event.time > window.upperBound { break }
            if event.time <= previous { continue }
            try append(event.time)
            previous = event.time
        }
        return result
    }
}

public extension TraceFrame {
    func alignmentShift(from other: TraceFrame, preferTrigger: Bool) -> Int64 {
        if preferTrigger, let trigger, let old = other.trigger { return trigger - old }
        return start - other.start
    }
}

// MARK: - 示波器 2.0：缺失诊断、统一测量与按像素极值包络降采样

public enum ScopeDataGapReason: String, Equatable, Sendable {
    /// 请求窗口内数据完整可用（无预览省略、无前段覆盖、无信号中断）。
    case complete = "数据完整"
    /// 预览帧存在省略事件（omitted > 0），必须从同批次原始记录重算，不得把预览帧直接当精确结果。
    case previewOmitted = "预览已省略"
    /// 环形缓冲前段已被覆盖（overwritten > 0 或窗口早于 availableFrom），不得补 0 或跨缺口连线。
    case bufferOverwritten = "前段已覆盖"
    /// 请求时间窗口超出本次采集区间。
    case outsideCaptureRange = "超出采集区间"
    /// 通道起始电平未知或窗口内存在信号中断（Int32.min）。
    case unknownInitialOrGap = "信号存在缺口"
    /// 请求窗口无效（起止时间倒置或无有效时长）。
    case emptyOrInvalidWindow = "无效时间窗口"
}

public struct ScopeWindowIntegrity: Equatable, Sendable {
    public let reason: ScopeDataGapReason
    public let requestedWindow: ClosedRange<Int64>
    public let availableFrom: Int64
    public let affectedRange: ClosedRange<Int64>?
    public let overwrittenCount: Int64
    public let omittedCount: Int
    public let effectiveWindow: ClosedRange<Int64>?

    public var isComplete: Bool { reason == .complete }

    public var summary: String {
        switch reason {
        case .complete:
            return "数据完整"
        case .previewOmitted:
            return "预览省略 \(omittedCount) 条事件，需基于同批次原始记录重算"
        case .bufferOverwritten:
            return "前段缓冲已覆盖 \(overwrittenCount) 条（可用起点 \(availableFrom) ns），缺失区间未补零"
        case .outsideCaptureRange:
            return "请求窗口超出采集范围（可用起点 \(availableFrom) ns）"
        case .unknownInitialOrGap:
            return "窗口内存在未知电平或信号中断，已跳过缺失段且未跨缺口插值"
        case .emptyOrInvalidWindow:
            return "时间窗口无效或无可用采样区间"
        }
    }
}

public enum ScopeSignalOriginKind: String, Equatable, Sendable {
    case digitalLogicLevel = "GPIO 逻辑电平 (0/1 · 非真实模拟电压)"
    case modeledAnalogVoltage = "建模模拟电压 (Modeled)"
    case adcReading = "实采模拟/ADC 电压"
    case busTransaction = "总线事务 (非电压通道)"

    public var isRealAnalogVoltage: Bool {
        self == .adcReading
    }
}

public extension TraceSource {
    var scopeSignalOrigin: ScopeSignalOriginKind {
        if isBus { return .busTransaction }
        if isDigital { return .digitalLogicLevel }
        return origin == .captured ? .adcReading : .modeledAnalogVoltage
    }
}

public struct ScopeMeasurement: Equatable, Sendable {
    public let source: TraceSource
    public let signalOrigin: ScopeSignalOriginKind
    public let probeAttenuation: Double
    public let measurementWindow: ClosedRange<Int64>
    public let integrity: ScopeWindowIntegrity
    public let usedFullRawRecord: Bool
    public let validDurationNS: Int64

    /// 经探头衰减换算后的物理量；GPIO 通道按 3.3 V 逻辑电平标称换算，但 signalOrigin 明确标为逻辑电平。
    public let minVolts: Double?
    public let maxVolts: Double?
    public let peakToPeakVolts: Double?
    public let meanVolts: Double?
    /// 总有效值（AC+DC，按真实持续时间加权）。
    public let totalRMSVolts: Double?
    /// 交流有效值（去直流，按真实持续时间加权）。
    public let acRMSVolts: Double?

    public let highPulseNS: Int64?
    public let periodNS: Int64?
    /// 仅在存在有效周期时输出频率；无有效周期时严格为 nil，绝不输出假 0 Hz。
    public let frequencyHz: Double?
    public let dutyCycle: Double?
    public let periodUnavailableReason: String?
}

public struct ScopeDecimatedPoint: Equatable, Sendable {
    public let time: Int64
    public let rawValue: Int32
    public let volts: Double
}

public struct ScopeDecimationBucket: Equatable, Sendable {
    public let index: Int
    public let startTime: Int64
    public let endTime: Int64
    public let points: [ScopeDecimatedPoint]
    public let transitionCount: Int
    public let hasNarrowPulse: Bool
    public let hasGap: Bool
}

public struct ScopeTransitionMarker: Equatable, Sendable {
    public let bucketIndex: Int
    public let time: Int64
    public let transitionCount: Int
    public let isNarrowPulse: Bool
}

public struct ScopeDecimatedSeries: Equatable, Sendable {
    public let source: TraceSource
    public let window: ClosedRange<Int64>
    public let pixelWidth: Int
    public let probeAttenuation: Double
    /// 按真实缺口切分后的连续折线段（每个子数组内部按原始时间严格非递减排序，绝不跨缺口连线）。
    public let segments: [[ScopeDecimatedPoint]]
    public let buckets: [ScopeDecimationBucket]
    public let transitionMarkers: [ScopeTransitionMarker]
    /// 明确标出的缺失时间区间（前段覆盖、超出采集区间或 Int32.min 中断）。
    public let gapRanges: [ClosedRange<Int64>]
    public let rawEventCount: Int
}

public extension TraceFrame {
    /// 诊断给定通道与测量窗口的数据完整性，区分预览省略、前段覆盖、越界与信号中断。
    func inspectIntegrity(for source: TraceSource, window: ClosedRange<Int64>? = nil) -> ScopeWindowIntegrity {
        let target = window ?? (start...end)
        let validOrigin = max(start, availableFrom)

        guard target.upperBound > target.lowerBound, end > start else {
            return ScopeWindowIntegrity(
                reason: .emptyOrInvalidWindow,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: target,
                overwrittenCount: overwritten,
                omittedCount: omitted,
                effectiveWindow: nil
            )
        }

        if omitted > 0 {
            return ScopeWindowIntegrity(
                reason: .previewOmitted,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: target,
                overwrittenCount: overwritten,
                omittedCount: omitted,
                effectiveWindow: nil
            )
        }

        let effectiveLower = max(target.lowerBound, validOrigin)
        let effectiveUpper = min(target.upperBound, end)
        let effective = effectiveUpper > effectiveLower ? (effectiveLower...effectiveUpper) : nil

        if overwritten > 0 && target.lowerBound < availableFrom {
            let affectedUpper = min(target.upperBound, availableFrom)
            return ScopeWindowIntegrity(
                reason: .bufferOverwritten,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: target.lowerBound...max(target.lowerBound, affectedUpper),
                overwrittenCount: overwritten,
                omittedCount: 0,
                effectiveWindow: effective
            )
        }

        if target.lowerBound < start || target.upperBound > end {
            let affected: ClosedRange<Int64>
            if target.lowerBound < start {
                affected = target.lowerBound...min(target.upperBound, start)
            } else {
                affected = max(target.lowerBound, end)...target.upperBound
            }
            return ScopeWindowIntegrity(
                reason: .outsideCaptureRange,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: affected,
                overwrittenCount: overwritten,
                omittedCount: 0,
                effectiveWindow: effective
            )
        }

        guard let effective else {
            return ScopeWindowIntegrity(
                reason: .emptyOrInvalidWindow,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: target,
                overwrittenCount: overwritten,
                omittedCount: 0,
                effectiveWindow: nil
            )
        }

        let sig = series(source)
        var gapStart: Int64?
        var firstGap: ClosedRange<Int64>?
        var current = sig.value(at: effective.lowerBound)
        if current == nil {
            gapStart = effective.lowerBound
        }
        for event in sig.events {
            guard event.time > effective.lowerBound else { continue }
            if event.time > effective.upperBound { break }
            if event.value == Int32.min {
                if gapStart == nil { gapStart = event.time }
                current = nil
            } else {
                if let gs = gapStart {
                    firstGap = gs...event.time
                    gapStart = nil
                    break
                }
                current = event.value
            }
        }
        if firstGap == nil, let gs = gapStart {
            firstGap = gs...effective.upperBound
        }

        if let gap = firstGap {
            return ScopeWindowIntegrity(
                reason: .unknownInitialOrGap,
                requestedWindow: target,
                availableFrom: validOrigin,
                affectedRange: gap,
                overwrittenCount: overwritten,
                omittedCount: 0,
                effectiveWindow: effective
            )
        }

        return ScopeWindowIntegrity(
            reason: .complete,
            requestedWindow: target,
            availableFrom: validOrigin,
            affectedRange: nil,
            overwrittenCount: overwritten,
            omittedCount: 0,
            effectiveWindow: effective
        )
    }

    /// 示波器 2.0 统一测量入口：
    /// - 若预览帧 `omitted > 0` 且提供了同批次完整原始帧回调，则自动切换至同批次完整原始记录重算；
    /// - 严格按真实时间间隔加权，支持探头衰减倍率，区分总 RMS（AC+DC）与交流 RMS（去直流）；
    /// - 不依赖显示宽度或垂直偏移；无有效周期时严格返回 nil 频率，绝不输出假 0 Hz。
    func measureScope(
        _ source: TraceSource,
        window: ClosedRange<Int64>? = nil,
        probeAttenuation: Double = 1.0,
        fullFrameProvider: (() throws -> TraceFrame?)? = nil
    ) -> ScopeMeasurement {
        let attenuation = (probeAttenuation.isFinite && probeAttenuation > 0) ? probeAttenuation : 1.0
        let target = window ?? (start...end)
        let originKind = source.scopeSignalOrigin

        if source.isBus {
            let integrity = ScopeWindowIntegrity(
                reason: .emptyOrInvalidWindow,
                requestedWindow: target,
                availableFrom: max(start, availableFrom),
                affectedRange: target,
                overwrittenCount: overwritten,
                omittedCount: omitted,
                effectiveWindow: nil
            )
            return ScopeMeasurement(
                source: source, signalOrigin: originKind, probeAttenuation: attenuation,
                measurementWindow: target, integrity: integrity, usedFullRawRecord: false,
                validDurationNS: 0, minVolts: nil, maxVolts: nil, peakToPeakVolts: nil,
                meanVolts: nil, totalRMSVolts: nil, acRMSVolts: nil, highPulseNS: nil,
                periodNS: nil, frequencyHz: nil, dutyCycle: nil,
                periodUnavailableReason: "总线通道不支持示波器电压测量"
            )
        }

        // 若当前为预览省略帧且提供了同批次完整帧，先校对起止时间一致后切到完整原始记录重算。
        var activeFrame = self
        var usedFullRaw = (omitted == 0)
        if omitted > 0, let provider = fullFrameProvider,
           let full = try? provider(),
           full.omitted == 0,
           full.start == self.start,
           full.end == self.end {
            activeFrame = full
            usedFullRaw = true
        }

        let integrity = activeFrame.inspectIntegrity(for: source, window: target)
        guard integrity.reason != .previewOmitted,
              integrity.reason != .emptyOrInvalidWindow,
              let effective = integrity.effectiveWindow,
              effective.upperBound > effective.lowerBound else {
            return ScopeMeasurement(
                source: source, signalOrigin: originKind, probeAttenuation: attenuation,
                measurementWindow: target, integrity: integrity, usedFullRawRecord: usedFullRaw,
                validDurationNS: 0, minVolts: nil, maxVolts: nil, peakToPeakVolts: nil,
                meanVolts: nil, totalRMSVolts: nil, acRMSVolts: nil, highPulseNS: nil,
                periodNS: nil, frequencyHz: nil, dutyCycle: nil,
                periodUnavailableReason: integrity.summary
            )
        }

        let fullSeries = activeFrame.series(source)
        let startLevel = fullSeries.value(at: effective.lowerBound) ?? Int32.min
        let windowEvents = fullSeries.events.filter { $0.time > effective.lowerBound && $0.time <= effective.upperBound }
        let sliced = TraceSeries(start: effective.lowerBound, end: effective.upperBound, initial: startLevel, events: windowEvents)

        let scale = (source.isDigital ? 3.3 : 0.001) * attenuation

        // 第一遍：按真实持续时间计算 min / max / mean / totalRMS，并同步提取数字脉宽与周期（跨 Int32.min 自动断开）。
        var minV = Double.infinity
        var maxV = -Double.infinity
        var sumV = 0.0
        var sumSqV = 0.0
        var elapsed = 0.0
        var validNS: Int64 = 0

        var cursorTime = sliced.start
        var cursorVal = sliced.initial
        var riseTime: Int64?
        var fallTime: Int64?
        var lastHighNS: Int64?
        var lastPeriodNS: Int64?

        func integrate(_ until: Int64) {
            let dtNS = until - cursorTime
            guard cursorVal != Int32.min, dtNS > 0 else { return }
            let dt = Double(dtNS)
            let v = Double(cursorVal) * scale
            if v < minV { minV = v }
            if v > maxV { maxV = v }
            sumV += v * dt
            sumSqV += v * v * dt
            elapsed += dt
            validNS += dtNS
        }

        for event in sliced.events {
            integrate(event.time)
            if source.isDigital {
                if event.value == Int32.min || cursorVal == Int32.min {
                    riseTime = nil
                    fallTime = nil
                } else if event.value == 1 && cursorVal == 0 {
                    if let r = riseTime, let f = fallTime, event.time > r {
                        lastHighNS = f - r
                        lastPeriodNS = event.time - r
                    }
                    riseTime = event.time
                    fallTime = nil
                } else if cursorVal == 1 && event.value == 0, let r = riseTime {
                    fallTime = event.time
                    if lastPeriodNS == nil {
                        lastHighNS = event.time - r
                    }
                }
            }
            cursorTime = event.time
            cursorVal = event.value
        }
        integrate(sliced.end)

        guard elapsed > 0 else {
            return ScopeMeasurement(
                source: source, signalOrigin: originKind, probeAttenuation: attenuation,
                measurementWindow: target, integrity: integrity, usedFullRawRecord: usedFullRaw,
                validDurationNS: 0, minVolts: nil, maxVolts: nil, peakToPeakVolts: nil,
                meanVolts: nil, totalRMSVolts: nil, acRMSVolts: nil, highPulseNS: nil,
                periodNS: nil, frequencyHz: nil, dutyCycle: nil,
                periodUnavailableReason: "窗口内没有有效电压采样段"
            )
        }

        let mean = sumV / elapsed
        let totalRMS = sqrt(max(0.0, sumSqV / elapsed))

        // 第二遍：以精确时间加权方差计算去直流 AC RMS，消除大直流偏置上的浮点抵消误差。
        var sumDevSq = 0.0
        var devTime = sliced.start
        var devVal = sliced.initial
        func integrateDeviation(_ until: Int64) {
            let dtNS = until - devTime
            guard devVal != Int32.min, dtNS > 0 else { return }
            let diff = Double(devVal) * scale - mean
            sumDevSq += diff * diff * Double(dtNS)
        }
        for event in sliced.events {
            integrateDeviation(event.time)
            devTime = event.time
            devVal = event.value
        }
        integrateDeviation(sliced.end)
        let acRMS = sqrt(max(0.0, sumDevSq / elapsed))

        let resolvedPeriodNS: Int64? = source.isDigital ? lastPeriodNS : sliced.analogPeriodNS()
        let resolvedFreqHz: Double? = resolvedPeriodNS.flatMap { $0 > 0 ? 1e9 / Double($0) : nil }
        let resolvedDuty: Double? = (source.isDigital && lastHighNS != nil && resolvedPeriodNS != nil && resolvedPeriodNS! > 0)
            ? Double(lastHighNS!) / Double(resolvedPeriodNS!)
            : nil

        let periodReason: String?
        if resolvedPeriodNS != nil {
            periodReason = nil
        } else if source.isDigital {
            periodReason = lastHighNS != nil
                ? "窗口内仅捕获到单次脉冲，不足一个完整周期，已禁用频率与占空比"
                : "窗口内无完整上升-下降-上升周期，已禁用频率与占空比"
        } else {
            periodReason = "需要至少两次有效中点上穿且峰峰值 ≥ 10 mV，已禁用频率与周期"
        }

        return ScopeMeasurement(
            source: source,
            signalOrigin: originKind,
            probeAttenuation: attenuation,
            measurementWindow: target,
            integrity: integrity,
            usedFullRawRecord: usedFullRaw,
            validDurationNS: validNS,
            minVolts: minV,
            maxVolts: maxV,
            peakToPeakVolts: maxV - minV,
            meanVolts: mean,
            totalRMSVolts: totalRMS,
            acRMSVolts: acRMS,
            highPulseNS: source.isDigital ? lastHighNS : nil,
            periodNS: resolvedPeriodNS,
            frequencyHz: resolvedFreqHz,
            dutyCycle: resolvedDuty,
            periodUnavailableReason: periodReason
        )
    }
}

/// 示波器 2.0 显示降采样器：按像素时间分桶保留 first / min / max / last（按原时间戳排序）及跳变标记。
public enum ScopeDisplayDecimator {
    public static func decimate(
        series: TraceSeries,
        source: TraceSource,
        window: ClosedRange<Int64>,
        pixelWidth: Int,
        probeAttenuation: Double = 1.0
    ) -> ScopeDecimatedSeries {
        let bucketCount = max(1, pixelWidth)
        let attenuation = (probeAttenuation.isFinite && probeAttenuation > 0) ? probeAttenuation : 1.0
        let scale = (source.isDigital ? 3.3 : 0.001) * attenuation

        guard window.upperBound > window.lowerBound else {
            return ScopeDecimatedSeries(
                source: source, window: window, pixelWidth: bucketCount, probeAttenuation: attenuation,
                segments: [], buckets: [], transitionMarkers: [], gapRanges: [], rawEventCount: 0
            )
        }

        var gapRanges: [ClosedRange<Int64>] = []
        let validLower = max(series.start, window.lowerBound)
        let validUpper = min(series.end, window.upperBound)

        if validLower > window.lowerBound {
            gapRanges.append(window.lowerBound...min(window.upperBound, validLower))
        }
        if validUpper < window.upperBound {
            gapRanges.append(max(window.lowerBound, validUpper)...window.upperBound)
        }

        guard validUpper > validLower else {
            return ScopeDecimatedSeries(
                source: source, window: window, pixelWidth: bucketCount, probeAttenuation: attenuation,
                segments: [], buckets: [], transitionMarkers: [], gapRanges: gapRanges, rawEventCount: 0
            )
        }

        let span = Double(window.upperBound - window.lowerBound)
        func bucketStart(_ index: Int) -> Int64 {
            window.lowerBound + Int64((Double(index) * span / Double(bucketCount)).rounded(.down))
        }
        func bucketEnd(_ index: Int) -> Int64 {
            if index == bucketCount - 1 { return window.upperBound }
            return window.lowerBound + Int64((Double(index + 1) * span / Double(bucketCount)).rounded(.down))
        }

        // 定位第一个落在 validLower 之后的事件索引。
        var eventIndex = 0
        while eventIndex < series.events.count && series.events[eventIndex].time <= validLower {
            eventIndex += 1
        }

        var currentValue: Int32 = series.value(at: validLower) ?? Int32.min
        var segments: [[ScopeDecimatedPoint]] = []
        var activeSegment: [ScopeDecimatedPoint] = []
        var buckets: [ScopeDecimationBucket] = []
        var transitionMarkers: [ScopeTransitionMarker] = []
        var rawEventCount = 0
        var activeGapStart: Int64? = (currentValue == Int32.min) ? validLower : nil

        func flushSegment() {
            if !activeSegment.isEmpty {
                segments.append(activeSegment)
                activeSegment.removeAll(keepingCapacity: true)
            }
        }

        func makePoint(_ time: Int64, _ raw: Int32) -> ScopeDecimatedPoint {
            ScopeDecimatedPoint(time: time, rawValue: raw, volts: Double(raw) * scale)
        }

        for b in 0..<bucketCount {
            let bStart = bucketStart(b)
            let bEnd = bucketEnd(b)
            let segStart = max(bStart, validLower)
            let segEnd = min(bEnd, validUpper)
            guard segEnd >= segStart else { continue }

            // 收集落入本像素桶内的原始事件。
            var bucketEvents: [TraceEvent] = []
            while eventIndex < series.events.count && series.events[eventIndex].time <= segEnd {
                let ev = series.events[eventIndex]
                if ev.time > segStart {
                    bucketEvents.append(ev)
                }
                eventIndex += 1
            }
            rawEventCount += bucketEvents.count

            var bucketPoints: [ScopeDecimatedPoint] = []
            var transitions = 0
            var hasGap = (currentValue == Int32.min)
            var minRaw = Int32.max
            var maxRaw = Int32.min

            // 桶内按缺口拆分成连续子段，每个子段保留 first / min / max / last（按原时间戳排序）。
            var subFirst: ScopeDecimatedPoint?
            var subMin: ScopeDecimatedPoint?
            var subMax: ScopeDecimatedPoint?
            var subLast: ScopeDecimatedPoint?

            func recordSample(_ time: Int64, _ raw: Int32) {
                let pt = makePoint(time, raw)
                if subFirst == nil { subFirst = pt }
                if subMin == nil || raw < subMin!.rawValue { subMin = pt }
                if subMax == nil || raw > subMax!.rawValue { subMax = pt }
                subLast = pt
                if raw < minRaw { minRaw = raw }
                if raw > maxRaw { maxRaw = raw }
            }

            func flushSubSegment(closeGapSegment: Bool) {
                let candidates = [subFirst, subMin, subMax, subLast].compactMap { $0 }
                if !candidates.isEmpty {
                    let ordered = candidates.sorted { lhs, rhs in
                        if lhs.time != rhs.time { return lhs.time < rhs.time }
                        return lhs.rawValue < rhs.rawValue
                    }
                    var deduped: [ScopeDecimatedPoint] = []
                    for pt in ordered {
                        if deduped.last != pt { deduped.append(pt) }
                    }
                    bucketPoints.append(contentsOf: deduped)
                    for pt in deduped {
                        if activeSegment.last != pt { activeSegment.append(pt) }
                    }
                }
                subFirst = nil; subMin = nil; subMax = nil; subLast = nil
                if closeGapSegment { flushSegment() }
            }

            if currentValue != Int32.min {
                recordSample(segStart, currentValue)
            }

            let entryValue = currentValue
            for ev in bucketEvents {
                if ev.value == Int32.min {
                    hasGap = true
                    if currentValue != Int32.min {
                        recordSample(ev.time, currentValue)
                        flushSubSegment(closeGapSegment: true)
                    }
                    if activeGapStart == nil { activeGapStart = ev.time }
                    currentValue = Int32.min
                } else {
                    if currentValue == Int32.min {
                        if let gs = activeGapStart {
                            gapRanges.append(gs...ev.time)
                            activeGapStart = nil
                        }
                        recordSample(ev.time, ev.value)
                    } else {
                        if ev.value != currentValue { transitions += 1 }
                        recordSample(ev.time, currentValue)
                        recordSample(ev.time, ev.value)
                    }
                    currentValue = ev.value
                }
            }

            if currentValue != Int32.min {
                recordSample(segEnd, currentValue)
                flushSubSegment(closeGapSegment: false)
            } else {
                flushSubSegment(closeGapSegment: true)
            }

            // 若单桶内发生往返跳变（例如 1 s 窗口中的单个 2 µs 窄脉冲），即使起止电平相同也要标记。
            let isNarrowPulse = transitions >= 2 && entryValue != Int32.min && currentValue == entryValue && maxRaw > minRaw
            if transitions > 0 {
                let markerTime = bucketEvents.first?.time ?? segStart
                transitionMarkers.append(ScopeTransitionMarker(
                    bucketIndex: b,
                    time: markerTime,
                    transitionCount: transitions,
                    isNarrowPulse: isNarrowPulse
                ))
            }

            if !bucketPoints.isEmpty || transitions > 0 || hasGap {
                buckets.append(ScopeDecimationBucket(
                    index: b,
                    startTime: segStart,
                    endTime: segEnd,
                    points: bucketPoints,
                    transitionCount: transitions,
                    hasNarrowPulse: isNarrowPulse,
                    hasGap: hasGap
                ))
            }
        }

        if let gs = activeGapStart {
            gapRanges.append(gs...validUpper)
        }
        flushSegment()

        return ScopeDecimatedSeries(
            source: source,
            window: window,
            pixelWidth: bucketCount,
            probeAttenuation: attenuation,
            segments: segments,
            buckets: buckets,
            transitionMarkers: transitionMarkers,
            gapRanges: gapRanges,
            rawEventCount: rawEventCount
        )
    }
}

extension TraceFrame {
    package static func analysisFixture() -> TraceFrame {
        let events = (1...16).map { (i: Int) -> TraceEvent in
            let level = Int32(((i + 1) / 2) % 2)
            return TraceEvent(time: Int64(i) * 500_000, source: i % 2, value: level)
        }
        return TraceFrame(state: .complete, start: 0, end: 10_000_000, trigger: nil, overwritten: 0,
                          availableFrom: 0, omitted: 0, initial: Array(repeating: 0, count: 262), events: events)
    }
}
