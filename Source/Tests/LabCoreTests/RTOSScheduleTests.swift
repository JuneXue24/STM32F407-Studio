import XCTest
@testable import LabCore

final class RTOSScheduleTests: XCTestCase {
    private func ring() -> [UInt32] {
        var words = [UInt32](repeating: 0, count: RTOSSchedule.wordCount)
        words[0] = 0x31455346
        words[2] = 34
        words[3] = 2
        for i in 2..<34 {
            let base = 4 + (i % 32) * 8
            let row: [UInt32] = [UInt32(i / 2), i.isMultiple(of: 2) ? 1 : 2, 0x20000100, 3,
                                 0, 0, i.isMultiple(of: 2) ? 15 : 14, 512]
            words.replaceSubrange(base..<(base + 8), with: row)
        }
        return words
    }

    func testChronologyAndContext() throws {
        let schedule = try RTOSSchedule(ring())
        XCTAssertEqual(schedule.rows.map(\.id), (3...34).map { UInt32($0) })
        XCTAssertEqual(schedule.rows.first?.context, "SysTick")
        XCTAssertEqual(schedule.rows.last?.context, "PendSV")
        XCTAssertEqual(schedule.rows[0].tick, schedule.rows[1].tick)
        XCTAssertEqual(schedule.skipped, 2)
        XCTAssertEqual(schedule.overwritten, 2)
        XCTAssertTrue(schedule.csv().contains(",tasks.c,512,2,2"))
    }

    func testRejectsTornAndAmbiguousRecords() throws {
        let empty = try RTOSSchedule([UInt32](repeating: 0, count: RTOSSchedule.wordCount))
        XCTAssertTrue(empty.rows.isEmpty)
        for (index, value) in [(1, 1), (5, 9), (6, 3), (8, 0x20000200), (10, 512), (11, 0)] {
            var words = ring()
            words[index] = UInt32(value)
            XCTAssertThrowsError(try RTOSSchedule(words))
        }
    }
}
