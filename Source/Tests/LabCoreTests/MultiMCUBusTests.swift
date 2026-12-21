import XCTest
@testable import LabCore

final class MultiMCUBusTests: XCTestCase {
    func testBusSnapshotParsingAndDisconnectMask() throws {
        let line = "MULTIBUS_RS485 3 12 2 1 0 4|1 1200000 F407-Master RS485 A01_F03_8B 010301A50001ABCD 0 0|2 1800000 F103-Slave1 RS485 A01_F03_8B 0103015AF1011234 0 1"
        let snap = try MultiMCUBusSnapshot.parse(line)
        XCTAssertEqual(snap.kind, .rs485)
        XCTAssertEqual(snap.nodeCount, 3)
        XCTAssertEqual(snap.totalFrames, 12)
        XCTAssertEqual(snap.droppedFrames, 2)
        XCTAssertEqual(snap.corruptedFrames, 1)
        XCTAssertEqual(snap.disconnectedMask, 4)
        XCTAssertFalse(snap.isNodeDisconnected(0))
        XCTAssertFalse(snap.isNodeDisconnected(1))
        XCTAssertTrue(snap.isNodeDisconnected(2))
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertEqual(snap.events[0].sourceNode, "F407-Master")
        XCTAssertTrue(snap.events[1].corrupted)
    }

    func testTelemetryDecodeAndRS485ThreeNodeAudit() throws {
        let master = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 1, 0, 1,
            8, 8, 8, 0, 0, 2, 0x0101F101, 0x0202F102, 8, 0x7, 40, 0
        ])
        let s1 = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 2, 1, 1,
            4, 4, 4, 0, 0, 1, 0, 0, 7, 0x3, 0, 0
        ])
        let s2 = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 2, 2, 1,
            4, 4, 4, 0, 0, 2, 0, 0, 8, 0x5, 0, 0
        ])
        let bus = MultiMCUBusSnapshot(
            kind: .rs485, nodeCount: 3, totalFrames: 16,
            droppedFrames: 0, corruptedFrames: 0, collisionCount: 0,
            disconnectedMask: 0, events: []
        )
        let ok = MultiMCUBusAudit.evaluateRS485ThreeNode(master: master, slave1: s1, slave2: s2, bus: bus)
        XCTAssertTrue(ok.passed, ok.summary)

        let badS2 = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 2, 2, 1,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0x1, 0, 0
        ])
        let fail = MultiMCUBusAudit.evaluateRS485ThreeNode(master: master, slave1: s1, slave2: badS2, bus: bus)
        XCTAssertFalse(fail.passed)
    }

    func testCANHeterogeneousAudit() throws {
        let f407 = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 1, 0x101, 2,
            5, 5, 5, 0, 0, 0x201, 0x05C803F1, 0, 5, 0x9, 5, 0
        ])
        let f103 = try MultiMCUNodeTelemetry.decode(words: [
            MultiMCUNodeTelemetry.expectedMagic, 2, 0x201, 2,
            5, 5, 5, 0, 0, 0x101, 0x05073446, 0, 5, 0x9, 5, 0
        ])
        let bus = MultiMCUBusSnapshot(
            kind: .can1, nodeCount: 2, totalFrames: 10,
            droppedFrames: 0, corruptedFrames: 0, collisionCount: 0,
            disconnectedMask: 0, events: []
        )
        let ok = MultiMCUBusAudit.evaluateCANHeterogeneous(nodeF407: f407, nodeF103: f103, bus: bus)
        XCTAssertTrue(ok.passed, ok.summary)
    }

    func testBoardLinkValidationSupports2To4NodesOnSharedBus() throws {
        XCTAssertTrue(BoardLink.rs485.isSharedMultiNodeBus)
        XCTAssertTrue(BoardLink.can1.isSharedMultiNodeBus)
        XCTAssertFalse(BoardLink.uart1.isSharedMultiNodeBus)
        XCTAssertFalse(BoardLink.isolated.isSharedMultiNodeBus)

        let emptyRS485 = BoardNetwork(nodes: [], link: .rs485)
        XCTAssertThrowsError(try emptyRS485.validate())
    }
}
