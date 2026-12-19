import XCTest
@testable import LabCore

final class DCPowerSupplyTests: XCTestCase {
    func testCVCCAndOCPModel() {
        let cv = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 2_000, demandCurrentMA: 500,
                                             outputEnabled: true, ocpEnabled: false, ocpTripped: false)
        XCTAssertEqual(cv.mode, .cv)
        XCTAssertEqual(cv.actualVoltageMV, 12_000)
        XCTAssertEqual(cv.actualCurrentMA, 500)
        XCTAssertEqual(cv.powerMW, 6_000)

        let cc = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 1_000, demandCurrentMA: 2_000,
                                             outputEnabled: true, ocpEnabled: false, ocpTripped: false)
        XCTAssertEqual(cc.mode, .cc)
        XCTAssertEqual(cc.actualVoltageMV, 6_000)
        XCTAssertEqual(cc.actualCurrentMA, 1_000)
        XCTAssertEqual(cc.powerMW, 6_000)

        let ocp = DCPowerSupplyModel.evaluate(setVoltageMV: 12_000, currentLimitMA: 1_000, demandCurrentMA: 2_000,
                                              outputEnabled: true, ocpEnabled: true, ocpTripped: false)
        XCTAssertEqual(ocp.mode, .ocp)
        XCTAssertEqual(ocp.actualVoltageMV, 0)
        XCTAssertEqual(ocp.actualCurrentMA, 0)

        let energy = DCPowerSupplyModel.energyIncrementMicroWh(powerMW: 12_000, dtMS: 1_000)
        XCTAssertEqual(energy, 3_333.333, accuracy: 0.5)
    }

    func testConfigurationAndWiringValidation() throws {
        XCTAssertThrowsError(try DCPowerSupplyConfiguration(setVoltageMV: 35_000).checked())
        XCTAssertThrowsError(try DCPowerSupplyConfiguration(currentLimitMA: 10).checked())

        let psu1 = ModuleSpec.template(.dcPowerSupply)
        var psu2 = ModuleSpec.template(.dcPowerSupply)
        psu2.name = "第二路可调电源"
        XCTAssertEqual(try WiringValidator.validate([psu1]).count, 1)
        XCTAssertThrowsError(try WiringValidator.validate([psu1, psu2]))
    }

    func testSnapshotParsing() throws {
        let snap = try DCPowerSupplySnapshot.parse("12000 6000 1000 1000 1500 500 6000 2000 12000 33 cc 1 0 5")
        XCTAssertEqual(snap.mode, .cc)
        XCTAssertEqual(snap.actualVoltageText, "6.00 V")
        XCTAssertEqual(snap.actualCurrentText, "1.000 A")
        XCTAssertEqual(snap.powerText, "6.00 W")
        XCTAssertEqual(snap.energyText, "3.3 mWh")
        XCTAssertTrue(snap.outputEnabled)
        XCTAssertFalse(snap.ocpEnabled)
        XCTAssertEqual(snap.updates, 5)
    }
}
