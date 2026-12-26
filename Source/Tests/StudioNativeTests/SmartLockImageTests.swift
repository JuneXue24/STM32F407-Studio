import Foundation
import LabCore
import Testing

struct SmartLockImageTests {
    private func probe() throws -> Data {
        try Data(contentsOf: #require(Board.asset("SmartLockProbe", "elf")))
    }

    private func hexImage(_ bytes: [UInt8]) -> Data {
        let line = [UInt8(bytes.count),0,0,0]+bytes
        let record = line + [0 &- line.reduce(UInt8.zero, &+)]
        let text = record.map { String(format: "%02X", $0) }.joined()
        return Data(":020000040800F2\r\n:\(text)\r\n:00000001FF\r\n".utf8)
    }

    @Test func validFlashImages() throws {
        let elf = try SmartLockImage(data: probe(), name: "test.axf")
        #expect(elf.initialSP == 0x20018000)
        #expect(elf.reset == 0x0800005f)
        let data = hexImage([0,128,1,32,9,0,0,8,254,231])
        let image = try SmartLockImage(data: data, name: "test.hex")
        #expect(image.reset == 0x08000009)
        #expect(image.bytes.count == 10)
    }

    @Test func badVectorsAndSegments() throws {
        let original = try probe()
        for (offset,value) in [(256,1),(258,2),(260,94),(263,9),(66,9),(62,8)] {
            var bytes = original
            bytes[offset] = UInt8(value)
            #expect(throws: LabFailure.self) { try SmartLockImage(data: bytes, name: "invalid") }
        }
        #expect(throws: LabFailure.self) { try SmartLockImage(data: original.prefix(555), name: "truncated") }
    }

    @Test func badHexRecords() {
        let good = hexImage([0,128,1,32,9,0,0,8,254,231])
        var bad = good
        bad[5] = 49
        for input in [bad,good+good,Data(good.dropLast(13)),Data(":1".utf8),
                      hexImage([0,128,1,32,11,0,0,8,254,231]),
                      Data(":020000040808EA\n:0100000000FF\n:00000001FF".utf8)] {
            #expect(throws: LabFailure.self) { try SmartLockImage(data: input, name: "invalid") }
        }
    }
}
