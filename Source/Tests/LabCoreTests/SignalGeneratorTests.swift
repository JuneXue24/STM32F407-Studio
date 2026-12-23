import XCTest
@testable import LabCore

final class SignalGeneratorTests: XCTestCase {
    func testAnalogPhaseOffsetSweepAndADCComparison() throws {
        // 1. 相位 + 偏置 + 峰峰值：1000 Hz 正弦，偏置 1650 mV，峰峰值 2000 mV，相位 90° -> t=0 时应为峰值 2650 mV
        let spec = GeneratorAnalogSpec(
            shape: .sine,
            offsetMillivolts: 1650,
            amplitudePeakToPeakMillivolts: 2000,
            frequencyHz: 1000,
            phaseDegrees: 90
        )
        try spec.validate()
        XCTAssertEqual(spec.evaluateMillivolts(atNS: 0), 2650)
        XCTAssertEqual(spec.evaluateMillivolts(atNS: 250_000), 1650)
        XCTAssertEqual(spec.evaluateMillivolts(atNS: 500_000), 650)

        // 固件 12-bit ADC 换算对照
        let expectedCode = UInt32((2650 * 4095 + 1650) / 3300)
        let adcPass = GeneratorVerificationComparison.compareADC(targetMillivolts: 2650, observedRaw12Bit: expectedCode)
        let adcFail = GeneratorVerificationComparison.compareADC(targetMillivolts: 2650, observedRaw12Bit: expectedCode + 10)
        XCTAssertTrue(adcPass.passed)
        XCTAssertFalse(adcFail.passed)

        // 2. 线性与对数扫频：瞬时频率单调递增且相位积分连续
        let linSweep = GeneratorSweepSpec(startHz: 100, endHz: 1000, durationNS: 100_000_000, mode: .linear, repeatSweep: false)
        let logSweep = GeneratorSweepSpec(startHz: 100, endHz: 1000, durationNS: 100_000_000, mode: .logarithmic, repeatSweep: false)
        try linSweep.validate(maxFrequencyHz: 50_000)
        try logSweep.validate(maxFrequencyHz: 50_000)
        XCTAssertEqual(linSweep.instantaneousFrequencyHz(atNS: 50_000_000), 550.0, accuracy: 0.1)
        XCTAssertEqual(logSweep.instantaneousFrequencyHz(atNS: 50_000_000), sqrt(100.0 * 1000.0), accuracy: 0.1)
        XCTAssertGreaterThan(linSweep.phaseCycles(atNS: 80_000_000), linSweep.phaseCycles(atNS: 40_000_000))
        XCTAssertGreaterThan(logSweep.phaseCycles(atNS: 80_000_000), logSweep.phaseCycles(atNS: 40_000_000))

        // 3. 有限模拟突发序列：结束后返回 nil 并恢复接入前传感器电平
        let burstSpec = GeneratorAnalogSpec(
            shape: .square,
            offsetMillivolts: 1650,
            amplitudePeakToPeakMillivolts: 2000,
            frequencyHz: 1000,
            dutyPercent: 50,
            burst: GeneratorAnalogBurstSpec(cycles: 2, idleMillivolts: 330, repeatCount: 1, interBurstGapNS: 0)
        )
        var engine = VirtualSignalGeneratorEngine()
        _ = try engine.startAnalog(
            channelID: "ao-pc0",
            pin: "PC0",
            spec: burstSpec,
            preAttachState: .analog(restoreLevel: 40, millivolts: 1320, wasWaveActive: false),
            sampleStepNS: 250_000
        )
        let events = engine.advance(toVirtualTimeNS: 3_000_000)
        XCTAssertEqual(engine.channels["ao-pc0"]?.status, .completed)
        XCTAssertEqual(events.last?.isRestoreEvent, true)
        XCTAssertEqual(events.last?.millivolts, 1320)
        // 结束后继续推进虚拟时间不再遗留新事件
        XCTAssertTrue(engine.advance(toVirtualTimeNS: 6_000_000).isEmpty)
    }

