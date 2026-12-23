import XCTest
@testable import LabCore

final class IndustrialEdgeMQTTReportingTests: XCTestCase {
    func testInitialConnectAndContinuousReportingWithProjectAndLegacyTopics() {
        let result = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .initialConnectAndContinuousReporting)
        XCTAssertTrue(result.allVerifiedReceived)
        XCTAssertEqual(result.connectCount, 1)
        XCTAssertEqual(result.correlations.count, 4)
        XCTAssertEqual(result.correlations[0].topic, "industrialedge/f407/telemetry")
        XCTAssertEqual(result.correlations[3].topic, "stm32/telemetry/motor")
        XCTAssertEqual(result.peerLedger.processedBusinessKeys.count, 4)
    }

    func testReconnectFlushesLocallyEnqueuedMessageOnNewSession() {
        let result = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .reconnectRecovery)
        XCTAssertTrue(result.allVerifiedReceived)
        XCTAssertEqual(result.connectCount, 2)
        XCTAssertEqual(result.reconnectCount, 1)
        XCTAssertEqual(result.correlations.first { $0.businessSequence == 3 }?.sessionID, 2)
        XCTAssertEqual(result.peerLedger.processedBusinessKeys.count, 4)
    }

    func testDelayedAckTriggersDuplicateDeliveryAndPeerDeduplicates() {
        let result = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .delayedAckAndDuplicateDelivery)
        XCTAssertTrue(result.allVerifiedReceived)
        let seq2 = result.correlations.first { $0.businessSequence == 2 }
        XCTAssertEqual(seq2?.attemptCount, 2)
        let arrivals = result.peerLedger.arrivals.filter { $0.businessSequence == 2 }
        XCTAssertEqual(arrivals.count, 2)
        XCTAssertTrue(arrivals[1].dupFlag)
        XCTAssertTrue(arrivals[1].wasDuplicateBusinessKey)
        XCTAssertEqual(result.peerLedger.processedBusinessKeys.count, 2)
    }

    func testPanelShowsSentDoesNotSubstituteForPeerReceiptEvidence() {
        let result = IndustrialEdgeMQTTReportScenarioRunner.run(scenario: .panelSentNotProofOfReceipt)
        XCTAssertFalse(result.allVerifiedReceived)
        XCTAssertEqual(result.correlations.first?.panelShowsSent, true)
        XCTAssertEqual(result.correlations.first?.isPanelSentWithoutPeerEvidence, true)
        XCTAssertTrue(result.peerLedger.arrivals.isEmpty)
        XCTAssertTrue(result.diagnostics.contains { $0.kind == .panelSentWithoutPeerEvidence })
    }
}
