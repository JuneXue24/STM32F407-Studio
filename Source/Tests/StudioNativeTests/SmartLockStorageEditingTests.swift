import Foundation
import LabCore
import Testing

struct SmartLockStorageEditingTests {
    @Test func hexNavigation() {
        let media = [SmartLockMedium.c02, .c04] + NORFlashModel.allCases.map(SmartLockMedium.flash)
        for part in media {
            #expect(part.address("0X0000") == 0)
            #expect(part.address(String(part.capacity - 1, radix: 16)) == part.capacity - 1)
            #expect(part.address(String(part.capacity, radix: 16)) == nil)
            for bad in ["", "0x", "000000000", "-1", "+1", "F G", " 00", "ＦＦ", "FF\n"] {
                #expect(part.address(bad) == nil)
            }
        }
    }

    @Test func editOnlyChangesSelectedByte() throws {
        var storage = SmartLockStorage()
        #expect(storage.byte(.flash(.w25q128), at: 0xffffff) == 0xff)
        #expect(!storage.hasCopies)
        #expect(storage.byte(.c02, at: -1) == nil)
        #expect(storage.byte(.c02, at: 256) == nil)
        let source = Data(repeating: 0xa5, count: 520).dropFirst(8)
        try storage.replace(.c04, bytes: source, origin: .imported)
        try storage.editEEPROM(.c04, at: 511, hex: "aB")
        #expect(storage[.c04]?.origin == .edited)
        #expect(storage.byte(.c04, at: 511) == 0xab)
        #expect(storage[.c04]?.bytes.dropLast() == source.dropLast())
        #expect(source.last == 0xa5)
        try storage.editEEPROM(.c02, at: 0, hex: "00")
        for mode in [SmartEEPROMMode.protected, .protectedC02, .off, .absent] {
            #expect(throws: LabFailure.self) { try storage.editEEPROM(mode, at: 0, hex: "42") }
        }
        for bad in ["+1", "-0", "0", "0x42", "zz", "ＦＦ", "FF "] {
            #expect(throws: LabFailure.self) { try storage.editEEPROM(.c02, at: 0, hex: bad) }
        }
        #expect(throws: LabFailure.self) { try storage.editEEPROM(.c02, at: 256, hex: "AB") }
        #expect(storage.byte(.c02, at: 0) == 0)
        #expect(storage.byte(.c04, at: 0) == 0xa5)
    }
}