    func testDigitalBurstDriveModeAndTIMCaptureComparison() throws {
        let burst = GeneratorDigitalBurstSpec(
            idleHigh: false,
            widthNS: 25_000,
            gapNS: 75_000,
            pulseCount: 4,
            driveMode: .pushPull,
            repeatCount: 1,
            interBurstGapNS: 0
        )
        try burst.validate()
        XCTAssertEqual(burst.periodNS, 100_000)
        XCTAssertEqual(burst.frequencyHz, 10_000.0, accuracy: 0.1)

        var engine = VirtualSignalGeneratorEngine()
        try engine.startDigitalBurst(
            channelID: "dig-pa0",
            pin: "PA0",
            burst: burst,
            preAttachState: .digital(pin: "PA0", high: false, driveMode: .pushPull, previousOwner: nil)
        )
        let events = engine.advance(toVirtualTimeNS: 500_000)
        let edges = events.filter { !$0.isRestoreEvent }
        XCTAssertEqual(edges.count, 8)
        XCTAssertEqual(events.last?.isRestoreEvent, true)
        XCTAssertEqual(events.last?.digitalHigh, false)

        // 将数字边沿送入逻辑分析仪模型并核对 TIM 输入捕获周期
        let src = TraceSource.gpio(Pin("PA0")!)
        let traceEvents = edges.map { TraceEvent(time: $0.timeNS, source: src.id, value: ($0.digitalHigh ?? false) ? 1 : 0) }
        let frame = TraceFrame(
            state: .complete, start: 0, end: 500_000, trigger: nil,
            overwritten: 0, availableFrom: 0, omitted: 0,
            initial: Array(repeating: 0, count: 262), events: traceEvents
        )
        let scopeM = frame.measureScope(src)
        XCTAssertEqual(scopeM.periodNS, 100_000)
        XCTAssertEqual(scopeM.highPulseNS, 25_000)

        let timPass = GeneratorVerificationComparison.compareTIMCapture(expectedPeriodNS: burst.periodNS, observedPeriodNS: scopeM.periodNS ?? 0)
        let timFail = GeneratorVerificationComparison.compareTIMCapture(expectedPeriodNS: burst.periodNS, observedPeriodNS: 120_000)
        XCTAssertTrue(timPass.passed)
        XCTAssertFalse(timFail.passed)
    }

    func testCSVImportValidAndIllegalInputs() throws {
        // 合法模拟 CSV（表头自动识别 ms 与 V）
        let analogCSV = """
        time_ms,voltage_v
        0,0.5
        1,1.5
        2,2.5
        """
        let wfA = try GeneratorCSVParser.parse(analogCSV, domain: .analog, interpolate: true, loop: false, sourceName: "ramp.csv")
        XCTAssertEqual(wfA.points.count, 3)
        XCTAssertEqual(wfA.evaluateMillivolts(atNS: 500_000), 1000)
        XCTAssertEqual(wfA.evaluateMillivolts(atNS: 1_500_000), 2000)

        // 合法数字 CSV（表头自动识别 us 与 logic）
        let digitalCSV = """
        time_us,logic
        0,0
        10,1
        35,0
        """
        let wfD = try GeneratorCSVParser.parse(digitalCSV, domain: .digital, sourceName: "pulse.csv")
        XCTAssertEqual(wfD.points.count, 3)
        XCTAssertEqual(wfD.evaluateDigital(atNS: 15_000), true)
        XCTAssertEqual(wfD.evaluateDigital(atNS: 40_000), false)

        // 非法 CSV 矩阵：空文件、缺列、NaN、非单调时间戳、超量程、非法数字电平、过窄脉宽
        XCTAssertThrowsError(try GeneratorCSVParser.parse("  \n# comment\n", domain: .analog)) { err in
            XCTAssertEqual(err as? GeneratorValidationError, .emptyCSV)
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("0,1000\n10", domain: .analog)) { err in
            guard case .malformedCSVRow = err as? GeneratorValidationError else { return XCTFail("expected malformedCSVRow") }
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("0,NaN", domain: .analog)) { err in
            guard case .malformedCSVRow = err as? GeneratorValidationError else { return XCTFail("expected malformedCSVRow") }
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("0,1000\n10,1500\n10,2000", domain: .analog)) { err in
            guard case .nonMonotonicTimestamp = err as? GeneratorValidationError else { return XCTFail("expected nonMonotonicTimestamp") }
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("0,3500", domain: .analog)) { err in
            guard case .voltageOutOfRange = err as? GeneratorValidationError else { return XCTFail("expected voltageOutOfRange") }
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("0,0\n10,2", domain: .digital)) { err in
            guard case .invalidDigitalLevel = err as? GeneratorValidationError else { return XCTFail("expected invalidDigitalLevel") }
        }
        XCTAssertThrowsError(try GeneratorCSVParser.parse("time_ns,logic\n0,0\n500,1", domain: .digital)) { err in
            guard case .pulseTooNarrow = err as? GeneratorValidationError else { return XCTFail("expected pulseTooNarrow") }
        }
    }

