import Foundation
import LabCore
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
}
