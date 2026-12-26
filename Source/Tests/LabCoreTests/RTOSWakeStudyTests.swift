import XCTest
@testable import LabCore

final class RTOSWakeStudyTests: XCTestCase {
    private func decode(_ raw: [UInt32]) throws -> RTOSWakeStudy {
        let task = RTOSTask(tcb: 0x20001000,name: "IRQWorker",priority: 4,state: .blocked,
                            detail: "",wake: nil,remaining: nil)
        let runtime = RTOSRuntime(session: UUID(),hz: 72_000_000,tick: 10,total: 10,
                                  loggerWork: nil,idle: 0x20002000,
                                  counters: [.init(task: task,generation: 1,value: 10)])
        let header: [UInt32] = [0x314b4157,runtime.hz,1,task.tcb]
        return try RTOSWakeStudy(header + raw + Array(repeating: 0,count: 12),runtime: runtime)
    }

    func testExplicitDeferredAndWrap() throws {
        let first = try decode([127,1,1,UInt32.max - 1,.max,0,1,2,3,4,15,14])
        XCTAssertEqual(first.rows.first?.readyToSwitch,3)
        XCTAssertEqual(first.rows.first?.response,6)
        let second = try decode([111,0,1,0,1,2,3,0,40,42,15,14])
        XCTAssertEqual(second.rows.first?.response,42)
        XCTAssertTrue(second.csv().contains(",0,1,2,3,,40,42,38,42"))
    }

    func testMissingAndOutOfOrderRemainRaw() throws {
        for raw: [UInt32] in [[123,1,1,1,2,0,4,5,6,7,0,14],
                              [127,1,1,1,2,5,4,6,7,8,15,14],
                              [127,1,1,1,2,3,4,5,6,7,15,0]] {
            let row = try XCTUnwrap(decode(raw).rows.first)
            XCTAssertNil(row.response)
            XCTAssertNil(row.readyToSwitch)
            XCTAssertEqual(row.marks[0],1)
        }
        XCTAssertThrowsError(try decode([128,1,1,1,2,3,4,5,6,7,15,14]))
    }
}
