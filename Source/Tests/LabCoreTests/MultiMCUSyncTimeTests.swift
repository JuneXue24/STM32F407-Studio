import XCTest
@testable import LabCore

final class MultiMCUSyncTimeTests: XCTestCase {
    func testRenodeSyncCommandsAndNextVisibleEventOrdering() throws {
        let cfg = RenodeSyncConfiguration(globalQuantumUS: 500, serialExecution: true, randomSeed: 42, maxZeroDelayEventsPerTimestamp: 16)
        let cmds = cfg.renodeSyncCommands()
        XCTAssertEqual(cmds, [
            "emulation SetGlobalSerialExecution true",
            "emulation SetGlobalQuantum \"0.000500\"",
            "emulation SetSeed 42"
        ])

        var engine = MultiMCUSyncTimeEngine(nodeNames: ["F407-M", "F103-1", "F103-2"], syncConfig: cfg)
        engine.scheduleMessage(sourceNodeIndex: 2, targetNodeIndex: 0, channel: "CAN1", payloadHex: "0201", propagationDelayNS: 300_000, priorityKey: 0x201)
        engine.scheduleMessage(sourceNodeIndex: 1, targetNodeIndex: 0, channel: "CAN1", payloadHex: "0101", propagationDelayNS: 300_000, priorityKey: 0x101)
        let delivered = try engine.advanceToNextVisibleEvent()
        XCTAssertEqual(engine.currentVirtualTimeNS, 300_000)
        XCTAssertEqual(delivered.map(\.payloadHex), ["0101", "0201"])
        let arb = engine.trace.first(where: { $0.kind == .arbitrationResolved })?.arbitration
        XCTAssertEqual(arb?.winnerNodeIndex, 1)
        XCTAssertEqual(arb?.loserNodeIndices, [2])
        XCTAssertEqual(engine.prematureDeliveryCount, 0)
    }

    func testPauseResumeStepStopNeverDeliverPrematurely() throws {
        var engine = MultiMCUSyncTimeEngine(nodeNames: ["F103", "F407"])
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "USART1", payloadHex: "A5", propagationDelayNS: 1_000_000)
        engine.pause(reason: .userPause)
        engine.resume()
        let stepDelivered = try engine.stepSingleNode(nodeIndex: 0, instructions: 4, policy: .freezePeersAndHoldInFlight)
        XCTAssertTrue(stepDelivered.isEmpty)
        XCTAssertNil(engine.deliveredByNode[1])
        XCTAssertEqual(engine.currentVirtualTimeNS, 0)

        // 同步量子推进 500us 仍早于 1000us 到期时刻，绝不提前投递
        let quantumDelivered = try engine.stepSingleNode(nodeIndex: 0, instructions: 1, policy: .advancePeersAtSyncQuantum)
        XCTAssertTrue(quantumDelivered.isEmpty)
        XCTAssertNil(engine.deliveredByNode[1])
        XCTAssertEqual(engine.currentVirtualTimeNS, 500_000)

