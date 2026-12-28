import Foundation
import LabCore
import Testing

struct SmartLockEEPROMTests {
    let valid = Data([1,0,0,0, 0,1,0,0, 2,0,0,0, 10,0,0,0, 1,0,0,0, 0,0,0,0])

    @Test func powerCutOutcome() throws {
        #expect(try SmartEEPROMCut(response: "EE_CUT_PENDING\r\n") == .pending)
        #expect(try SmartEEPROMCut(response: "EE_CUT_IDLE") == .idle)
        #expect(try SmartEEPROMCut(response: "EE_CUT_BUFFERED") == .buffered)
        for reply in ["", "EE_CUT_UNKNOWN", "EE_CUT_IDLE\nEE_CUT_PENDING"] {
            #expect(throws: LabFailure.self) { try SmartEEPROMCut(response: reply) }
        }
    }

    @Test func imageGeometry() {
        #expect(SmartEEPROMMode.c02.capacity == 256)
        #expect(SmartEEPROMMode.c04.capacity == 512)
        #expect(SmartEEPROMMode.protected.capacity == SmartEEPROMMode.c04.capacity)
        #expect(SmartEEPROMMode.protectedC02.capacity == SmartEEPROMMode.c02.capacity)
        #expect(SmartEEPROMMode.allCases.filter(\.writeProtected) == [.protected, .protectedC02])
        #expect(SmartEEPROMMode.off.capacity == nil)
        #expect(SmartEEPROMMode.absent.capacity == nil)
    }

    @Test func counters() throws {
        let report = try SmartEEPROMReport(mode: .c04, snapshot: valid)
        #expect(report.reads == 256 && report.writes == 2 && report.busy == 10)
        #expect(report.rejected == 1 && report.blocked == 0)
    }

    @Test func writeProtectionCounts() throws {
        var bytes = Data([1,0,0,0, 6,0,0,0, 0,0,0,0, 0,0,0,0, 2,0,0,0, 1,0,0,0])
        for mode in [SmartEEPROMMode.protected, .protectedC02] {
            let report = try SmartEEPROMReport(mode: mode, snapshot: bytes)
            #expect(report.blocked == 1 && report.writes == 0 && report.busy == 0)
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: .c02, snapshot: bytes) }
            bytes[12] = 1
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: mode, snapshot: bytes) }
            bytes[12] = 0
        }
    }

    @Test func rejectsCorruption() {
        for bytes in [Data(), valid.dropLast(), valid + Data([0]), Data(repeating: 0, count: 24)] {
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: .c02, snapshot: bytes) }
        }
    }

    @Test func rejectsImpossibleWrites() {
        for mode in [SmartEEPROMMode.off, .protected, .protectedC02, .absent] {
            #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: mode, snapshot: valid) }
        }
        var blocked = valid
        blocked[20] = 1
        #expect(throws: LabFailure.self) { try SmartEEPROMReport(mode: .c04, snapshot: blocked) }
    }
}
