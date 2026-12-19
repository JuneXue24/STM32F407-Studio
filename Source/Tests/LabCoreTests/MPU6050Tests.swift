import XCTest
@testable import LabCore

final class MPU6050Tests: XCTestCase {
    func testAttitudeProjectionAndCodec() {
        let level = MPU6050Codec.gravityFromAttitude(pitchDeg: 0, rollDeg: 0)
        XCTAssertEqual(level.axMG, 0)
        XCTAssertEqual(level.ayMG, 0)
        XCTAssertEqual(level.azMG, 1000)

        let pitch30 = MPU6050Codec.gravityFromAttitude(pitchDeg: 30, rollDeg: 0)
        XCTAssertEqual(pitch30.axMG, -500)
        XCTAssertEqual(pitch30.azMG, 866)

        XCTAssertEqual(MPU6050Codec.encodeAccel(mg: 1000, range: .g2), 16_384)
        XCTAssertEqual(MPU6050Codec.encodeGyro(deciDPS: 1000, range: .dps250), 13_100)
        let rawTemp = MPU6050Codec.encodeTemperature(deciC: 250)
        XCTAssertEqual(MPU6050Codec.decodeTemperatureC(raw: rawTemp), 25.0, accuracy: 0.05)
    }

    func testConfigurationValidation() throws {
        let ok = try MPU6050Configuration(address: 0x69, accelRange: .g8, gyroRange: .dps1000, pitchDeg: -45, intPin: "pb4").checked()
        XCTAssertEqual(ok.address, 0x69)
        XCTAssertEqual(ok.intPin, "PB4")

        XCTAssertThrowsError(try MPU6050Configuration(address: 0x6A).checked())
        XCTAssertThrowsError(try MPU6050Configuration(pitchDeg: 95).checked())
        XCTAssertThrowsError(try MPU6050Configuration(motionThresholdMG: 9000).checked())
    }

    func testFourI2C2SensorsCoexistenceAndConflicts() throws {
        let tmp = ModuleSpec.template(.tmp102)
        let ina = ModuleSpec.template(.ina219)
        let adxl = ModuleSpec.template(.adxl345)
        let mpu1 = ModuleSpec.template(.mpu6050)
        XCTAssertEqual(try WiringValidator.validate([tmp, ina, adxl, mpu1]).count, 4)

        var mpu2 = ModuleSpec.template(.mpu6050)
        mpu2.name = "MPU6050 #2"
        mpu2.mpu6050?.intPin = "PC1"
        XCTAssertThrowsError(try WiringValidator.validate([mpu1, mpu2]))

        mpu2.mpu6050?.address = 0x69
        XCTAssertEqual(try WiringValidator.validate([mpu1, mpu2]).count, 2)

        mpu2.mpu6050?.intPin = "PB4"
        XCTAssertThrowsError(try WiringValidator.validate([mpu1, mpu2]))
    }

    func testSnapshotParsing() throws {
        let snap = try MPU6050Snapshot.parse("-500 0 866 0 0 900 255 30 0 45 2 250 1 41 1 14 3 2")
        XCTAssertEqual(snap.axMG, -500)
        XCTAssertEqual(snap.azMG, 866)
        XCTAssertEqual(snap.gzDeciDPS, 900)
        XCTAssertEqual(snap.pitchDeg, 30)
        XCTAssertEqual(snap.yawDeg, 45)
        XCTAssertTrue(snap.awake)
        XCTAssertTrue(snap.dataReady)
        XCTAssertTrue(snap.motionDetected)
        XCTAssertTrue(snap.intHigh)
        XCTAssertEqual(snap.temperatureText, "25.5 °C")
    }
}
