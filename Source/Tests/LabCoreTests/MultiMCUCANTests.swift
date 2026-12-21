import Foundation
import XCTest
@testable import LabCore

final class MultiMCUCANTests: XCTestCase {
    func testTwoTransmittersOneReceiverArbitrationOrderIndependenceAndRetry() {
        // 故意将高 ID (0x300) 节点排在注册顺序首位，低 ID (0x120) 节点排在第二位，验证仲裁与注册顺序无关
        var sim = MultiMCUCANBusSimulator(
            busName: "CAN1-Test",
            nodes: [
                MultiMCUCANNodeConfig(nodeID: "tx_high", nodeName: "F407-HighID", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "tx_low", nodeName: "F103-LowID", role: .normal),
                MultiMCUCANNodeConfig(
                    nodeID: "rx_norm",
                    nodeName: "F103-Receiver",
                    role: .normal,
                    filters: [
                        .standardMask(bankIndex: 0, id: 0x120, mask: 0x7FF, fifoIndex: 0),
                        .standardMask(bankIndex: 1, id: 0x300, mask: 0x7FF, fifoIndex: 1)
                    ]
                )
            ]
        )

        XCTAssertNotNil(sim.enqueueTx(nodeID: "tx_high", id: 0x300, data: [0xBB, 0x01]))
        XCTAssertNotNil(sim.enqueueTx(nodeID: "tx_low", id: 0x120, data: [0xAA, 0x02]))

        // 第一轮：低 ID 0x120 胜出；高 ID 0x300 失败但不涨 TEC，保留在邮箱准备重试
        let r1 = sim.runArbitrationRound(at: 100_000)
        XCTAssertEqual(r1.winnerNodeID, "tx_low")
        XCTAssertEqual(r1.winnerFrameID, 0x120)
        XCTAssertEqual(r1.loserNodeIDs, ["tx_high"])
        XCTAssertTrue(r1.acknowledged)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.tec, 0)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.arbitrationLostCount, 1)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.txRetryCount, 1)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.pendingTxCount, 1)

        // 第二轮：失败方自动重试并成功投递到 rx_norm 的 FIFO1
        let r2 = sim.runArbitrationRound(at: 350_000)
        XCTAssertEqual(r2.winnerNodeID, "tx_high")
        XCTAssertEqual(r2.winnerFrameID, 0x300)
        XCTAssertTrue(r2.acknowledged)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.txSuccessCount, 1)
        XCTAssertEqual(sim.nodeState(for: "tx_high")?.pendingTxCount, 0)

        let rxState = sim.nodeState(for: "rx_norm")!
        XCTAssertEqual(rxState.filterHitCount, 2)
        XCTAssertEqual(rxState.rxDeliveredCount, 2)
        XCTAssertEqual(rxState.fifo0.count, 1)
        XCTAssertEqual(rxState.fifo1.count, 1)
        XCTAssertEqual(rxState.fifo0[0].sourceNodeID, "tx_low")
        XCTAssertEqual(rxState.fifo0[0].sourceNodeName, "F103-LowID")
        XCTAssertEqual(rxState.fifo1[0].sourceNodeID, "tx_high")
        XCTAssertEqual(rxState.fifo1[0].sourceNodeName, "F407-HighID")
    }

    func testDataOverRemoteAndStandardOverExtendedArbitration() {
        var sim = MultiMCUCANBusSimulator(
            nodes: [
                MultiMCUCANNodeConfig(nodeID: "n_ext", nodeName: "Ext", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "n_rtr", nodeName: "RTR", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "n_std", nodeName: "StdData", role: .normal)
            ]
        )
        _ = sim.enqueueTx(nodeID: "n_ext", id: (0x123 << 18) | 0x55, extended: true, remote: false, data: [1])
        _ = sim.enqueueTx(nodeID: "n_rtr", id: 0x123, extended: false, remote: true)
        _ = sim.enqueueTx(nodeID: "n_std", id: 0x123, extended: false, remote: false, data: [2])

        let rounds = sim.drainAllPending()
        XCTAssertEqual(rounds.map(\.winnerNodeID), ["n_std", "n_rtr", "n_ext"])
    }

    func testPassiveMonitorDoesNotProvideAckAndRecoveryRestoresCommunication() {
        var sim = MultiMCUCANBusSimulator(
            nodes: [
                MultiMCUCANNodeConfig(nodeID: "tx", nodeName: "F407-TX", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "rx", nodeName: "F103-RX", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "mon", nodeName: "F103-Monitor", role: .listenOnly)
            ]
        )
        // 被动监听器拒绝发送
        XCTAssertNil(sim.enqueueTx(nodeID: "mon", id: 0x100, data: [0x01]))

        // 正常通信：普通接收端提供 ACK，被动监听器也收到帧并保留来源
        XCTAssertNotNil(sim.enqueueTx(nodeID: "tx", id: 0x101, data: [0xDE, 0xAD]))
        let okRound = sim.runArbitrationRound(at: 100_000)
        XCTAssertTrue(okRound.acknowledged)
        XCTAssertEqual(okRound.ackProviderIDs, ["rx"])
        XCTAssertEqual(okRound.matchedListenerIDs, ["mon"])
        XCTAssertEqual(sim.nodeState(for: "mon")?.fifo0.first?.sourceNodeID, "tx")

        // 断开普通接收端 rx，仅剩被动监听器 mon 在线 -> 绝不提供 ACK，触发 ACK 错误路径直至 Error Passive，但不误判 Bus-Off
        sim.setNodeConnected("rx", connected: false)
        XCTAssertNotNil(sim.enqueueTx(nodeID: "tx", id: 0x102, data: [0xFE, 0xED]))
        for i in 0..<20 {
            let r = sim.runArbitrationRound(at: Int64(200_000 + i * 100_000))
            XCTAssertFalse(r.acknowledged)
            XCTAssertTrue(r.ackProviderIDs.isEmpty)
        }
        let errState = sim.nodeState(for: "tx")!
        XCTAssertEqual(errState.lastError, .ack)
        XCTAssertEqual(errState.errorState, .errorPassive)
        XCTAssertEqual(errState.tec, 128)
        XCTAssertEqual(errState.busOffCount, 0)

        // 恢复普通接收端 rx -> 挂起帧自动重试成功，TEC 递减并恢复至 Error Active
        sim.setNodeConnected("rx", connected: true)
        let recRound = sim.runArbitrationRound(at: 3_000_000)
        XCTAssertTrue(recRound.acknowledged)
        XCTAssertEqual(recRound.ackProviderIDs, ["rx"])
        XCTAssertEqual(sim.nodeState(for: "tx")?.errorState, .errorActive)
        XCTAssertEqual(sim.nodeState(for: "tx")?.tec, 127)
        XCTAssertEqual(sim.nodeState(for: "rx")?.fifo0.last?.id, 0x102)
    }

    func testIndependentBusOffAndExplicitRecovery() {
        var sim = MultiMCUCANBusSimulator(
            nodes: [
                MultiMCUCANNodeConfig(nodeID: "tx", nodeName: "F407-TX", role: .normal),
                MultiMCUCANNodeConfig(nodeID: "rx", nodeName: "F103-RX", role: .normal)
            ]
        )
        for _ in 0..<32 {
            _ = sim.injectNonAckBusError(nodeID: "tx", errorType: .bitDominant)
        }
        XCTAssertEqual(sim.nodeState(for: "tx")?.errorState, .busOff)
        XCTAssertEqual(sim.nodeState(for: "tx")?.busOffCount, 1)
        XCTAssertNil(sim.enqueueTx(nodeID: "tx", id: 0x111, data: [1]))

        XCTAssertTrue(sim.recoverBusOff(nodeID: "tx"))
        XCTAssertEqual(sim.nodeState(for: "tx")?.errorState, .errorActive)
        XCTAssertEqual(sim.nodeState(for: "tx")?.tec, 0)
        XCTAssertNotNil(sim.enqueueTx(nodeID: "tx", id: 0x111, data: [1]))
        XCTAssertTrue(sim.runArbitrationRound().acknowledged)
    }

    func testDetailedSnapshotParsing() throws {
        let raw = "MULTICAN_ 3 10 2 2 4 0 12 3 4 2 1|1 120000 F103-TX2 101 0 0 4 1 5 0 A1000001|2 370000 F407-TX1 201 0 0 4 0 0 3 B2000002"
        let snap = try MultiMCUCANDetailedSnapshot.parse(raw)
        XCTAssertEqual(snap.nodeCount, 3)
        XCTAssertEqual(snap.totalFrames, 10)
        XCTAssertEqual(snap.arbitrationContests, 2)
        XCTAssertEqual(snap.arbitrationLosses, 2)
        XCTAssertEqual(snap.ackErrors, 4)
        XCTAssertEqual(snap.filterHits, 12)
        XCTAssertEqual(snap.filterRejects, 3)
        XCTAssertTrue(snap.isNodeListenOnly(2))
        XCTAssertFalse(snap.isNodeListenOnly(0))
        XCTAssertTrue(snap.isNodeDisconnected(1))
        XCTAssertTrue(snap.strictAckCheck)
        XCTAssertEqual(snap.events.count, 2)
        XCTAssertEqual(snap.events[0].frameID, 0x101)
        XCTAssertTrue(snap.events[0].acknowledged)
        XCTAssertFalse(snap.events[1].acknowledged)
        XCTAssertEqual(snap.events[1].errorCode, 3)
        XCTAssertThrowsError(try MultiMCUCANDetailedSnapshot.parse("BAD"))
    }
}
