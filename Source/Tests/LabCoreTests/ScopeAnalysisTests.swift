import XCTest
@testable import LabCore

final class ScopeAnalysisTests: XCTestCase {
    let a = TraceSource.analog(Pin("PC0")!)
    let b = TraceSource.analog(Pin("PC1")!)

    private func frame(_ events: [TraceEvent], omitted: Int = 0, trigger: Int64? = nil, start: Int64 = 0) -> TraceFrame {
        TraceFrame(state: .complete, start: start, end: 1_000_000_000, trigger: trigger,
                   overwritten: 0, availableFrom: start, omitted: omitted,
                   initial: Array(repeating: 0, count: 262), events: events)
    }

    func testSpectrumScalingAndDC() throws {
        let events = (0..<2048).map { i -> TraceEvent in
            let phase = 2 * Double.pi * Double(i) * 64 / 2048
            let mv = Int32((1500 + 1200 * sin(phase)).rounded())
            return TraceEvent(time: Int64(i) * 100_000, source: a.id, value: mv)
        }
        let fft = try frame(events).spectrum(a, window: 0...204_800_000)
        XCTAssertEqual(fft.peak, 64)
        XCTAssertEqual(fft.spacingHz * 64, 312.5, accuracy: 0.00001)
        XCTAssertEqual(fft.amplitudes[64], 1.2, accuracy: 0.001)
        XCTAssertEqual(fft.meanVolts, 1.5, accuracy: 0.001)
        XCTAssertNil(try frame(events).spectrum(b, window: 0...204_800_000).peak)
    }

    func testIntervalWeighting() throws {
        let frame = frame([TraceEvent(time: 100, source: a.id, value: 3000),
                           TraceEvent(time: 1100, source: a.id, value: 0)])
        let fft = try frame.spectrum(a, window: 50...10_050)
        XCTAssertEqual(fft.meanVolts, 0.3, accuracy: 1e-8)
    }

    func testConcurrentXY() throws {
        let f = frame([TraceEvent(time: 5, source: a.id, value: 1000),
                       TraceEvent(time: 5, source: b.id, value: 2000),
                       TraceEvent(time: 7, source: a.id, value: 3000)])
        let points = try f.xy(a, b, window: 3...9)
        XCTAssertEqual(points.map(\.x), [0,1,3])
        XCTAssertEqual(points.map(\.y), [0,2,2])
        XCTAssertEqual(try f.xy(b, a, window: 6...7).first?.y, 1)
        XCTAssertThrowsError(try f.xy(a, a, window: 0...9))
    }

    func testMissingSamples() {
        let f = frame([], omitted: 1)
        XCTAssertThrowsError(try f.spectrum(a, window: 0...10000))
        XCTAssertThrowsError(try f.xy(a,b,window: 0...10000))
        XCTAssertThrowsError(try frame([]).spectrum(a, window: 0...1000))
        XCTAssertThrowsError(try frame([]).spectrum(TraceSource.buses[0], window: 0...10000))
    }

    func testAlignment() {
        let f = frame([], trigger: 900, start: 100)
        let previous = frame([], trigger: 700, start: 200)
        XCTAssertEqual(f.alignmentShift(from: previous, preferTrigger: true), 200)
        XCTAssertEqual(f.alignmentShift(from: previous, preferTrigger: false), -100)
        XCTAssertEqual(f.alignmentShift(from: frame([], start: 300), preferTrigger: true), -200)
    }

    // MARK: - v0.40.0 示波器 2.0 验收矩阵

