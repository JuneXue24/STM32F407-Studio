import XCTest
@testable import LabCore

final class TB6612Tests: XCTestCase {
    func testTruthTableAndEffectiveVoltage() {
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: false, in1: true, in2: false, dutyPermille: 800), .standby)
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: false, dutyPermille: 750), .cw)
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: true, in1: false, in2: true, dutyPermille: 500), .ccw)
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: false, dutyPermille: 0), .brake)
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: true, in1: true, in2: true, dutyPermille: 900), .brake)
        XCTAssertEqual(TB6612Model.evaluateMode(stbyHigh: true, in1: false, in2: false, dutyPermille: 900), .stop)

        XCTAssertEqual(TB6612Model.effectiveVoltageMV(mode: .cw, dutyPermille: 750, supplyMV: 12_000), 9000)
        XCTAssertEqual(TB6612Model.effectiveVoltageMV(mode: .ccw, dutyPermille: 500, supplyMV: 12_000), -6000)
        XCTAssertEqual(TB6612Model.effectiveVoltageMV(mode: .brake, dutyPermille: 800, supplyMV: 12_000), 0)
        XCTAssertEqual(TB6612Model.effectiveVoltageMV(mode: .standby, dutyPermille: 800, supplyMV: 12_000), 0)
    }

    func testConfigValidationAndCoexistence() throws {
        XCTAssertThrowsError(try TB6612Configuration(supplyMV: 1000).checked())
        XCTAssertThrowsError(try TB6612Configuration(supplyMV: 20_000).checked())
        XCTAssertThrowsError(try TB6612Configuration(pwmaPin: "PD12", ain1Pin: "PD12").checked())

        let noStby = try TB6612Configuration(stbyPin: "").checked()
        XCTAssertEqual(noStby.stbyPin, "")

        let tb = ModuleSpec.template(.tb6612fng)
        let vdiv = ModuleSpec.template(.voltageDivider)
        let ina180 = ModuleSpec.template(.ina180)
        let tmp = ModuleSpec.template(.tmp102)
        let mpu = ModuleSpec.template(.mpu6050)
        let validated = try WiringValidator.validate([tb, vdiv, ina180, tmp, mpu])
        XCTAssertEqual(validated.count, 5)
    }

    func testSnapshotParsing() throws {
        let snap = try TB6612Snapshot.parse("12000 1 cw 750 20000 9000 0 ccw 500 20000 -6000 1 4")
        XCTAssertEqual(snap.supplyMV, 12_000)
        XCTAssertTrue(snap.standbyActive)
        XCTAssertEqual(snap.channelA.mode, .cw)
        XCTAssertEqual(snap.channelA.effectiveMV, 9000)
        XCTAssertFalse(snap.channelA.overridden)
        XCTAssertEqual(snap.channelB.mode, .ccw)
        XCTAssertEqual(snap.channelB.effectiveMV, -6000)
        XCTAssertTrue(snap.channelB.overridden)
        XCTAssertEqual(snap.updates, 4)

        XCTAssertThrowsError(try TB6612Snapshot.parse("invalid"))
    }
}
