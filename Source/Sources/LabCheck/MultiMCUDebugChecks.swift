import Foundation
import LabCore

/// Phase 12 · v0.37.3 多 MCU 装载与调试端到端验收（Renode 实时会话）
func checkMultiMCUDebug(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let f103URL = dir.appendingPathComponent("mini103.elf")
    let f407URL = dir.appendingPathComponent("link407.elf")

    // 1. 预检装载：正常双板构建 + 缺文件 / 交换固件精准定位
    let validSpecs = [
        MultiMCUNodeSpec(profile: .mini103, name: "F103-Node", firmwareURL: f103URL),
        MultiMCUNodeSpec(profile: .xyd407, name: "F407-Node", firmwareURL: f407URL)
    ]
    let network = try MultiMCULoadValidator.validate(specs: validSpecs, link: .uart1)

    let missingSpecs = [
        MultiMCUNodeSpec(profile: .mini103, name: "F103-Node", firmwareURL: f103URL),
        MultiMCUNodeSpec(profile: .xyd407, name: "Missing-Node", firmwareURL: dir.appendingPathComponent("no-such-firmware.elf"))
    ]
    var missingCaught = false
    do {
        _ = try MultiMCULoadValidator.validate(specs: missingSpecs, link: .uart1)
    } catch let err as MultiMCULoadError {
        missingCaught = (err.kind == .missingFirmwareFile && err.nodeIndex == 1 && err.nodeName == "Missing-Node")
    }

    let swappedSpecs = [
        MultiMCUNodeSpec(profile: .mini103, name: "F103-Swapped", firmwareURL: f407URL),
        MultiMCUNodeSpec(profile: .xyd407, name: "F407-Swapped", firmwareURL: f103URL)
    ]
    var swapCaught = false
    do {
        _ = try MultiMCULoadValidator.validate(specs: swappedSpecs, link: .uart1)
    } catch let err as MultiMCULoadError {
        swapCaught = (err.kind == .profileFirmwareMismatch && err.nodeIndex == 0 && err.nodeName == "F103-Swapped")
    }

    // 2. 第二节点启动失败注入：定位失败节点并销毁已建临时会话目录
    var secondFailCaught = false
    do {
        _ = try MultiMCUDebugSession(install: install, network: network, failNodeIndexForTest: 1)
    } catch let err as MultiMCULoadError {
        secondFailCaught = (err.kind == .nodeStartupFailed && err.nodeIndex == 1
                            && err.nodeName == "F407-Node" && err.cleanedTempDirectory && err.stoppedRenodeProcess)
    }
    try checkCase(
        "multidebug.load_fault_cleanup", source: .model,
        missingCaught && swapCaught && secondFailCaught,
        "缺文件、交换固件与第二节点启动失败均精准定位并销毁临时会话"
    )

    // 3. 实时双板调试会话：默认全局暂停、同 SRAM 地址隔离标记与统一时间观测
    let session = try MultiMCUDebugSession(install: install, network: network)
    let tempDir = session.tempDirectoryURL
    defer { session.stop() }
    let f103ID = network.nodes[0].id
    let f407ID = network.nodes[1].id

    let pausedInitially = session.registry.coordinator.pauseState.isGloballyPaused
        && session.registry.coordinator.currentVirtualTimeNS == 0
    let contextsAfterRun = try session.advanceAll(milliseconds: 25)
    let c103 = contextsAfterRun[0]
    let c407 = contextsAfterRun[1]
    let f103Obs = session.registry.coordinator.observations(for: f103ID)
    let f407Obs = session.registry.coordinator.observations(for: f407ID)
    try checkCase(
        "multidebug.sram_isolation", source: .firmware,
        pausedInitially
            && c103.firmwareSHA256 != c407.firmwareSHA256
            && c103.markerWord == 0x00F1_03C8 && c407.markerWord == 0x00F4_0701
            && c103.replyWord == 0x5A && c407.replyWord == 0xA5
            && !f103Obs.isEmpty && !f407Obs.isEmpty
            && session.registry.coordinator.currentVirtualTimeNS == 25_000_000,
        "双节点同地址 0x20000000 隔离保存 0xF103C8/0xF40701，观测记录按 boardID 与虚拟时间归属"
    )

    // 4. 独立断点 + 单节点复位：仅复位 F103，F407 内存、复位代次与断点完全保持
    let bp103 = c103.resetVector & ~1
    let bp407 = c407.resetVector & ~1
    _ = session.setBreakpoint(boardID: f103ID, address: bp103)
    _ = session.setBreakpoint(boardID: f407ID, address: bp407)
    let resetF103 = try session.resetNode(f103ID)
    let f103MarkerAfterReset = try session.readNodeWord(boardID: f103ID, address: 0x2000_0000)
    let f407MarkerAfterReset = try session.readNodeWord(boardID: f407ID, address: 0x2000_0000)
    let f407ReplyAfterReset = try session.readNodeWord(boardID: f407ID, address: 0x2000_0004)
    let f407CtxAfterReset = session.registry.context(for: f407ID)!
    try checkCase(
        "multidebug.single_reset_isolation", source: .firmware,
        resetF103.resetGeneration == 1
            && f103MarkerAfterReset == 0
            && f407CtxAfterReset.resetGeneration == 0
            && f407MarkerAfterReset == 0x00F4_0701
            && f407ReplyAfterReset == 0xA5
            && f407CtxAfterReset.breakpoints.userAddresses == [bp407],
        "单独复位 F103 后其 SRAM 清零且 gen=1，F407 内存 (0xF40701/0xA5)、gen=0 与断点保持不变"
    )

    // 5. 单节点步进：默认冻结其他节点并挂起在途消息
    let queuedMsg = InFlightBusMessage(
        sourceBoardID: f103ID,
        targetBoardID: f407ID,
        channel: "USART1",
        enqueuedAtNS: session.registry.coordinator.currentVirtualTimeNS,
        deliveryTimeNS: session.registry.coordinator.currentVirtualTimeNS + 500_000,
        payloadHex: "A5"
    )
    session.enqueueInFlightMessage(queuedMsg)
    let stepOutcome = try session.stepNode(f103ID, instructions: 3, policy: .freezePeersAndHoldInFlight)
    try checkCase(
        "multidebug.single_step_policy", source: .firmware,
        stepOutcome.directive.peersFrozen
            && stepOutcome.directive.holdInFlightMessages
            && stepOutcome.beforePC != stepOutcome.afterPC
            && stepOutcome.peersUnchanged
            && stepOutcome.heldInFlightCount == 1
            && session.registry.coordinator.pauseState.isGloballyPaused,
        "单节点步进仅推进 F103 PC (\(hex(stepOutcome.beforePC))->\(hex(stepOutcome.afterPC)))，F407 冻结且 1 条在途消息保持挂起"
    )

    session.stop()
    try checkCase(
        "multidebug.session_stop_cleanup", source: .model,
        !FileManager.default.fileExists(atPath: tempDir.path),
        "关闭多 MCU 调试会话后临时目录已彻底销毁"
    )
}