        engine.stop()
        XCTAssertNil(engine.deliveredByNode[1])
        XCTAssertEqual(engine.prematureDeliveryCount, 0)
    }

    func testZeroDelayLoopGuardBlocksInfiniteCascade() {
        let cfg = RenodeSyncConfiguration(maxZeroDelayEventsPerTimestamp: 10)
        var engine = MultiMCUSyncTimeEngine(nodeNames: ["A", "B"], syncConfig: cfg)
        engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "LOOP", payloadHex: "EE", propagationDelayNS: 0, triggersZeroDelayCascade: true)
        XCTAssertThrowsError(try engine.advanceToNextVisibleEvent()) { error in
            guard let guardErr = error as? ZeroDelayLoopGuardError else {
                return XCTFail("Expected ZeroDelayLoopGuardError")
            }
            XCTAssertEqual(guardErr.limit, 10)
            XCTAssertEqual(guardErr.countAtTimestamp, 11)
        }
        XCTAssertTrue(engine.zeroDelayLoopTriggered)
        XCTAssertEqual(engine.lastPauseReason, .zeroDelayLoopGuard)
    }

    func testColdReplay10xDeterministicAndFirstDivergenceReport() throws {
        let (runs, report) = try JointCoSimScenarioRunner.runColdReplaySuite(count: 10)
        XCTAssertEqual(report.totalRuns, 10)
        XCTAssertEqual(report.matchedRuns, 10)
        XCTAssertTrue(report.isDeterministic)
        XCTAssertNil(report.firstDivergence)

        // 故意篡改 Run #4 的第 3 条事件载荷，验证能精准报告首个差异
        var tampered = runs
        var evs = tampered[4].events
        evs[2] = NormalizedSyncEvent(
            sequence: evs[2].sequence,
            virtualTimeNS: evs[2].virtualTimeNS,
            nodeIndex: evs[2].nodeIndex,
            nodeName: evs[2].nodeName,
            kind: evs[2].kind,
            channel: evs[2].channel,
            payloadHex: "DEADBEEF"
        )
        tampered[4] = SyncReplayRunTrace(
            runIndex: 4,
            randomSeed: tampered[4].randomSeed,
            globalQuantumUS: tampered[4].globalQuantumUS,
            events: evs,
            sramDigests: tampered[4].sramDigests
        )
        let diff = SyncReplayComparator.compare(runs: tampered)
        XCTAssertFalse(diff.isDeterministic)
        XCTAssertEqual(diff.firstDivergence?.runIndex, 4)
        XCTAssertEqual(diff.firstDivergence?.kind, .messagePayloadMismatch)
        XCTAssertEqual(diff.firstDivergence?.eventIndex, 2)
    }

    func testJointFourNodeTopologyValidationCatchesPinAndNetworkConflicts() {
        XCTAssertTrue(JointCoSimPinTransceiverValidator.validate(.standardFourNode).isEmpty)

        var badNodes = JointCoSimTopologySpec.standardFourNode.nodes
        badNodes[0] = JointCoSimNodeBlueprint(
            nodeIndex: 0,
            name: "F407-Bad",
            profile: .xyd407,
            role: .f407MasterGateway,
            rs485StationAddress: 0,
            canNodeID: 0x101,
            pinBindings: [
                JointCoSimPinBinding(peripheral: "RS485_USART2", signal: "TX", pin: "PA2", alternateFunction: 7),
                JointCoSimPinBinding(peripheral: "ETH_RMII", signal: "MDIO", pin: "PA2", alternateFunction: 11)
            ],
            transceivers: ["RS485-SP3485", "RS485-SP3485"]
        )
        badNodes[1] = JointCoSimNodeBlueprint(
            nodeIndex: 1,
            name: "F103-Bad",
            profile: .mini103,
            role: .f103TempSlave,
            rs485StationAddress: 2, // 与节点 2 重复
            pinBindings: [
                JointCoSimPinBinding(peripheral: "CAN1", signal: "RX", pin: "PD0", alternateFunction: 9)
            ],
            transceivers: ["RS485-SP3485"]
        )
        let badSpec = JointCoSimTopologySpec(
            name: "Invalid",
            nodes: badNodes,
            virtualNetwork: JointCoSimVirtualNetworkConfig(isolatedLocalOnly: false)
        )
        let kinds = Set(JointCoSimPinTransceiverValidator.validate(badSpec).map(\.kind))
        XCTAssertTrue(kinds.contains(.pinMultiplexConflict))
        XCTAssertTrue(kinds.contains(.duplicateTransceiver))
        XCTAssertTrue(kinds.contains(.unsupportedPinForBoard))
        XCTAssertTrue(kinds.contains(.invalidAlternateFunction))
        XCTAssertTrue(kinds.contains(.duplicateRS485Station))
        XCTAssertTrue(kinds.contains(.hostNetworkForbidden))
    }
}