    func testScope20ConstantDCAndProbeAttenuation() {
        var initial = Array(repeating: Int32(0), count: 262)
        initial[a.id] = 1650
        let f = TraceFrame(state: .complete, start: 0, end: 10_000_000, trigger: nil,
                           overwritten: 0, availableFrom: 0, omitted: 0, initial: initial, events: [])
        let m1 = f.measureScope(a, window: 0...10_000_000, probeAttenuation: 1.0)
        XCTAssertTrue(m1.integrity.isComplete)
        XCTAssertEqual(m1.signalOrigin, .modeledAnalogVoltage)
        XCTAssertEqual(m1.peakToPeakVolts ?? -1, 0.0, accuracy: 1e-9)
        XCTAssertEqual(m1.meanVolts ?? -1, 1.650, accuracy: 1e-6)
        XCTAssertEqual(m1.totalRMSVolts ?? -1, 1.650, accuracy: 1e-6)
        XCTAssertEqual(m1.acRMSVolts ?? -1, 0.0, accuracy: 1e-9)
        XCTAssertNil(m1.periodNS)
        XCTAssertNil(m1.frequencyHz)

        // 探头 ×10 等比缩放物理电压量，且不同显示宽度不改变测量结果
        let m10 = f.measureScope(a, window: 0...10_000_000, probeAttenuation: 10.0)
        XCTAssertEqual(m10.meanVolts ?? -1, 16.50, accuracy: 1e-5)
        XCTAssertEqual(m10.totalRMSVolts ?? -1, 16.50, accuracy: 1e-5)
        XCTAssertEqual(m10.acRMSVolts ?? -1, 0.0, accuracy: 1e-9)
        for width in [320, 960, 1920] {
            let dec = ScopeDisplayDecimator.decimate(series: f.series(a), source: a, window: 0...10_000_000, pixelWidth: width)
            XCTAssertEqual(dec.segments.count, 1)
            XCTAssertTrue(dec.gapRanges.isEmpty)
        }
    }

    func testScope20SquareWave25PercentDuty() {
        let gpio = TraceSource.gpio(Pin("PA0")!)
        var digitalEvents: [TraceEvent] = []
        var analogEvents: [TraceEvent] = []
        // 1 kHz (1 ms 周期)，25% 占空比 (250 µs 高)，共 5 个完整周期
        for cycle in 0..<5 {
            let base = Int64(cycle) * 1_000_000
            digitalEvents.append(TraceEvent(time: base, source: gpio.id, value: 1))
            digitalEvents.append(TraceEvent(time: base + 250_000, source: gpio.id, value: 0))
            analogEvents.append(TraceEvent(time: base, source: a.id, value: 3300))
            analogEvents.append(TraceEvent(time: base + 250_000, source: a.id, value: 0))
        }
        let fDig = TraceFrame(state: .complete, start: 0, end: 5_000_000, trigger: nil,
                              overwritten: 0, availableFrom: 0, omitted: 0,
                              initial: Array(repeating: 0, count: 262), events: digitalEvents)
        let mDig = fDig.measureScope(gpio)
        XCTAssertEqual(mDig.signalOrigin, .digitalLogicLevel)
        XCTAssertFalse(mDig.signalOrigin.isRealAnalogVoltage)
        XCTAssertEqual(mDig.periodNS, 1_000_000)
        XCTAssertEqual(mDig.highPulseNS, 250_000)
        XCTAssertEqual(mDig.frequencyHz ?? 0, 1000.0, accuracy: 0.1)
        XCTAssertEqual(mDig.dutyCycle ?? 0, 0.25, accuracy: 1e-6)

        let fAna = TraceFrame(state: .complete, start: 0, end: 5_000_000, trigger: nil,
                              overwritten: 0, availableFrom: 0, omitted: 0,
                              initial: Array(repeating: 0, count: 262), events: analogEvents)
        let mAna = fAna.measureScope(a)
        XCTAssertEqual(mAna.signalOrigin, .modeledAnalogVoltage)
        XCTAssertEqual(mAna.totalRMSVolts ?? 0, 1.65, accuracy: 1e-3)
        XCTAssertEqual(mAna.meanVolts ?? 0, 0.825, accuracy: 1e-3)
    }

