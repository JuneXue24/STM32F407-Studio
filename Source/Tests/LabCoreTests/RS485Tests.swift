import XCTest
@testable import LabCore

final class RS485Tests: XCTestCase {
    func testSharedAndIndependentPins() throws {
        var m = ModuleSpec.template(.rs485)
        XCTAssertEqual(m.assignments.map { $0.pin.description }, ["PA2", "PA3", "PB8"])
        m.receiverPin = " pb8 "
        let normalized = try WiringValidator.validate([m])
        XCTAssertNil(normalized[0].receiverPin)
        m.transceiver = .sp3485
        m.receiverPin = "pb9"
        m.uart = 1
        let data = try JSONEncoder().encode(ModuleFile(modules: [m]))
        let restored = try ModuleMigration.decode(data)[0]
        XCTAssertEqual(restored.transceiver, .sp3485)
        XCTAssertEqual(restored.assignments.map { $0.pin.description }, ["PA9", "PA10", "PB8", "PB9"])
    }

    func testRejectsConflicts() throws {
        let a = ModuleSpec.template(.rs485)
        var b = ModuleSpec.template(.rs485)
        b.pin = "PB9"
        XCTAssertThrowsError(try WiringValidator.validate([a, b]))
        b.uart = 1
        XCTAssertNoThrow(try WiringValidator.validate([a, b]))
        for pin in ["PB8", "PC4", "PA3", "PA13", "PB16"] {
            b.receiverPin = pin
            XCTAssertThrowsError(try WiringValidator.validate([a, b]))
        }
        b.receiverPin = nil
        b.uart = 3
        XCTAssertThrowsError(try WiringValidator.validate([b]))
    }

    func testDiagnostics() throws {
        let status = try RS485Status(report: "1 0 2 1 1 0 0 2 A542")
        XCTAssertEqual(status.preview, "A5 42")
        XCTAssertEqual(status.direction, "发送并回读")
        XCTAssertEqual(try RS485Status(report: "-1 -1 0 0 0 0 0 0 -").direction, "方向脚未就绪")
        for bad in ["OFF", "1 2 0 0 0 0 0 0 -", "0 0 2 1 1 0 0 0 A5", "1 1 1 0 0 0 0 0 ZZ"] {
            XCTAssertThrowsError(try RS485Status(report: bad))
        }
    }
}
