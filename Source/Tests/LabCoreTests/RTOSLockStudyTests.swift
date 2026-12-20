import XCTest
@testable import LabCore

final class RTOSLockStudyTests: XCTestCase {
    private let low: UInt32 = 0x20000100
    private let medium: UInt32 = 0x20000200
    private let high: UInt32 = 0x20000300

    private func fixture() -> [UInt32] {
        var words: [UInt32] = [0x314b434c, 0, 4, low, medium, high, 1, 4]
        for (step, priority, owner, second) in [(4,4,low,low), (5,4,0,low), (7,4,high,low), (6,1,0,0)] {
            words += [10,3,UInt32(step),UInt32(priority),0x20000500,owner,second,owner == 0 ? 1 : 0]
        }
        words += Array(repeating: 0, count: RTOSLockStudy.wordCount - words.count)
        return words
    }

    private func parse(_ words: [UInt32]) throws -> RTOSLockStudy {
        let tasks = [low, medium, high].map { address in
            RTOSTask(tcb: address, name: "Task", priority: 1, state: .blocked, detail: "", wake: nil, remaining: nil)
        }
        return try RTOSLockStudy(words, tasks: tasks)
    }

    func testRecordedPriorityIsNeverReplacedByAnAssumption() throws {
        var words = fixture()
        let study = try parse(words)
        XCTAssertEqual(study.events.map(\.effective), [4,4,4,1])
        XCTAssertEqual(study.events.map(\.id), [1,2,3,4])
        XCTAssertEqual(study.events[1].otherOwner, low)
        words[19] = 1
        XCTAssertEqual(try parse(words).events[1].effective, 1)
    }

    func testInvalidActorsAndTornRecords() {
        for (index, value) in [(1,1),(2,25),(3,0),(9,0),(10,9),(12,5),(13,99),(15,3),(18,4)] {
            var words = fixture()
            words[index] = UInt32(value)
            XCTAssertThrowsError(try parse(words))
        }
    }
}
