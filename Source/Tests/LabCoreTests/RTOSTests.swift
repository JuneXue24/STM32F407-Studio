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
        XCTAssertNotNil(kernel.directory)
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

extension RTOSTests {
    private var directory: [UInt32] {
        [0x314D5446, 16, 0, 64, 20, 12, 4, 8, 12, 16, 34, 3,
         0x20000100, 20, 5, 0x20000200, 0x20000220, 0x20000240, 0x20000260, 1,
         pointer] + Array(repeating: UInt32(0), count: 15)
    }

    private func task(_ list: UInt32, event: UInt32 = 0, notify: UInt32 = 0,
                      current: Bool = false) throws -> RTOSTask {
        let data: [UInt32:UInt32] = [4:list, 8:event, 12:2, 16:1, 20:0x41222c3d, 36:notify]
        let table = try RTOSDirectory(directory).capture(tick: .max, current: current ? pointer : nil, count: 1) { addresses in
            addresses.map { data[$0 - self.pointer] ?? 0 }
        }
        return try XCTUnwrap(table.tasks.first)
    }

    func testDirectoryReportsRunningAndReady() throws {
        XCTAssertEqual(try task(0x20000114, current: true).state, .running)
        XCTAssertEqual(try task(0x20000114).state, .ready)
        XCTAssertEqual(try task(0x20000220, event: 0x20000260).state, .ready)
        XCTAssertEqual(try task(0x20000300).state, .unknown)
        XCTAssertThrowsError(try task(0x20000200, current: true))
        XCTAssertThrowsError(try task(0))
    }

    func testDirectoryWaitsAndRollover() throws {
        for address: UInt32 in [0x20000200, 0x20000220] {
            let blocked = try task(address)
            XCTAssertEqual(blocked.state, .blocked)
            XCTAssertEqual(blocked.wake, 2)
            XCTAssertEqual(blocked.remaining, 3)
        }
        XCTAssertEqual(try task(0x20000240).state, .suspended)
        XCTAssertEqual(try task(0x20000240, event: 0x20000300).state, .blocked)
        XCTAssertEqual(try task(0x20000240, notify: 1).state, .blocked)
        XCTAssertNil(try task(0x20000240, notify: 1).wake)
    }

    func testDirectoryExportAndPartialCoverage() throws {
        let table = RTOSTaskTable(tasks: [try task(0x20000220)], tick: .max, kernelCount: 17)
        XCTAssertTrue(table.coverage.contains("1 / 17"))
        XCTAssertTrue(table.csv().contains("\"'=,\"\"A\",1,阻塞,定时等待,2,3\r\n"))
    }

    func testDirectoryBoundsBeforeReads() throws {
        let invalid: [(Int, UInt32)] = [(0,0), (1,17), (3,4097), (4,63), (6,5), (7,4), (11,65),
                                      (12,0x40000000), (14,.max), (15,0x20000100), (16,0),
                                      (20,0x2001fffc), (20,0x40000000), (21,pointer+4)]
        for (index,value) in invalid {
            var words = directory
            words[index] = value
            XCTAssertThrowsError(try RTOSDirectory(words), "index \(index)")
        }
        var words = directory
        words[2] = 1
        XCTAssertThrowsError(try RTOSDirectory(words)) { XCTAssertTrue($0 is RTOSCaptureError) }
        XCTAssertThrowsError(try RTOSDirectory(directory).capture(tick: 0, current: nil, count: 1) { _ in [] })
    }

    func testDamagedDirectoryPreservesTrace() throws {
        var sample = try capture(header(1) + row(7))
        var words = directory
        words[20] = 0x40000000
        try sample.attachDirectory(words) { _ in XCTFail("invalid RAM access"); return [] }
        XCTAssertNotNil(sample.tableError)
        XCTAssertNil(sample.table)
        XCTAssertEqual(sample.events.first?.tick, 7)
    }

    func testDirectoryIsOptionalForLegacyTrace() throws {
        let map = try RTOSSymbols([DebugWatch(name: "pxCurrentTCB", address: pointer)])
        XCTAssertNil(map.directory)
        let old = try capture(header(1) + row(1))
        XCTAssertNil(old.table)
        XCTAssertEqual(old.events.count, 1)
    }
}
