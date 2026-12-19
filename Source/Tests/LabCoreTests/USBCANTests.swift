import XCTest
@testable import LabCore

final class USBCANTests: XCTestCase {
    func testLegacyFilterIDPersistsAfterImport() throws {
        let json = Data(#"{"enabled":true,"filterId":288,"mask":2032,"idType":"standard"}"#.utf8)
        let rule = try JSONDecoder().decode(USBCANFilterRule.self, from: json)
        let saved = try JSONEncoder().encode(rule)
        XCTAssertEqual(try JSONDecoder().decode(USBCANFilterRule.self, from: saved), rule)
        XCTAssertTrue(rule.matches(identifier: 0x125, isExtended: false))
        XCTAssertFalse(rule.matches(identifier: 0x130, isExtended: false))
    }

    func testFilterRuleMatchingAndBounds() throws {
        let stdRule = try USBCANFilterRule(enabled: true, filterId: 0x120, mask: 0x7F0, idType: .standard).checked()
        XCTAssertTrue(stdRule.matches(identifier: 0x123, isExtended: false))
        XCTAssertFalse(stdRule.matches(identifier: 0x130, isExtended: false))
        XCTAssertFalse(stdRule.matches(identifier: 0x123, isExtended: true))

        let extRule = try USBCANFilterRule(enabled: true, filterId: 0x18FF5000, mask: 0x1FFFFF00, idType: .extended).checked()
        XCTAssertTrue(extRule.matches(identifier: 0x18FF50E5, isExtended: true))
        XCTAssertFalse(extRule.matches(identifier: 0x18FF51E5, isExtended: true))
        XCTAssertFalse(extRule.matches(identifier: 0x123, isExtended: false))

        XCTAssertThrowsError(try USBCANFilterRule(enabled: true, filterId: 0x800, mask: 0x7FF, idType: .standard).checked())
        XCTAssertThrowsError(try USBCANFilterRule(enabled: true, filterId: 0x20000000, mask: 0x1FFFFFFF, idType: .extended).checked())
    }

    func testConfigurationValidationAndAcceptance() throws {
        let rules = [
            USBCANFilterRule(enabled: true, filterId: 0x120, mask: 0x7F0, idType: .standard),
            USBCANFilterRule(enabled: true, filterId: 0x18FF5000, mask: 0x1FFFFF00, idType: .extended)
        ]
        let cfg = try USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 500, listenOnly: false, filterEnabled: true, filters: rules).checked()
        XCTAssertTrue(cfg.accepts(identifier: 0x12A, isExtended: false))
        XCTAssertTrue(cfg.accepts(identifier: 0x18FF5001, isExtended: true))
        XCTAssertFalse(cfg.accepts(identifier: 0x300, isExtended: false))

        let promiscuous = USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 500, listenOnly: true, filterEnabled: false, filters: rules)
        XCTAssertTrue(promiscuous.accepts(identifier: 0x300, isExtended: false))

        XCTAssertThrowsError(try USBCANConfiguration(busName: "", bitrateKbps: 500).checked())
        XCTAssertThrowsError(try USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 333).checked())
        let tooMany = Array(repeating: USBCANFilterRule(), count: 9)
        XCTAssertThrowsError(try USBCANConfiguration(busName: "CAN-Bus-1", bitrateKbps: 500, filters: tooMany).checked())
    }

    func testWiringValidationRequiresCANBusAndUniqueAdapter() throws {
        let can1 = ModuleSpec.template(.canTransceiver)
        var can2 = ModuleSpec.template(.canTransceiver)
        can2.name = "CAN2"
        can2.can = CANConfiguration(controller: 2, chip: .sn65hvd230, busName: "CAN-Bus-1", txPin: "PB13", rxPin: "PB12")
        let usb1 = ModuleSpec.template(.usbCAN)
        var usb2 = ModuleSpec.template(.usbCAN)
        usb2.name = "USB-CAN #2"

        XCTAssertThrowsError(try WiringValidator.validate([usb1]))
        XCTAssertThrowsError(try WiringValidator.validate([can1, usb1, usb2]))
        XCTAssertEqual(try WiringValidator.validate([can1, can2, usb1]).count, 3)

        var otherBus = ModuleSpec.template(.usbCAN)
        otherBus.usbCAN?.busName = "CAN-Bus-2"
        XCTAssertThrowsError(try WiringValidator.validate([can1, otherBus]))
    }

    func testSnapshotParsing() throws {
        let raw = "0 500 1 2 4 6 3 1 10 85 123:4,18FF50E5:2|1 120000 RX CAN1 123 0 0 4 DEADBEEF|2 240000 TX USBCAN 201 0 0 2 AABB"
        let snap = try USBCANSnapshot.parse(raw)
        XCTAssertFalse(snap.listenOnly)
        XCTAssertEqual(snap.bitrateKbps, 500)
        XCTAssertTrue(snap.filterEnabled)
        XCTAssertEqual(snap.activeRuleCount, 2)
        XCTAssertEqual(snap.txCount, 4)
        XCTAssertEqual(snap.rxCount, 6)
        XCTAssertEqual(snap.filteredOut, 3)
        XCTAssertEqual(snap.blockedTx, 1)
        XCTAssertEqual(snap.busTotalFrames, 10)
        XCTAssertEqual(snap.busLoadText, "8.5%")
        XCTAssertEqual(snap.idStats, [USBCANIdStat(id: 0x123, count: 4), USBCANIdStat(id: 0x18FF50E5, count: 2)])
        XCTAssertEqual(snap.frames.count, 2)
        XCTAssertEqual(snap.frames[0].source, "CAN1")
        XCTAssertEqual(snap.frames[1].source, "USBCAN")
    }
}
