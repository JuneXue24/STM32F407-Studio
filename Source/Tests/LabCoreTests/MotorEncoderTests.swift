import Foundation
import XCTest
@testable import LabCore

final class MotorEncoderTests: XCTestCase {
    func testQuadratureAndSpeedMath() {
        let ppr = MotorEncoderModel.effectivePPR(pulsesPerRev: 11, gearRatio: 30, mountedOnRotor: true)
        XCTAssertEqual(ppr, 330)
        XCTAssertEqual(MotorEncoderModel.countsPerOutputRev(kind: .abQuadrature, effectivePPR: ppr), 1320)
        XCTAssertEqual(MotorEncoderModel.countsPerOutputRev(kind: .hallSingle, effectivePPR: ppr), 330)

        let freq = MotorEncoderModel.pulseFrequencyHz(outputRPM: 300.0, effectivePPR: 330)
        XCTAssertEqual(freq, 1650.0, accuracy: 0.01)

        // 132 counts in 20 ms at 1320 counts/rev = 0.1 rev / 0.02 s = 5 rev/s = 300 RPM
        let rpm = MotorEncoderModel.rpmFromCounts(deltaCounts: 132, dtMS: 20.0, countsPerRev: 1320)
        XCTAssertEqual(rpm, 300.0, accuracy: 0.01)

        // Gray code CW sequence 0->1->2->3->0
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 0, to: 1), 1)
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 1, to: 2), 1)
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 3, to: 0), 1)
        // CCW sequence 0->3->2->1->0
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 0, to: 3), -1)
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 2, to: 1), -1)
        // Invalid 2-bit jump
        XCTAssertEqual(MotorEncoderModel.decodeQuadratureStep(from: 0, to: 2), 0)
    }

    func testWiringValidation() throws {
        let enc = ModuleSpec.template(.motorEncoder)
        XCTAssertThrowsError(try WiringValidator.validate([enc]))

        let driver = ModuleSpec.template(.tb6612fng)
        let motorA = ModuleSpec.template(.dcGearedMotor)
        XCTAssertEqual(try WiringValidator.validate([driver, motorA, enc]).count, 3)

        var encDup = ModuleSpec.template(.motorEncoder)
        encDup.name = "编码器 A 副本"
        encDup.motorEncoder?.pinA = "PC0"
        encDup.motorEncoder?.pinB = "PC1"
        XCTAssertThrowsError(try WiringValidator.validate([driver, motorA, enc, encDup]))

        // Single-channel Hall sensor allows empty B pin and occupies only 1 GPIO
        var hall = ModuleSpec.template(.motorEncoder)
        hall.name = "单路霍尔测速"
        hall.motorEncoder = MotorEncoderConfiguration(channel: .channelB, sensorKind: .hallSingle, pinA: "PC0", pinB: "", pulsesPerRev: 12, mountedOnRotor: false)
        var motorB = ModuleSpec.template(.dcGearedMotor)
        motorB.name = "电机 B"
        motorB.dcMotor?.channel = .channelB
        let validated = try WiringValidator.validate([driver, motorA, motorB, enc, hall])
        XCTAssertEqual(validated.count, 5)
        XCTAssertEqual(hall.assignments.count, 1)
    }

    func testSnapshotParsing() throws {
        let snap = try MotorEncoderSnapshot.parse("0 abQuadrature 1 0 0 cw 1320 1 1650 3000 330 3000 12")
        XCTAssertEqual(snap.channel, .channelA)
        XCTAssertEqual(snap.sensorKind, .abQuadrature)
        XCTAssertTrue(snap.aHigh)
        XCTAssertFalse(snap.bHigh)
        XCTAssertEqual(snap.direction, .cw)
        XCTAssertEqual(snap.signedCount, 1320)
        XCTAssertEqual(snap.indexCount, 1)
        XCTAssertEqual(snap.frequencyHz, 1650)
        XCTAssertEqual(snap.measuredRPM, 300.0, accuracy: 0.01)
    }
}
