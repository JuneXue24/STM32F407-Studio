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
        XCTAssertNotNil(kernel.schedule)
        XCTAssertNotNil(kernel.cpuEvents)
        XCTAssertNotNil(kernel.wakeEvents)
        XCTAssertNotNil(kernel.queueKinds)
        XCTAssertNotNil(kernel.queueDemo)
        XCTAssertNotNil(kernel.directory)
        XCTAssertNotNil(kernel.stacks)
        XCTAssertNotNil(kernel.runtime)
        XCTAssertNotNil(kernel.queues)
        XCTAssertNotNil(kernel.work)
        XCTAssertNotNil(kernel.running)
        XCTAssertFalse(DebugWatch.symbols(elf).contains { ["xTickCount", "studioRTOS", "studioRuntime", "studioLoggerWork", "studioQueues"].contains($0.name) })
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

extension RTOSTests {
    private var stackMetadata: [UInt32] {
        [0x31545346, 0xA5, 4, 0, 8, 0x20002000, 0x20002038, 16] +
            Array(repeating: UInt32(0), count: 45)
    }

    private func stackReport(filled: Int, sp: UInt32 = 0x20002020, running: Bool = false,
                             short: Bool = false) throws -> RTOSStackReport {
        let layout = try RTOSStackLayout(stackMetadata, directory: directory)
        let table = RTOSTaskTable(tasks: [try task(0x20000114, current: running)], tick: 8, kernelCount: 1)
        return try layout.capture(table, cpuSP: sp, depth: nil, readWord: { address in
            XCTAssertFalse(running)
            XCTAssertEqual(address, self.pointer)
            return sp
        }) { address, count in
            XCTAssertEqual(address, 0x20002000)
            XCTAssertEqual(count, 64)
            if short { return Data() }
            return Data(repeating: 0xA5, count: filled) + Data(repeating: 0, count: count-filled)
        }
    }

    func testStackAllocationAlignmentAndWatermark() throws {
        let report = try stackReport(filled: 19)
        let row = try XCTUnwrap(report.rows.first)
        XCTAssertEqual(row.freeWords, 4)
        XCTAssertEqual(row.freeBytes, 16)
        XCTAssertEqual(row.lastByte, 0x2000203f)
        XCTAssertEqual(row.initialTop, 0x20002038)
        XCTAssertEqual(row.peak, 48)
        XCTAssertEqual(row.peakPercent, 75)
        XCTAssertEqual(row.pointerUsed, 24)
        XCTAssertNotNil(row.warning(threshold: 25))
        XCTAssertNil(row.warning(threshold: 20))
        XCTAssertEqual(row.scan, .unconfirmed)
        XCTAssertNil(row.estimatedPeak)
        XCTAssertTrue(report.csv(threshold: 25).contains(",24,4,16,,,25,"))
        let live = try stackReport(filled: 19,running: true)
        XCTAssertEqual(live.rows.first?.estimatedPeak, 48)
        XCTAssertTrue(live.csv(threshold: 25).contains(",24,4,16,48,75.00,25,"))
    }

    func testStackConfidence() throws {
        let untouched = try XCTUnwrap(stackReport(filled: 64,running: true).rows.first)
        XCTAssertEqual(untouched.scan, .untouched)
        XCTAssertNil(untouched.estimatedPeak)
        let gap = try XCTUnwrap(stackReport(filled: 48,running: true).rows.first)
        XCTAssertEqual(gap.scan, .unwritten)
        XCTAssertNil(gap.estimatedPeak)
        let invalid = try XCTUnwrap(stackReport(filled: 16,sp: 0x10000000).rows.first)
        XCTAssertEqual(invalid.scan, .invalidSP)
        var recorded = try XCTUnwrap(stackReport(filled: 16).rows.first)
        recorded.runtimeObserved = true
        XCTAssertEqual(recorded.estimatedPeak, 48)
    }

    func testStackAllFilledAndExhausted() throws {
        XCTAssertEqual(try stackReport(filled: 64).rows.first?.peak, 0)
        let row = try XCTUnwrap(stackReport(filled: 0).rows.first)
        XCTAssertEqual(row.peak, 64)
        XCTAssertNotNil(row.warning(threshold: 10))
        XCTAssertThrowsError(try stackReport(filled: 8, short: true))
    }

    func testStackPointerSourcesAndBounds() throws {
        let interrupt = try XCTUnwrap(stackReport(filled: 32, sp: 0x2001fff0, running: true).rows.first)
        XCTAssertNil(interrupt.pointer)
        XCTAssertNil(interrupt.pointerUsed)
        let taskSP = try XCTUnwrap(stackReport(filled: 32, running: true).rows.first)
        XCTAssertEqual(taskSP.pointer, 0x20002020)
        let corrupt = try XCTUnwrap(stackReport(filled: 32, sp: 0x10000000).rows.first)
        XCTAssertNil(corrupt.pointerUsed)
        XCTAssertNotNil(corrupt.warning(threshold: 25))
        let near = try XCTUnwrap(stackReport(filled: 32, sp: 0x20002004).rows.first)
        XCTAssertNotNil(near.warning(threshold: 10))
    }

