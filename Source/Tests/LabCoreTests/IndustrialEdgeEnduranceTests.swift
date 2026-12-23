import XCTest
@testable import LabCore

final class IndustrialEdgeEnduranceTests: XCTestCase {
    func testSmokeBaselineFreezesThresholdsFor8hAnd24hEndurance() {
        let smoke = IndustrialEdgeEnduranceRunner.run(tier: .smoke30Min)
        XCTAssertTrue(smoke.passed)
        XCTAssertEqual(smoke.virtualDurationSeconds, 1_800)

        let frozen = IndustrialEdgeEnduranceThresholds.freeze(from: smoke)
        let h8 = IndustrialEdgeEnduranceRunner.run(tier: .endurance8Hour, thresholds: frozen)
        let h24 = IndustrialEdgeEnduranceRunner.run(tier: .endurance24Hour, thresholds: frozen)
        let h24Again = IndustrialEdgeEnduranceRunner.run(tier: .endurance24Hour, thresholds: frozen)
        let host = IndustrialEdgeEnduranceRunner.run(tier: .hostWindowStability)

        XCTAssertTrue(h8.passed)
        XCTAssertTrue(h24.passed)
        XCTAssertTrue(host.passed)
        XCTAssertEqual(h24.virtualDurationSeconds, 86_400)
        XCTAssertGreaterThan(h24.speedupRatio, 1.0)
        XCTAssertEqual(h24.logSegments.count, 9)
        XCTAssertEqual(h24.checkpoints, h24Again.checkpoints)
    }

    func testInjectedFailureCapturesSeedFirstDivergenceEventsAndFirmwareDigest() {
        let smoke = IndustrialEdgeEnduranceRunner.run(tier: .smoke30Min)
        let frozen = IndustrialEdgeEnduranceThresholds.freeze(from: smoke)

        let leak = IndustrialEdgeEnduranceRunner.run(
            tier: .endurance8Hour,
            thresholds: frozen,
            injectedAnomaly: .memoryLeak(atCheckpoint: 10)
        )
        XCTAssertFalse(leak.passed)
        guard let bundle = leak.failureBundle else {
            return XCTFail("失败时必须生成复现包")
        }
        XCTAssertEqual(bundle.seed, IndustrialEdgeEnduranceRunner.defaultSeed)
        XCTAssertEqual(bundle.firmwareSHA256, IndustrialEdgeEnduranceRunner.defaultFirmwareSHA256)
        XCTAssertEqual(bundle.firstDivergenceCheckpoint, 10)
        XCTAssertFalse(bundle.precedingEvents.isEmpty)
        XCTAssertFalse(bundle.followingEvents.isEmpty)
    }
}
