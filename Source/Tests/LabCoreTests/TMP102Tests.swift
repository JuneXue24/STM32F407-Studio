import Foundation
import XCTest
@testable import LabCore

final class TMP102Tests: XCTestCase {
    func testTemperatureCodec12BitAnd13Bit() {
        // 标准 12 位：+25.0 °C -> 400 counts -> 0x190 << 4 = 0x1900
        let raw25 = TMP102Codec.encodeTemperature(deciC: 250, extended: false)
        XCTAssertEqual(raw25, 0x1900)
        XCTAssertEqual(TMP102Codec.decodeTemperature(raw: raw25, extended: false), 25.0, accuracy: 0.001)

        // 负温 -25.0 °C -> -400 counts (0xE70) << 4 = 0xE700
        let rawNeg25 = TMP102Codec.encodeTemperature(deciC: -250, extended: false)
        XCTAssertEqual(rawNeg25, 0xE700)
        XCTAssertEqual(TMP102Codec.decodeTemperature(raw: rawNeg25, extended: false), -25.0, accuracy: 0.001)

        // 13 位扩展模式：+150.0 °C -> 2400 counts (0x960) << 3 | 1 = 0x4B01
        let raw150 = TMP102Codec.encodeTemperature(deciC: 1500, extended: true)
        XCTAssertEqual(raw150, 0x4B01)
        XCTAssertEqual(TMP102Codec.decodeTemperature(raw: raw150, extended: true), 150.0, accuracy: 0.001)

        // 13 位负温：-55.0 °C -> -880 counts
        let rawNeg55 = TMP102Codec.encodeTemperature(deciC: -550, extended: true)
        XCTAssertEqual(rawNeg55 & 0x0001, 0x0001)
        XCTAssertEqual(TMP102Codec.decodeTemperature(raw: rawNeg55, extended: true), -55.0, accuracy: 0.001)
    }

    func testConfigurationValidation() throws {
        let valid = try TMP102Configuration(address: 0x49, temperatureDeciC: -125, lowThresholdDeciC: 100, highThresholdDeciC: 350, extendedMode: true, alertActiveHigh: true, alertPin: "pb5").checked()
        XCTAssertEqual(valid.alertPin, "PB5")
        XCTAssertEqual(valid.address, 0x49)

        XCTAssertThrowsError(try TMP102Configuration(address: 0x47).checked())
        XCTAssertThrowsError(try TMP102Configuration(address: 0x4C).checked())
        XCTAssertThrowsError(try TMP102Configuration(temperatureDeciC: -600).checked())
        XCTAssertThrowsError(try TMP102Configuration(temperatureDeciC: 1550).checked())
        XCTAssertThrowsError(try TMP102Configuration(lowThresholdDeciC: 400, highThresholdDeciC: 400).checked())
        XCTAssertThrowsError(try TMP102Configuration(alertPin: "PF1").checked())
    }

    func testMultiTMP102BusSharingAndAddressConflict() throws {
        let t1 = ModuleSpec.template(.tmp102)
        var t2 = ModuleSpec.template(.tmp102)
        t2.name = "TMP102 #2"
        t2.tmp102?.address = 0x48
        t2.tmp102?.alertPin = "PB5"
        // 相同 I²C2 地址应被拒绝
        XCTAssertThrowsError(try WiringValidator.validate([t1, t2]))

        // 不同地址 + 不同 ALERT 引脚应允许共享 PB10/PB11 (I²C2)
        t2.tmp102?.address = 0x49
        let checked = try WiringValidator.validate([t1, t2])
        XCTAssertEqual(checked.count, 2)

        // 相同 ALERT 引脚应被拒绝
        t2.tmp102?.alertPin = "PE1"
        XCTAssertThrowsError(try WiringValidator.validate([t1, t2]))
    }

    func testSnapshotParsing() throws {
        let snap = try TMP102Snapshot.parse("425 300 400 6080 1 0 0 0 12 3 2")
        XCTAssertEqual(snap.temperatureDeciC, 425)
        XCTAssertEqual(snap.temperatureText, "42.5 °C")
        XCTAssertEqual(snap.configRegister, 0x6080)
        XCTAssertTrue(snap.alertActive)
        XCTAssertFalse(snap.alertPinHigh)
        XCTAssertEqual(snap.readCount, 12)
        XCTAssertEqual(snap.writeCount, 3)
        XCTAssertEqual(snap.alertTransitions, 2)
    }
}