    func testStackMetadataRejection() throws {
        let invalid: [(Int,UInt32)] = [(0,0),(1,256),(2,2),(3,1),(3,64),(4,0),(5,0x40000000),
                                      (5,0x2001fff0),(6,0x2000203c),(7,.max),(8,0x20001004)]
        for (index,value) in invalid {
            var words = stackMetadata
            words[index] = value
            XCTAssertThrowsError(try RTOSStackLayout(words, directory: directory))
        }
        var bad = stackMetadata
        bad[5] = pointer
        bad[6] = pointer + 56
        XCTAssertThrowsError(try RTOSStackLayout(bad, directory: directory))
        var duplicated = directory
        duplicated[21] = pointer + 128
        bad = stackMetadata
        bad[8] = bad[5]; bad[9] = bad[6]; bad[10] = bad[7]
        XCTAssertThrowsError(try RTOSStackLayout(bad, directory: duplicated))
    }

    func testStackPendingDepthAndLegacyBuild() throws {
        var pending = stackMetadata
        pending[7] = 0
        let layout = try RTOSStackLayout(pending, directory: directory)
        let table = RTOSTaskTable(tasks: [try task(0x20000114)], tick: 0, kernelCount: 1)
        let report = try layout.capture(table, cpuSP: 0, depth: nil,
            readWord: { _ in XCTFail(); return 0 }, readData: { _,_ in XCTFail(); return Data() })
        XCTAssertTrue(report.rows.isEmpty)
        XCTAssertEqual(report.missing, 1)
        let old = try RTOSSymbols([DebugWatch(name: "pxCurrentTCB", address: pointer)])
        XCTAssertNil(old.stacks)
    }
}

extension RTOSTests {
    private func cpu(_ total: UInt64, _ active: UInt64, _ idle: UInt64,
                     session: UUID, generation: UInt32 = 1, hz: UInt32 = 1000,
                     tick: UInt32 = 99) throws -> RTOSRuntime {
        let main = try task(0x20000114)
        let other = RTOSTask(tcb: pointer + 128, name: "Background", priority: 0, state: .ready,
                             detail: "", wake: nil, remaining: nil)
        return RTOSRuntime(session: session, hz: hz, tick: tick, total: total, loggerWork: nil,
            idle: other.id, counters: [.init(task: main, generation: generation, value: active),
                                        .init(task: other, generation: 2, value: idle)])
    }

    func testRuntimeTotalsIdleByAddressAndCSV() throws {
        let sample = try cpu(1000, 375, 625, session: UUID())
        let report = try sample.report()
        XCTAssertEqual(report.busy, 375)
        XCTAssertEqual(report.milliseconds(375), 375)
        XCTAssertEqual(report.fraction(375), 0.375)
        XCTAssertEqual(report.rows.first?.task.name, "Background")
        XCTAssertTrue(report.csv().contains(",idle,0x20001080,2,\"Background\",625,625.000000,62.500000"))
        XCTAssertTrue(report.csv().contains("\"'=,\"\"A\""))
        let empty = try sample.report(since: sample)
        XCTAssertEqual(empty.duration, 0)
        XCTAssertNil(empty.fraction(0))
        XCTAssertFalse(empty.csv().lowercased().contains("nan"))
    }

    func testRuntimeIntervalBeyondUInt32AndTickWrap() throws {
        let id = UUID(), limit = UInt64(UInt32.max)
        let a = try cpu(limit, limit - 20, 20, session: id, tick: .max)
        let b = try cpu(limit + 100, limit + 50, 50, session: id, tick: 2)
        let report = try b.report(since: a)
        XCTAssertEqual(report.busy, 70)
        XCTAssertEqual(report.idle, 30)
        XCTAssertEqual(report.unassigned, 0)
        XCTAssertEqual(report.duration, 100)
        XCTAssertTrue(report.csv().contains("interval,4294967295,2,4294967295,4294967395,1000,"))
    }

    func testRuntimeTCBReuseAndUnassignedTime() throws {
        let id = UUID()
        let a = try cpu(100, 80, 20, session: id)
        let b = try cpu(200, 25, 70, session: id, generation: 3)
        let report = try b.report(since: a)
        XCTAssertEqual(report.rows.first(where: { !$0.isIdle })?.count, 25)
        XCTAssertEqual(report.unassigned, 25)
        XCTAssertEqual(report.busy, 50)
        XCTAssertTrue(report.csv().contains(",unassigned,,,,25,"))
    }

    func testRuntimeRejectsStaleOrImpossibleInterval() throws {
        let id = UUID()
        let start = try cpu(100, 70, 30, session: id)
        for sample in [try cpu(200, 150, 50, session: UUID()), try cpu(200, 150, 50, session: id, hz: 99),
                       try cpu(99, 69, 30, session: id), try cpu(110, 68, 42, session: id),
                       try cpu(102, 72, 31, session: id)] {
            XCTAssertThrowsError(try sample.report(since: start))
        }
    }

    private var runtimeHeader: [UInt32] {
        [0x31535552, 0, 1_000_000, 48, pointer + 128, 120, 1, 100, 1] +
            Array(repeating: UInt32(0), count: 15)
    }

