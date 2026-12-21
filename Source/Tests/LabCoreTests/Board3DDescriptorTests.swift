import XCTest
@testable import LabCore

final class Board3DDescriptorTests: XCTestCase {
    func testDescriptorsValidateCleanlyAndMarkApproximate() {
        let f407 = Board3DDescriptor.xyd407
        let f103 = Board3DDescriptor.mini103

        XCTAssertTrue(f407.validate().isEmpty, "F407 描述校验失败: \(f407.validate())")
        XCTAssertTrue(f103.validate().isEmpty, "F103 描述校验失败: \(f103.validate())")

        XCTAssertEqual(f407.viewerResource, "BoardViewer")
        XCTAssertEqual(f103.viewerResource, "BoardViewerF103")
        XCTAssertTrue(f103.dimensions.approximate)
        XCTAssertTrue(f103.dimensions.referenceNote.contains("近似"))
        XCTAssertEqual(f103.dimensions.widthMM, 22.86, accuracy: 0.01)
        XCTAssertEqual(f103.dimensions.heightMM, 53.34, accuracy: 0.01)
        XCTAssertEqual(f103.dimensions.thicknessMM, 1.60, accuracy: 0.01)
    }

    func testF103DualHeadersPowerGroundAndUniqueGPIOs() {
        let f103 = Board3DDescriptor.mini103
        let j1 = f103.headers.first { $0.id == "J1" }
        let j2 = f103.headers.first { $0.id == "J2" }
        let swd = f103.headers.first { $0.id == "SWD" }

        XCTAssertEqual(j1?.pins.count, 20)
        XCTAssertEqual(j2?.pins.count, 20)
        XCTAssertEqual(swd?.pins.count, 4)
        XCTAssertEqual(f103.allPinPlacements().count, 44)

        // 600-mil (15.24 mm) dual header spacing
        XCTAssertEqual((j2?.originX ?? 0) - (j1?.originX ?? 0), 15.24, accuracy: 0.01)

        // Verify key Blue Pill rail positions
        XCTAssertEqual(j1?.pins.first?.label, "VBAT")
        XCTAssertEqual(j1?.pins[1].label, "PC13")
        XCTAssertEqual(j1?.pins[16].label, "NRST")
        XCTAssertEqual(j1?.pins[17].label, "3V3")
        XCTAssertEqual(j1?.pins[18].label, "GND")
        XCTAssertEqual(j1?.pins[19].label, "GND")

        XCTAssertEqual(j2?.pins.first?.label, "PB12")
        XCTAssertEqual(j2?.pins[17].label, "5V")
        XCTAssertEqual(j2?.pins[18].label, "GND")
        XCTAssertEqual(j2?.pins[19].label, "3V3")

        XCTAssertEqual(swd?.pins.map(\.label), ["3V3", "PA13", "PA14", "GND"])

        // Ensure all GPIO pins are unique and power/ground rails exist
        let placements = f103.allPinPlacements()
        let gpios = placements.compactMap(\.gpio)
        XCTAssertEqual(gpios.count, Set(gpios).count)
        // J1、J2 和 SWD 合计引出 34 个 GPIO。PB2 不在这三组接口上。
        let portA = (0...15).map { "PA\($0)" }
        let portB = (0...15).filter { $0 != 2 }.map { "PB\($0)" }
        let expected = Set(portA + portB + ["PC13", "PC14", "PC15"])
        XCTAssertEqual(Set(gpios.map(\.description)), expected)
        XCTAssertGreaterThanOrEqual(placements.filter { $0.kind == .power }.count, 4)
        XCTAssertGreaterThanOrEqual(placements.filter { $0.kind == .ground }.count, 4)
    }

    func testPinSearchAndPlacementResolveSameGPIOAndOverlayJSON() throws {
        let f103 = Board3DDescriptor.mini103
        let pc13 = try XCTUnwrap(f103.placement(forPin: "pc13"))
        XCTAssertEqual(pc13.headerId, "J1")
        XCTAssertEqual(pc13.pinIndex, 2)
        XCTAssertEqual(pc13.gpio, Pin("PC13"))

        let searchHits = f103.searchPins("PC13")
        XCTAssertEqual(searchHits.count, 1)
        XCTAssertEqual(searchHits.first, pc13)

        let swdHits = f103.searchPins("PA14")
        XCTAssertEqual(swdHits.first?.headerId, "SWD")
        XCTAssertEqual(swdHits.first?.gpio, Pin("PA14"))

        // F407-only pins do not exist on F103
        XCTAssertNil(f103.placement(forPin: "PE2"))
        XCTAssertNil(f103.placement(forPin: "PD12"))

        let jsonText = f103.overlayConfigJSON()
        XCTAssertTrue(jsonText.contains("STM32F103C8T6-BluePill"))
        XCTAssertTrue(jsonText.contains("\"width\":22.86"))
        XCTAssertTrue(jsonText.contains("\"height\":53.34"))
        XCTAssertTrue(jsonText.contains("\"J1\""))
        XCTAssertTrue(jsonText.contains("\"J2\""))
    }

    func testViewerStateSwitchClearsAllPreviousBoardResiduals() {
        var state = Board3DViewerState(profile: .xyd407)
        XCTAssertEqual(state.ledStates.count, 4)
        state.savedCamera = "0.2,0.4,150"
        state.selectedPart = "L1"
        state.focusedPin = "PC4"
        state.ledStates = [true, true, false, true]
        state.buzzerActive = true
        state.uartRxActive = true
        state.uartTxActive = true
        state.checkedWires = "[{\"pin\":\"PC4\"}]"

        // Switching to the same profile does not wipe state
        state.switchProfile(to: .xyd407)
        XCTAssertEqual(state.selectedPart, "L1")
        XCTAssertEqual(state.focusedPin, "PC4")

        // Switching to F103 resets all coordinates, selection, pins, LEDs, buzzer, UART, and wires
        state.switchProfile(to: .mini103)
        XCTAssertEqual(state.activeProfile, .mini103)
        XCTAssertNil(state.savedCamera)
        XCTAssertNil(state.selectedPart)
        XCTAssertNil(state.focusedPin)
        XCTAssertEqual(state.ledStates, [false])
        XCTAssertFalse(state.buzzerActive)
        XCTAssertFalse(state.uartRxActive)
        XCTAssertFalse(state.uartTxActive)
        XCTAssertTrue(state.checkedWires.isEmpty)

        // Switching back to F407 restores 4 clean LED slots with zero F103 residuals
        state.selectedPart = "PC13 · LED"
        state.focusedPin = "PC13"
        state.ledStates = [true]
        state.switchProfile(to: .xyd407)
        XCTAssertEqual(state.activeProfile, .xyd407)
        XCTAssertNil(state.selectedPart)
        XCTAssertNil(state.focusedPin)
        XCTAssertEqual(state.ledStates, [false, false, false, false])
    }
}
