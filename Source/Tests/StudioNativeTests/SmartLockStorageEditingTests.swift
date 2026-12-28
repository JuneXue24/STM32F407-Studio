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

    @Test func erasedReferenceAndSeparateWindows() throws {
        var media = SmartLockStorage()
        #expect(media.referenceByte(.c02, at: 0) == nil)
        media.markReference(.c02)
        #expect(!media.hasCopies)
        #expect(media.referenceByte(.c02, at: 255) == 0xff)
        #expect(media.referenceByte(.c02, at: 256) == nil)
        #expect(media.referenceByte(.c02, at: -1) == nil)
        #expect(!media.hasReference(.c04))
        for address in [0, 63, 64, 255] { try media.editEEPROM(.c02, at: address, hex: "A5") }
        #expect(media.changes(.c02, containing: 63) == [0, 63])
        #expect(media.changes(.c02, containing: 64) == [64])
        #expect(media.changes(.c02, containing: 255) == [255])
        #expect(media.changes(.c02, containing: Int.max).isEmpty)
        #expect(media.changes(.c02, containing: -1).isEmpty)
        try media.editEEPROM(.c02, at: 0, hex: "FF")
        #expect(media.changes(.c02, containing: 0) == [63])
        media.markReference(.c02)
        #expect(media.changes(.c02, containing: 0).isEmpty)
        media.clear(.c02)
        #expect(media.changes(.c02, containing: 0) == [63])
        media.removeReference(.c02)
        #expect(!media.hasReference(.c02))
        #expect(media.changes(.c02, containing: 0).isEmpty)
    }

    @Test func referenceSurvivesColdBootAndRollback() throws {
        var media = SmartLockStorage()
        let original = Data(repeating: 0x11, count: 517).dropFirst(5)
        try media.replace(.c04, bytes: original, origin: .imported)
        media.markReference(.c04)
        var next = Data(repeating: 0x11, count: 512)
        next[511] = 0x22
        #expect(throws: LabFailure.self) {
            try media.accept(eeprom: .c04, eepromImage: next, nor: .chip(.w25q64), norImage: nil)
        }
        #expect(media.changes(.c04, containing: 511).isEmpty)
        try media.accept(eeprom: .c04, eepromImage: next, nor: .off, norImage: nil)
        #expect(media.referenceByte(.c04, at: 511) == 0x11)
        #expect(media.changes(.c04, containing: 511) == [511])
        #expect(media.seed(.c04, selfTest: false) == next)
        media.removeReference(.c04)
        #expect(media[.c04]?.bytes == next)
    }

    @Test func norReferenceAtLastByte() throws {
        for model in NORFlashModel.allCases {
            let part = SmartLockMedium.flash(model)
            var media = SmartLockStorage()
            media.markReference(part)
            var bytes = Data(repeating: 0xff, count: part.capacity)
            bytes[part.capacity - 1] = 0x80
            try media.accept(eeprom: .off, eepromImage: nil, nor: .chip(model), norImage: bytes)
            #expect(media.changes(part, containing: 0).isEmpty)
            #expect(media.changes(part, containing: part.capacity - 1) == [part.capacity - 1])
            #expect(media.referenceByte(part, at: part.capacity - 1) == 0xff)
            #expect(media.changes(part, containing: part.capacity).isEmpty)
        }
    }

    @Test func lessonStateTracksCurrentBytesAcrossCapacityChanges() throws {
        var media = SmartLockStorage()
        #expect(SmartLockRecordSnapshot(media, mode: .off) == nil)
        #expect(SmartLockRecordSnapshot(media, mode: .absent) == nil)
        for mode in [SmartEEPROMMode.c02, .c04] {
            let part = try #require(SmartLockMedium(mode))
            let start = mode == .c02 ? 0x20 : 0x120
            let slot = mode == .c02 ? 0x28 : 0x130
            let protected: SmartEEPROMMode = mode == .c02 ? .protectedC02 : .protected
            let empty = try #require(SmartLockRecordSnapshot(media, mode: mode))
            #expect(empty.flagAddress == start && empty.recordAddress == slot)
            #expect(empty.state == .blank)
            #expect(media[part] == nil)
            try media.editEEPROM(mode, at: start, hex: "A5")
            #expect(SmartLockRecordSnapshot(media, mode: mode)?.state == .inconsistent)
            try media.editEEPROM(mode, at: start + 1, hex: "5A")
            #expect(SmartLockRecordSnapshot(media, mode: mode)?.state == .initialized)
            try media.editEEPROM(mode, at: slot, hex: "42")
            #expect(SmartLockRecordSnapshot(media, mode: mode)?.state == .inconsistent)
            try media.editEEPROM(mode, at: slot + 1, hex: "BD")
            let valid = try #require(SmartLockRecordSnapshot(media, mode: protected))
            #expect(valid.state == .stored)
            #expect(valid.flag == 0xa55a && valid.record == 0x42bd)
            try media.editEEPROM(mode, at: start, hex: "FF")
            try media.editEEPROM(mode, at: start + 1, hex: "FF")
            #expect(SmartLockRecordSnapshot(media, mode: protected)?.state == .inconsistent)
        }
    }
}
