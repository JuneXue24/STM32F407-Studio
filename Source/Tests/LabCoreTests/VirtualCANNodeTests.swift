import XCTest
@testable import LabCore

final class VirtualCANNodeTests: XCTestCase {
    func testArbitrationPriorityOrder() {
        // Lower standard ID wins
        XCTAssertLessThan(CANArbitration.compare(lhsId: 0x100, lhsExtended: false, lhsRemote: false,
                                                 rhsId: 0x181, rhsExtended: false, rhsRemote: false), 0)
        // Standard data frame beats standard remote frame of same ID
        XCTAssertLessThan(CANArbitration.compare(lhsId: 0x123, lhsExtended: false, lhsRemote: false,
                                                 rhsId: 0x123, rhsExtended: false, rhsRemote: true), 0)
        // Standard frame beats extended frame sharing the same 11-bit base ID
        XCTAssertLessThan(CANArbitration.compare(lhsId: 0x123, lhsExtended: false, lhsRemote: true,
                                                 rhsId: (0x123 << 18) | 0x00001, rhsExtended: true, rhsRemote: false), 0)
        // Lower extended 18-bit suffix wins when 11-bit base matches
        XCTAssertLessThan(CANArbitration.compare(lhsId: 0x18FF5001, lhsExtended: true, lhsRemote: false,
                                                 rhsId: 0x18FF5002, rhsExtended: true, rhsRemote: false), 0)
    }

    func testConfigurationValidation() throws {
        let ok = try VirtualCANNodeConfiguration(
            busName: "CAN-Bus-1", nodeName: "Motor_ECU", txId: 0x181,
            extended: false, payloadHex: "01 02 03", periodMS: 100,
            autoRespond: true, respondToId: 0x123, responseId: 0x581, responseHex: "AA 55"
        ).checked()
        XCTAssertEqual(ok.nodeName, "Motor_ECU")
        XCTAssertEqual(ok.payloadHex, "01 02 03")

        XCTAssertThrowsError(try VirtualCANNodeConfiguration(nodeName: "").checked())
        XCTAssertThrowsError(try VirtualCANNodeConfiguration(txId: 0x800, extended: false).checked())
        XCTAssertThrowsError(try VirtualCANNodeConfiguration(periodMS: 5).checked())
        XCTAssertThrowsError(try VirtualCANNodeConfiguration(payloadHex: "01 02 03 04 05 06 07 08 09").checked())
    }

    func testWiringValidationMultiNodeNetwork() throws {
        let can1 = ModuleSpec.template(.canTransceiver)
        let usb = ModuleSpec.template(.usbCAN)
        let nodeA = ModuleSpec.template(.virtualCANNode)
        var nodeB = ModuleSpec.template(.virtualCANNode)
        nodeB.name = "节点 B"

        // Cannot attach without CAN transceiver
        XCTAssertThrowsError(try WiringValidator.validate([nodeA]))
        // Duplicate nodeName on same bus rejected
        XCTAssertThrowsError(try WiringValidator.validate([can1, nodeA, nodeB]))

        nodeB.canNode?.nodeName = "Node-B"
        nodeB.canNode?.txId = 0x281
        XCTAssertEqual(try WiringValidator.validate([can1, usb, nodeA, nodeB]).count, 4)
    }

    func testSnapshotParsing() throws {
        let raw = "Node-Motor 1 busOff 256 16 3 10 8 2 3 1 32|1 100000 ARB_WIN 181 vs_0x300|2 200000 BUS_OFF 181 TEC>=256"
        let snap = try VirtualCANNodeSnapshot.parse(raw)
        XCTAssertEqual(snap.nodeName, "Node-Motor")
        XCTAssertTrue(snap.online)
        XCTAssertEqual(snap.errorState, .busOff)
        XCTAssertEqual(snap.tec, 256)
        XCTAssertEqual(snap.rec, 16)
        XCTAssertEqual(snap.lastError, .ack)
        XCTAssertEqual(snap.arbitrationWon, 3)
        XCTAssertEqual(snap.arbitrationLost, 1)
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertEqual(snap.events[1].kind, "BUS_OFF")
    }
}
