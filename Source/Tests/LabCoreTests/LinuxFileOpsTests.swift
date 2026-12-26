#if os(Linux)
import XCTest
@testable import LabCore

final class LinuxFileOpsTests: XCTestCase {
    func testReplacingPackagesAndSingleFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let old = base.appendingPathComponent("旧工程.stm32lab")
        let new = base.appendingPathComponent(".stage")
        let first = old.appendingPathComponent("manifest.json")
        let second = new.appendingPathComponent("manifest.json")
        for item in [old, new] { try fm.createDirectory(at: item, withIntermediateDirectories: true) }
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        try fm.replaceStagedItem(at: old, with: new)
        XCTAssertEqual(try Data(contentsOf: first), Data([2]))
        XCTAssertEqual(try Data(contentsOf: second), Data([1]))
        try fm.replaceStagedItem(at: first, with: second)
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
        XCTAssertFalse(fm.fileExists(atPath: second.path))
    }

    func testMissingWrongKindAndSymlinkPreserveBothSides() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let package = base.appendingPathComponent("project")
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        let original = package.appendingPathComponent("manifest.json")
        let staged = base.appendingPathComponent("staging.csv")
        let link = base.appendingPathComponent("link")
        try Data([1]).write(to: original)
        XCTAssertThrowsError(try fm.replaceStagedItem(at: original, with: staged))
        try Data([2]).write(to: staged)
        try fm.createSymbolicLink(at: link, withDestinationURL: original)
        XCTAssertThrowsError(try fm.replaceStagedItem(at: package, with: staged))
        XCTAssertThrowsError(try fm.replaceStagedItem(at: link, with: staged))
        XCTAssertThrowsError(try fm.replaceStagedItem(at: staged, with: link))
        XCTAssertEqual(try Data(contentsOf: original), Data([1]))
        XCTAssertEqual(try Data(contentsOf: staged), Data([2]))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), original.path)
    }
}
#endif
