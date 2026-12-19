import XCTest
@testable import LabCore

final class ModbusSlaveTests: XCTestCase {
    func testCRC16StandardVector() {
        let req = Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02])
        XCTAssertEqual(ModbusCRC16.compute(req), 0x0BC4)
        let full = ModbusCRC16.append(to: req)
        XCTAssertEqual(full, Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0xC4, 0x0B]))
        XCTAssertTrue(ModbusCRC16.verify(full))
        var bad = full
        bad[bad.count - 1] ^= 0x01
        XCTAssertFalse(ModbusCRC16.verify(bad))
    }

    func testConfigurationAndWiringValidation() throws {
        let valid = try ModbusSlaveConfiguration(uart: 2, slaveAddress: 1, temperatureDeciC: -125, humidityDeciRH: 680, responseDelayUS: 500).checked()
        XCTAssertEqual(valid.temperatureDeciC, -125)
        XCTAssertThrowsError(try ModbusSlaveConfiguration(slaveAddress: 0).checked())
        XCTAssertThrowsError(try ModbusSlaveConfiguration(slaveAddress: 248).checked())
        XCTAssertThrowsError(try ModbusSlaveConfiguration(temperatureDeciC: -500).checked())
        XCTAssertThrowsError(try ModbusSlaveConfiguration(humidityDeciRH: 1001).checked())
        XCTAssertThrowsError(try ModbusSlaveConfiguration(registers: [16: 1]).checked())

        let slave1 = ModuleSpec.template(.modbusTempHumidity)
        // Missing RS485 transceiver on USART2 must fail
        XCTAssertThrowsError(try WiringValidator.validate([slave1]))

        let transceiver = ModuleSpec.template(.rs485)
        XCTAssertEqual(try WiringValidator.validate([transceiver, slave1]).count, 2)

        // Duplicate slave address on same bus must fail
        var slaveDup = ModuleSpec.template(.modbusTempHumidity)
        slaveDup.name = "变送器 #2"
        XCTAssertThrowsError(try WiringValidator.validate([transceiver, slave1, slaveDup]))

        // Distinct slave addresses on same RS485 bus must succeed
        slaveDup.modbusSlave?.slaveAddress = 2
        XCTAssertEqual(try WiringValidator.validate([transceiver, slave1, slaveDup]).count, 3)
    }

    func testModuleFileRoundTripAndSnapshotParsing() throws {
        var mod = ModuleSpec.template(.modbusTempHumidity)
        mod.modbusSlave = ModbusSlaveConfiguration(uart: 2, slaveAddress: 3, temperatureDeciC: -55, humidityDeciRH: 420, responseDelayUS: 800, registers: [6: 0x1234])
        let data = try JSONEncoder().encode(ModuleFile(modules: [mod]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: data)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.modules[0].modbusSlave, mod.modbusSlave)

        let raw = "1 -55 420 2 2 1 0 01A4,FFC9,0001,0006,0000,0000,1234,0000,0000,0000,0000,0000,0000,0000,0000,0000|1 500000 REQ_FC 3|2 900000 RESP 9"
        let snap = try ModbusSlaveSnapshot.parse(raw)
        XCTAssertEqual(snap.slaveAddress, 1)
        XCTAssertEqual(snap.temperatureDeciC, -55)
        XCTAssertEqual(snap.humidityDeciRH, 420)
        XCTAssertEqual(snap.temperatureText, "-5.5 °C")
        XCTAssertEqual(snap.humidityText, "42.0 %RH")
        XCTAssertEqual(snap.registers[6], 0x1234)
        XCTAssertEqual(snap.events.count, 2)
    }
}
