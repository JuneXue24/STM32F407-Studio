import XCTest
@testable import LabCore

#if canImport(CryptoKit) || canImport(Crypto)
final class MultiMCUDebugTests: XCTestCase {
    private func firmwareURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Firmware")
            .appendingPathComponent(name)
    }

    func testUnifiedVirtualTimeCoordinatorAndInFlightMessageRules() {
        var coord = MultiMCUTimeCoordinator()
        XCTAssertTrue(coord.pauseState.isGloballyPaused)
        XCTAssertEqual(coord.currentVirtualTimeNS, 0)
        XCTAssertEqual(coord.defaultSingleStepPolicy, .freezePeersAndHoldInFlight)

        let idA = UUID()
        let idB = UUID()
        let msg = InFlightBusMessage(
            sourceBoardID: idA,
            targetBoardID: idB,
            channel: "USART1",
            enqueuedAtNS: 0,
            deliveryTimeNS: 500_000,
            payloadHex: "A5"
        )
        coord.enqueueInFlightMessage(msg)

        let directive = coord.beginSingleNodeStep(boardID: idA)
        XCTAssertTrue(directive.peersFrozen)
        XCTAssertTrue(directive.holdInFlightMessages)
        XCTAssertEqual(directive.heldMessageCount, 1)
        coord.finishSingleNodeStep(boardID: idA, instructionCount: 2, estimatedDeltaNS: 250)
        XCTAssertTrue(coord.pauseState.isGloballyPaused)
        XCTAssertEqual(coord.pendingInFlightMessages.count, 1)
        XCTAssertEqual(coord.currentVirtualTimeNS, 0)

        let delivered = coord.advanceGlobal(byNS: 1_000_000, reason: "sync_1ms")
        XCTAssertEqual(delivered.count, 1)
        XCTAssertTrue(coord.pendingInFlightMessages.isEmpty)
        XCTAssertEqual(coord.currentVirtualTimeNS, 1_000_000)

        let obsA = coord.recordObservation(
            boardID: idA,
            boardName: "F103",
            resetGeneration: 0,
            source: .firmwareExecution,
            payload: "marker=0x00F103C8",
            quality: .exact
        )
        let obsB = coord.recordObservation(
            boardID: idB,
            boardName: "F407",
            resetGeneration: 0,
            source: .peripheralModel,
            payload: "marker=0x00F40701",
            quality: .boundedRange(minUS: 0, maxUS: 2, reason: "单步近似")
        )
        XCTAssertEqual(obsA.runID, coord.runID)
        XCTAssertEqual(obsA.sequence, 1)
        XCTAssertEqual(obsB.sequence, 2)
        XCTAssertEqual(coord.observations(for: idA).count, 1)
        XCTAssertEqual(coord.observations(for: idB).count, 1)
    }

    func testIndependentNodeContextsBreakpointsAndSingleReset() throws {
        let specs = [
            MultiMCUNodeSpec(profile: .mini103, name: "F103", firmwareURL: firmwareURL("mini103.elf")),
            MultiMCUNodeSpec(profile: .xyd407, name: "F407", firmwareURL: firmwareURL("link407.elf"))
        ]
        let network = try MultiMCULoadValidator.validate(specs: specs, link: .uart1)
        var registry = try MultiMCUDebugRegistry(network: network)

        let id103 = network.nodes[0].id
        let id407 = network.nodes[1].id
        XCTAssertNotEqual(registry.context(for: id103)?.firmwareSHA256, registry.context(for: id407)?.firmwareSHA256)

        // 同 SRAM 地址 0x2000_0000 写入各自标记
        registry.updateMemorySample(boardID: id103, address: 0x2000_0000, value: 0x00F1_03C8)
        registry.updateMemorySample(boardID: id407, address: 0x2000_0000, value: 0x00F4_0701)
        XCTAssertTrue(registry.setUserBreakpoint(boardID: id103, address: 0x0800_0010))
        XCTAssertTrue(registry.setUserBreakpoint(boardID: id407, address: 0x0800_0020))

        // 仅复位 F103，F407 的内存、复位代次与断点必须完全保持
        let afterReset103 = try XCTUnwrap(registry.applySingleNodeReset(boardID: id103))
        let afterReset407 = try XCTUnwrap(registry.context(for: id407))
        XCTAssertEqual(afterReset103.resetGeneration, 1)
        XCTAssertNil(afterReset103.markerWord)
        XCTAssertEqual(afterReset407.resetGeneration, 0)
        XCTAssertEqual(afterReset407.markerWord, 0x00F4_0701)
        XCTAssertEqual(afterReset407.breakpoints.userAddresses, [0x0800_0020])
    }

    func testLoadValidatorDetectsMissingFileSwappedFirmwareAndCleanupGuard() throws {
        // 1. 缺文件定位
        let missingSpecs = [
            MultiMCUNodeSpec(profile: .mini103, name: "F103", firmwareURL: firmwareURL("mini103.elf")),
            MultiMCUNodeSpec(profile: .xyd407, name: "F407-Missing", firmwareURL: firmwareURL("nonexistent.elf"))
        ]
        XCTAssertThrowsError(try MultiMCULoadValidator.validate(specs: missingSpecs, link: .uart1)) { error in
            guard let loadErr = error as? MultiMCULoadError else {
                return XCTFail("Expected MultiMCULoadError, got \(error)")
            }
            XCTAssertEqual(loadErr.kind, .missingFirmwareFile)
            XCTAssertEqual(loadErr.nodeIndex, 1)
            XCTAssertEqual(loadErr.nodeName, "F407-Missing")
        }

        // 2. 交换固件定位（把 F407 固件装给 F103）
        let swappedSpecs = [
            MultiMCUNodeSpec(profile: .mini103, name: "F103-Wrong", firmwareURL: firmwareURL("link407.elf")),
            MultiMCUNodeSpec(profile: .xyd407, name: "F407-Peer", firmwareURL: firmwareURL("mini103.elf"))
        ]
        XCTAssertThrowsError(try MultiMCULoadValidator.validate(specs: swappedSpecs, link: .uart1)) { error in
            guard let loadErr = error as? MultiMCULoadError else {
                return XCTFail("Expected MultiMCULoadError, got \(error)")
            }
            XCTAssertEqual(loadErr.kind, .profileFirmwareMismatch)
            XCTAssertEqual(loadErr.nodeIndex, 0)
            XCTAssertTrue(loadErr.detail.contains("交换固件"))
        }

        // 3. 临时会话目录守卫清理验证
        let guardDir = try MultiMCUSessionLifecycleGuard(prefix: "test-multi-debug-")
        XCTAssertTrue(guardDir.exists)
        XCTAssertTrue(guardDir.cleanup())
        XCTAssertFalse(guardDir.exists)
    }
}
#endif
