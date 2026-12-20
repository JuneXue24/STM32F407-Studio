import Foundation
import XCTest
@testable import LabCore

final class RTOSObjectTests: XCTestCase {
    func testReusedHandleAndSessionAreSeparate() {
        let session = UUID()
        func key(_ generation: UInt32?, _ image: String = "A", _ run: UUID? = nil) -> RTOSObjectKey? {
            RTOSObjectKey(firmware: image, session: run ?? session, kind: "消息队列",
                          address: 0x20000100, generation: generation)
        }
        XCTAssertNotNil(key(1))
        XCTAssertEqual(key(1), key(1))
        XCTAssertNotEqual(key(1), key(2))
        XCTAssertNotEqual(key(1), key(1, "B"))
        XCTAssertNotEqual(key(1), key(1, "A", UUID()))
        XCTAssertNil(key(nil))
        XCTAssertNil(key(0))
        var history: [RTOSObjectKey: Int] = [:]
        if let first = key(1) { history[first] = 3 }
        XCTAssertNil(key(2).flatMap { history[$0] })
    }

    func testMissingLayoutRetainsOnlyCandidate() throws {
        let sample = try RTOSSnapshot(tick: nil, current: 0x20000100, count: nil, running: true, words: nil)
        let catalog = RTOSObjectCatalog(snapshot: sample, firmware: "A", session: UUID(),
                                        info: nil, taskNumbers: [0x20000100: 9])
        let entry = try XCTUnwrap(catalog.entries.first)
        XCTAssertTrue(entry.candidate)
        XCTAssertEqual(entry.storage, .unknown)
        XCTAssertNil(entry.lifetime)
    }

    func testBackingStorageEvidence() {
        let heap = RTOSDebugInfo.Object(address: 0x20000000, size: 512)
        XCTAssertEqual(RTOSObjectStorage.classify(0x20000040, size: 64, heap: heap, staticMatches: 0), .heap)
        XCTAssertEqual(RTOSObjectStorage.classify(0x20000400, size: 64, heap: heap, staticMatches: 1), .staticObject)
        XCTAssertEqual(RTOSObjectStorage.classify(0x20000400, size: 64, heap: heap, staticMatches: 2), .unknown)
    }

    func testHeapMustContainWholeObject() {
        XCTAssertTrue(RTOSObjectStorage.contains(0x200000c0, size: 64, in: 0x20000000, length: 256))
        XCTAssertFalse(RTOSObjectStorage.contains(0x200000c4, size: 64, in: 0x20000000, length: 256))
        XCTAssertFalse(RTOSObjectStorage.contains(0xfffffff0, size: 32, in: 0xfffffff0, length: 64))
        XCTAssertFalse(RTOSObjectStorage.contains(0, size: -1, in: 0, length: 64))
    }
}
