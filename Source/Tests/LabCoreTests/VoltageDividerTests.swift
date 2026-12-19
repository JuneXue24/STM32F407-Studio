import XCTest
@testable import LabCore

final class VoltageDividerTests: XCTestCase {
    func testFiveToOneDividerMathAndADC() {
        XCTAssertEqual(VoltageDividerModel.attenuationRatio(r1Ohm: 30_000, r2Ohm: 7_500), 0.2, accuracy: 1e-6)
        XCTAssertEqual(VoltageDividerModel.scaleFactor(r1Ohm: 30_000, r2Ohm: 7_500), 5.0, accuracy: 1e-6)
        XCTAssertEqual(VoltageDividerModel.outputMV(inputVoltageMV: 12_000, r1Ohm: 30_000, r2Ohm: 7_500), 2400)
        XCTAssertEqual(VoltageDividerModel.adcRaw12Bit(outputMV: 2400), 2978)
        XCTAssertEqual(VoltageDividerModel.dividerCurrentUA(inputVoltageMV: 12_000, r1Ohm: 30_000, r2Ohm: 7_500), 320)
        XCTAssertEqual(VoltageDividerModel.theveninImpedanceOhm(r1Ohm: 30_000, r2Ohm: 7_500), 6000)
        XCTAssertEqual(VoltageDividerModel.maxLinearInputMV(r1Ohm: 30_000, r2Ohm: 7_500), 16_500)
        XCTAssertFalse(VoltageDividerModel.isOverVoltage(inputVoltageMV: 12_000, r1Ohm: 30_000, r2Ohm: 7_500))
    }

    func testOverVoltageClamping() {
        XCTAssertTrue(VoltageDividerModel.isOverVoltage(inputVoltageMV: 24_000, r1Ohm: 30_000, r2Ohm: 7_500))
        XCTAssertEqual(VoltageDividerModel.outputMV(inputVoltageMV: 24_000, r1Ohm: 30_000, r2Ohm: 7_500), 3300)
        XCTAssertEqual(VoltageDividerModel.adcRaw12Bit(outputMV: 3300), 4095)
    }

    func testConfigValidationAndCoexistence() throws {
        XCTAssertThrowsError(try VoltageDividerConfiguration(outputPin: "PD4").checked())
        XCTAssertThrowsError(try VoltageDividerConfiguration(r1Ohm: 99).checked())
        XCTAssertThrowsError(try VoltageDividerConfiguration(r2Ohm: 20_000_000).checked())
        XCTAssertThrowsError(try VoltageDividerConfiguration(inputVoltageMV: 120_000).checked())

        var badBoardPin = ModuleSpec.template(.voltageDivider)
        badBoardPin.voltageDivider?.outputPin = "PA5"
        XCTAssertThrowsError(try WiringValidator.validate([badBoardPin]))

        let divider = ModuleSpec.template(.voltageDivider)
        let ina180 = ModuleSpec.template(.ina180)
        let validated = try WiringValidator.validate([divider, ina180])
        XCTAssertEqual(validated.count, 2)
    }

    func testSnapshotParsing() throws {
        let snap = try VoltageDividerSnapshot.parse("24000 90000 10000 3300 2400 2978 240 9000 0 4")
        XCTAssertEqual(snap.inputVoltageMV, 24_000)
        XCTAssertEqual(snap.r1Ohm, 90_000)
        XCTAssertEqual(snap.r2Ohm, 10_000)
        XCTAssertEqual(snap.outputMV, 2400)
        XCTAssertEqual(snap.adcRaw, 2978)
        XCTAssertEqual(snap.dividerCurrentUA, 240)
        XCTAssertEqual(snap.theveninOhm, 9000)
        XCTAssertFalse(snap.overVoltage)
        XCTAssertEqual(snap.updates, 4)

        XCTAssertThrowsError(try VoltageDividerSnapshot.parse("bad"))
    }
}
