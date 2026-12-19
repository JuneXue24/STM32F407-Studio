import Foundation
import XCTest
@testable import LabCore

final class INA180Tests: XCTestCase {
    func testGainPhysicsAndSaturation() {
        // INA180A1 (20 V/V), 100 mΩ, 500 mA -> V_shunt = 50 mV -> V_out = 1000 mV -> ADC12 = 1241
        XCTAssertEqual(INA180Model.shuntMicrovolts(currentMA: 500, shuntMilliOhm: 100), 50_000)
        XCTAssertEqual(INA180Model.outputMV(currentMA: 500, shuntMilliOhm: 100, gain: .a1, vrefMV: 3300), 1000)
        XCTAssertEqual(INA180Model.adcRaw12Bit(outputMV: 1000, vrefMV: 3300), 1241)
        XCTAssertFalse(INA180Model.isSaturated(currentMA: 500, shuntMilliOhm: 100, gain: .a1, vrefMV: 3300))
        XCTAssertEqual(INA180Model.maxLinearCurrentMA(shuntMilliOhm: 100, gain: .a1, vrefMV: 3300), 1650)

        // INA180A4 (200 V/V), 10 mΩ, 1500 mA -> V_shunt = 15 mV -> V_out = 3000 mV
        XCTAssertEqual(INA180Model.outputMV(currentMA: 1500, shuntMilliOhm: 10, gain: .a4, vrefMV: 3300), 3000)
        // 饱和钳位：2000 mA * 10 mΩ * 200 = 4000 mV -> 3300 mV / 4095
        XCTAssertTrue(INA180Model.isSaturated(currentMA: 2000, shuntMilliOhm: 10, gain: .a4, vrefMV: 3300))
        XCTAssertEqual(INA180Model.outputMV(currentMA: 2000, shuntMilliOhm: 10, gain: .a4, vrefMV: 3300), 3300)
        XCTAssertEqual(INA180Model.adcRaw12Bit(outputMV: 3300, vrefMV: 3300), 4095)

        // 采样电阻功耗：I = 2 A, R = 0.1 Ω -> P = 400 mW
        XCTAssertEqual(INA180Model.shuntPowerMW(currentMA: 2000, shuntMilliOhm: 100), 400.0, accuracy: 0.01)
    }

    func testConfigurationAndWiringValidation() throws {
        let valid = try INA180Configuration(outputPin: "pa4", gain: .a3, shuntMilliOhm: 50, currentMA: 400, vrefMV: 3300).checked()
        XCTAssertEqual(valid.outputPin, "PA4")

        // 非 ADC1 引脚应拒绝
        XCTAssertThrowsError(try INA180Configuration(outputPin: "PE1").checked())
        XCTAssertThrowsError(try INA180Configuration(shuntMilliOhm: 0).checked())
        XCTAssertThrowsError(try INA180Configuration(currentMA: -10).checked())
        XCTAssertThrowsError(try INA180Configuration(vrefMV: 1200).checked())

        // 板载存储占用模拟引脚 PA5 应拒绝
        var mod = ModuleSpec.template(.ina180)
        mod.ina180?.outputPin = "PA5"
        XCTAssertThrowsError(try WiringValidator.validate([mod]))

        // 空闲 PA4 应通过；与另一模块冲突 PA4 应拒绝
        mod.ina180?.outputPin = "PA4"
        XCTAssertEqual(try WiringValidator.validate([mod]).count, 1)
        var mod2 = ModuleSpec.template(.ina180)
        mod2.name = "INA180 #2"
        XCTAssertThrowsError(try WiringValidator.validate([mod, mod2]))
    }

    func testSnapshotParsing() throws {
        let snap = try INA180Snapshot.parse("1200 50 100 3300 120000 3300 4095 1 4")
        XCTAssertEqual(snap.currentMA, 1200)
        XCTAssertEqual(snap.currentText, "1.200 A")
        XCTAssertEqual(snap.gain, .a2)
        XCTAssertEqual(snap.shuntVoltageText, "120.00 mV")
        XCTAssertTrue(snap.saturated)
        XCTAssertEqual(snap.adcRaw, 4095)
        XCTAssertEqual(snap.updates, 4)
    }
}
