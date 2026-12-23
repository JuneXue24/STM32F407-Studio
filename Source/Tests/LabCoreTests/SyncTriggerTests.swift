import Foundation
import XCTest
@testable import LabCore

final class SyncTriggerTests: XCTestCase {
    func testMotorStallEndToEndRelativeOrderAcrossViews() throws {
        let result = try SyncMotorStallScenario.run()
        let capture = result.capture

        XCTAssertEqual(capture.masterTriggerEventID, result.stallCurrentEventID)
        XCTAssertTrue(capture.windowStartNS <= capture.masterTriggerTimeNS)
        XCTAssertTrue(capture.windowEndNS >= capture.masterTriggerTimeNS)
        XCTAssertEqual(capture.windowEndNS - capture.windowStartNS, 10_000_000)
        XCTAssertEqual(capture.preTriggerNS, 3_000_000)
        XCTAssertEqual(capture.postTriggerNS, 7_000_000)

        // 所有参与冻结的仪器视图必须共享同一时间窗且记录各自采样偏移
        XCTAssertEqual(capture.channels.count, 5)
        for ch in capture.channels {
            XCTAssertEqual(ch.windowStartNS, capture.windowStartNS)
            XCTAssertEqual(ch.windowEndNS, capture.windowEndNS)
            XCTAssertEqual(capture.channelOffsets[ch.sourceID], ch.samplingOffsetNS)
        }
        XCTAssertEqual(capture.channelOffsets[SyncMotorStallScenario.scopeCurrentSourceID], 12_000)
        XCTAssertEqual(capture.channelOffsets[SyncMotorStallScenario.logicControlSourceID], -4_000)
        XCTAssertEqual(capture.channelOffsets[SyncMotorStallScenario.canAlarmSourceID], 18_000)
        XCTAssertEqual(capture.channelOffsets[SyncMotorStallScenario.powerRailSourceID], 25_000)

        // 核对各视图相对顺序：电机堵转电流变化 < 控制动作 < CAN 报警
        XCTAssertTrue(result.relativeOrderValid)
        XCTAssertEqual(result.decodedCANAlarm.identifier, 0x180)
        XCTAssertTrue(result.decodedCANAlarm.verification.crc.isVerified)
        XCTAssertTrue(result.allAlignmentWithinBudget)
        XCTAssertLessThanOrEqual(result.currentToControlAlignmentErrorNS, capture.timeResolutionBudgetNS)
        XCTAssertLessThanOrEqual(result.controlToCANAlignmentErrorNS, capture.timeResolutionBudgetNS)

        // 校验冻结窗内包含预触发样本与多仪器视图观测
        XCTAssertGreaterThanOrEqual(capture.observations(for: .oscilloscope).count, 2)
        XCTAssertGreaterThanOrEqual(capture.observations(for: .logicAnalyzer).count, 1)
        XCTAssertGreaterThanOrEqual(capture.observations(for: .protocolDecoder).count, 1)
        XCTAssertGreaterThanOrEqual(capture.observations(for: .powerSupply).count, 1)
        XCTAssertGreaterThanOrEqual(capture.observations(for: .busMonitor).count, 1)
    }

