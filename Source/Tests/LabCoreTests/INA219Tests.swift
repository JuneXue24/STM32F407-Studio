import Foundation
import XCTest
@testable import LabCore

final class INA219Tests: XCTestCase {
    func testRegisterMathAndBidirectionalCurrent() {
        // 12.00 V, 500 mA, 100 mΩ, CAL = 4096 (0x1000)
        let shunt = INA219Model.shuntVoltageReg(currentMA: 500, shuntMilliOhm: 100)
        let busCnt = INA219Model.busVoltageCounts(busVoltageMV: 12_000)
        let cur = INA219Model.currentReg(shuntReg: shunt, calibration: 4096)
        let pwr = INA219Model.powerReg(currentReg: cur.value, busCounts: busCnt)
        XCTAssertEqual(shunt, 5000)
        XCTAssertEqual(busCnt, 3000)
        XCTAssertEqual(cur.value, 5000)
        XCTAssertFalse(cur.overflow)
        XCTAssertEqual(pwr.value, 3000)
        XCTAssertEqual(INA219Model.busPowerMW(busVoltageMV: 12_000, currentMA: 500), 6000.0, accuracy: 0.01)

        // 反向电流 -800 mA @ 24 V
        let revShunt = INA219Model.shuntVoltageReg(currentMA: -800, shuntMilliOhm: 100)
        let revCur = INA219Model.currentReg(shuntReg: revShunt, calibration: 4096)
        let revPwr = INA219Model.powerReg(currentReg: revCur.value, busCounts: INA219Model.busVoltageCounts(busVoltageMV: 24_000))
        XCTAssertEqual(revShunt, -8000)
        XCTAssertEqual(revCur.value, -8000)
        XCTAssertEqual(revPwr.value, 9600)

        // 校准寄存器奇数位自动屏蔽为偶数，为 0 时输出 0
        XCTAssertEqual(INA219Model.currentReg(shuntReg: 5000, calibration: 0).value, 0)
    }

    func testConfigurationAndI2C2Coexistence() throws {
        let cfg = try INA219Configuration(address: 0x45, busVoltageMV: 24_000, currentMA: -1200, shuntMilliOhm: 50, calibration: 4097).checked()
        XCTAssertEqual(cfg.calibration, 4096) // bit 0 forced 0

        XCTAssertThrowsError(try INA219Configuration(address: 0x3F).checked())
        XCTAssertThrowsError(try INA219Configuration(address: 0x50).checked())
        XCTAssertThrowsError(try INA219Configuration(busVoltageMV: 33_000).checked())
        XCTAssertThrowsError(try INA219Configuration(shuntMilliOhm: 0).checked())

        // INA219 (0x40) 与 TMP102 (0x48) 共享 PB10/PB11 (I²C2)
        let tmp = ModuleSpec.template(.tmp102)
        var pwr = ModuleSpec.template(.ina219)
        XCTAssertEqual(try WiringValidator.validate([tmp, pwr]).count, 2)

        // 同地址 0x48 应冲突
        pwr.ina219?.address = 0x48
        XCTAssertThrowsError(try WiringValidator.validate([tmp, pwr]))
    }

    func testSnapshotParsing() throws {
        let snap = try INA219Snapshot.parse("12000 500 100 399F 1000 5000 5DC2 5000 3000 0 8 2")
        XCTAssertEqual(snap.busVoltageText, "12.00 V")
        XCTAssertEqual(snap.currentText, "500 mA")
        XCTAssertEqual(snap.powerText, "6.00 W")
        XCTAssertEqual(snap.configRegister, 0x399F)
        XCTAssertEqual(snap.calibrationRegister, 0x1000)
        XCTAssertFalse(snap.mathOverflow)
    }
}