    func testValidationLimitsAndPushPullContention() throws {
        // 超量程与过高频率
        let overVolt = GeneratorAnalogSpec(shape: .sine, offsetMillivolts: 2500, amplitudePeakToPeakMillivolts: 2000, frequencyHz: 100)
        XCTAssertThrowsError(try overVolt.validate()) { err in
            guard case .voltageOutOfRange = err as? GeneratorValidationError else { return XCTFail("expected voltageOutOfRange") }
        }
        let tooFastAnalog = GeneratorAnalogSpec(shape: .sine, offsetMillivolts: 1650, amplitudePeakToPeakMillivolts: 1000, frequencyHz: 80_000)
        XCTAssertThrowsError(try tooFastAnalog.validate()) { err in
            guard case .frequencyTooHigh = err as? GeneratorValidationError else { return XCTFail("expected frequencyTooHigh") }
        }
        let tooFastDigital = GeneratorDigitalBurstSpec(widthNS: 1_000, gapNS: 1_000, pulseCount: 2, driveMode: .pushPull)
        // 500 kHz 恰好合法；缩小到 500 ns 脉宽则同时触发脉宽下限
        try tooFastDigital.validate()
        let tooNarrow = GeneratorDigitalBurstSpec(widthNS: 500, gapNS: 500, pulseCount: 2, driveMode: .pushPull)
        XCTAssertThrowsError(try tooNarrow.validate()) { err in
            guard case .pulseTooNarrow = err as? GeneratorValidationError else { return XCTFail("expected pulseTooNarrow") }
        }

        // 推挽争用拒绝 vs 开漏共享允许
        var engine = VirtualSignalGeneratorEngine()
        engine.registerExternalDriver(pin: "PA1", owner: "TIM2_CH2", driveMode: .pushPull)
        let ppBurst = GeneratorDigitalBurstSpec(widthNS: 10_000, gapNS: 10_000, pulseCount: 2, driveMode: .pushPull)
        XCTAssertThrowsError(try engine.startDigitalBurst(
            channelID: "ch-pa1", pin: "PA1", burst: ppBurst,
            preAttachState: .digital(pin: "PA1", high: false, driveMode: .pushPull, previousOwner: "TIM2_CH2")
        )) { err in
            XCTAssertEqual(err as? GeneratorValidationError, .pushPullContention(pin: "PA1", existingOwner: "TIM2_CH2"))
        }

        // 外部开漏 + 发生器开漏允许共享总线
        engine.registerExternalDriver(pin: "PB7", owner: "I2C1_SDA", driveMode: .openDrain)
        let odBurst = GeneratorDigitalBurstSpec(widthNS: 10_000, gapNS: 10_000, pulseCount: 2, driveMode: .openDrain)
        try engine.startDigitalBurst(
            channelID: "ch-pb7", pin: "PB7", burst: odBurst,
            preAttachState: .digital(pin: "PB7", high: true, driveMode: .openDrain, previousOwner: "I2C1_SDA")
        )
        XCTAssertEqual(engine.channels["ch-pb7"]?.status, .running)
    }

    func testCancelAndStopRestoreStateWithZeroTrailingEvents() throws {
        var engine = VirtualSignalGeneratorEngine()

        // 模拟通道中途取消
        let sine = GeneratorAnalogSpec(shape: .sine, offsetMillivolts: 1650, amplitudePeakToPeakMillivolts: 2000, frequencyHz: 100)
        _ = try engine.startAnalog(
            channelID: "ao-1", pin: "PC0", spec: sine,
            preAttachState: .analog(restoreLevel: 65, millivolts: 2145, wasWaveActive: false),
            sampleStepNS: 100_000
        )
        // 数字通道中途停止
        let dig = GeneratorDigitalBurstSpec(idleHigh: true, widthNS: 50_000, gapNS: 50_000, pulseCount: 20, driveMode: .pushPull)
        try engine.startDigitalBurst(
            channelID: "dig-1", pin: "PA2", burst: dig,
            preAttachState: .digital(pin: "PA2", high: true, driveMode: .pushPull, previousOwner: nil)
        )

        let early = engine.advance(toVirtualTimeNS: 300_000)
        XCTAssertFalse(early.isEmpty)

        let cancelEv = engine.cancel(channelID: "ao-1", atVirtualTimeNS: 350_000)
        let stopEv = engine.stop(channelID: "dig-1", atVirtualTimeNS: 350_000)
        XCTAssertEqual(cancelEv?.isRestoreEvent, true)
        XCTAssertEqual(cancelEv?.millivolts, 2145)
        XCTAssertEqual(stopEv?.isRestoreEvent, true)
        XCTAssertEqual(stopEv?.digitalHigh, true)
        XCTAssertEqual(engine.channels["ao-1"]?.status, .cancelled)
        XCTAssertEqual(engine.channels["dig-1"]?.status, .stopped)

        let countAfterTerminate = engine.emittedEvents.count
        // 继续推进虚拟时间，停止/取消后绝不再产生任何新事件
        let trailing = engine.advance(toVirtualTimeNS: 5_000_000)
        XCTAssertTrue(trailing.isEmpty)
        XCTAssertEqual(engine.emittedEvents.count, countAfterTerminate)
    }
}
