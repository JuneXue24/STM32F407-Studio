import XCTest
@testable import LabCore

final class MultiMCURS485Tests: XCTestCase {
    private func makeThreeNodeBus() -> MultiMCURS485BusSimulator {
        MultiMCURS485BusSimulator(
            netID: "net-rs485-main",
            nodes: [
                RS485NodeConfig(nodeID: "m0", nodeName: "F407-Master", role: .master, stationAddress: 0),
                RS485NodeConfig(nodeID: "s1", nodeName: "F103-Slave1", role: .slave, stationAddress: 1),
                RS485NodeConfig(nodeID: "s2", nodeName: "F103-Slave2", role: .slave, stationAddress: 2)
            ]
        )
    }

    func testOneMasterTwoSlavesPollingAndUnaddressedSilence() {
        var bus = makeThreeNodeBus()

        let poll1 = bus.pollSlave(masterID: "m0", targetAddress: 1)
        XCTAssertFalse(poll1.collided)
        XCTAssertFalse(poll1.timedOut)
        XCTAssertEqual(poll1.respondedNodeIDs, ["s1"])
        XCTAssertEqual(poll1.silentSlaveIDs, ["s2"])
        XCTAssertNotNil(poll1.responseLatencyNS)
        XCTAssertEqual(poll1.requestEvent.wiringTrace.transmitterNodeID, "m0")
        XCTAssertEqual(Set(poll1.requestEvent.wiringTrace.receiverNodeIDs), Set(["s1", "s2"]))
        XCTAssertEqual(poll1.responseEvent?.wiringTrace.transmitterNodeID, "s1")

        let poll2 = bus.pollSlave(masterID: "m0", targetAddress: 2)
        XCTAssertFalse(poll2.collided)
        XCTAssertFalse(poll2.timedOut)
        XCTAssertEqual(poll2.respondedNodeIDs, ["s2"])
        XCTAssertEqual(poll2.silentSlaveIDs, ["s1"])

        XCTAssertEqual(bus.nodeStats(for: "s1")?.unaddressedSilences, 1)
        XCTAssertEqual(bus.nodeStats(for: "s2")?.unaddressedSilences, 1)
        XCTAssertEqual(bus.nodeStats(for: "m0")?.validResponses, 2)
        XCTAssertGreaterThan(bus.metrics.totalBusyNS, 0)
        XCTAssertGreaterThan(bus.metrics.totalIdleNS, 0)
        XCTAssertEqual(bus.metrics.collisionCount, 0)
        XCTAssertEqual(bus.currentBusState, .idle)
    }

    func testBroadcastProducesNoSlaveReply() {
        var bus = makeThreeNodeBus()
        let bcast = bus.pollSlave(masterID: "m0", targetAddress: 0, functionCode: 0x06)
        XCTAssertFalse(bcast.collided)
        XCTAssertFalse(bcast.timedOut)
        XCTAssertNil(bcast.responseEvent)
        XCTAssertTrue(bcast.respondedNodeIDs.isEmpty)
        XCTAssertEqual(Set(bcast.silentSlaveIDs), Set(["s1", "s2"]))
        XCTAssertEqual(bus.metrics.broadcastCount, 1)
        XCTAssertEqual(bus.nodeStats(for: "s1")?.broadcastRxCount, 1)
        XCTAssertEqual(bus.nodeStats(for: "s2")?.broadcastRxCount, 1)
        XCTAssertEqual(bus.nodeStats(for: "s1")?.txFrames, 0)
        XCTAssertEqual(bus.nodeStats(for: "s2")?.txFrames, 0)
    }

    func testDuplicateAddressTriggersExplicitCollisionNotSilentSerialization() {
        var bus = makeThreeNodeBus()
        bus.setStationAddress("s2", address: 1) // 故意制造与 s1 相同的重复站号

        let dupPoll = bus.pollSlave(masterID: "m0", targetAddress: 1)
        XCTAssertTrue(dupPoll.collided, "重复地址同时驱动总线必须触发显式冲突，绝不能静默串行化")
        XCTAssertEqual(dupPoll.responseEvent?.kind, .collision)
        XCTAssertEqual(Set(dupPoll.responseEvent?.wiringTrace.collidedDriverIDs ?? []), Set(["s1", "s2"]))
        XCTAssertEqual(bus.metrics.collisionCount, 1)
        XCTAssertEqual(bus.nodeStats(for: "m0")?.validResponses, 0)
        XCTAssertEqual(bus.currentBusState, .idle)

        // 修正站号后重新轮询恢复
        bus.setStationAddress("s2", address: 2)
        let recover = bus.pollSlave(masterID: "m0", targetAddress: 1)
        XCTAssertFalse(recover.collided)
        XCTAssertEqual(recover.respondedNodeIDs, ["s1"])
        XCTAssertEqual(bus.nodeStats(for: "m0")?.validResponses, 1)
    }