    func testRuntimeDecoderAndMissingIdle() throws {
        let table = RTOSTaskTable(tasks: [try task(0x20000114)], tick: 102, kernelCount: 2)
        let data = try RTOSRuntime.decode(runtimeHeader, directory: directory, table: table,
                                          session: UUID(), work: nil) { addresses in
            XCTAssertEqual(addresses, [self.pointer+48, self.pointer+52])
            return [100, 1]
        }
        let report = try data.report()
        XCTAssertEqual(report.duration, 4_294_967_416)
        XCTAssertEqual(report.unassigned, 20)
        XCTAssertNil(report.busy)
        XCTAssertNil(report.idle)
        XCTAssertEqual(report.tick, 100)
        XCTAssertNil(try RTOSSymbols([DebugWatch(name: "pxCurrentTCB", address: pointer)]).runtime)
    }

    func testRuntimeRejectsBadHeadersAndTornRead() throws {
        let table = RTOSTaskTable(tasks: [try task(0x20000114)], tick: 102, kernelCount: 2)
        func decode(_ words: [UInt32], _ reply: [UInt32]? = nil) throws {
            _ = try RTOSRuntime.decode(words, directory: directory, table: table,
                                       session: UUID(), work: nil) { _ in
                guard let reply else { XCTFail("不应读取计数器"); return [] }
                return reply
            }
        }
        let bad: [(Int,UInt32)] = [(0,0),(1,1),(1,2),(2,0),(3,3),(3,60),(3,.max),(4,0),(8,0),(9,1)]
        for (index,value) in bad {
            var words = runtimeHeader
            words[index] = value
            XCTAssertThrowsError(try decode(words)) { error in
                XCTAssertEqual(error is RTOSCaptureError, index == 1 && value == 1)
            }
        }
        XCTAssertThrowsError(try decode([]))
        XCTAssertThrowsError(try decode(runtimeHeader, [1]))
        XCTAssertThrowsError(try decode(runtimeHeader, [121,1]))
    }
}

extension RTOSTests {
    private var queueBase: UInt32 { 0x20004000 }
    private var storage: UInt32 { 0x20004ffd }
    private var queueHeader: [UInt32] {
        var h: [UInt32] = [0x31555146,0,0,1,72,0,4,12,56,60,64,16,36,0,0,8]
        h += [queueBase,storage,3,3,1,0x41222c3d,0,0]
        return h + Array(repeating: 0, count: 120)
    }
    private var queueFields: [UInt32] {
        var raw = [UInt32](repeating: 0, count: 18)
        raw[0] = storage
        raw[1] = storage + 6
        raw[2] = storage + 9
        raw[3] = storage + 3
        raw[14] = 3
        raw[15] = 3
        raw[16] = 3
        return raw
    }

    private func queueReport(_ input: [UInt32]? = nil, fields: [UInt32]? = nil,
                             event: UInt32 = 0, short: Bool = false) throws -> RTOSQueueReport {
        let layout = try RTOSQueueLayout(input ?? queueHeader, directory: directory)
        let t = try task(0x20000220, event: event)
        let table = RTOSTaskTable(tasks: [t], tick: 1, kernelCount: 1)
        return try layout.capture(table, read: { addresses in
            XCTAssertEqual(addresses, [self.pointer + 8])
            return [event]
        }, bytes: { address, count in
            if address == self.queueBase {
                XCTAssertEqual(count,72)
                return (fields ?? self.queueFields).withUnsafeBytes { Data($0) }
            }
            if short { return Data() }
            let offset = Int(address-self.storage)
            return Data((offset..<(offset+count)).map { UInt8($0) })
        })
    }

    func testQueueWrapAndCSV() throws {
        let report = try queueReport()
        let q = try XCTUnwrap(report.queues.first)
        XCTAssertEqual(q.messages.map(\.id), [2,0,1])
        XCTAssertEqual(q.messages.map(\.bytes), [[6,7,8],[0,1,2],[3,4,5]])
        XCTAssertEqual(q.messages.first?.value, 0x080706)
        XCTAssertEqual(q.available, 0)
        XCTAssertTrue(report.csv().contains("message,0,2,06 07 08"))
        XCTAssertTrue(report.csv().contains("\"'=,\"\"A\""))
        XCTAssertThrowsError(try queueReport(short: true))
    }

    func testQueueEmptyAndWaitAssociations() throws {
        var fields = queueFields
        fields[14] = 0
        fields[9] = 1
        let q = try XCTUnwrap(queueReport(fields: fields, event: queueBase + 36, short: true).queues.first)
        XCTAssertTrue(q.messages.isEmpty)
        XCTAssertEqual(q.receiving.first?.id, pointer)
        XCTAssertEqual(q.available, 3)
        XCTAssertThrowsError(try queueReport(fields: fields))
        fields = queueFields
        fields[4] = 1
        let full = try queueReport(fields: fields, event: queueBase + 16)
        XCTAssertEqual(full.queues.first?.sending.first?.state, .blocked)
        XCTAssertTrue(full.csv().contains("send_wait"))
    }

