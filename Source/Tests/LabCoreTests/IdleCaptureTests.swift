import XCTest
@testable import LabCore

final class IdleCaptureTests: XCTestCase {
    private let header = "2 134219009 16 8 1073811460 536871168 0 8212 64 8 0 0 0 0 -"
    private let request = "010300000002C40B"

    func testDemoAdvanceIncludesIdleTime() {
        XCTAssertEqual(IdleFrame.suggestedAdvanceMS(byteCount: 8), 10)
        XCTAssertEqual(IdleFrame.suggestedAdvanceMS(byteCount: 255), 30)
        XCTAssertEqual(IdleFrame.suggestedAdvanceMS(byteCount: 257), 30)
        XCTAssertEqual(IdleFrame.suggestedAdvanceMS(byteCount: 4096), 360)
        for count in 1...4096 {
            let ms = IdleFrame.suggestedAdvanceMS(byteCount: count)
            XCTAssertGreaterThanOrEqual((ms - 1) * 115_200, (count + 1) * 10_000)
        }
    }

    func testLongRTUResponseAndLengthLimits() throws {
        let bytes = IdleFrame.longResponse
        XCTAssertEqual(bytes.count, 255)
        XCTAssertEqual(Array(bytes.suffix(4)), [0, 124, 0xA4, 0x8A])
        let hex = SerialBytes.hex(bytes).replacingOccurrences(of: " ", with: "")
        let frame = try IdleFrame("1 100 2 1 255 1 \(hex) 99 0"[...])
        XCTAssertEqual(frame.bytes, bytes)
        XCTAssertEqual(frame.crc, .valid(0x8aa4))
        XCTAssertNotEqual(try IdleFrame("2 100 2 1 256 1 \(hex)FF 99 0"[...]).crc, .truncated)
        XCTAssertEqual(try IdleFrame("3 100 2 1 257 1 \(hex)FF 99 0"[...]).crc, .truncated)
        XCTAssertThrowsError(try IdleFrame("4 100 2 1 257 1 \(hex)FFFF 99 0"[...]))
        XCTAssertThrowsError(try IdleFrame("5 100 2 1 256 1 \(hex) 99 0"[...]))
        XCTAssertThrowsError(try IdleFrame("6 100 2 1 255 1 \(hex) 99"[...]))
    }

    func testFilterAndExportUseOriginalIdsAndStreams() throws {
        let report = header + "|6 500 5 4 8 1 \(request) 400 0|7 500 2 3 8 1 010300000002C40A 450 0"
            + "|8 510 2 0 0 0 - -1 0|9 530 2 1 8 0 \(request) 520 2"
        let state = try SerialDMAState(uart: 1, report: report)
        XCTAssertEqual(state.overwrittenFrames, 5)
        XCTAssertEqual(state.idleFrames(matching: .valid).map(\.id), [6])
        XCTAssertEqual(state.idleFrames(matching: .mismatch).map(\.id), [7])
        XCTAssertEqual(state.idleFrames(matching: .unchecked).map(\.id), [9, 8])
        XCTAssertEqual(state.frames[0].crc, .rejected)
        XCTAssertEqual(state.frames[1].crc, .tooShort)
        XCTAssertEqual(state.frames[2].crc, .mismatch(received: 0x0ac4, calculated: 0x0bc4))
        let rows = state.idleCSV().components(separatedBy: "\r\n")
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows[1], "6,1,2,5,500,400,100,4,1,8,8,0,5,ok,0x0BC4,0x0BC4,01 03 00 00 00 02 C4 0B")
        XCTAssertEqual(rows[3], "8,1,2,2,510,,,0,0,0,0,0,5,short,,,")
        XCTAssertEqual(state.idleCSV(matching: .mismatch), rows[0] + "\r\n" + rows[2] + "\r\n")
        XCTAssertTrue(rows[2].contains(",mismatch,0x0AC4,0x0BC4,"))
        XCTAssertTrue(rows[4].contains(",2,5,rejected,,,"))
    }

    func testLegacyAndMalformedRecords() throws {
        let legacy = try SerialDMAState(uart: 1, report: header + "|1 10 2 0 8 1 \(request)")
        XCTAssertNil(legacy.frames[0].rejectedRequests)
        XCTAssertTrue(legacy.idleCSV().contains(",10,,,0,1,8,8,,0,ok,"))
        XCTAssertThrowsError(try IdleFrame("1 100 2 1 0 1 - -1 -1"))
        XCTAssertThrowsError(try SerialDMAState(uart: 1, report: header + "|1 10 2 0 0 1 -|1 10 2 0 0 1 -"))
        let uart2 = "5 1 0 0 0 0 4 0 0 0 0 0 0 0 -"
        XCTAssertThrowsError(try SerialDMAState(uart: 2, report: uart2 + "|1 10 2 0 0 1 -"))
        let valid = try SerialDMAState(uart: 2, report: uart2 + "|1 10 5 0 0 1 -")
        XCTAssertTrue(valid.idleCSV().contains("1,2,1,5,10,"))
    }

    func testFullHistoryAfterRollover() throws {
        let hex = String(repeating: "FF", count: 256)
        let rows = (3...34).map { "|\($0) 20 2 0 257 1 \(hex) 19 0" }.joined()
        let state = try SerialDMAState(uart: 1, report: header + rows)
        XCTAssertEqual(state.overwrittenFrames, 2)
        XCTAssertEqual(state.idleFrames(matching: .unchecked).count, 32)
        XCTAssertEqual(state.idleCSV(matching: .valid).split(whereSeparator: { $0.isNewline }).count, 1)
        XCTAssertThrowsError(try SerialDMAState(uart: 1, report: header + rows + "|35 30 2 0 0 1 - -1 0"))
    }
}