    func testCrossSourceAlignmentErrorWithinResolutionBudget() throws {
        let cfg = SyncTriggerConfiguration(
            source: .digitalEdge(sourceID: "logic.trig", instrument: .logicAnalyzer),
            condition: .risingEdge,
            windowDurationNS: 4_000_000,
            preTriggerNS: 1_000_000,
            endPolicy: .freezeSingle
        )
        let coord = SyncCaptureCoordinator(configuration: cfg)
        coord.registerSource(sourceID: "logic.trig", instrument: .logicAnalyzer, label: "TRIG", resolutionNS: 100, samplingOffsetNS: -500)
        coord.registerSource(sourceID: "scope.ch1", instrument: .oscilloscope, label: "CH1", resolutionNS: 2_000, samplingOffsetNS: 4_000)
        coord.registerSource(sourceID: "can.rx", instrument: .protocolDecoder, label: "CAN", resolutionNS: 4_000, samplingOffsetNS: 10_000)

        try coord.arm(atVirtualTimeNS: 0)
        coord.recordDigital(sourceID: "logic.trig", rawSourceTimeNS: 1_999_500, level: 0)
        // 真实触发时刻 t = 2_000_000 ns（raw = 2_000_000 - 500 = 1_999_500 -> 不，用 2_000_000 + (-500) = 1_999_500；前一点设为 1_500_000）
        coord.reset()
        try coord.arm(atVirtualTimeNS: 0)
        coord.recordDigital(sourceID: "logic.trig", rawSourceTimeNS: 1_499_500, level: 0)
        let trigObs = coord.recordDigital(sourceID: "logic.trig", rawSourceTimeNS: 1_999_500, level: 1) // unified = 2_000_000
        let scopeObs = coord.recordAnalog(sourceID: "scope.ch1", rawSourceTimeNS: 2_254_000, value: 2500, unit: "mV") // unified = 2_250_000 (+250 µs)
        let canObs = coord.recordProtocolFrame(sourceID: "can.rx", protocolName: "CAN", rawSourceTimeNS: 2_610_000, frameID: 0x201, summary: "OK", payloadHex: "AA55") // unified = 2_600_000 (+600 µs)
        let frozen = try XCTUnwrap(coord.advanceTime(toVirtualTimeNS: 5_100_000))

        XCTAssertEqual(frozen.masterTriggerEventID, trigObs.id)
        XCTAssertEqual(frozen.timeResolutionBudgetNS, 4_000)
        XCTAssertTrue(frozen.alignmentWithinBudget)
        XCTAssertEqual(frozen.crossSourceAlignmentErrorNS(fromEventID: trigObs.id, toEventID: scopeObs.id, expectedTrueDeltaNS: 250_000), 0)
        XCTAssertEqual(frozen.crossSourceAlignmentErrorNS(fromEventID: trigObs.id, toEventID: canObs.id, expectedTrueDeltaNS: 600_000), 0)
    }