    func testQueueLayoutRejectsUntrustedAddresses() throws {
        let bad: [(Int,UInt32)] = [(0,0),(1,1),(1,2),(2,.max),(4,0),(5,1),(6,0),(11,12),
            (13,.max),(15,72),(16,0x40000000),(16,pointer),(17,queueBase),(17,0x2001fffe),
            (18,.max),(19,0),(19,65),(20,0),(20,2),(25,1)]
        for (index,value) in bad {
            var h = queueHeader
            h[index] = value
            XCTAssertThrowsError(try RTOSQueueLayout(h, directory: directory)) { error in
                XCTAssertEqual(error is RTOSCaptureError, index == 1 && value == 1)
            }
        }
        XCTAssertThrowsError(try RTOSQueueLayout([], directory: directory))
        XCTAssertThrowsError(try RTOSQueueLayout.unpack(Data([0,1])))
        XCTAssertNil(try RTOSSymbols([DebugWatch(name: "pxCurrentTCB", address: pointer)]).queues)
    }

    func testQueueFieldsAndTornSnapshot() throws {
        let bad: [(Int,UInt32)] = [(0,0),(1,storage),(2,storage),(3,storage+1),(14,4),(15,1),(16,0)]
        for (index,value) in bad {
            var fields = queueFields
            fields[index] = value
            XCTAssertThrowsError(try queueReport(fields: fields))
        }
    }

    func testQueueEventRetentionAndReusedHandle() throws {
        var h = queueHeader
        h[2] = 17
        h[3] = 2
        h[20] = 2
        for n in 1...16 {
            let i = 48 + (n % 16) * 6
            h[i] = UInt32(n)
            h[i+1] = 2
            h[i+2] = pointer
            h[i+3] = n == 1 ? 1 : 2
            h[i+4] = UInt32(n + 50)
            h[i+5] = 3
        }
        let report = try queueReport(h)
        XCTAssertEqual(report.overwritten, 1)
        let q = try XCTUnwrap(report.queues.first)
        XCTAssertEqual(q.events.count, 15)
        XCTAssertEqual(q.events.first?.id, 3)
        XCTAssertEqual(q.events.last?.id, 17)
        XCTAssertEqual(q.events.last?.preview, 66)
        XCTAssertEqual(q.events.last?.action, "接收")
        h[49] = .max
        XCTAssertThrowsError(try queueReport(h))
    }
}

extension RTOSTests {
    private func stockImage() throws -> Firmware {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Firmware(url: root.appendingPathComponent("Firmware/PlainRTOS/plain.axf"))
    }

    func testStockImageTypesAndSymbols() throws {
        let image = try stockImage()
        let map = try RTOSSymbols(DebugWatch.ramObjects(image, sizes: RTOSSymbols.sizes))
        XCTAssertNil(map.trace)
        XCTAssertNil(map.directory)
        XCTAssertNotNil(map.idle)
        let info = try RTOSDebugInfo(image)
        let tcb = try info.record("tskTaskControlBlock")
        XCTAssertEqual(tcb.lengths["pcTaskName"], 16)
        XCTAssertTrue(info.handles.contains("xQueue1"))
        XCTAssertEqual(info.object("pxReadyTasksLists")?.size, try info.record("xLIST").size * 8)
        XCTAssertNotNil(try info.record("QueueDefinition").offsets["uxItemSize"])
    }

    func testStockImageRejectsInvalidNodeBeforeReading() throws {
        let info = try RTOSDebugInfo(stockImage())
        var calls = 0
        XCTAssertThrowsError(try info.directory(current: pointer) { addresses in
            calls += 1
            if calls == 1 { return [1] + Array(repeating: 0, count: addresses.count-1) }
            return [0x40000000]
        })
        XCTAssertEqual(calls, 2)
    }

    func testStockImageRejectsBrokenStringTable() throws {
        let image = try stockImage()
        var bytes = image.data
        bytes[50] = 255; bytes[51] = 255
        let broken = try Firmware(data: bytes, url: image.url)
        XCTAssertThrowsError(try RTOSDebugInfo(broken))
    }

    func testStockImageWithoutDebugTypesKeepsBasicSymbols() throws {
        let image = try stockImage()
        var bytes = image.data
        let range = try XCTUnwrap(bytes.range(of: Data(".debug_info".utf8)))
        bytes[range.lowerBound] = 95
        let stripped = try Firmware(data: bytes, url: image.url)
        let info = try RTOSDebugInfo(stripped)
        XCTAssertThrowsError(try info.record("tskTaskControlBlock"))
        let map = try RTOSSymbols(DebugWatch.ramObjects(stripped, sizes: RTOSSymbols.sizes))
        XCTAssertEqual(info.object("pxCurrentTCB")?.address, map.current)
    }

    func testAddressReportDoesNotInventTasksOrSamples() throws {
        let report = RTOSAddresses(current: 0x20001238,tick: 3375,count: 3,probe: nil)
        XCTAssertEqual(report.rows.map(\.id), [0x20001238])
        XCTAssertTrue(report.rows[0].current)
        XCTAssertEqual(report.observed,0)
        XCTAssertNil(report.rows[0].firstUS)
        XCTAssertTrue(report.csv().contains("3375,3,0x20001238,1,,0,0,,\r\n"))
        XCTAssertNil(try capture(header(0)).addresses)
    }

