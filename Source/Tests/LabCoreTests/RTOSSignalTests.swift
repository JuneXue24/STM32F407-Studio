import XCTest
@testable import LabCore

final class RTOSSignalTests: XCTestCase {
    func testSeparateReturnValueAndClearedState() throws {
        let report = RTOSSyncReport.renderingFixture
        let task = try XCTUnwrap(report.notifications.first?.task.id)
        let group = try XCTUnwrap(report.objects.first { $0.kind == "事件组" }?.id)
        var words: [UInt32] = [0x31475346, 0, 2, 0,
                               15, 4, task, group, 0x44, 0x44, 0, 1,
                               15, 7, task, 0, 0x99, 0x42, 0x42, 0]
        words += Array(repeating: 0, count: RTOSSignalTrace.wordCount - words.count)
        let trace = try RTOSSignalTrace(words, report: report)
        XCTAssertEqual(trace.events.first?.value, 0x44)
        XCTAssertEqual(trace.events.first?.after, 0)
        XCTAssertEqual(trace.events.last?.result, "已有待处理通知")
        XCTAssertEqual(trace.events.last?.value, trace.events.last?.after)
        for (i,v) in [(0,0),(1,1),(5,100),(6,0),(7,3),(8,0x01000000),(15,3),(19,5)] {
            var bad = words
            bad[i] = UInt32(v)
            XCTAssertThrowsError(try RTOSSignalTrace(bad, report: report))
        }
    }

    func testWrapKeepsSequenceAndUnknownResult() throws {
        let report = RTOSSyncReport.renderingFixture
        let task = try XCTUnwrap(report.notifications.first?.task.id)
        var words = [UInt32](repeating: 0, count: RTOSSignalTrace.wordCount)
        words[0] = 0x31475346
        words[2] = 34
        for i in 2..<34 {
            let start = 4 + (i % 32) * 8
            let row: [UInt32] = [UInt32(i), 9, task, 0, 0, 1, 1, 2]
            words.replaceSubrange(start..<(start + 8), with: row)
        }
        let trace = try RTOSSignalTrace(words, report: report)
        XCTAssertEqual(trace.dropped, 2)
        XCTAssertEqual(trace.events.first?.id, 3)
        XCTAssertEqual(trace.events.last?.id, 34)
        XCTAssertEqual(trace.events.last?.result, "未知")
    }
}
