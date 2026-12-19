import Foundation
import XCTest
@testable import LabCore

final class DCMotorTests: XCTestCase {
    func testElectroMechanicalModel() {
        XCTAssertEqual(DCMotorModel.stallCurrentMA(ratedVoltageMV: 12_000, armatureResistanceMilliOhm: 4_000), 3_000)

        let noLoad = DCMotorModel.steadyStateRPM(appliedMV: 12_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                                 stallTorqueMilliNm: 500, loadTorqueMilliNm: 0, stalled: false)
        XCTAssertEqual(noLoad, 330.0, accuracy: 0.01)

        let halfLoad = DCMotorModel.steadyStateRPM(appliedMV: 12_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                                   stallTorqueMilliNm: 500, loadTorqueMilliNm: 250, stalled: false)
        XCTAssertEqual(halfLoad, 165.0, accuracy: 0.01)

        let revHalf = DCMotorModel.steadyStateRPM(appliedMV: -6_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                                  stallTorqueMilliNm: 500, loadTorqueMilliNm: 0, stalled: false)
        XCTAssertEqual(revHalf, -165.0, accuracy: 0.01)

        let jammed = DCMotorModel.steadyStateRPM(appliedMV: 12_000, ratedVoltageMV: 12_000, noLoadRPM: 330,
                                                 stallTorqueMilliNm: 500, loadTorqueMilliNm: 0, stalled: true)
        XCTAssertEqual(jammed, 0.0)

        // One time constant τ_m reaches ~63.2% of target speed
        let oneTau = DCMotorModel.stepRPM(currentRPM: 0, targetRPM: 330, dtMS: 120, timeConstantMS: 120)
        XCTAssertEqual(oneTau, 330.0 * (1.0 - exp(-1.0)), accuracy: 0.2)

        // Startup inrush at rpm=0 vs running current with back-EMF
        let inrush = DCMotorModel.armatureCurrentMA(appliedMV: 12_000, backEmfMV: 0, armatureResistanceMilliOhm: 4_000, driverMode: .cw)
        XCTAssertEqual(inrush, 3_000)
        let emf = DCMotorModel.backEmfMV(outputRPM: 300, ratedVoltageMV: 12_000, noLoadRPM: 330)
        let runningCur = DCMotorModel.armatureCurrentMA(appliedMV: 12_000, backEmfMV: emf, armatureResistanceMilliOhm: 4_000, driverMode: .cw)
        XCTAssertLessThan(runningCur, 400)
    }

    func testWiringValidation() throws {
        let motorA = ModuleSpec.template(.dcGearedMotor)
        XCTAssertThrowsError(try WiringValidator.validate([motorA]))

        let driver = ModuleSpec.template(.tb6612fng)
        var motorADup = ModuleSpec.template(.dcGearedMotor)
        motorADup.name = "电机 A 副本"
        XCTAssertThrowsError(try WiringValidator.validate([driver, motorA, motorADup]))

        var motorB = ModuleSpec.template(.dcGearedMotor)
        motorB.name = "右轮直流减速电机"
        motorB.dcMotor?.channel = .channelB
        XCTAssertEqual(try WiringValidator.validate([driver, motorA, motorB]).count, 3)
    }

    func testSnapshotParsing() throws {
        let snap = try DCMotorSnapshot.parse("0 cw 12000 10909 2970 8910 273 3000 50 1555 3276 0 running 1250 4")
        XCTAssertEqual(snap.channel, .channelA)
        XCTAssertEqual(snap.driverMode, .cw)
        XCTAssertEqual(snap.outputRPM, 297.0, accuracy: 0.01)
        XCTAssertEqual(snap.rotorRPM, 8910)
        XCTAssertEqual(snap.peakInrushMA, 3000)
        XCTAssertEqual(snap.phase, .running)
        XCTAssertEqual(snap.revolutionsMilli, 1250)
        XCTAssertEqual(snap.updates, 4)
    }
}