    func testPreviousProbeIsKeptSeparateFromCurrentAddress() {
        let probe = RTOSProbe(samples: [pointer+8,pointer,pointer+8,pointer+8],idle: nil,tick: 42)
        let report = RTOSAddresses(current: pointer+16,tick: 44,count: 2,probe: probe)
        XCTAssertEqual(report.rows.map(\.id),[pointer+16,pointer,pointer+8])
        XCTAssertEqual(report.rows.map(\.hits),[0,1,3])
        XCTAssertEqual(report.observed,2)
        XCTAssertEqual(report.rows.map(\.current),[true,false,false])
        XCTAssertTrue(report.csv().contains("44,2,0x20001008,0,42,4,3,250,1000"))
        let again = RTOSAddresses(current: pointer,tick: nil,count: nil,probe: probe)
        XCTAssertEqual(again.rows.count,2)
        XCTAssertEqual(again.rows.first?.hits,1)
        XCTAssertTrue(again.csv().contains(",,0x20001000,1,42,4,1,500,500"))
    }

    func testProbeWithoutIdleNeverReportsLoad() {
        let data = RTOSProbe(samples: [pointer, pointer+128], idle: nil, tick: 42)
        XCTAssertNil(data.busy)
        XCTAssertTrue(data.csv().contains("500,0x20001080,"))
        XCTAssertEqual(RTOSProbe(samples: data.samples, idle: pointer, tick: 42).busy, 0.5)
    }
}

extension RTOSTests {
    private func syncImage() throws -> RTOSDebugInfo {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try RTOSDebugInfo(Firmware(url: root.appendingPathComponent("Firmware/sync-demo.elf")))
    }

    func testSyncCSVAndInheritedPriority() {
        let r = RTOSSyncReport.renderingFixture
        XCTAssertTrue(r.objects[0].inherited)
        XCTAssertFalse(r.objects[1].inherited)
        let lines = r.csv().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines.allSatisfy { $0.components(separatedBy: ",").count == 15 })
        XCTAssertTrue(r.csv().contains("0x00000044,true,true"))
    }

    func testSyncFieldsAndWaitFlags() throws {
        let info = try syncImage()
        XCTAssertEqual(info.semaphoreHandles, ["startHigh","releaseLow","busLock","tokens","binaryProbe","countProbe"])
        XCTAssertEqual(info.object("studioSemaphores")?.size, RTOSSemaphoreTrace.wordCount * 4)
        XCTAssertEqual(info.object("studioLockStudy")?.size, RTOSLockStudy.wordCount * 4)
        XCTAssertEqual(info.object("studioSignals")?.size, RTOSSignalTrace.wordCount * 4)
        XCTAssertEqual(info.eventHandles, ["inputs"])
        let tcb = try info.record("tskTaskControlBlock")
        XCTAssertEqual(tcb.lengths["ucNotifyState"], 2)
        XCTAssertEqual(tcb.lengths["ulNotifiedValue"], 2)
        let task = RTOSTaskTable.renderingFixture.tasks[0]
        let w = RTOSSyncReport.Wait(task: task, flags: 0x85000044)
        XCTAssertTrue(w.clear && w.all)
        XCTAssertEqual(w.mask, 0x44)
        let any = RTOSSyncReport.Wait(task: task, flags: 0x80000080)
        XCTAssertFalse(any.clear || any.all)
        XCTAssertEqual(any.mask, 128)
    }

    func testSyncRejectsPeripheralHandlesAndShortReads() throws {
        let info = try syncImage()
        let table = RTOSTaskTable.renderingFixture
        let r = try info.synchronization(table) { address,size in
            XCTAssertLessThan(address,0x40000000)
            return size == 4 ? Data([0,0,0,0x40]) : Data(repeating: 0,count: size)
        }
        XCTAssertTrue(r.objects.isEmpty)
        XCTAssertEqual(r.warnings.count,7)
        XCTAssertThrowsError(try info.synchronization(table) { _,_ in Data() })
    }
}

extension RTOSTests {
    func testCircularWaitFiltersTailsAmbiguityAndTimeouts() {
        typealias E = RTOSDiagnosis.Edge
        func task(_ id: UInt32, _ timed: Bool = false) -> RTOSTask {
            RTOSTask(tcb: id,name: "T",priority: 1,state: .blocked,detail: "",
                     wake: timed ? 0 : nil,remaining: timed ? 2 : nil)
        }
        func edge(_ a: UInt32, _ b: UInt32, timed: Bool = false) -> E {
            E(task: task(a,timed),reason: "锁",resource: "M",address: 256,owner: task(b))
        }
        let path = [edge(1,2),edge(2,3),edge(3,2,timed: true)]
        let cycles = RTOSDiagnosis.findCycles(path + [edge(4,4)])
        XCTAssertEqual(cycles.count,2)
        XCTAssertEqual(cycles.first?.edges.map(\.id),[2,3])
        XCTAssertTrue(cycles.first?.timed == true)
        XCTAssertFalse(cycles.last?.timed == true)
        XCTAssertTrue(RTOSDiagnosis.findCycles(path + [edge(2,5)]).isEmpty)
        XCTAssertTrue(RTOSDiagnosis.findCycles([edge(1,2),edge(2,3)]).isEmpty)
    }

