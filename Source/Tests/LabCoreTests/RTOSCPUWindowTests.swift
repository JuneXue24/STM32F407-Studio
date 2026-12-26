import XCTest
@testable import LabCore

final class RTOSCPUWindowTests: XCTestCase {
    private let runtime = RTOSRuntime.renderingFixture
    private func window(_ rows: [(UInt64,UInt32,UInt32,UInt32,Int,UInt32)]) throws -> RTOSCPUWindow {
        var words = [UInt32](repeating: 0,count: RTOSCPUWindow.wordCount)
        words[0] = 0x31555043
        words[2] = UInt32(rows.count)
        words[3] = rows.last?.5 ?? 0
        for (i, row) in rows.enumerated() {
            let (stamp,op,irq,depth,index,loss) = row
            let counter = runtime.counters[abs(index)]
            let start = 4 + (i % 64) * 8
            let data: [UInt32] = [UInt32(truncatingIfNeeded: stamp), UInt32(stamp >> 32),
                                  counter.task.id,index < 0 ? 999 : counter.generation,op,irq,depth,loss]
            words.replaceSubrange(start..<(start + 8),with: data)
        }
        return try RTOSCPUWindow(words,runtime: runtime)
    }

    func testNestedIntervalsHaveOneDenominator() throws {
        let w = try window([(0,1,0,0,0,0),(20,2,15,1,0,0),(23,2,28,2,0,0),
                            (27,3,28,1,0,0),(30,3,15,0,0,0),(50,1,0,0,3,0),(100,1,0,0,0,0)])
        XCTAssertEqual(w.percent(.task),40)
        XCTAssertEqual(w.percent(.interrupt),10)
        XCTAssertEqual(w.percent(.idle),50)
        XCTAssertEqual(w.total(.unknown),0)
        XCTAssertEqual(w.slices.filter { $0.exception == 28 }.first?.cycles,4)
        XCTAssertTrue(w.csv().contains("SysTick"))
    }

    func testLossGenerationAndRollover() throws {
        let w = try window([(UInt64.max - 2,1,0,0,0,0),(1,1,0,0,0,0),(5,1,0,0,-1,1),(12,1,0,0,0,1)])
        XCTAssertEqual(w.duration,15)
        XCTAssertEqual(w.total(.unknown),11)
        XCTAssertEqual(w.total(.task),4)
        XCTAssertThrowsError(try window([(21,1,0,0,0,0),(11,1,0,0,1,0)]))
        XCTAssertThrowsError(try window([(0,2,15,0,0,0)]))
        XCTAssertNil(try window([(0,1,0,0,0,0),(0,1,0,0,0,0)]).percent(.task))
    }

    func testTruncatedRingAndUnmatchedExit() throws {
        let w = try window((0..<80).map { (UInt64($0),1,0,0,3,0) })
        XCTAssertEqual(w.overwritten,16)
        XCTAssertEqual(w.total(.idle),63)
        let bad = try window([(0,2,15,1,1,0),(12,3,20,0,1,0)])
        XCTAssertEqual(bad.total(.unknown),12)
    }
}
