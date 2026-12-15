import XCTest
@testable import LabCore

final class SerialTransmitTests: XCTestCase {
    func testCompletionSurvivesClearedFlagsAndReconfiguredMemory() throws {
        let state = try SerialTransmit(uart: 1, report: "134218840 0 1073811460 536871168 8220 128 0 done 4 4 536871424 134218841 41424344")
        XCTAssertEqual(state.stream, DMAStream(2,7))
        XCTAssertEqual(state.phase, .done)
        XCTAssertFalse(state.enabled)
        XCTAssertTrue(state.issues.isEmpty)
        XCTAssertEqual(state.origin, 0x20000200)
        XCTAssertEqual(state.memory, 0x20000100)
        XCTAssertEqual(state.bytes, Data("ABCD".utf8))
    }

    func testSecondPortAndWaitConditions() throws {
        let good = try SerialTransmit(uart: 2, report: "134218817 3 1073759236 536871168 8204 128 0 active 4 1 536871168 134218817 41")
        XCTAssertEqual(good.stream, DMAStream(1,6))
        XCTAssertEqual(good.channel, 4)
        XCTAssertTrue(good.issues.isEmpty)
        let stalled = try SerialTransmit(uart: 2, report: "134218817 3 1073759236 536871168 0 0 0 active 4 1 536871168 134218817 41")
        XCTAssertEqual(stalled.issues.count, 3)
        XCTAssertTrue(stalled.issues.contains { $0.contains("DMAT") })
        let invalid = try SerialTransmit(uart: 1, report: "0 3 0 268435456 0 0 8 error 3 0 268435456 1 -")
        for message in ["SRAM", "TEIF", "MINC", "CHSEL", "PAR", "DIR"] {
            XCTAssertTrue(invalid.issues.contains { $0.contains(message) }, message)
        }
    }

    func testPreviewLimitAndMalformedReports() throws {
        let data = String(repeating: "AA", count: 256)
        let row = "134218840 0 1073811460 536871424 8220 128 32 done 300 300 536871424 134218841 "
        XCTAssertEqual(try SerialTransmit(uart: 1, report: row + data).bytes.count, 256)
        XCTAssertThrowsError(try SerialTransmit(uart: 1, report: row + data + "11"))
        XCTAssertThrowsError(try SerialTransmit(uart: 0, report: row + data))
        for bad in ["", "0 0 0 0 0 0 0 active 3 4 0 0 11223344", "0 0 0 0 0 0 0 done 2 1 0 0 FF",
                    "0 0 0 0 0 0 0 stopped 3 1 0 0 -", "0 65536 0 0 0 0 0 none 0 0 0 0 -",
                    "0 0 0 0 0 1 0 none 0 0 0 0 -", "0 0 0 0 0 0 2 none 0 0 0 0 -"] {
            XCTAssertThrowsError(try SerialTransmit(uart: 1, report: bad))
        }
    }
}
