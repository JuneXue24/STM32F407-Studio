import Foundation
import LabCore
import Testing

struct SmartLockRC522Tests {
    let header = Data([1,0,1,3, 0,1,0,0, 9,0,0,0, 4,0,0,0])
    @Test func preservesSimultaneousEvents() throws {
        let r = try RC522Report(mode: .bcc, snapshot: header + Data([10,0,0,0,7, 10,0,0,0,14]))
        #expect(r.reads == 256 && r.writes == 9 && r.ignored == 4)
        #expect(r.details[1].contains("WUPA"))
        #expect(r.details[2].contains("BCC 09"))
        #expect(String(decoding: r.csv, as: UTF8.self).contains("10,bcc,WUPA 唤醒\n10,bcc,防冲突"))
    }
    @Test func rejectsCorruption() {
        var overflow = header
        overflow[1] = 1
        for data in [Data(), overflow, header + Data([0]), header + Data([0,0,0,0,19]),
                     header + Data([1,0,0,0,2,0,0,0,0,3]), Data(repeating: 0, count: 40981)] {
            #expect(throws: LabFailure.self) { try RC522Report(mode: .card, snapshot: data) }
        }
        #expect(throws: LabFailure.self) { try RC522Report(mode: .off, snapshot: header) }
    }
    @Test func previewLimitDoesNotTruncateExport() throws {
        var data = header
        for _ in 0..<130 { data += Data([0,0,0,0,12]) }
        let r = try RC522Report(mode: .absent, snapshot: data)
        #expect(r.details.last?.contains("128") == true)
        #expect(String(decoding: r.csv, as: UTF8.self).split(separator: "\n").count == 131)
    }
    @Test func probeAssets() throws {
        let elf = try #require(Board.asset("SmartLockRC522Probe", "elf"))
        let image = try SmartLockImage(url: elf)
        #expect(image.initialSP == 0x20018000)
        #expect(Board.asset("XYDMFRC522", "cs") != nil)
    }
}
