import XCTest
@testable import LabCore

final class RS485Tests: XCTestCase {
    func testConfigurationValidation() throws {
        let valid = try RS485Configuration(chip: .max3485, uart: 2, dePin: "pa4", rePin: "", turnaroundUS: 50).checked()
        XCTAssertEqual(valid.dePin, "PA4")
        XCTAssertTrue(valid.sharedRe)
        XCTAssertEqual(valid.controlPins, ["PA4"])

        let split = try RS485Configuration(chip: .sp3485, uart: 1, dePin: "pa4", rePin: "pb5", turnaroundUS: 100).checked()
        XCTAssertFalse(split.sharedRe)
        XCTAssertEqual(split.controlPins, ["PA4", "PB5"])
        XCTAssertEqual(split.uartPins, ["PA9", "PA10"])

        XCTAssertThrowsError(try RS485Configuration(uart: 3).checked())
        XCTAssertThrowsError(try RS485Configuration(dePin: "PF0").checked())
        XCTAssertThrowsError(try RS485Configuration(dePin: "PA4", rePin: "PA4").checked())
        XCTAssertThrowsError(try RS485Configuration(turnaroundUS: 6000).checked())
    }

    func testWiringValidationAndPortConflict() throws {
        var first = ModuleSpec.template(.rs485)
        first.rs485 = RS485Configuration(chip: .max3485, uart: 2, dePin: "PA4", rePin: "")
        var second = ModuleSpec.template(.rs485)
        second.name = "SP3485 备用"
        second.rs485 = RS485Configuration(chip: .sp3485, uart: 2, dePin: "PB5", rePin: "")
        XCTAssertThrowsError(try WiringValidator.validate([first, second]))

        second.rs485?.uart = 1
        let ok = try WiringValidator.validate([first, second])
        XCTAssertEqual(ok.count, 2)

        var pinConflict = ModuleSpec.template(.digitalInput)
        pinConflict.pin = "PA4"
        XCTAssertThrowsError(try WiringValidator.validate([first, pinConflict]))
    }

    func testModuleFileRoundTripV1() throws {
        var mod = ModuleSpec.template(.rs485)
        mod.name = "SP3485 测试"
        mod.rs485 = RS485Configuration(chip: .sp3485, uart: 1, dePin: "PA4", rePin: "PB5", terminationEnabled: false, turnaroundUS: 120)
        let data = try JSONEncoder().encode(ModuleFile(modules: [mod]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: data)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.modules.count, 1)
        XCTAssertEqual(decoded.modules[0].kind, .rs485)
        XCTAssertEqual(decoded.modules[0].rs485, mod.rs485)
        XCTAssertTrue(decoded.modules[0].wiring.contains("SP3485"))
        XCTAssertTrue(decoded.modules[0].wiring.contains("/RE PB5"))
    }

    func testSnapshotParsing() throws {
        let raw = "0 1 5 2 1 0 3 0 1 5253343835|1 120000 DROP_NO_DE 238|2 250000 DIR_TX 1|3 300000 TX 82"
        let snap = try RS485Snapshot.parse(raw)
        XCTAssertFalse(snap.deHigh)
        XCTAssertTrue(snap.reEnabled)
        XCTAssertEqual(snap.direction, .receive)
        XCTAssertEqual(snap.txBytes, 5)
        XCTAssertEqual(snap.rxBytes, 2)
        XCTAssertEqual(snap.droppedNoDE, 1)
        XCTAssertEqual(snap.truncatedDE, 0)
        XCTAssertEqual(snap.echoBytes, 3)
        XCTAssertEqual(snap.collisions, 0)
        XCTAssertEqual(snap.maskedRx, 1)
        XCTAssertEqual(snap.busData, Data("RS485".utf8))
        XCTAssertEqual(snap.events.count, 3)
        XCTAssertEqual(snap.events[0].summary, "DE=0 丢弃发送 0xEE")
        XCTAssertEqual(snap.events[2].summary, "总线发送 0x52")
    }
}
