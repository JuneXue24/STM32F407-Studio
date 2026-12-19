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

    func testDemoProjectsAndTopologyLimits() throws {
        let root = fixture.deletingLastPathComponent().deletingLastPathComponent()
        for port in [1, 2] {
            let url = root.appendingPathComponent("Examples/F103-F407-USART\(port).stm32lab")
            let doc = try ProjectDocument.read(url)
            XCTAssertEqual(doc.network.nodes.map(\.profile), [.mini103, .xyd407])
            XCTAssertEqual(doc.network.link, port == 1 ? .uart1 : .uart2)
            XCTAssertNil(doc.firmware)
            for node in doc.network.nodes {
                XCTAssertEqual(try node.firmware().stackPointer, node.profile.sram.upperBound)
            }
        }
        var nodes = try (1...5).map { try BoardNode(profile: .xyd407, name: "板\($0)", url: fixture) }
        XCTAssertThrowsError(try BoardNetwork(nodes: nodes).validate())
        nodes.removeLast()
        try BoardNetwork(nodes: nodes).validate()
        XCTAssertThrowsError(try BoardNetwork(nodes: nodes, link: .uart2).validate())
        nodes[0].name = " 板2 "
        XCTAssertThrowsError(try BoardNetwork(nodes: nodes).validate())
    }

    func testIndustrialEdgeRack() throws {
        let root = fixture.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Modules/industrialedge-f407-pro.json")
        let modules = try ModuleMigration.decode(Data(contentsOf: url))
        XCTAssertEqual(modules.filter(\.enabled).count, 15)
        var options = BoardOptions()
        options.attachModules(modules)
        XCTAssertEqual(options.inmp441Mics.first?.config.frequencyHz, 1500)
        XCTAssertEqual(options.spectrumAnalyzers.first?.config.fftSize, .n512)
        XCTAssertEqual(options.i2sControllers.first?.config.mode, .masterRx)
        XCTAssertEqual(options.mqttLabs.count, 1)
        XCTAssertEqual(options.modbusTCPServers.count, 1)
        XCTAssertEqual(options.usbCANAdapters.count, 1)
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
