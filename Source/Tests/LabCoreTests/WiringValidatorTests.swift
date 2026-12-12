import XCTest
@testable import LabCore

final class WiringValidatorTests: XCTestCase {
    func testDriversAndObservers() throws {
        var m = ModuleSpec.template(.infraredSensor)
        m.pin = "pd4"
        XCTAssertThrowsError(try WiringValidator.validate([.template(.flameSensor), m]))
        m.pin = "PA13"
        XCTAssertThrowsError(try WiringValidator.validate([m]))
        m.pin = "PD5"
        let items = try WiringValidator.validate([m, .template(.infraredSensor), .template(.digitalOutput), .template(.digitalOutput)])
        XCTAssertEqual(items.count, 4)
        XCTAssertFalse(items[0].activeHigh)
        var state = ModuleRuntimeState()
        state.active[items[0].id] = true
        XCTAssertNil(state.active[items[1].id])
    }

    func testBusesAndAnalog() {
        XCTAssertThrowsError(try WiringValidator.validate([.template(.servo), .template(.i2c)]))
        XCTAssertThrowsError(try WiringValidator.validate([.template(.spi), .template(.spi)]))
        var rgb = ModuleSpec.template(.rgb)
        rgb.lesson?.pins = ["PE9","PE11","PE13"]
        XCTAssertThrowsError(try WiringValidator.validate([rgb, .template(.rotaryEncoder)]))
        var m = ModuleSpec.template(.mq2)
        m.lesson?.pins = ["PE1"]
        XCTAssertThrowsError(try WiringValidator.validate([m]))
    }

    func testEncoder() throws {
        var e = EncoderConfiguration()
        XCTAssertEqual(try e.transitions(clockwise: true).map { $0.0.description }, ["PE10","PE11","PE10","PE11"])
        e.reversed = true
        e.dataPin = "PB9"
        XCTAssertEqual(try e.transitions(clockwise: true).map { $0.0.description }, ["PB9","PE10","PB9","PE10"])
        XCTAssertEqual(try e.transitions(clockwise: false).map { $0.1 }, [false,false,true,true])
        e.switchPin = "PE10"
        XCTAssertThrowsError(try e.checked())
    }
}

extension WiringValidatorTests {
    func testSafeTimers() throws {
        let names = Set(Register.all.map(\.name))
        XCTAssertTrue(names.isDisjoint(with: ["SysTick_CTRL","ADC1_DR","USART1_SR","USART1_DR","USART2_SR","USART2_DR"]))
        XCTAssertFalse(names.contains { $0.hasPrefix("TIM") && $0.contains("_CCR") })
        let values: [UInt32: UInt32] = [0x40000000:1, 0x40000028:83, 0x4000002C:19999]
        let text = try XCTUnwrap(TimerRegisters.summary("TIM2_CR1", values: values, clock: .course))
        XCTAssertTrue(text.contains("50 Hz"))
    }
}
