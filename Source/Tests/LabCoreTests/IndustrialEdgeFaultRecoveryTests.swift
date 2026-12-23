import XCTest
@testable import LabCore

final class IndustrialEdgeFaultRecoveryTests: XCTestCase {
    func testAllSixFaultsCompleteSixPhasesOnIsolatedTemporaryRacks() {
        var rackIDs = Set<UUID>()
        for fault in IndustrialEdgeFaultKind.allCases {
            let plan = IndustrialEdgeFaultRecoveryPlan.single(fault)
            let report = IndustrialEdgeFaultRecoveryRunner.run(plan: plan)
            rackIDs.insert(report.rackID)
            XCTAssertTrue(report.allPassed, "\(fault.title) 验收失败")
            XCTAssertEqual(report.traces.count, 1)
            XCTAssertEqual(report.traces[0].phases.map(\.phase), IndustrialEdgeFaultPhase.allCases)
        }
        XCTAssertEqual(rackIDs.count, 6)
    }

    func testStallLatchedFaultDoesNotAutoClearOnWithdraw() {
        let report = IndustrialEdgeFaultRecoveryRunner.run(plan: .single(.stall))
        XCTAssertTrue(report.allPassed)
        let trace = report.traces[0]
        XCTAssertTrue(trace.latchedHeldOnWithdraw)
        let withdrawn = trace.phases.first { $0.phase == .withdrawn }
        XCTAssertEqual(withdrawn?.faultLatched, true)
        XCTAssertEqual(withdrawn?.alarmActive, true)
        XCTAssertEqual(withdrawn?.controlState, .faultLatched)
        let recovered = trace.phases.first { $0.phase == .recovered }
        XCTAssertEqual(recovered?.faultLatched, false)
        XCTAssertEqual(recovered?.controlState, .running)
    }

    func testSavablePlanRoundTripAndOrderedTwoFaultSuperposition() throws {
        let plan = IndustrialEdgeFaultRecoveryPlan.orderedPair(first: .stall, second: .mqttOffline)
        let data = try JSONEncoder().encode(plan)
        let decoded = try JSONDecoder().decode(IndustrialEdgeFaultRecoveryPlan.self, from: data)
        XCTAssertEqual(decoded, plan)

        let report = IndustrialEdgeFaultRecoveryRunner.run(plan: decoded)
        XCTAssertTrue(report.allPassed)
        XCTAssertEqual(report.traces.map(\.fault), [.stall, .mqttOffline])
        XCTAssertTrue(report.traces.allSatisfy { $0.phases.count == 6 })
    }
}
