import XCTest
@testable import LabCore

final class RTOSTests: XCTestCase {
    let pointer: UInt32 = 0x20001000
    func capture(_ words: [UInt32]?, now: UInt32 = 10) throws -> RTOSSnapshot {
        try RTOSSnapshot(tick: now, current: pointer, count: 3, running: true, words: words)
    }
    func row(_ tick: UInt32, name: UInt32 = 0x41) -> [UInt32] {
        [tick, pointer, 3, name, 0, 0]
    }
    func header(_ n: UInt32) -> [UInt32] { [0x31545246, 1000, n, 0] }

    func testKernelImageAndWatchIsolation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let elf = try Firmware(url: root.appendingPathComponent("Firmware/freertos-demo.elf"))
        let kernel = try RTOSSymbols(DebugWatch.ramObjects(elf, sizes: RTOSSymbols.sizes))
        XCTAssertNotNil(kernel.tick)
        XCTAssertNotNil(kernel.count)
        XCTAssertNotNil(kernel.trace)
        XCTAssertNotNil(kernel.running)
        XCTAssertFalse(DebugWatch.symbols(elf).contains { ["xTickCount", "studioRTOS"].contains($0.name) })
    }

    func testAmbiguousAndStrippedSymbols() {
        let a = DebugWatch(name: "pxCurrentTCB", address: pointer)
        let b = DebugWatch(name: "pxCurrentTCB", address: pointer + 4)
        XCTAssertThrowsError(try RTOSSymbols([]))
        XCTAssertThrowsError(try RTOSSymbols([a,b]))
    }

    func testUninstrumentedAndCold() throws {
        XCTAssertNil(try capture(nil).total)
        let cold = try RTOSSnapshot(tick: 0, current: pointer, count: 2, running: false, words: [0,0,0,0])
        XCTAssertNil(cold.current)
        XCTAssertEqual(cold.total, 0)
        XCTAssertTrue(cold.events.isEmpty)
    }

    func testRetainedRing() throws {
        var words = header(34)
        for i in 0..<32 { words += row(UInt32(i < 2 ? i + 33 : i + 1)) }
        let snapshot = try capture(words, now: 36)
        XCTAssertEqual(snapshot.dropped, 2)
        XCTAssertEqual(snapshot.events.map(\.tick), (3...34).map { UInt32($0) })
        XCTAssertEqual(snapshot.events.last?.elapsed, 2)
        XCTAssertEqual(snapshot.currentTask?.name, "A")
    }

    func testSameTickAndRollover() throws {
        let snapshot = try capture(header(3) + row(.max) + row(.max) + row(1), now: 2)
        XCTAssertEqual(snapshot.events.compactMap(\.elapsed), [0,2,1])
        XCTAssertEqual(snapshot.events.map(\.id), [1,2,3])
    }

    func testOnlyInFlightCaptureIsRetryable() {
        XCTAssertThrowsError(try capture([0,0,0,1])) { XCTAssertTrue($0 is RTOSCaptureError) }
        XCTAssertThrowsError(try capture([0,0,0,2])) { XCTAssertFalse($0 is RTOSCaptureError) }
        XCTAssertThrowsError(try capture([0,0,0])) { XCTAssertFalse($0 is RTOSCaptureError) }
        XCTAssertThrowsError(try capture(header(2) + row(1))) { XCTAssertFalse($0 is RTOSCaptureError) }
    }

    func testRejectTornOrMalformedRecords() {
        XCTAssertThrowsError(try capture([0,0,0,1]))
        XCTAssertThrowsError(try capture(header(2) + row(1)))
        XCTAssertThrowsError(try capture(header(.max)))
        XCTAssertThrowsError(try capture(header(1) + [1,0x40000000,1,0,0,0]))
        XCTAssertThrowsError(try capture(header(1) + [1,pointer+4,1,0,0,0]))
        XCTAssertThrowsError(try capture(header(1) + row(11)))
        XCTAssertThrowsError(try capture([0x1234,1000,0,0]))
        XCTAssertThrowsError(try capture([0x31545246,0,0,0]))
    }

    func testCSVQuotingAndFormulaProtection() throws {
        let csv = try capture(header(1) + row(5, name: 0x41222c3d)).csv()
        XCTAssertTrue(csv.contains("\"'=,\"\"A\""))
        XCTAssertTrue(csv.hasSuffix(",3,5,1000\r\n"))
    }
}
