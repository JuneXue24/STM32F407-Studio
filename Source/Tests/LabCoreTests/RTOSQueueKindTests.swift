import XCTest
@testable import LabCore

final class RTOSQueueKindTests: XCTestCase {
    func testKindsRequireMatchingWidthAndGeneration() {
        var report = RTOSQueueReport.renderingFixture
        report.applyKinds([2, 2, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(report.queues[0].element, .raw)
        report.applyKinds([1, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(report.queues[0].element, .raw)
        report.applyKinds([1, 2, 1, 2, 0, 0, 0, 0])
        XCTAssertEqual(report.queues[0].element, .raw)
        report.applyKinds([1, 2, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(report.queues[0].element, .pointer)
        XCTAssertEqual(report.queues[0].messages.compactMap(\.value), [102, 103, 104])
    }

    func testAutomaticLayoutDoesNotInheritTypeAndISRHasNoTCB() {
        var report = RTOSQueueReport.renderingFixture
        report.automatic = true
        report.applyKinds([1, 2, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(report.queues[0].element, .raw)
        let event = RTOSQueue.Event(id: 5, tick: 1, tcb: 0, action: "ISR 窥视", before: 1, preview: nil, exception: 15)
        XCTAssertEqual(event.context, "SysTick")
        XCTAssertNil(event.preview)
    }
}
