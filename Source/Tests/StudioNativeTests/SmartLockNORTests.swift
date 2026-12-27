import Foundation
import LabCore
import Testing

struct SmartLockNORTests {
    @Test func sharedCapacityProfiles() {
        #expect(SmartNORMode.allCases.count == NORFlashModel.allCases.count + 2)
        for mode in SmartNORMode.allCases {
            #expect(SmartNORMode(rawValue: mode.rawValue) == mode)
        }
        #expect(SmartNORMode(rawValue: "unknown") == nil)
        #expect(SmartNORMode.off.capacity == nil)
        #expect(SmartNORMode.absent.capacity == nil)
        for (chip, size) in zip(NORFlashModel.allCases, [2, 4, 8, 16]) {
            #expect(SmartNORMode.chip(chip).capacity == size * 1024 * 1024)
        }
    }

    @Test func counters() throws {
        let report = try SmartNORReport(mode: .chip(.w25q64), reply: "monitor\r\nNORCOUNTS_ 146 8 3 1 1 4 0\r\n")
        #expect(report.bytes == 146 && report.reads == 8 && report.programs == 3 && report.erases == 1)
        #expect(report.missingWEL == 1 && report.rejectedBusy == 4 && report.status == 0)
        let absent = try SmartNORReport(mode: .absent, reply: "NORCOUNTS_ 6 0 0 0 0 0 0")
        #expect(absent.bytes == 6)
    }

    @Test func invalidCounters() {
        let line = "NORCOUNTS_ 146 8 3 1 1 4 0"
        for reply in ["", line + "\n" + line, line + " junk", "NORCOUNTS_ 3 8 3 1 1 4 0",
                      "NORCOUNTS_ 6 0 0 0 0 0 256", "NORCOUNTS_ 6 0 -1 0 0 0 0"] {
            #expect(throws: LabFailure.self) { try SmartNORReport(mode: .chip(.w25q32), reply: reply) }
        }
        for mode in [SmartNORMode.absent, .off] {
            #expect(throws: LabFailure.self) { try SmartNORReport(mode: mode, reply: line) }
        }
    }
}
