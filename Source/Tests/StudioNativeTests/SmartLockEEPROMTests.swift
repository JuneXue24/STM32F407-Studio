import Foundation
import LabCore
import Testing

struct SmartLockEEPROMTests {
    let valid = Data([1,0,0,0, 0,1,0,0, 2,0,0,0, 10,0,0,0, 1,0,0,0, 0,0,0,0])

    @Test func counters() throws {
        let report = try SmartEEPROMReport(mode: .c04, snapshot: valid)
        #expect(report.reads == 256 && report.writes == 2 && report.busy == 10)
        #expect(report.rejected == 1 && report.blocked == 0)
    }

    @Test func rejectsCorruption() {
        for bytes in [Data(), valid.dropLast(), valid + Data([0]), Data(repeating: 0, count: 24)] {
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: .c02, snapshot: bytes) }
        }
    }

    @Test func rejectsImpossibleWrites() {
        for mode in [SmartEEPROMMode.off, .protected, .absent] {
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: mode, snapshot: valid) }
        }
        var blocked = valid
        blocked[20] = 1
        #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: .c04, snapshot: blocked) }
    }
}
