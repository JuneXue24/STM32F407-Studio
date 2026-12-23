import XCTest
@testable import LabCore

final class IndustrialEdgeBackfillTests: XCTestCase {
    func testCanonicalT0ToT4WithRepeatedRestartsAndDeduplication() {
        let report = IndustrialEdgeBackfillScenarioRunner.runCanonicalT0ToT4()
        XCTAssertTrue(report.isFullyVerified)
        XCTAssertTrue(report.repeatedRestartIdempotent)
        XCTAssertTrue(report.unexplainedMissingKeys.isEmpty)

        // T0
        let t0 = report.step("T0")
        XCTAssertEqual(t0?.receiverLedgerSnapshot.acceptedOrder, ["A"])
        XCTAssertEqual(t0?.pendingLabels, [])

        // T1
        let t1 = report.step("T1")
        XCTAssertEqual(t1?.mediaSnapshot.records.count, 4)
        XCTAssertEqual(t1?.pendingLabels, ["B", "C", "D"])
        XCTAssertEqual(t1?.receiverLedgerSnapshot.acceptedOrder, ["A"])

        // T2
        let t2 = report.step("T2")
        XCTAssertEqual(t2?.bootGeneration, 2)
        XCTAssertEqual(t2?.pendingLabels, ["B", "C", "D"])
        XCTAssertEqual(t2?.nextSequence, 5)

        // T3
        let t3 = report.step("T3")
        XCTAssertEqual(t3?.bootGeneration, 3)
        XCTAssertEqual(t3?.receiverLedgerSnapshot.acceptedOrder, ["A", "B"])
        XCTAssertEqual(t3?.pendingLabels, ["B", "C", "D"])

        // T4
        let t4 = report.step("T4")
        XCTAssertEqual(t4?.receiverLedgerSnapshot.acceptedOrder, ["A", "B", "C", "D", "E"])
        XCTAssertEqual(t4?.receiverLedgerSnapshot.rawDeliveryCount(forLabel: "B"), 2)
        XCTAssertEqual(t4?.pendingLabels, [])
        XCTAssertEqual(t4?.mediaSnapshot.committedAckSequence, 5)
    }
}