    func testHeapPayloadBudget() {
        let heap = RTOSHeap(blocks: [.init(id: 0x20001000,size: 64,free: true),
                                     .init(id: 0x20001040,size: 16,free: false),
                                     .init(id: 0x20001050,size: 32,free: true)],
                            capacity: 112,free: 96,minimumFree: 48)
        XCTAssertEqual(heap.maximumPayload, 56)
        XCTAssertEqual(heap.allocation(for: 56), .fits)
        XCTAssertEqual(RTOSHeap.requiredBytes(for: 57), 72)
        XCTAssertEqual(heap.allocation(for: 57), .fragmented)
        XCTAssertEqual(heap.allocation(for: 88), .fragmented)
        XCTAssertEqual(heap.allocation(for: 89), .insufficient)
        for n in [0,-1,Int.max,0x7fff_fff1] { XCTAssertNil(heap.allocation(for: n)) }
        XCTAssertEqual(RTOSHeap.requiredBytes(for: 0x7fff_fff0), 0x7fff_fff8)
    }

    func testHeapValidatesLinksSizesAndAccounting() throws {
        let base: UInt32 = 0x20000100
        func decode(_ next: UInt32, _ size: UInt32, _ total: UInt32) throws -> RTOSHeap {
            let words: [UInt32] = [0,0x80000010,0,0,next,size,0,0,0,0]
            let data = words.withUnsafeBytes { Data($0) }
            return try RTOSHeap.decode(base: base,data: data,end: base+32,first: base+16,
                                       available: total,minimum: 0)
        }
        XCTAssertEqual(try decode(base+32,16,16).used,16)
        XCTAssertThrowsError(try decode(base+16,16,16))
        XCTAssertThrowsError(try decode(0x40000000,16,16))
        XCTAssertThrowsError(try decode(base+32,0x7ffffff8,16))
        XCTAssertThrowsError(try decode(base+32,16,15))
    }
}

extension RTOSTests {
    private func historySample(_ tick: UInt32, _ name: String = "Low") -> RTOSDiagnosis {
        let task = RTOSTask(tcb: 0x20000200,name: name,priority: 1,state: .blocked,detail: "定时等待",
                            wake: 100,remaining: 100 &- tick)
        return RTOSDiagnosis(table: .init(tasks: [task],tick: tick,kernelCount: 1),sync: nil,
                             queues: nil,issues: [],heap: nil,heapError: nil,experiment: nil,tick: tick)
    }

    func testDiagnosisHistoryOrderAndBound() throws {
        var history = RTOSHistory()
        for i in 0..<40 {
            let point = historySample(UInt32(i))
            history.record(point)
            history.record(point)
        }
        XCTAssertEqual(history.entries.count,32)
        XCTAssertEqual(history.discarded,8)
        XCTAssertEqual(history.entries.first?.id,9)
        XCTAssertEqual(history.entries.last?.id,40)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: history.json()) as? [String:Any])
        XCTAssertEqual((root["entries"] as? [Any])?.count,32)
        XCTAssertEqual(root["format"] as? String,history.format)
    }

    func testDiagnosisHistoryWrapAndSameTickChange() {
        var history = RTOSHistory()
        let a = historySample(.max), b = historySample(2), c = historySample(2,"Other")
        history.record(a)
        history.record(b)
        history.record(c)
        XCTAssertEqual(history.entries.count,3)
        let diff = RTOSHistory.compare(a,b)
        XCTAssertEqual(diff.elapsed,3)
        XCTAssertNil(diff.freeDelta)
        XCTAssertTrue(diff.changes.isEmpty)
        XCTAssertEqual(RTOSHistory.compare(b,c).changes.first?.name,"地址复用或更名")
    }
}

extension RTOSTests {
    func testOfflineHistoryRoundTripAndInvalidFiles() throws {
        let original = RTOSHistory.renderingFixture
        let data = try original.json()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let copy = try RTOSHistory.open(file)
        XCTAssertEqual(copy.entries.map(\.report),original.entries.map(\.report))
        XCTAssertThrowsError(try RTOSHistory.restore(Data(data.dropLast())))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        object["format"] = "unknown"
        XCTAssertThrowsError(try RTOSHistory.restore(JSONSerialization.data(withJSONObject: object)))
        object["format"] = original.format
        object["discarded"] = 50
        XCTAssertThrowsError(try RTOSHistory.restore(JSONSerialization.data(withJSONObject: object)))
        object["discarded"] = 0
        object["entries"] = []
        XCTAssertThrowsError(try RTOSHistory.restore(JSONSerialization.data(withJSONObject: object)))
    }

    func testOfflineRejectsBadHeapAndForgedCycles() throws {
        let data = try RTOSHistory.renderingFixture.json()
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        var entries = try XCTUnwrap(root["entries"] as? [[String:Any]])
        var report = try XCTUnwrap(entries[1]["report"] as? [String:Any])
        var heap = try XCTUnwrap(report["heap"] as? [String:Any])
        func rejects(_ modified: [String:Any]) throws {
            entries[1]["report"] = modified
            root["entries"] = entries
            let altered = try JSONSerialization.data(withJSONObject: root)
            XCTAssertThrowsError(try RTOSHistory.restore(altered))
        }
        let original = report
        heap["capacity"] = -1
        report["heap"] = heap
        try rejects(report)
        report = original
        report["cycles"] = [["edges":[]]]
        try rejects(report)
        report["cycles"] = []
        try rejects(report)
        report = original
        let rows = try XCTUnwrap(report["rows"] as? [[String:Any]])
        report["rows"] = [rows[0],rows[0]]
        try rejects(report)
    }
}