    func testScope20SineWave1kHz() {
        // 1 kHz 正弦波，1.65 V 直流偏置，1.0 V 峰值，1000 点/周期 × 4 周期 = 4 ms
        let samplesPerCycle = 1000
        let totalCycles = 4
        let stepNS: Int64 = 1_000 // 1 µs
        var events: [TraceEvent] = []
        for i in 0..<(samplesPerCycle * totalCycles) {
            let phase = 2.0 * Double.pi * Double(i) / Double(samplesPerCycle)
            let mv = Int32((1650.0 + 1000.0 * sin(phase)).rounded())
            events.append(TraceEvent(time: Int64(i) * stepNS, source: a.id, value: mv))
        }
        var initial = Array(repeating: Int32(0), count: 262)
        initial[a.id] = 1650
        let f = TraceFrame(state: .complete, start: 0, end: Int64(samplesPerCycle * totalCycles) * stepNS,
                           trigger: nil, overwritten: 0, availableFrom: 0, omitted: 0,
                           initial: initial, events: events)
        let m = f.measureScope(a)
        XCTAssertEqual(m.peakToPeakVolts ?? 0, 2.0, accuracy: 0.005)
        XCTAssertEqual(m.totalRMSVolts ?? 0, 1.7951, accuracy: 0.005)
        XCTAssertEqual(m.acRMSVolts ?? 0, 0.7071, accuracy: 0.005)
        XCTAssertEqual(m.frequencyHz ?? 0, 1000.0, accuracy: 2.0)
    }

    func testScope20Single2usPulseIn1sAcrossDisplayWidths() {
        let gpio = TraceSource.gpio(Pin("PA0")!)
        // 情况 A：脉冲位于单个像素桶内部；情况 B：脉冲跨越 500 ms 像素桶边界
        let cases: [(Int64, Int64)] = [
            (500_100_000, 500_102_000),
            (499_999_000, 500_001_000)
        ]
        for (rise, fall) in cases {
            let f = TraceFrame(
                state: .complete, start: 0, end: 1_000_000_000, trigger: nil,
                overwritten: 0, availableFrom: 0, omitted: 0,
                initial: Array(repeating: 0, count: 262),
                events: [
                    TraceEvent(time: rise, source: gpio.id, value: 1),
                    TraceEvent(time: fall, source: gpio.id, value: 0)
                ]
            )
            let m = f.measureScope(gpio)
            XCTAssertEqual(m.highPulseNS, 2_000)
            XCTAssertNil(m.periodNS)
            XCTAssertNil(m.frequencyHz)

            for width in [320, 960, 1920] {
                let dec = ScopeDisplayDecimator.decimate(
                    series: f.series(gpio), source: gpio, window: 0...1_000_000_000, pixelWidth: width
                )
                let maxRaw = dec.segments.flatMap { $0 }.map(\.rawValue).max() ?? 0
                XCTAssertEqual(maxRaw, 1, "2 µs 脉冲在 \(width) px 宽度下不得丢失")
                XCTAssertFalse(dec.transitionMarkers.isEmpty)
            }
        }
    }

