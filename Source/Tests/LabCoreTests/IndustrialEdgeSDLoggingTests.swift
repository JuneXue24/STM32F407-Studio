import XCTest
@testable import LabCore

final class IndustrialEdgeSDLoggingTests: XCTestCase {
    func testCrossSectorAndCrossFileReconciliation() {
        let report = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .crossSectorAndCrossFile)
        XCTAssertTrue(report.isReconciled)
        XCTAssertEqual(report.producedCount, 10)
        XCTAssertEqual(report.committedCount, 10)
        XCTAssertGreaterThanOrEqual(report.fileCount, 3)
        XCTAssertGreaterThanOrEqual(report.totalSectorsSpanned, 6)
        XCTAssertEqual(report.lossCounters.total, 0)
        XCTAssertEqual(report.lastCommittedPosition?.sequenceNumber, 10)
    }

    func testDiskFullAndBackpressureIndependentLossCounters() {
        let report = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .diskFullAndBackpressure)
        XCTAssertTrue(report.isReconciled)
        XCTAssertEqual(report.committedCount, 4)
        XCTAssertEqual(report.lossCounters.bufferFull, 2)
        XCTAssertEqual(report.lossCounters.outOfSpace, 2)
        XCTAssertEqual(report.lossCounters.writeFailure, 0)
        XCTAssertEqual(report.controlTaskTicksCompleted, 8)
        XCTAssertEqual(report.controlTaskBlockedCount, 0)
    }

    func testCardRemovalAndRemountPreservesConfirmedRecords() {
        let report = IndustrialEdgeSDLoggingScenarioRunner.run(scenario: .cardRemovalAndRemount)
        XCTAssertTrue(report.isReconciled)
        XCTAssertEqual(report.committedCount, 6)
        XCTAssertEqual(report.lossCounters.uncommittedTailDiscarded, 1)
        XCTAssertEqual(report.lossCounters.writeFailure, 2)
        XCTAssertEqual(report.lastCommittedPosition?.sequenceNumber, 9)
        XCTAssertEqual(report.lastCommittedPosition?.bootGeneration, 2)
        XCTAssertEqual(report.controlTaskTicksCompleted, 9)
        XCTAssertEqual(report.controlTaskBlockedCount, 0)
    }
}
