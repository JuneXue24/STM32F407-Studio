import XCTest
@testable import LabCore

final class MotorBenchTests: XCTestCase {
    func testPIDThermalAndVibrationModel() {
        var pid = MotorBenchModel.PIDState()
        let u1 = MotorBenchModel.stepPID(targetRPM: 200, measuredRPM: 0, dtSec: 0.01,
                                         kpMilli: 4_000, kiMilli: 8_000, kdMilli: 50, state: &pid)
        XCTAssertGreaterThan(u1, 500)
        XCTAssertLessThanOrEqual(u1, 1000)

        let nextTemp = MotorBenchModel.stepTemperatureC(currentTempC: 25.0, ambientTempC: 25.0,
                                                        currentMA: 2_000, outputRPM: 0,
                                                        thermalResistanceCPerW: 12.0, thermalTauSec: 15.0, dtSec: 5.0)
        XCTAssertGreaterThan(nextTemp, 60.0)

        let normalVib = MotorBenchModel.estimateVibration(outputRPM: 300, baseGainMG: 400, imbalanceFault: false)
        let faultVib = MotorBenchModel.estimateVibration(outputRPM: 300, baseGainMG: 400, imbalanceFault: true)
        XCTAssertEqual(normalVib.amplitudeMG, 400)
        XCTAssertEqual(normalVib.freqHz, 50)
        XCTAssertEqual(faultVib.amplitudeMG, 1000)
    }

    func testConfigurationAndWiringValidation() throws {
        XCTAssertThrowsError(try MotorBenchConfiguration(targetRPM: 800).checked())
        XCTAssertThrowsError(try MotorBenchConfiguration(overtempThresholdDeciC: 200, ambientDeciC: 250).checked())

        let tb = ModuleSpec.template(.tb6612fng)
        let motorA = ModuleSpec.template(.dcGearedMotor)
        let benchA = ModuleSpec.template(.motorBench)
        XCTAssertThrowsError(try WiringValidator.validate([tb, benchA]))
        XCTAssertEqual(try WiringValidator.validate([tb, motorA, benchA]).count, 3)

        var benchADup = ModuleSpec.template(.motorBench)
        benchADup.name = "综合台副本"
        XCTAssertThrowsError(try WiringValidator.validate([tb, motorA, benchA, benchADup]))
    }

    func testSnapshotParsing() throws {
        let snap = try MotorBenchSnapshot.parse("0 1 2000 1985 680 420 465 390 33 0 0 0 0 none 12")
        XCTAssertEqual(snap.channel, .channelA)
        XCTAssertTrue(snap.pidEnabled)
        XCTAssertEqual(snap.targetRPM, 200.0, accuracy: 0.01)
        XCTAssertEqual(snap.measuredRPM, 198.5, accuracy: 0.01)
        XCTAssertEqual(snap.temperatureText, "46.5 °C")
        XCTAssertEqual(snap.faultReason, .none)
        XCTAssertEqual(snap.updates, 12)
    }
}