    func testOverlappingTransmitCollisionAndRecovery() {
        var bus = makeThreeNodeBus()
        let frameA = RS485ModbusCodec.makeFrame(address: 1, function: 0x03, payload: [0x00, 0x01])
        let frameB = RS485ModbusCodec.makeFrame(address: 2, function: 0x03, payload: [0x00, 0x02])

        let state1 = bus.beginTransmit(nodeID: "s1", frame: frameA, at: 1_000_000)
        XCTAssertEqual(state1, .busy(driverNodeID: "s1"))

        // s1 仍在占用总线时 s2 强行开启 DE 驱动
        let state2 = bus.beginTransmit(nodeID: "s2", frame: frameB, at: 1_100_000)
        XCTAssertTrue(state2.isCollision)

        let ev = bus.finishActiveTransmissions()
        XCTAssertEqual(ev?.kind, .collision)
        XCTAssertEqual(bus.metrics.collisionCount, 1)
        XCTAssertEqual(bus.currentBusState, .idle)
        XCTAssertEqual(bus.nodeStats(for: "s1")?.direction, .receive)
        XCTAssertEqual(bus.nodeStats(for: "s2")?.direction, .receive)

        // 释放总线后重新轮询恢复
        let poll = bus.pollSlave(masterID: "m0", targetAddress: 2)
        XCTAssertFalse(poll.collided)
        XCTAssertEqual(poll.respondedNodeIDs, ["s2"])
    }

    func testDisconnectOneSlaveDoesNotAffectPeerAndDetailedSnapshotParses() throws {
        var bus = makeThreeNodeBus()
        bus.setNodeConnected("s2", connected: false)

        let p1 = bus.pollSlave(masterID: "m0", targetAddress: 1)
        XCTAssertFalse(p1.collided)
        XCTAssertFalse(p1.timedOut)
        XCTAssertEqual(p1.respondedNodeIDs, ["s1"])
        XCTAssertEqual(p1.requestEvent.wiringTrace.receiverNodeIDs, ["s1"])

        let p2 = bus.pollSlave(masterID: "m0", targetAddress: 2)
        XCTAssertTrue(p2.timedOut)
        XCTAssertEqual(bus.nodeStats(for: "m0")?.timeoutErrors, 1)

        // 重连后恢复
        bus.setNodeConnected("s2", connected: true)
        let p2Recover = bus.pollSlave(masterID: "m0", targetAddress: 2)
        XCTAssertFalse(p2Recover.timedOut)
        XCTAssertEqual(p2Recover.respondedNodeIDs, ["s2"])

        // 校验 Renode `MULTIRS485_` 快照解析
        let snap = try MultiMCURS485DetailedSnapshot.parse(
            "MULTIRS485_ 3 8 1 1 0 1 5550000 12400000 480000 0 4|1 1200000 F407-Master 6 1 0 0 0 01030001|2 1680000 F103-Slave1 5 1 0 0 480000 01030200|3 2500000 F103-Slave1+F103-Slave2 1 0 0 1 0 -"
        )
        XCTAssertEqual(snap.nodeCount, 3)
        XCTAssertEqual(snap.broadcastFrames, 1)
        XCTAssertEqual(snap.collisionCount, 1)
        XCTAssertEqual(snap.busyNS, 5_550_000)
        XCTAssertEqual(snap.idleNS, 12_400_000)
        XCTAssertEqual(snap.lastResponseLatencyNS, 480_000)
        XCTAssertTrue(snap.isNodeDisconnected(2))
        XCTAssertFalse(snap.isNodeDisconnected(1))
        XCTAssertEqual(snap.events.count, 3)
        XCTAssertTrue(snap.events[2].collided)
    }
}