    func testUntriggeredTimeoutAndRecovery() throws {
        let cfg = SyncTriggerConfiguration(
            source: .analogThreshold(sourceID: "scope.i", instrument: .oscilloscope),
            condition: .risingThreshold(1_500),
            windowDurationNS: 2_000_000,
            preTriggerNS: 500_000,
            endPolicy: .freezeSingle,
            timeoutNS: 5_000_000
        )
        let coord = SyncCaptureCoordinator(configuration: cfg)
        coord.registerSource(sourceID: "scope.i", instrument: .oscilloscope, label: "I", resolutionNS: 1_000)

        try coord.arm(atVirtualTimeNS: 0)
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 1_000_000, value: 300, unit: "mA")
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 4_000_000, value: 500, unit: "mA")
        XCTAssertEqual(coord.state, .armed)
        XCTAssertNil(coord.advanceTime(toVirtualTimeNS: 5_100_000))
        XCTAssertEqual(coord.state, .timedOut)
        XCTAssertEqual(coord.timeoutCount, 1)
        XCTAssertNil(coord.latestFrozen)

        // 从未触发超时态恢复重新武装并成功捕获真实触发
        try coord.arm(atVirtualTimeNS: 6_000_000)
        XCTAssertEqual(coord.state, .armed)
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 6_500_000, value: 400, unit: "mA")
        let trig = coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 7_000_000, value: 1_800, unit: "mA")
        XCTAssertEqual(coord.state, .triggered)
        let frozen = try XCTUnwrap(coord.advanceTime(toVirtualTimeNS: 8_600_000))
        XCTAssertEqual(coord.state, .frozen)
        XCTAssertEqual(frozen.masterTriggerEventID, trig.id)
    }

    func testRepeatedTriggerAutoRearmAndSingleFreezeIsolation() throws {
        let cfg = SyncTriggerConfiguration(
            source: .analogThreshold(sourceID: "scope.i", instrument: .oscilloscope),
            condition: .risingThreshold(1_000),
            windowDurationNS: 1_000_000,
            preTriggerNS: 200_000,
            endPolicy: .rearmAuto,
            holdoffNS: 1_500_000
        )
        let coord = SyncCaptureCoordinator(configuration: cfg)
        coord.registerSource(sourceID: "scope.i", instrument: .oscilloscope, label: "I", resolutionNS: 1_000)
        try coord.arm(atVirtualTimeNS: 0)

        // 第一次触发
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 500_000, value: 200, unit: "mA")
        let t1 = coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 1_000_000, value: 1_400, unit: "mA")
        let cap1 = try XCTUnwrap(coord.advanceTime(toVirtualTimeNS: 1_900_000))
        XCTAssertEqual(cap1.masterTriggerEventID, t1.id)
        XCTAssertEqual(coord.state, .armed) // 自动重装

        // 处于 holdoff 期内的再次越阈应被抑止
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_000_000, value: 300, unit: "mA")
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_200_000, value: 1_500, unit: "mA")
        XCTAssertEqual(coord.state, .armed)

        // 超过 holdoff 后第二次触发应成功捕获并产生独立冻结窗与新主触发 ID
        coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 2_600_000, value: 300, unit: "mA")
        let t2 = coord.recordAnalog(sourceID: "scope.i", rawSourceTimeNS: 3_000_000, value: 1_600, unit: "mA")
        let cap2 = try XCTUnwrap(coord.advanceTime(toVirtualTimeNS: 3_900_000))
        XCTAssertEqual(cap2.masterTriggerEventID, t2.id)
        XCTAssertGreaterThan(cap2.masterTriggerEventID, cap1.masterTriggerEventID)
        XCTAssertEqual(coord.frozenHistory.count, 2)
    }

    func testManualCancelAndRecovery() throws {
        let cfg = SyncTriggerConfiguration(
            source: .digitalEdge(sourceID: "logic.k1", instrument: .logicAnalyzer),
            condition: .risingEdge,
            windowDurationNS: 2_000_000,
            preTriggerNS: 500_000,
            endPolicy: .manualStop
        )
        let coord = SyncCaptureCoordinator(configuration: cfg)
        coord.registerSource(sourceID: "logic.k1", instrument: .logicAnalyzer, label: "K1", resolutionNS: 100)

        // 1. 等待触发期间手动取消 -> 可恢复
        try coord.arm(atVirtualTimeNS: 0)
        coord.cancel()
        XCTAssertEqual(coord.state, .cancelled)
        XCTAssertEqual(coord.cancelledCount, 1)

        // 2. 重新武装并触发后（manualStop 尚未冻结）手动取消 -> 可恢复
        try coord.arm(atVirtualTimeNS: 1_000_000)
        coord.recordDigital(sourceID: "logic.k1", rawSourceTimeNS: 1_100_000, level: 0)
        coord.recordDigital(sourceID: "logic.k1", rawSourceTimeNS: 1_200_000, level: 1)
        XCTAssertEqual(coord.state, .triggered)
        coord.cancel()
        XCTAssertEqual(coord.state, .cancelled)
        XCTAssertNil(coord.activeTriggerEventID)
        XCTAssertEqual(coord.cancelledCount, 2)

        // 3. 再次恢复并完成手动冻结
        try coord.arm(atVirtualTimeNS: 2_000_000)
        coord.recordDigital(sourceID: "logic.k1", rawSourceTimeNS: 2_100_000, level: 0)
        let trig = coord.recordDigital(sourceID: "logic.k1", rawSourceTimeNS: 2_500_000, level: 1)
        let frozen = try XCTUnwrap(coord.freezeNow())
        XCTAssertEqual(coord.state, .frozen)
        XCTAssertEqual(frozen.masterTriggerEventID, trig.id)
    }

    func testProjectSettingsBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "logic": false,
          "decoder": "UART",
          "baud": 115200
        }
        """
        let decoded = try JSONDecoder().decode(InstrumentSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertFalse(decoded.syncTriggerEnabled)
        XCTAssertEqual(decoded.syncPreTriggerPercent, 25)
        XCTAssertEqual(decoded.syncEndPolicy, .freezeSingle)

        var updated = decoded
        updated.syncTriggerEnabled = true
        updated.syncPreTriggerPercent = 30
        updated.syncEndPolicy = .rearmAuto
        let roundTrip = try JSONDecoder().decode(InstrumentSettings.self, from: JSONEncoder().encode(updated))
        XCTAssertTrue(roundTrip.syncTriggerEnabled)
        XCTAssertEqual(roundTrip.syncPreTriggerPercent, 30)
        XCTAssertEqual(roundTrip.syncEndPolicy, .rearmAuto)
    }
}
