import XCTest
@testable import LabCore

final class RTOSCycleEvidenceTests: XCTestCase {
    private func sample(_ tick: UInt32, kind: String = "互斥锁", timed: Bool = false,
                        gap: Bool = false, done: Bool = false, offset: UInt32 = 0) -> RTOSDiagnosis {
        let tasks = ["A","B"].enumerated().map { i, name in
            RTOSTask(tcb: 0x20001000 + UInt32(256*i), name: name, priority: 2,
                     state: done ? .ready : .blocked, detail: "", wake: timed ? 0 : nil, remaining: nil)
        }
        var objects: [RTOSSyncReport.Object] = []
        if !done {
            for i in tasks.indices {
                objects.append(.init(id: 0x20004000 + UInt32(128*i) + offset, name: "M", kind: kind,
                                     value: 0, capacity: 1, holder: tasks[i], basePriority: 2,
                                     waits: [.init(task: tasks[1-i])]))
            }
        }
        return RTOSDiagnosis(table: .init(tasks: tasks,tick: tick,kernelCount: 2),
                             sync: .init(tick: tick,objects: objects,notifications: [],warnings: []),
                             queues: nil,issues: gap ? ["缺少部分任务"] : [],heap: nil,heapError: nil,
                             experiment: nil,tick: tick)
    }

    func testWrapResolutionAndArchive() throws {
        let a = sample(.max), b = sample(1), c = sample(2,done: true)
        var h = RTOSHistory()
        h.record(a)
        h.record(a)
        XCTAssertEqual(a.evidence(for: a.cycles[0],history: h), .observed)
        h.record(b)
        XCTAssertEqual(b.evidence(for: b.cycles[0],history: h), .persistent(2))
        h.record(c)
        let restored = try RTOSHistory.restore(h.json())
        XCTAssertEqual(c.resolvedCycles(history: restored), b.cycles)
        XCTAssertTrue(restored.entries.last!.report.cycles.isEmpty)
        XCTAssertEqual(restored.entries.count, 3)
    }

    func testGapsTimingAndObjectIdentity() {
        var h = RTOSHistory()
        h.record(sample(12))
        for (next, result) in [(sample(11), RTOSDiagnosis.Evidence.observed),
                               (sample(13,gap: true), .incomplete), (sample(14), .observed),
                               (sample(15,offset: 32), .observed), (sample(15), .observed),
                               (sample(16,timed: true), .timed)] {
            h.record(next)
            XCTAssertEqual(next.evidence(for: next.cycles[0],history: h), result)
        }
        let unknown = sample(17,gap: true,done: true)
        h.record(unknown)
        XCTAssertTrue(unknown.resolvedCycles(history: h).isEmpty)
    }

    func testNoOwnersForSignallingObjects() {
        for kind in ["二值信号量", "计数信号量", "事件组"] {
            let snapshot = sample(3,kind: kind)
            XCTAssertTrue(snapshot.cycles.isEmpty)
            XCTAssertTrue(snapshot.rows.allSatisfy { $0.owner == nil && !$0.resource.isEmpty })
        }
    }
}
