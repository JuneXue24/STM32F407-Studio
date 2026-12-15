import XCTest
@testable import LabCore

final class TransmitHistoryTests: XCTestCase {
    private let sent = "3 done 4 4 536871168 134218817 100 140 400 444D4154"
    private let error = "4 error 4 0 536871172 100664385 400 -1 400 -"
    private let pending = "5 active 4 0 536871172 134218817 401 -1 -1 -"

    func testWaitAndMissingTimes() throws {
        let history = try TransmitHistory(uart: 1, report: [sent,error,pending].joined(separator: "|"))
        XCTAssertEqual(history.dropped, 2)
        XCTAssertEqual(history.attempts.map(\.waitNS), [40,nil,nil])
        XCTAssertEqual(history.attempts.map(\.channel), [4,3,4])
        let lines = history.csv().components(separatedBy: "\r\n")
        XCTAssertEqual(lines[1], "1,2,7,3,done,4,1,0x20000100,0x08000441,4,4,4,100,140,40,400,2,44 4D 41 54")
        XCTAssertEqual(lines[2], "1,2,7,4,error,3,1,0x20000104,0x06000441,4,0,0,400,,,400,2,")
        XCTAssertTrue(lines[3].hasSuffix(",401,,,,2,"))
        XCTAssertEqual(try TransmitHistory(uart: 2, report: "-").attempts.count, 0)
    }

    func testOverflowAndIncompleteRecords() throws {
        let rows = (2...33).map { "\($0) stopped 4 1 536871168 134217793 500 500 500 42" }
        let report = rows.joined(separator: "|")
        let history = try TransmitHistory(uart: 2, report: report)
        XCTAssertEqual(history.dropped, 1)
        XCTAssertEqual(history.attempts.count, 32)
        XCTAssertFalse(history.attempts[0].increment)
        XCTAssertTrue(history.csv().contains("2,1,6,33,stopped,4,0,"))
        XCTAssertThrowsError(try TransmitHistory(uart: 2, report: report + "|34 active 1 0 536871168 134218817 501 -1 -1 -"))
        let hex = String(repeating: "AB", count: 256)
        let long = try TransmitHistory(uart: 1, report: "1 done 300 300 536871168 134218817 1 2 300 \(hex)")
        XCTAssertEqual(long.attempts[0].bytes.count, 256)
        XCTAssertEqual(long.attempts[0].moved, 300)
    }

    func testRejectsMalformedHistory() throws {
        for report in ["", sent+"|", sent+"|"+pending, error+"|"+sent, pending+"|"+pending,
                       "1 active 4 0 0 65 10 -1 11 -", "1 done 4 4 0 65 10 9 13 444D4154",
                       "1 stopped 4 1 0 65 10 20 15 44", "1 active 4 1 0 65 10 -1 -1 44",
                       "1 done 4 4 0 65 1 2 3 44", "1 none 0 0 0 65 1 -1 1 -",
                       "1 active 4 5 0 65 1 1 -1 0102030405", "1 active 4 0 0 0 1 -1 -1 -"] {
            XCTAssertThrowsError(try TransmitHistory(uart: 1, report: report), report)
        }
    }
}
