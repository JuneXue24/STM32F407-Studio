import XCTest
@testable import LabCore

final class RTOSSemaphoreTests: XCTestCase {
    private let counter: UInt32 = 0x20000100
    private let gate: UInt32 = 0x20000200
    private let task: UInt32 = 0x20000400

    private func fixture() -> [UInt32] {
        var words: [UInt32] = [0x314d5346, 0, 4, task, counter, 2, gate, 0,
                               .max, gate, 4, 2, 0, 2,
                               1, gate, 5, 1, 1, 1,
                               1, gate, 6, 2, .max, 2,
                               1, gate, 7, 2, 0, 2]
        words += Array(repeating: 0, count: RTOSSemaphoreTrace.wordCount - words.count)
        return words
    }

    private func parse(_ words: [UInt32]) throws -> RTOSSemaphoreTrace {
        let objects: [RTOSSyncReport.Object] = [
            .init(id: counter, name: "counter", kind: "计数信号量", value: 5, capacity: 5,
                  holder: nil, basePriority: nil, waits: []),
            .init(id: gate, name: "gate", kind: "二值信号量", value: 0, capacity: 1,
                  holder: nil, basePriority: nil, waits: [])
        ]
        let high = RTOSTask(tcb: task, name: "High", priority: 4, state: .blocked,
                            detail: "", wake: nil, remaining: nil)
        return try RTOSSemaphoreTrace(words, objects: objects, tasks: [high])
    }

    func testUnknownResultIsNotInferredFromWakeOrCount() throws {
        let trace = try parse(fixture())
        XCTAssertEqual(trace.events.map(\.id), [1,2,3,4])
        XCTAssertEqual(trace.events[1].higherPriorityWoken, true)
        XCTAssertNil(trace.events[2].count)
        XCTAssertNil(trace.events[3].success)
        XCTAssertTrue(trace.csv().contains(",15,1,1,1"))
    }

    func testRefusesIncompleteOrMismatchedEvidence() {
        XCTAssertThrowsError(try parse([]))
        for (index, value) in [(1,1),(2,17),(3,0),(4,0),(5,6),(7,2),(10,99),(12,2),(17,4),(19,5)] {
            var words = fixture()
            words[index] = UInt32(value)
            XCTAssertThrowsError(try parse(words))
        }
    }
}
