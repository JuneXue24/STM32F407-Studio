import XCTest
@testable import LabCore

final class PerformanceBenchmarkTests: XCTestCase {
    func testSuiteCoversAllFiveWorkloadsWithWarmupAndFiveRounds() {
        let (report, snapshots) = PerformanceBenchmarkRunner.runSuite(
            warmupRounds: 1,
            measuredRounds: 5,
            samplesPerChannel: 32
        )
        XCTAssertTrue(report.coversAllWorkloads)
        XCTAssertTrue(report.allMeetMinimumProtocol)
        XCTAssertEqual(snapshots.count, BenchmarkWorkload.allCases.count)
    }

    func testFidelityGuardDetectsDroppedSample() {
        let baseline = BenchmarkFidelitySnapshot(
            firmwareResultHex: "0x12345678",
            protocolSequence: ["B0:SYNC:4"],
            rawSamples: [10, 20, 30, 40]
        )
        let dropped = BenchmarkFidelitySnapshot(
            firmwareResultHex: "0x12345678",
            protocolSequence: ["B0:SYNC:4"],
            rawSamples: [10, 20, 40]
        )
        XCTAssertTrue(BenchmarkFidelityGuard.verifyEquivalent(baseline: baseline, optimized: baseline))
        XCTAssertFalse(BenchmarkFidelityGuard.verifyEquivalent(baseline: baseline, optimized: dropped))
    }

    func testBoundedHistoryAndCacheAndDirtyTracker() {
        var history = BoundedHistoryBuffer<Int>(capacity: 2)
        history.append(1)
        history.append(2)
        history.append(3)
        XCTAssertEqual(history.elements(), [2, 3])
        XCTAssertEqual(history.droppedCount, 1)

        let cache = SerializationCache<String>()
        let first = cache.data(for: "k", revision: 1) { Data("v1".utf8) }
        let second = cache.data(for: "k", revision: 1) { Data("v2".utf8) }
        XCTAssertEqual(first, second)
        XCTAssertEqual(cache.hitCount, 1)
        XCTAssertEqual(cache.missCount, 1)

        var tracker = DirtyRegionTracker<String>()
        tracker.markDirty("registers")
        XCTAssertTrue(tracker.hasPendingChanges)
        XCTAssertEqual(tracker.consumeDirty(), ["registers"])
        XCTAssertFalse(tracker.hasPendingChanges)
    }
}