    func testScope20MissingDataRecomputeAndBackwardCompat() throws {
        let gpio = TraceSource.gpio(Pin("PA0")!)
        let fullEvents = [
            TraceEvent(time: 100_000, source: gpio.id, value: 1),
            TraceEvent(time: 350_000, source: gpio.id, value: 0),
            TraceEvent(time: 1_100_000, source: gpio.id, value: 1),
            TraceEvent(time: 1_350_000, source: gpio.id, value: 0)
        ]
        let full = TraceFrame(state: .complete, start: 0, end: 2_000_000, trigger: nil,
                              overwritten: 0, availableFrom: 0, omitted: 0,
                              initial: Array(repeating: 0, count: 262), events: fullEvents)
        let previewOmitted = TraceFrame(state: .complete, start: 0, end: 2_000_000, trigger: nil,
                                        overwritten: 0, availableFrom: 0, omitted: 42,
                                        initial: Array(repeating: 0, count: 262), events: Array(fullEvents.prefix(1)))
        let otherBatch = TraceFrame(state: .complete, start: 100, end: 2_000_100, trigger: nil,
                                    overwritten: 0, availableFrom: 100, omitted: 0,
                                    initial: Array(repeating: 0, count: 262), events: fullEvents)

        // 预览省略且无同批次全量帧：不输出假结果
        let mNoRaw = previewOmitted.measureScope(gpio)
        XCTAssertEqual(mNoRaw.integrity.reason, .previewOmitted)
        XCTAssertNil(mNoRaw.frequencyHz)

        // 传入不同批次全量帧：必须拒绝混批
        let mWrongBatch = previewOmitted.measureScope(gpio, fullFrameProvider: { otherBatch })
        XCTAssertEqual(mWrongBatch.integrity.reason, .previewOmitted)
        XCTAssertFalse(mWrongBatch.usedFullRawRecord)

        // 传入同批次全量帧：精确重算成功
        let mRecomputed = previewOmitted.measureScope(gpio, fullFrameProvider: { full })
        XCTAssertTrue(mRecomputed.usedFullRawRecord)
        XCTAssertTrue(mRecomputed.integrity.isComplete)
        XCTAssertEqual(mRecomputed.periodNS, 1_000_000)

        // 前段覆盖：返回 availableFrom 与受影响区间，不补 0、不跨缺口连线
        let overwrittenFrame = TraceFrame(
            state: .complete, start: 0, end: 2_000_000, trigger: nil,
            overwritten: 120, availableFrom: 500_000, omitted: 0,
            initial: Array(repeating: 1, count: 262), events: []
        )
        let mOver = overwrittenFrame.measureScope(gpio, window: 0...2_000_000)
        XCTAssertEqual(mOver.integrity.reason, .bufferOverwritten)
        XCTAssertEqual(mOver.integrity.availableFrom, 500_000)
        XCTAssertEqual(mOver.integrity.affectedRange, 0...500_000)
        XCTAssertEqual(mOver.minVolts ?? -1, 3.3, accuracy: 1e-6) // 未向前段补 0 V
        let decOver = ScopeDisplayDecimator.decimate(series: overwrittenFrame.series(gpio), source: gpio, window: 0...2_000_000, pixelWidth: 320)
        XCTAssertEqual(decOver.gapRanges.first, 0...500_000)

        // 中途 Int32.min 缺口：折线必须拆成两段，不得跨缺口连线
        let gapFrame = TraceFrame(
            state: .complete, start: 0, end: 1_000_000, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0,
            initial: Array(repeating: 1, count: 262),
            events: [
                TraceEvent(time: 300_000, source: gpio.id, value: Int32.min),
                TraceEvent(time: 600_000, source: gpio.id, value: 1)
            ]
        )
        let mGap = gapFrame.measureScope(gpio)
        XCTAssertEqual(mGap.integrity.reason, .unknownInitialOrGap)
        let decGap = ScopeDisplayDecimator.decimate(series: gapFrame.series(gpio), source: gpio, window: 0...1_000_000, pixelWidth: 320)
        XCTAssertEqual(decGap.segments.count, 2)
        XCTAssertFalse(decGap.gapRanges.isEmpty)

        // 旧版 .stm32lab 缺少 probeAttenuation 与 scopeEnvelopeDecimation 字段时 100% 向后兼容解码
        let legacyJSON = """
        {"logic":false,"decoder":"UART","decoderPins":[null,null,null,null],"baud":115200,"bits":8,"stops":1,"spiMode":0,"parity":"无","msb":true,"csHigh":false,"scopeConfig":{"sources":[36,0],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"logicConfig":{"sources":[0,36],"mode":0,"trigger":0,"level":1650,"windowNS":100000000,"pretrigger":50,"bufferMiB":32},"styles":{"0":{"name":"CH1","volts":1.0,"shift":0.5}},"scopeCursors":[0.3,0.7],"logicCursors":[0.3,0.7],"scopeZoom":0,"logicZoom":0}
        """
        let decoded = try JSONDecoder().decode(InstrumentSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.styles[0]?.probeAttenuation, 1.0)
        XCTAssertTrue(decoded.scopeEnvelopeDecimation)
        try decoded.check()
    }
}