extension RTOSTests {
    func testScanRulesRequireEvidence() {
        let r = RTOSDiagnosis.renderingFixture
        let ids = Set(r.rows.compactMap(\.address))
        XCTAssertNil(RTOSScanRule.contention.matches(r,threshold: 0,locks: []))
        XCTAssertEqual(RTOSScanRule.contention.matches(r,threshold: 0,locks: ids),true)
        XCTAssertEqual(RTOSScanRule.resolved.matches(r,threshold: 0,locks: ids),false)
        XCTAssertEqual(RTOSScanRule.circular.matches(r,threshold: 0,locks: ids),true)
        XCTAssertNil(RTOSScanRule.split.matches(r,threshold: 0,locks: ids))
        XCTAssertEqual(RTOSScanRule.lowFree.matches(r,threshold: 4096,locks: []),true)
        XCTAssertEqual(RTOSScanRule.lowFree.matches(r,threshold: 4095,locks: []),false)
        XCTAssertEqual(RTOSScanRule.split.matches(r,threshold: 4096,locks: []),false)
        XCTAssertNil(RTOSScanRule.lowFree.matches(historySample(0),threshold: 4096,locks: []))
    }
}

extension RTOSTests {
    func testFirmwareInspectionModesBeforeRunning() throws {
        let plain = try stockImage()
        func status(_ image: Firmware, _ name: String) -> String? {
            RTOSInspection(image).items.first { $0.name == name }?.status
        }
        XCTAssertEqual(status(plain,"任务管理器"),"自动识别")
        XCTAssertEqual(status(plain,"任务栈"),"保存的 SP")
        XCTAssertEqual(status(plain,"CPU 统计"),"手动采样")
        let root = plain.url.deletingLastPathComponent().deletingLastPathComponent()
        let demo = try Firmware(url: root.appendingPathComponent("freertos-demo.elf"))
        XCTAssertEqual(status(demo,"任务管理器"),"StudioTasks")
        XCTAssertEqual(status(demo,"切换时间轴"),"切入记录")
        XCTAssertEqual(status(demo,"CPU 统计"),"内核计数")
        let diagnosis = try Firmware(url: root.appendingPathComponent("diagnosis-demo.elf"))
        let symbols = DebugWatch.ramObjects(diagnosis, sizes: ["diagCycleState":4,"diagAllocProbes":4])
        XCTAssertEqual(Set(symbols.map(\.name)), Set(["diagCycleState","diagAllocProbes"]))
        XCTAssertEqual(status(diagnosis,"堆块诊断"),"heap_4 候选")
        XCTAssertEqual(status(diagnosis,"同步与通知"),"候选信息")
        XCTAssertFalse(RTOSInspection(diagnosis).text.contains(root.path))
    }

    func testInspectionWhenDebugTypesOrSchedulerAreMissing() throws {
        let image = try stockImage()
        var bytes = image.data
        let debug = try XCTUnwrap(bytes.range(of: Data(".debug_info".utf8)))
        bytes[debug.lowerBound] = 95
        let stripped = RTOSInspection(try Firmware(data: bytes,url: image.url))
        XCTAssertTrue(stripped.summary.contains("按任务地址采样"))
        XCTAssertTrue(stripped.guidance.contains("Debug Information"))
        let root = image.url.deletingLastPathComponent().deletingLastPathComponent()
        let bare = try Firmware(url: root.appendingPathComponent("board-fixture.elf"))
        let report = RTOSInspection(bare)
        XCTAssertEqual(report.items.count,1)
        XCTAssertFalse(report.items[0].found)
        XCTAssertTrue(report.text.contains("pxCurrentTCB"))
    }
}

extension RTOSTests {
    func testProbeScheduleInBoundsAndExactTotal() {
        XCTAssertEqual(RTOSProbeWindow.allCases.map(\.rawValue), [4,20,200,2000])
        for window in RTOSProbeWindow.allCases {
            let offsets = (0..<80).map { window.offsetUS(at: $0) }
            XCTAssertEqual(offsets.last, window.rawValue * 1000)
            for (i, time) in offsets.enumerated() {
                XCTAssertGreaterThan(time, i * window.binUS)
                XCTAssertLessThanOrEqual(time, (i + 1) * window.binUS)
            }
            let phases = Set(offsets.map { $0 % window.binUS })
            XCTAssertEqual(phases.count, window.staggered ? 80 : 1)
        }
        XCTAssertEqual(RTOSProbeWindow.standard.offsetUS(at: 0), 250)
        XCTAssertEqual(RTOSProbeWindow.detail.offsetUS(at: 0), 50)
    }

