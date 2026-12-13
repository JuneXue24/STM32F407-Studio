import XCTest
@testable import LabCore

final class SerialDMATests: XCTestCase {
    let header = "2 134219009 16 8 1073811460 536871168 0 8212 64 8 0 0 0 0 010300000002C40B0000000000000000"
    func testRing() throws {
        let report = header + "|1 1000 2 12 4 1 41424344|2 2000 2 8 8 1 010300000002C40B"
        let a = try SerialDMAState(uart: 1, report: report)
        XCTAssertEqual(a.stream, DMAStream(2,2))
        XCTAssertEqual(a.channel, 4)
        XCTAssertEqual(a.cursor, 8)
        XCTAssertTrue(a.circular && a.enabled && a.idleEnabled)
        XCTAssertTrue(a.warnings.isEmpty)
        XCTAssertEqual(a.frames.map(\.id), [2,1])
        XCTAssertTrue(a.frames[0].modbus.contains("CRC 正确"))
        XCTAssertTrue(a.frames[1].modbus.contains("CRC 错误"))
        XCTAssertEqual(IdleFrame.crc16(Data("123456789".utf8)), 0x4b37)
    }
    func testBoundaryAndConfig() throws {
        for addr in [0,0x10000000,0x2001fff1,0x40000000,Int(UInt32.max)] {
            let text = "5 134219009 16 16 1073759236 \(addr) 0 8212 64 0 0 1 0 0 -"
            let frame = try SerialDMAState(uart: 2, report: text)
            XCTAssertTrue(frame.warnings.contains { $0.contains("SRAM") })
            XCTAssertNil(frame.cursor)
        }
        let text = "5 1 0 0 0 0 4 0 0 0 0 0 0 0 -"
        let state = try SerialDMAState(uart: 1, report: text)
        XCTAssertTrue(state.warnings.contains { $0.contains("CH4") })
        XCTAssertTrue(state.warnings.contains { $0.contains("DMAR") })
        XCTAssertThrowsError(try SerialDMAState(uart: 2, report: header))
        XCTAssertThrowsError(try SerialDMAState(uart: 1, report: header + "|3 0 2 4 20 1 00"))
        XCTAssertThrowsError(try SerialDMAState(uart: 1, report: "bad"))
    }
    func testTruncation() throws {
        let frame = try SerialDMAState(uart: 1, report: header + "|1 1 2 1 129 1 " + String(repeating: "FF", count: 128))
        XCTAssertTrue(frame.frames[0].modbus.contains("无法核对"))
    }
}
