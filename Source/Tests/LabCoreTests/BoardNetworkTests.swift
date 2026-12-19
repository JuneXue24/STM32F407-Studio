import Foundation
import XCTest
@testable import LabCore

final class BoardNetworkTests: XCTestCase {
    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Firmware/board-fixture.elf")
    }

    func testProfilesAndLinks() throws {
        XCTAssertThrowsError(try Firmware(url: fixture, profile: .mini103))
        let a = try BoardNode(profile: .xyd407, name: "A", url: fixture)
        let b = try BoardNode(profile: .xyd407, name: "B", url: fixture)
        XCTAssertThrowsError(try BoardNetwork(nodes: [a, a]).validate())
        XCTAssertThrowsError(try BoardNetwork(nodes: [a], link: .uart1).validate())
        try BoardNetwork(nodes: [a, b], link: .uart2).validate()
        XCTAssertEqual(try a.firmware().profile, .xyd407)
    }

    func testEmbeddedNetworkAndTamperDetection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var project = ProjectDocument()
        try project.write(to: root, embed: true)
        XCTAssertEqual(try ProjectDocument.read(root).manifest.version, 1)
        let a = try BoardNode(profile: .xyd407, name: "A", url: fixture)
        project.network.nodes = [a]
        try project.write(to: root, embed: false)
        let restored = try ProjectDocument.read(root)
        XCTAssertEqual(restored.manifest.version, 2)
        XCTAssertEqual(restored.network, project.network)
        let file = root.appendingPathComponent("boards.json")
        let json = try String(contentsOf: file, encoding: .utf8)
        try json.replacingOccurrences(of: a.digest, with: "invalid").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ProjectDocument.read(root))
        project.network = BoardNetwork()
        try project.write(to: root, embed: true)
        XCTAssertEqual(try ProjectDocument.read(root).manifest.version, 1)
    }
}