    func testProbeLongOffsetsMatchAddressReportAndExport() {
        let data = RTOSProbe(window: .long, samples: Array(repeating: pointer, count: 80), idle: nil, tick: 3)
        let report = RTOSAddresses(current: pointer, tick: 4, count: 1, probe: data)
        XCTAssertEqual(report.rows.first?.firstUS, 15938)
        XCTAssertEqual(report.rows.first?.lastUS, 2000000)
        XCTAssertTrue(data.csv().contains("15938,0x20001000,\r\n"))
        XCTAssertTrue(data.csv().hasSuffix("2000000,0x20001000,\r\n"))
        XCTAssertTrue(report.csv().contains("80,80,15938,2000000"))
    }

    func testProbeComparisonRequiresTwoMatchingWindows() {
        let points = Array(repeating: pointer, count: 80)
        let data = RTOSProbe(samples: points, idle: nil, tick: 42)
        let other = RTOSProbe(window: .medium, samples: points, idle: nil, tick: 242)
        let partial = RTOSProbe(samples: [pointer], idle: nil, tick: 42)
        XCTAssertNil(RTOSProbeComparison(nil, data))
        XCTAssertNil(RTOSProbeComparison(data, other))
        XCTAssertNil(RTOSProbeComparison(partial, data))
        XCTAssertNil(RTOSProbeComparison(data, partial))
    }

    func testProbeComparisonIncludesMissingAddressesAndChangedNames() throws {
        let a = Array(repeating: pointer, count: 60) + Array(repeating: pointer + 4, count: 20)
        let b = Array(repeating: pointer, count: 40) + Array(repeating: pointer + 8, count: 40)
        let old = RTOSProbe(names: [pointer: "=name"], samples: a, idle: nil, tick: .max)
        let new = RTOSProbe(names: [pointer: "new"], samples: b, idle: nil, tick: 19)
        let result = try XCTUnwrap(RTOSProbeComparison(old, new))
        XCTAssertEqual(result.rows.map(\.id), [pointer,pointer+4,pointer+8])
        XCTAssertEqual(result.rows.map(\.before), [60,20,0])
        XCTAssertEqual(result.rows.map(\.after), [40,0,40])
        XCTAssertEqual(result.rows.map(\.difference), [-25,-25,50])
        XCTAssertEqual(result.rows.map(\.changedName), [true,false,false])
        XCTAssertTrue(result.csv().contains("\"'=name\",\"new\",4294967295,19,250,80,60,40,-25.0,1"))
    }
}

extension RTOSTests {
    func testTaskWatchRecognizesOnlySizedCode() throws {
        let firmware = try stockImage()
        let range = try XCTUnwrap(DebugWatch.functionRange("vTaskSwitchContext", in: firmware))
        XCTAssertTrue(range.contains(0x080006bc))
        XCTAssertFalse(range.contains(range.upperBound))
        XCTAssertNil(DebugWatch.functionRange("pxCurrentTCB", in: firmware))
        XCTAssertFalse(DebugWatch.symbols(firmware).contains { $0.name == "vTaskSwitchContext" })
        XCTAssertTrue(RTOSInspection(firmware).text.contains("PendSV"))
    }

    func testTaskWatchOrderAndMissingTick() throws {
        let data = """
        TS1,0,0,0,2,100,300
        110,4294967295,536872400,536874560,134219452
        110,4294967295,536874560,536875184,134219452
        200,0,536875184,536872400,134219452
        """
        let watch = try RTOSTaskWatch(data, routine: 0x080006b0..<0x0800070c)
        XCTAssertEqual(watch.changes.map(\.id), [1,2,3])
        XCTAssertEqual(watch.changes.compactMap(\.tick), [UInt32.max,UInt32.max,0])
        XCTAssertTrue(watch.changes.allSatisfy(\.inSwitchRoutine))
        XCTAssertEqual(watch.unchanged, 2)
        XCTAssertTrue(watch.csv().contains("2,110,10,4294967295,0x20000E40,0x200010B0,0x080006BC,PendSV,vTaskSwitchContext,0,0,2"))
        let minimal = try RTOSTaskWatch("TS1,1,0,0,0,0,42\n12,-1,536872400,536874560,134219452")
        XCTAssertNil(minimal.changes.first?.tick)
        XCTAssertTrue(minimal.csv().contains("1,12,12,,0x200005D0"))
        XCTAssertFalse(minimal.csv().contains("vTaskSwitchContext"))
    }

    func testTaskWatchRejectsBrokenRecords() {
        let header = "TS1,0,0,0,0,5,300\n"
        let row = "100,3,536872400,536874560,134219452\n"
        for body in ["", "TS1,0,1,0,0,5,300\n" + row, header + row + row,
                     header + "4,1,536872400,536874560,134219452",
                     header + "100,1,536872400,536872400,134219452",
                     header + "100,1,536872400,1073741824,134219452",
                     header + row + "90,3,536874560,536872400,134219452",
                     header + String(repeating: row, count: 129)] {
            XCTAssertThrowsError(try RTOSTaskWatch(body))
        }
    }

    func testTaskWatchRingKeepsSequence() throws {
        let pair = "100,3,536872400,536874560,134219452\n100,3,536874560,536872400,134219452\n"
        let watch = try RTOSTaskWatch("TS1,1,23,0,0,5,300\n" + String(repeating: pair, count: 64))
        XCTAssertEqual(watch.changes.first?.id, 24)
        XCTAssertEqual(watch.changes.last?.id, 151)
        XCTAssertEqual(watch.lost, 23)
    }
}
