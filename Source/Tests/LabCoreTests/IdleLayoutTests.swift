import XCTest
@testable import LabCore

final class IdleLayoutTests: XCTestCase {
    private let header = "4 100 2 3 6 1 303132333435 50 0 9 10"

    func testDoubleBufferStartsInSecondBank() throws {
        let frame = try IdleFrame("\(header) 536871680,536871936,2,3"[...])
        let writes = frame.writes
        XCTAssertEqual(writes.map(\.bank), [1,0,0,1,1,0])
        XCTAssertEqual(writes.map(\.index), [1,0,1,0,1,0])
        XCTAssertEqual(writes.map(\.address), [0x20000401,0x20000300,0x20000301,0x20000400,0x20000401,0x20000300])
        XCTAssertEqual(writes.map(\.replacedBy), [4,5,nil,nil,nil,nil])
        let csv = frame.writesCSV(uart: 1).components(separatedBy: "\r\n")
        XCTAssertEqual(csv[1], "1,4,6,6,0,0x30,1,1,0x20000401,4")
        XCTAssertEqual(csv[6], "1,4,6,6,5,0x35,0,0,0x20000300,")
    }

    func testStressBurstIsSendableAndDistinguishesFirstAndLastBlocks() throws {
        let bytes = IdleFrame.stressBurst
        XCTAssertEqual(bytes.count, 2048)
        XCTAssertEqual(Set((0..<8).map { bytes[$0 * 256] }).count, 8)
        XCTAssertEqual(try LineEnding.none.encode(SerialBytes.hex(bytes), hexMode: true), bytes)
        XCTAssertEqual(IdleFrame.suggestedAdvanceMS(byteCount: bytes.count), 180)
        let hex = SerialBytes.hex(Data(bytes.prefix(256))).replacingOccurrences(of: " ", with: "")
        let frame = try IdleFrame("1 100 2 16 2048 1 \(hex) 99 0 0 384 536871168,0,16,0"[...])
        XCTAssertTrue(frame.writes.allSatisfy { $0.replacedBy == $0.id + 16 })
        XCTAssertEqual(frame.writes.last?.replacedBy, 271)
        XCTAssertEqual(frame.crc, .truncated)
    }

    func testTruncatedTailCanOverwriteRetainedByte() throws {
        let hex = String(repeating: "77", count: 256)
        let frame = try IdleFrame("1 200 5 1 257 1 \(hex) 100 0 0 1 536870912,0,256,0"[...])
        XCTAssertEqual(frame.crc, .truncated)
        XCTAssertEqual(frame.writes.count, 256)
        XCTAssertEqual(frame.writes.first?.replacedBy, 256)
        XCTAssertNil(frame.writes.last?.replacedBy)
    }

    func testLayoutIndependentOfCurrentDMARegisters() throws {
        let state = try SerialDMAState(uart: 1, report: "5 0 0 0 0 0 0 0 0 0 0 0 0 0 -|\(header) 537001983,0,1,0")
        let frame = try XCTUnwrap(state.frames.first)
        XCTAssertEqual(frame.writes.map(\.address), Array(repeating: 0x2001ffff, count: 6))
        XCTAssertEqual(frame.writes.map(\.replacedBy), [1,2,3,4,5,nil])
    }

    func testRejectsOverlapsBoundsAndImpossibleLayouts() throws {
        XCTAssertNil(try IdleFrame("\(header) -"[...]).layout)
        XCTAssertTrue(try IdleFrame(header[...]).writes.isEmpty)
        for bad in ["0,0,1,0","536870912,0,0,0","536870912,0,65536,0","536870912,0,2,2",
                    "536870912,536870913,2,0","536870912,537001983,2,0","537001983,0,2,0",
                    "536870912,0,1,-1","536870912,0,2","536870912,,1,0","536870912,0,1,0,"] {
            XCTAssertThrowsError(try IdleFrame("\(header) \(bad)"[...]))
        }
        XCTAssertThrowsError(try IdleFrame("1 1 2 0 1 1 22 1 1 0 0 536870912,0,1,0"))
        XCTAssertThrowsError(try IdleFrame("1 1 2 0 1 1 22 1 0 -1 -1 536870912,0,1,0"))
    }
}
