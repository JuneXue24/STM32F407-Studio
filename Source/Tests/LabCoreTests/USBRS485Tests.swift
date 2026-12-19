import Foundation
import LabCore
import XCTest

final class USBRS485Tests: XCTestCase {
    func testConfigurationValidation() throws {
        let valid = try USBRS485Configuration(
            uart: 2,
            baudRate: 115200,
            responseTimeoutUS: 20000,
            faultMode: .crc,
            faultOneShot: true,
            faultDelayUS: 5000,
            faultNoiseByte: 0xAA
        ).checked()
        XCTAssertEqual(valid.uart, 2)
        XCTAssertEqual(valid.faultMode, .crc)
        XCTAssertEqual(valid.faultNoiseByte, 0xAA)

        XCTAssertThrowsError(try USBRS485Configuration(uart: 3).checked())
        XCTAssertThrowsError(try USBRS485Configuration(baudRate: 12345).checked())
        XCTAssertThrowsError(try USBRS485Configuration(responseTimeoutUS: 100).checked())
        XCTAssertThrowsError(try USBRS485Configuration(faultDelayUS: 10).checked())
        XCTAssertThrowsError(try USBRS485Configuration(faultNoiseByte: 300).checked())
    }

    func testModbusMasterFrameBuilder() throws {
        let fc03 = try ModbusMasterFrameBuilder.readHoldingRegisters(slave: 1, start: 0, count: 2)
        XCTAssertEqual(fc03, Data([0x01, 0x03, 0x00, 0x00, 0x00, 0x02, 0xC4, 0x0B]))
        XCTAssertTrue(ModbusCRC16.verify(fc03))

        let fc06 = try ModbusMasterFrameBuilder.writeSingleRegister(slave: 2, address: 6, value: 0x1234)
        XCTAssertEqual(fc06.count, 8)
        XCTAssertTrue(ModbusCRC16.verify(fc06))

        let fc10 = try ModbusMasterFrameBuilder.writeMultipleRegisters(slave: 1, start: 6, values: [0x1122, 0x3344])
        XCTAssertEqual(fc10.count, 13)
        XCTAssertTrue(ModbusCRC16.verify(fc10))

        XCTAssertThrowsError(try ModbusMasterFrameBuilder.readHoldingRegisters(slave: 0, start: 0, count: 2))
        XCTAssertThrowsError(try ModbusMasterFrameBuilder.writeMultipleRegisters(slave: 1, start: 0, values: []))
    }

    func testWiringValidatorMultiDeviceBusRules() throws {
        let rs485 = ModuleSpec.template(.rs485)
        let master1 = ModuleSpec.template(.usbRS485)
        var master2 = ModuleSpec.template(.usbRS485); master2.name = "第二路 USB-RS485"
        var slave1 = ModuleSpec.template(.modbusTempHumidity); slave1.name = "从站 1"
        var slave2 = ModuleSpec.template(.modbusTempHumidity); slave2.name = "从站 2"; slave2.modbusSlave?.slaveAddress = 2

        // 无 RS485 收发器时拒绝挂载 USB-RS485 主站
        XCTAssertThrowsError(try WiringValidator.validate([master1]))
        // 同总线拒绝挂载两个 USB-RS485 主站
        XCTAssertThrowsError(try WiringValidator.validate([rs485, master1, master2]))
        // 同总线允许 1 收发器 + 1 USB-RS485 虚拟主站 + 多台不同地址从站组网
        let net = try WiringValidator.validate([rs485, master1, slave1, slave2])
        XCTAssertEqual(net.count, 4)
    }

    func testSnapshotParsingAndTemplateRoundTrip() throws {
        let raw = "3 2 1 1 2 crc 1 5000 170 1,2|1 100000 MASTER 1 010300000002C40B|2 650000 SLAVE 1 010304022600FA3B91|3 900000 TIMEOUT 0 -"
        let snap = try USBRS485Snapshot.parse(raw)
        XCTAssertEqual(snap.txFrames, 3)
        XCTAssertEqual(snap.rxFrames, 2)
        XCTAssertEqual(snap.timeouts, 1)
        XCTAssertEqual(snap.crcErrors, 1)
        XCTAssertEqual(snap.injectedFaults, 2)
        XCTAssertEqual(snap.faultMode, .crc)
        XCTAssertTrue(snap.faultOneShot)
        XCTAssertEqual(snap.faultNoiseByte, 0xAA)
        XCTAssertEqual(snap.activeNodes, [1, 2])
        XCTAssertEqual(snap.frames.count, 3)
        XCTAssertEqual(snap.frames[0].sourceTitle, "主站发")
        XCTAssertEqual(snap.frames[2].sourceTitle, "响应超时")

        let spec = ModuleSpec.template(.usbRS485)
        let encoded = try JSONEncoder().encode(ModuleFile(modules: [spec]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: encoded)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.modules.first?.kind, .usbRS485)
    }
}
