import Foundation
import XCTest
@testable import LabCore

final class SmartLockStorageTests: XCTestCase {
    func testBlankBootIsolationAndProtection() throws {
        var storage = SmartLockStorage()
        let seed = Data(repeating: 0x5a, count: 256)
        try storage.replace(.c02, bytes: seed, origin: .imported)
        XCTAssertEqual(storage.seed(SmartLockMedium(.protectedC02), selfTest: false), seed)
        XCTAssertEqual(storage.seed(.c02, selfTest: true), Data(repeating: 255, count: 256))
        XCTAssertEqual(storage.seed(SmartLockMedium(.protected), selfTest: false), Data(repeating: 255, count: 512))
        XCTAssertNil(storage.seed(SmartLockMedium(SmartEEPROMMode.absent), selfTest: false))
        XCTAssertNil(storage.seed(SmartLockMedium(SmartNORMode.off), selfTest: false))
        XCTAssertThrowsError(try storage.replace(.c02, bytes: Data(), origin: .edited))
        XCTAssertEqual(storage[.c02]?.bytes, seed)
        XCTAssertEqual(storage[.c02]?.origin, .imported)
        storage.clear(.c02)
        XCTAssertNil(storage[.c02])
    }

    func testAtomicPairAndNextBoot() throws {
        var storage = SmartLockStorage()
        let flash = SmartLockMedium.flash(.w25q16)
        let first = Data(repeating: 1, count: 512)
        let second = Data(repeating: 2, count: 512)
        let bytes = Data(repeating: 3, count: flash.capacity)
        try storage.accept(eeprom: .c04, eepromImage: first, nor: .chip(.w25q16), norImage: bytes)
        XCTAssertThrowsError(try storage.accept(eeprom: .c04, eepromImage: second, nor: .chip(.w25q16), norImage: nil))
        XCTAssertThrowsError(try storage.accept(eeprom: .c04, eepromImage: second, nor: .chip(.w25q32), norImage: bytes))
        XCTAssertThrowsError(try storage.accept(eeprom: .absent, eepromImage: second, nor: .off, norImage: nil))
        XCTAssertEqual(storage.seed(.c04, selfTest: false), first)
        XCTAssertEqual(storage[flash]?.bytes, bytes)
        try storage.accept(eeprom: .c04, eepromImage: second, nor: .absent, norImage: nil)
        XCTAssertEqual(storage.seed(.c04, selfTest: false), second)
        XCTAssertEqual(storage[.c04]?.origin, .boot)
        XCTAssertEqual(storage[flash]?.bytes, bytes)
        for chip in NORFlashModel.allCases {
            XCTAssertEqual(SmartLockMedium(.chip(chip))?.capacity, chip.capacityBytes)
        }
    }

    func testLocalCopyOnlyAndExactSize() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("synthetic.BIN")
        let alias = dir.appendingPathComponent("link.bin")
        let bad = dir.appendingPathComponent("wrong.txt")
        let seed = Data(repeating: 4, count: 256)
        let part = SmartLockMedium.c02
        XCTAssertThrowsError(try part.saveCopy(seed, to: bad))
        XCTAssertThrowsError(try part.saveCopy(Data(), to: url))
        try part.saveCopy(seed, to: url)
        XCTAssertThrowsError(try part.saveCopy(Data(repeating: 5, count: 256), to: url))
        XCTAssertEqual(try part.read(from: url), seed)
        XCTAssertThrowsError(try SmartLockMedium.c04.read(from: url))
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: url)
        XCTAssertThrowsError(try part.read(from: alias))
        XCTAssertThrowsError(try part.read(from: bad))
    }
}
