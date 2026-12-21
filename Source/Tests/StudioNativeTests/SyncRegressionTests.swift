import LabCore
import Testing

struct SyncRegressionTests {
    @Test func replayRequiresComparableRuns() throws {
        let first = try JointCoSimScenarioRunner.runOnce(runIndex: 0)
        #expect(!SyncReplayComparator.compare(runs: [first]).isDeterministic)
        #expect(throws: LabFailure.self) { try JointCoSimScenarioRunner.runColdReplaySuite(count: 0) }
        for config in [RenodeSyncConfiguration(randomSeed: 99), .init(globalQuantumUS: 250)] {
            let other = try JointCoSimScenarioRunner.runOnce(runIndex: 1, syncConfig: config)
            let report = SyncReplayComparator.compare(runs: [first, other])
            #expect(!report.isDeterministic)
            #expect(report.firstDivergence?.kind == .configurationMismatch)
        }
        let truncated = SyncReplayRunTrace(runIndex: 2, randomSeed: first.randomSeed,
            globalQuantumUS: first.globalQuantumUS, events: Array(first.events.prefix(1)), sramDigests: first.sramDigests)
        let diff = SyncReplayComparator.firstDifference(baseline: first, candidate: truncated)
        #expect(diff?.eventIndex == 1)
        #expect(diff?.nodeIndex == first.events[1].nodeIndex)
        #expect(diff?.virtualTimeNS == first.events[1].virtualTimeNS)
    }

    @Test func jointScenarioRequiresCorrectNodesAndPins() throws {
        let nodes = JointCoSimTopologySpec.standardFourNode.nodes
        for invalid in [[], Array(nodes.dropLast()), Array(nodes.reversed())] {
            let topology = JointCoSimTopologySpec(name: "错误布局", nodes: invalid)
            #expect(throws: LabFailure.self) { try JointCoSimScenarioRunner.runOnce(runIndex: 0, spec: topology) }
        }
        var broken = nodes
        broken[1] = .init(nodeIndex: 1, name: "温控", profile: .mini103, role: .f103TempSlave,
            rs485StationAddress: 1, pinBindings: ["PA16", "PB", "PC1"].map {
                JointCoSimPinBinding(peripheral: "RS485", signal: "DE", pin: $0, alternateFunction: nil)
            }, transceivers: [])
        let issues = JointCoSimPinTransceiverValidator.validate(.init(name: "引脚越界", nodes: broken))
        #expect(issues.filter { $0.kind == .unsupportedPinForBoard }.count == 3)
    }

    @Test func jointPollingMatchesWireBytes() throws {
        let run = try JointCoSimScenarioRunner.runOnce(runIndex: 0)
        let frames = run.events.filter { $0.kind == .messageDelivered && $0.channel == "RS485" }
        #expect(frames.map(\.payloadHex) == ["010300010001D5CA", "01030200FA3807", "02030002000125F9", "0203020708FFB2"])
    }

    @Test func quantumIsSharedByMonitorAndDeliveryClock() throws {
        let config = RenodeSyncConfiguration(globalQuantumUS: 250)
        #expect(config.renodeSyncCommands().contains("emulation SetGlobalQuantum \"0.000250\""))
        var engine = MultiMCUSyncTimeEngine(nodeNames: ["A", "B"], syncConfig: config)
        for delay: UInt64 in [250_000, 250_001] {
            engine.scheduleMessage(sourceNodeIndex: 0, targetNodeIndex: 1, channel: "UART",
                                   payloadHex: "A5", propagationDelayNS: delay)
        }
        let delivered = try engine.stepSingleNode(nodeIndex: 0, policy: .advancePeersAtSyncQuantum)
        #expect(delivered.map(\.virtualTimeNS) == [250_000])
        #expect(engine.nextVisibleEventTimeNS == 250_001)
    }
}
