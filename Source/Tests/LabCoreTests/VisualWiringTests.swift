import Foundation
import XCTest
@testable import LabCore

final class VisualWiringTests: XCTestCase {
    private func examplesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // LabCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Source
            .appendingPathComponent("Examples", isDirectory: true)
    }

    func testLoadTwoExamplesEditUndoRedoSaveReopenPreservesEndpointsAndFirmware() throws {
        let examples = examplesDirectory()
        let ex1 = examples.appendingPathComponent("F103-F407-USART1.stm32lab")
        let ex2 = examples.appendingPathComponent("F103-F407-USART2.stm32lab")

        let doc1 = try ProjectDocument.read(ex1)
        let doc2 = try ProjectDocument.read(ex2)
        XCTAssertEqual(doc1.network.nodes.count, 2)
        XCTAssertEqual(doc1.network.link, .uart1)
        XCTAssertEqual(doc2.network.nodes.count, 2)
        XCTAssertEqual(doc2.network.link, .uart2)

        // 1. 显式迁移旧点对点连接到拓扑
        let mig1 = doc1.network.resolvedTopology()
        let mig2 = doc2.network.resolvedTopology()
        XCTAssertEqual(mig1.ruleVersion, WiringTopologyMigrator.ruleVersion)
        XCTAssertEqual(mig1.topology.nets.count, 3) // TX->RX, TX->RX, GND
        XCTAssertEqual(mig2.topology.nets.count, 3)
        XCTAssertTrue(mig1.topology.validate().isValid)
        XCTAssertTrue(mig2.topology.validate().isValid)

        // 2. 改线（独立改显示名 + 添加被动探针共享接入信号网）-> 撤销 -> 重做
        var editor = WiringTopologyEditor(topology: mig1.topology)
        let nodeA = editor.current.nodes[0]
        let nodeB = editor.current.nodes[1]
        let origDigests = doc1.network.nodes.map(\.digest)
        let origNodeIDs = doc1.network.nodes.map(\.id)

        try editor.renameNode(id: nodeA.id, displayName: "传感器节点-F103")
        XCTAssertEqual(editor.current.node(id: nodeA.id)?.displayName, "传感器节点-F103")
        XCTAssertEqual(editor.current.node(id: nodeA.id)?.id, nodeA.id)

        let probeID = try editor.addPassiveProbe(name: "逻辑分析仪探针-1")
        _ = try editor.connect(fromNodeID: probeID, fromPortID: "PROBE_IN", toNodeID: nodeA.id, toPortID: "PA9")
        let probe2ID = try editor.addPassiveProbe(name: "示波器探针-2")
        _ = try editor.connect(fromNodeID: probe2ID, fromPortID: "PROBE_IN", toNodeID: nodeA.id, toPortID: "PA9")
        XCTAssertTrue(editor.current.validate().isValid, "合法的被动探针共享不得误报")

        // 撤销两次（撤掉第二个探针连线与添加），再重做一次
        XCTAssertNotNil(editor.undo())
        XCTAssertNotNil(editor.undo())
        XCTAssertEqual(editor.current.nodes.count, 3)
        XCTAssertTrue(editor.canRedo)
        XCTAssertNotNil(editor.redo())
        XCTAssertEqual(editor.current.nodes.count, 4)

        // 3. 保存到临时 .stm32lab 后重新打开，核对端点、稳定 ID 与固件引用保持
        var savedDoc = doc1
        savedDoc.network.topology = editor.current
        savedDoc.network.link = editor.current.inferredLegacyLink()
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wiring-roundtrip-\(UUID().uuidString).stm32lab")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try savedDoc.write(to: tmpURL, embed: true)

        let reopened = try ProjectDocument.read(tmpURL)
        XCTAssertEqual(reopened.network.nodes.map(\.id), origNodeIDs)
        XCTAssertEqual(reopened.network.nodes.map(\.digest), origDigests)
        XCTAssertEqual(reopened.network.topology, editor.current)
        XCTAssertEqual(reopened.network.topology?.node(id: nodeB.id)?.id, nodeB.id)
    }

    func testRejectSelfConnectionPushPullContentionMissingNodeAndMismatches() throws {
        let idA = UUID()
        let idB = UUID()
        let nodeA = WiringNode(id: idA, kind: .mcuF103, displayName: "F103", ports: WiringPortCatalog.standardPorts(for: .mini103))
        var portsB = WiringPortCatalog.standardPorts(for: .xyd407)
        portsB.append(WiringPort(id: "EXT_5V", displayName: "5V IO", direction: .input, voltageDomain: .logic5V, busType: .gpio))
        portsB.append(WiringPort(id: "ISO_IN", displayName: "隔离输入", direction: .input, voltageDomain: .logic3V3, busType: .gpio, powerReference: "ISO_GND"))
        let nodeB = WiringNode(id: idB, kind: .mcuF407, displayName: "F407", ports: portsB)

        var editor = WiringTopologyEditor(topology: WiringTopology(nodes: [nodeA, nodeB], nets: []))
        let initialUndoCount = editor.undoStack.count

        // 1. 拒绝非法自连
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PA9", toNodeID: idA, toPortID: "PA10")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .selfConnection)
        }

        // 2. 拒绝两个推挽输出硬连（PC13 与 PC4 均为 pushPullOutput）
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PC13", toNodeID: idB, toPortID: "PC4")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .pushPullContention)
        }

        // 3. 拒绝丢失节点
        XCTAssertThrowsError(try editor.connect(fromNodeID: UUID(), fromPortID: "PA9", toNodeID: idB, toPortID: "PA10")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .missingNode)
        }

        // 4. 拒绝电平类别不匹配（3.3V 与 5V）
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PC13", toNodeID: idB, toPortID: "EXT_5V")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .voltageDomainMismatch)
        }

        // 5. 拒绝供电参考不一致（GND vs ISO_GND）
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PC13", toNodeID: idB, toPortID: "ISO_IN")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .powerReferenceMismatch)
        }

        // 6. 拒绝总线类型不匹配（USART1 TX 连 I2C1 SCL）
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PA9", toNodeID: idB, toPortID: "PB6")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .busTypeMismatch)
        }

        // 所有失败操作均不得污染撤销栈或当前拓扑
        XCTAssertEqual(editor.undoStack.count, initialUndoCount)
        XCTAssertTrue(editor.current.nets.isEmpty)

        // 7. 合法连接（I2C 开漏双向）通过，重复接入同一主动端口被拒绝
        _ = try editor.connect(fromNodeID: idA, fromPortID: "PB6", toNodeID: idB, toPortID: "PB6")
        XCTAssertThrowsError(try editor.connect(fromNodeID: idA, fromPortID: "PB6", toNodeID: idB, toPortID: "PB7")) { error in
            XCTAssertEqual((error as? WiringValidationIssue)?.kind, .duplicateEndpoint)
        }
    }
}
