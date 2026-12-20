import XCTest
@testable import LabCore

final class RTOSTaskStateHistoryTests: XCTestCase {
    private let a: UInt32 = 0x20000100
    private let b: UInt32 = 0x20000200

    private func table(_ state: RTOSTaskState) -> RTOSTaskTable {
        let task = RTOSTask(tcb: a, name: "A", priority: 2, state: state, detail: state.rawValue,
                            wake: nil, remaining: nil)
        return RTOSTaskTable(tasks: [task], tick: 9, kernelCount: 1)
    }

    func testNoInferredChangesAcrossGapsOrReuse() throws {
        var history = RTOSTaskStateHistory()
        history.observe(pause: 1, tick: 9, table: table(.blocked), generations: [a: 1])
        history.observe(pause: 1, tick: 9, table: table(.blocked), generations: [a: 1])
        XCTAssertEqual(history.points.count, 1)
        history.observe(pause: 2, tick: 9, table: table(.running), generations: [a: 1])
        let second = history.points[1]
        XCTAssertEqual(history.change(at: second, task: second.tasks[0]), "上次观测为 阻塞")
        history.observe(pause: 3, tick: 10, table: table(.ready), generations: [a: 2])
        let third = history.points[2]
        XCTAssertEqual(history.departed(at: third).map(\.tcb), [a])
        XCTAssertEqual(history.change(at: third, task: third.tasks[0]), "地址复用 · 新代次")
        history.observe(pause: 4, tick: 11, table: nil, generations: [:])
        XCTAssertTrue(history.departed(at: history.points[3]).isEmpty)
        history.observe(pause: 5, tick: 15, table: table(.suspended), generations: [a: 2])
        let fifth = history.points[4]
        XCTAssertNil(history.change(at: fifth, task: fifth.tasks[0]))
        history.observe(pause: 6, tick: 16, table: table(.ready), generations: [:])
        XCTAssertNil(history.change(at: history.points[5], task: fifth.tasks[0]))
        for pause in 7...40 {
            history.observe(pause: UInt64(pause), tick: nil, table: nil, generations: [:])
        }
        XCTAssertEqual(history.points.count, 32)
        XCTAssertEqual(history.dropped, 8)
    }

    func testSameTickSwitchesAndWrapKeepOriginalIntervals() throws {
        let words: [UInt32] = [0x31545246, 1000, 3, 0,
                               .max, a, 1, 65, 0, 0,
                               .max, b, 1, 66, 0, 0,
                               2, a, 1, 65, 0, 0]
        let sample = try RTOSSnapshot(tick: 3, current: a, count: 2, running: true, words: words)
        XCTAssertEqual(sample.switches(for: nil).map(\.id), [1, 2, 3])
        XCTAssertEqual(sample.switches(for: a).map(\.id), [1, 3])
        XCTAssertEqual(sample.switches(for: a).compactMap(\.elapsed), [0, 1])
        XCTAssertEqual(sample.events.map { sample.tickOffset(of: $0) }, [0, 0, 3])
        XCTAssertTrue(sample.switches(for: 0x20000300).isEmpty)
    }
}
