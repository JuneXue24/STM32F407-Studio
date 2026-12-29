import Foundation
import LabCore
import Testing

struct SmartLockPracticeTests {
    @Test func isolatedOutcomesRoundTrip() throws {
        for large in [false, true] {
            for outcome in PracticeOutcome.allCases {
                let copy = PracticeEEPROM(outcome, large: large)
                #expect(copy.bytes.count == (large ? 512 : 256))
                #expect(copy.address == (large ? 320 : 64))
                #expect(copy.bytes.filter { $0 != 255 }.count == 2)
                #expect(try PracticeEEPROM(bytes: copy.bytes) == copy)
                var damaged = copy.bytes
                damaged[0] = 0
                #expect(throws: LabFailure.self) { try PracticeEEPROM(bytes: damaged) }
                damaged = copy.bytes
                damaged[copy.address + 1] = 0
                #expect(throws: LabFailure.self) { try PracticeEEPROM(bytes: damaged) }
            }
        }
    }

    @Test func rejectsTruncationAndOverwrite() throws {
        let copy = PracticeEEPROM(.finger, large: false)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try copy.save(url)
        let other = PracticeEEPROM(.silent, large: true)
        #expect(throws: (any Error).self) { try other.save(url) }
        #expect(try PracticeEEPROM.load(url) == copy)
        #expect(throws: LabFailure.self) { try PracticeEEPROM(bytes: copy.bytes.dropLast()) }
    }
}
