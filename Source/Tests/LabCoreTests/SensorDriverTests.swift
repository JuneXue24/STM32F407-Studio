import XCTest
@testable import LabCore

final class SensorDriverTests: XCTestCase {
    func testConversionTableCoversAllSixSensors() {
        let sensors = Set(SensorConversionTable.entries.map(\.sensor))
        XCTAssertEqual(sensors, Set(["TMP102", "INA219", "ADXL345", "MPU6050", "INA180", "VoltageDivider"]))
        XCTAssertEqual(Set(SensorConversionTable.entries.map(\.id)).count, SensorConversionTable.entries.count)
    }

    func testByteOrderSignAndSaturationSpecs() {
        let tmp12 = SensorConversionTable.entry(id: "tmp102.temp12")
        XCTAssertEqual(tmp12?.byteOrder, .bigEndian)
        XCTAssertEqual(tmp12?.signFormat, .twoComplement12)
        XCTAssertEqual(tmp12?.saturationMaxRaw, 2047)
        XCTAssertEqual(tmp12?.quantizationStep, 0.0625)

        let adxl = SensorConversionTable.entry(id: "adxl345.accel_2g_full")
        XCTAssertEqual(adxl?.byteOrder, .littleEndian)
        XCTAssertEqual(adxl?.saturationMinRaw, -512)
        XCTAssertEqual(adxl?.saturationMaxRaw, 511)

        let mpu = SensorConversionTable.entry(id: "mpu6050.accel_4g")
        XCTAssertEqual(mpu?.byteOrder, .bigEndian)
        XCTAssertEqual(mpu?.signFormat, .twoComplement16)

        let ina180 = SensorConversionTable.entry(id: "ina180.current_a1_100mohm")
        XCTAssertEqual(ina180?.byteOrder, .adc12BitUnsigned)
        XCTAssertEqual(ina180?.saturationMaxRaw, 4095)
    }

    func testQuantizationStepToleranceBoundary() {
        let pass = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: -25.5625, expected: -25.5, stepMultiplier: 1.0)
        XCTAssertTrue(pass.passed)

        let fail = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: -25.3, expected: -25.5, stepMultiplier: 1.0)
        XCTAssertFalse(fail.passed)

        let vdivStep = SensorConversionTable.voltageDividerInputStepMV(r1Ohm: 30_000, r2Ohm: 7_500, vrefMV: 3300)
        XCTAssertEqual(vdivStep, 3300.0 / 4095.0 * 5.0, accuracy: 1e-6)

        let inaStep = SensorConversionTable.ina180CurrentStepMA(gain: 20, shuntMilliOhm: 100, vrefMV: 3300)
        XCTAssertEqual(inaStep, 3300.0 / 4095.0 / 2.0, accuracy: 1e-6)
    }
}
