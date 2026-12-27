import Foundation
@testable import LabCore
import Testing

struct SmartLockIOTests {
    private func rows(_ timer: Int, _ bits: Int) -> [String] {
        let channels = (1...4).map { "\($0),0,6,1,0,0000000\($0),00000000,0,0,0,0" }
        return ["TIM_\(timer) \(bits) 84000000 1 0 0 0 0 0 0 0 0 53 0 3E7 0 0 0 0 0 1 0 0 0 1",
                "TIMCH_\(timer) 0 0 0 0 0|" + channels.joined(separator: ";")]
    }

    @Test func selectOnlyTwoChannels() throws {
        let response = (rows(3, 16) + rows(2, 32) + ["TXCOUNT_4294967296"]).joined(separator: "\r\n")
        let io = try SmartLockIO(response: response, milliseconds: 1050)
        #expect(io.usart2Bytes == 4_294_967_296)
        #expect(io.tim3ch1.state.ccr == 1)
        #expect(io.tim2ch2.state.ccr == 2)
        #expect(io.tim3ch1.timer.arr == 999)
        #expect(io.lines.first?.contains("1050 ms") == true)
        #expect(io.lines[2].contains("PWM1"))
    }

    @Test func rejectAmbiguousSnapshots() {
        let timers = (rows(3, 16) + rows(2, 32)).joined(separator: "\n")
        let complete = timers + "\nTXCOUNT_4"
        for bad in [timers, complete + "\nTXCOUNT_4", timers + "\nTXCOUNT_-1",
                    complete.replacingOccurrences(of: "TIMCH_2", with: "TIMCH_3"),
                    complete.replacingOccurrences(of: ";2,", with: ";1,"),
                    complete.replacingOccurrences(of: "TIM_3", with: "TIM_2")] {
            #expect(throws: LabFailure.self) { try SmartLockIO(response: bad, milliseconds: 1000) }
        }
    }
}
