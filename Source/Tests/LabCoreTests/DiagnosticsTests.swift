import XCTest
@testable import LabCore

final class DiagnosticsTests: XCTestCase {
    func testStreamMapping() {
        XCTAssertEqual(DMAStream.all.map(\.irq), [11,12,13,14,15,16,17,47,56,57,58,59,60,68,69,70])
        XCTAssertEqual(Set(DMAStream.all.map(\.controlAddress)).count, 16)
        XCTAssertNil(DMAStream(3, 0))
        XCTAssertNil(DMAStream(1, 8))
        XCTAssertEqual(DMAStream(2,4)?.controlAddress, 0x40026470)
        XCTAssertEqual(DMAStream(1,7)?.statusAddress, 0x40026004)
        for stream in DMAStream.all {
            let bit = [5,11,21,27][stream.index % 4]
            XCTAssertEqual(stream.status(1 << bit), 32)
            XCTAssertEqual(stream.status(0), 0)
        }
    }
    func testSequenceOrderAcrossRegisters() {
        let low: UInt32 = 1 | (2 << 5) | (3 << 10)
        let six: UInt32 = low | (4 << 15) | (5 << 20) | (6 << 25)
        XCTAssertEqual(ADCSnapshot.ranks((13 << 20) | 15 | (16 << 5), six, six),
                       [1,2,3,4,5,6,1,2,3,4,5,6,15,16])
        XCTAssertEqual(ADCSnapshot.ranks(1 << 20, 0, 0x16a), [10,11])
    }
    func testSRAMLimitsAndWidths() {
        let base: UInt32 = 0x20000000
        XCTAssertEqual(ADCSnapshot.previewAddresses(memory: base, control: 0x5411, count: 2), [base,base+4])
        XCTAssertEqual(ADCSnapshot.previewAddresses(memory: base+2, control: 0x2400, count: 2), [base+2,base+4])
        XCTAssertEqual(ADCSnapshot.previewAddresses(memory: base, control: 0, count: 16), [base])
        XCTAssertEqual(ADCSnapshot.previewAddresses(memory: 0x2001ffff, control: 0x400, count: 2), [0x2001ffff])
        XCTAssertEqual(ADCSnapshot.previewAddresses(memory: base, control: 0x20, count: 2), [base])
        for address: UInt32 in [0x4001204c, 0x10000000, 0x20000002, 0x20020000, 0xffffffff] {
            XCTAssertTrue(ADCSnapshot.previewAddresses(memory: address, control: 0x5411, count: 2).isEmpty)
        }
        for control: UInt32 in [0x6000,0x40000,0x40,0x80,0xc0] {
            XCTAssertTrue(ADCSnapshot.previewAddresses(memory: base, control: control, count: 2).isEmpty)
        }
    }
}
