import Foundation
import LabCore
import XCTest

final class CANTests: XCTestCase {
    func testConfigurationAndPinPairs() throws {
        let can1 = try CANConfiguration(controller: 1, chip: .tja1050, busName: "CAN-Bus-1", txPin: "pa12", rxPin: "pa11", bitrateKbps: 500).checked()
        XCTAssertEqual(can1.txPin, "PA12")
        XCTAssertEqual(can1.rxPin, "PA11")

        let can2 = try CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12", bitrateKbps: 250).checked()
        XCTAssertEqual(can2.controller, 2)
        XCTAssertEqual(can2.bitrateKbps, 250)

        // 非法控制器、非法 AF9 引脚组合、非法波特率与非法总线名应报错
        XCTAssertThrowsError(try CANConfiguration(controller: 3).checked())
        XCTAssertThrowsError(try CANConfiguration(controller: 1, txPin: "PA4", rxPin: "PA5").checked())
        XCTAssertThrowsError(try CANConfiguration(controller: 2, txPin: "PA12", rxPin: "PA11").checked())
        XCTAssertThrowsError(try CANConfiguration(controller: 1, bitrateKbps: 333).checked())
        XCTAssertThrowsError(try CANConfiguration(controller: 1, busName: "bad bus!").checked())
    }

    func testWiringValidatorDualCAN() throws {
        var c1a = ModuleSpec.template(.canTransceiver); c1a.name = "CAN1-A"
        var c1b = ModuleSpec.template(.canTransceiver); c1b.name = "CAN1-B"
        c1b.can = CANConfiguration(controller: 1, chip: .mcp2551, busName: "CAN-Bus-2", txPin: "PB9", rxPin: "PB8")
        // 拒绝同控制器 CAN1 重复挂载
        XCTAssertThrowsError(try WiringValidator.validate([c1a, c1b]))

        var c2 = ModuleSpec.template(.canTransceiver); c2.name = "CAN2"
        c2.can = CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12")
        // 允许 CAN1 与 CAN2 同时挂载在同一虚拟 CAN 总线上
        let dual = try WiringValidator.validate([c1a, c2])
        XCTAssertEqual(dual.count, 2)
    }

    func testSnapshotParsingAndTemplateRoundTrip() throws {
        let raw = "1 TJA1050 normal NORMAL 0 0 500 2 1 0 0 0 0 1 0|1 250000 TX 123 0 0 4 DEADBEEF|2 400000 RX 18FF50E5 1 0 2 AABB"
        let snap = try CANControllerSnapshot.parse(raw)
        XCTAssertEqual(snap.controller, 1)
        XCTAssertEqual(snap.chip, "TJA1050")
        XCTAssertEqual(snap.nominalKbps, 500)
        XCTAssertEqual(snap.txCount, 2)
        XCTAssertEqual(snap.rxCount, 1)
        XCTAssertEqual(snap.frames.count, 2)
        XCTAssertEqual(snap.frames[0].idText, "0x123 (STD)")
        XCTAssertEqual(snap.frames[1].idText, "0x18FF50E5 (EXT)")
        XCTAssertTrue(snap.frames[1].isExtended)

        let spec = ModuleSpec.template(.canTransceiver)
        let data = try JSONEncoder().encode(ModuleFile(modules: [spec]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: data)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.modules.first?.kind, .canTransceiver)
    }
}
