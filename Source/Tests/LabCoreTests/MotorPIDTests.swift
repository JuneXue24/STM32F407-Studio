import XCTest
@testable import LabCore

final class MotorPIDTests: XCTestCase {
    func testEncoderTimerRouteResolvesStandardAndSwappedPairs() {
        let tim3 = MotorEncoderTimerRoute.resolve(pinA: "pb4", pinB: "PB5")
        XCTAssertEqual(tim3, MotorEncoderTimerRoute(timerDevice: "timer3", timerInstance: 3, channelA: 0, channelB: 1))

        let tim3Swapped = MotorEncoderTimerRoute.resolve(pinA: "PB5", pinB: "PB4")
        XCTAssertEqual(tim3Swapped, MotorEncoderTimerRoute(timerDevice: "timer3", timerInstance: 3, channelA: 1, channelB: 0))

        let tim1 = MotorEncoderTimerRoute.resolve(pinA: "PE9", pinB: "PE11")
        XCTAssertEqual(tim1?.timerDevice, "timer1")

        XCTAssertNil(MotorEncoderTimerRoute.resolve(pinA: "PC0", pinB: "PC1"))
    }

    func testStepMetricsComputesOvershootSettlingAndSteadyError() {
        let samples: [MotorPIDSample] = [
            MotorPIDSample(tick: 10, targetDeciRPM: 1500, measuredDeciRPM: 0, dutyPermille: 50),
            MotorPIDSample(tick: 11, targetDeciRPM: 1500, measuredDeciRPM: 900, dutyPermille: 400),
            MotorPIDSample(tick: 12, targetDeciRPM: 1500, measuredDeciRPM: 1680, dutyPermille: 600),
            MotorPIDSample(tick: 13, targetDeciRPM: 1500, measuredDeciRPM: 1520, dutyPermille: 545),
            MotorPIDSample(tick: 14, targetDeciRPM: 1500, measuredDeciRPM: 1500, dutyPermille: 540),
            MotorPIDSample(tick: 15, targetDeciRPM: 1500, measuredDeciRPM: 1500, dutyPermille: 540)
        ]
        let metrics = MotorPIDAnalyzer.analyzeStep(
            samples: samples,
            targetRPM: 150.0,
            periodMS: 10,
            settlingBandRPM: 15.0,
            steadyWindowSamples: 3
        )
        XCTAssertEqual(metrics.sampleCount, 6)
        XCTAssertEqual(metrics.peakRPM, 168.0, accuracy: 0.01)
        XCTAssertEqual(metrics.overshootPercent, 12.0, accuracy: 0.01)
        XCTAssertEqual(metrics.settlingTimeMS, 30)
        XCTAssertLessThan(metrics.steadyStateErrorRPM, 1.0)
        XCTAssertEqual(metrics.finalDutyPermille, 540)
        XCTAssertEqual(metrics.finalDirection, .cw)
    }

    func testLoadDisturbanceCapturesMaxDipAndReverseDirection() {
        let samples: [MotorPIDSample] = [
            MotorPIDSample(tick: 1, targetDeciRPM: 2000, measuredDeciRPM: 2000, dutyPermille: 720),
            MotorPIDSample(tick: 2, targetDeciRPM: 2000, measuredDeciRPM: 1720, dutyPermille: 820),
            MotorPIDSample(tick: 3, targetDeciRPM: 2000, measuredDeciRPM: 1940, dutyPermille: 900),
            MotorPIDSample(tick: 4, targetDeciRPM: 2000, measuredDeciRPM: 1995, dutyPermille: 895)
        ]
        let metrics = MotorPIDAnalyzer.analyzeStep(samples: samples, targetRPM: 200.0, periodMS: 10, settlingBandRPM: 15.0, steadyWindowSamples: 2)
        XCTAssertEqual(metrics.maxDipFromTargetRPM, 28.0, accuracy: 0.01)
        XCTAssertEqual(metrics.settlingTimeMS, 20)

        let reverseSample = MotorPIDSample(tick: 1, targetDeciRPM: -1500, measuredDeciRPM: -1480, dutyPermille: -520)
        XCTAssertEqual(reverseSample.direction, .ccw)
        XCTAssertEqual(MotorPIDSample(tick: 2, targetDeciRPM: 0, measuredDeciRPM: 0, dutyPermille: 0).direction, .brake)
    }
}
