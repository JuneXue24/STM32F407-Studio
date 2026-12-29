import Foundation
@testable import LabCore
import Testing

struct SmartLockKeypadTests {
    let bytes = Data([1,0,0,0, 2,1,0,0, 3,0,0,0, 1,0,0,0])

    @Test func snapshotCounters() throws {
        let r = try KeypadReport(mode: .sweep, snapshot: bytes)
        #expect(r.reads == 258 && r.nacks == 3 && r.resets == 1)
        #expect(r.summary.contains("258"))
    }

    @Test func rejectsInvalidSnapshot() {
        for data in [Data(), bytes.dropLast(), bytes + Data([0]), Data(repeating: 0, count: 16)] {
            #expect(throws: LabFailure.self) { try KeypadReport(mode: .combo, snapshot: data) }
        }
        for mode in [KeypadMode.off, .absent] {
            #expect(throws: LabFailure.self) { try KeypadReport(mode: mode, snapshot: bytes) }
        }
    }

    @Test func heldKeyLessonRequiresRecoveryAndExactResults() throws {
        #expect(KeypadMode.lesson.probeDurationMS == 900)
        for mode in [KeypadMode.sweep, .combo, .absent] {
            #expect(mode.probeDurationMS == 160)
        }
        func sample(_ result: UInt32 = 0x3117, sequence: UInt32 = 0x20427b2f,
                    releases: UInt32 = 8, exception: UInt32 = 0) -> SmartLockSample {
            SmartLockSample(milliseconds: 900, pc: 0, paIDR: 0, pbMode: 0, pbODR: 0,
                            reload: 83999, ram0: result, ram4: sequence, exception: exception,
                            hclk: nil, lcd: SmartLockLCD(), pc4: false, ram18: releases)
        }
        let counters = Data([1,0,0,0, 53,3,0,0, 3,0,0,0, 2,0,0,0])
        let report = try KeypadReport(mode: .lesson, snapshot: counters)
        try report.validateProbe(sample(), warnings: "")
        for invalid in [sample(0x3116), sample(sequence: 0), sample(releases: 9), sample(exception: 3)] {
            #expect(throws: LabFailure.self) { try report.validateProbe(invalid, warnings: "") }
        }
        #expect(throws: LabFailure.self) { try report.validateProbe(sample(), warnings: "warning") }
        for i in [4,8,12] {
            var bad = counters
            bad[i] -= 1
            let partial = try KeypadReport(mode: .lesson, snapshot: bad)
            #expect(throws: LabFailure.self) { try partial.validateProbe(sample(), warnings: "") }
        }
    }
}

extension SmartLockKeypadTests {
    @Test func guidedKeyMappingAndSingleRelease() throws {
        let choices = KeypadPractice.choices
        #expect(choices.map(\.title) == ["1","2","3","4","5","6","7","8","9","*","0","#","7 + 9"])
        #expect(choices.map(\.mask) == [8,16,256,4,32,512,1,128,2048,2,64,1024,2049])
        for key in choices {
            let raw = Data([2,0,0,0, 130,0,0,0, 2,0,0,0, 1,0,0,0, 70,0,0,0])
            let report = try KeypadReport(mode: .sweep, snapshot: raw, practice: key)
            func sample(_ releases: UInt32) -> SmartLockSample {
                SmartLockSample(milliseconds: 160, pc: 0, paIDR: 0, pbMode: 0, pbODR: 0,
                                reload: 83999, ram0: 0x3116, ram4: key.mask, exception: 0,
                                hclk: nil, lcd: SmartLockLCD(), pc4: false, ram18: releases)
            }
            try report.validateProbe(sample(1), warnings: "")
            #expect(throws: LabFailure.self) { try report.validateProbe(sample(2), warnings: "") }
        }
    }

    @Test func guidedCountersRequireMatchingFormat() {
        let key = KeypadPractice.choices[0]
        let raw = Data([2,0,0,0, 130,0,0,0, 2,0,0,0, 1,0,0,0, 131,0,0,0])
        #expect(throws: LabFailure.self) { try KeypadReport(mode: .sweep, snapshot: raw, practice: key) }
        #expect(throws: LabFailure.self) { try KeypadReport(mode: .sweep, snapshot: raw) }
        #expect(throws: LabFailure.self) { try KeypadReport(mode: .sweep, snapshot: bytes, practice: key) }
    }
}
