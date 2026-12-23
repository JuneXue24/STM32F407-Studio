import XCTest
@testable import LabCore

final class VirtualPowerSupplyTests: XCTestCase {
    func testProgressiveLoadWithMotorModelAndLogs() throws {
        let cfg = DCPowerSupplyConfiguration(
            setVoltageMV: 12_000,
            currentLimitMA: 1_200,
            outputEnabled: true,
            ocpEnabled: false,
            benchLoadMA: 0,
            rampRateMVPerMS: 0,
            underVoltageThresholdMV: 9_000,
            recoveryPolicy: .softRamp,
            boundNetName: "VM_RAIL"
        )
        let engine = VirtualPowerSupplyEngine(config: cfg)
        let motor = DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA)
        engine.attachBranch(PowerDomainBranch(
            id: "motor-a",
            name: "GA25-370 电机",
            netName: "VM_RAIL",
            kind: .motorDriver,
            connected: true,
            affectedByPowerLoss: true,
            motorConfig: motor,
            motorDriverMode: .cw,
            motorDutyPermille: 1_000,
            volatileState: ["pwm": "100%"]
        ))

        // 1. 轻载推进至稳态：CV 模式、12 V 正常输出、电机建立转速
        for _ in 0..<15 { engine.advance(byMS: 50) }
        let cvState = engine.state()
        XCTAssertEqual(cvState.mode, .cv)
        XCTAssertEqual(cvState.actualVoltageMV, 12_000)
        XCTAssertFalse(cvState.underVoltageActive)
        let steadyRPM = try XCTUnwrap(cvState.branches.first(where: { $0.id == "motor-a" })?.motorRPM)
        XCTAssertGreaterThan(steadyRPM, 250.0)

        // 2. 逐步增加台面负载至超过限流阈值：进入 CC 限流降压 + 欠压告警 + 电机降速
        try engine.setBenchLoad(milliamps: 1_800)
        for _ in 0..<10 { engine.advance(byMS: 50) }
        let ccState = engine.state()
        XCTAssertEqual(ccState.mode, .cc)
        XCTAssertEqual(ccState.actualCurrentMA, 1_200)
        XCTAssertLessThan(ccState.actualVoltageMV, 9_000)
        XCTAssertTrue(ccState.underVoltageActive)
        let ccRPM = try XCTUnwrap(ccState.branches.first(where: { $0.id == "motor-a" })?.motorRPM)
        XCTAssertLessThan(ccRPM, steadyRPM)
        XCTAssertTrue(ccState.recentLogs.contains(where: { $0.kind == .overCurrentCCEntered }))
        XCTAssertTrue(ccState.recentLogs.contains(where: { $0.kind == .underVoltageEntered }))

        // 3. 开启 OCP 保护：过流立即锁存关断，电机滑行停转
        engine.setOCPEnabled(true)
        for _ in 0..<15 { engine.advance(byMS: 50) }
        let ocpState = engine.state()
        XCTAssertEqual(ocpState.mode, .ocp)
        XCTAssertTrue(ocpState.ocpTripped)
        XCTAssertEqual(ocpState.actualVoltageMV, 0)
        XCTAssertEqual(ocpState.actualCurrentMA, 0)
        let coastRPM = try XCTUnwrap(ocpState.branches.first(where: { $0.id == "motor-a" })?.motorRPM)
        XCTAssertLessThan(coastRPM, 5.0)
        XCTAssertTrue(ocpState.recentLogs.contains(where: { $0.kind == .overCurrentOCPTripped }))
    }

    func testVoltageRampAndUnderVoltageLogging() throws {
        let cfg = DCPowerSupplyConfiguration(
            setVoltageMV: 12_000,
            currentLimitMA: 2_000,
            outputEnabled: true,
            ocpEnabled: false,
            benchLoadMA: 200,
            rampRateMVPerMS: 100,
            underVoltageThresholdMV: 9_000,
            recoveryPolicy: .softRamp,
            boundNetName: "VM_RAIL"
        )
        let engine = VirtualPowerSupplyEngine(config: cfg)
        let s0 = engine.state()
        XCTAssertTrue(s0.isRamping)
        XCTAssertEqual(s0.actualVoltageMV, 0)
        XCTAssertTrue(s0.underVoltageActive)

        // 推进 50 ms -> 5,000 mV（仍在欠压区）
        engine.advance(byMS: 50)
        let s50 = engine.state()
        XCTAssertEqual(s50.actualVoltageMV, 5_000)
        XCTAssertTrue(s50.isRamping)
        XCTAssertTrue(s50.underVoltageActive)

        // 再推进 50 ms -> 10,000 mV（越过 9,000 mV 欠压阈值，欠压解除）
        engine.advance(byMS: 50)
        let s100 = engine.state()
        XCTAssertEqual(s100.actualVoltageMV, 10_000)
        XCTAssertFalse(s100.underVoltageActive)
        XCTAssertTrue(s100.recentLogs.contains(where: { $0.kind == .underVoltageCleared }))

        // 再推进 20 ms -> 到达 12,000 mV，斜坡完成
        engine.advance(byMS: 20)
        let s120 = engine.state()
        XCTAssertEqual(s120.actualVoltageMV, 12_000)
        XCTAssertFalse(s120.isRamping)
        XCTAssertTrue(s120.recentLogs.contains(where: { $0.kind == .rampCompleted }))
    }

    func testPowerRecoveryPolicies() throws {
        // 策略 1：立即上电
        let immEngine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
            setVoltageMV: 12_000, currentLimitMA: 2_000, outputEnabled: true, recoveryPolicy: .immediate
        ))
        immEngine.setOutputEnabled(false)
        XCTAssertEqual(immEngine.state().mode, .off)
        immEngine.setOutputEnabled(true)
        XCTAssertEqual(immEngine.state().actualVoltageMV, 12_000)
        XCTAssertFalse(immEngine.state().isRamping)

        // 策略 2：斜坡软启动
        let rampEngine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
            setVoltageMV: 12_000, currentLimitMA: 2_000, outputEnabled: true, rampRateMVPerMS: 200, recoveryPolicy: .softRamp
        ))
        rampEngine.advance(byMS: 100)
        rampEngine.setOutputEnabled(false)
        rampEngine.setOutputEnabled(true)
        XCTAssertTrue(rampEngine.state().isRamping)
        XCTAssertEqual(rampEngine.state().actualVoltageMV, 0)
        rampEngine.advance(byMS: 30)
        XCTAssertEqual(rampEngine.state().actualVoltageMV, 6_000)
        rampEngine.advance(byMS: 30)
        XCTAssertEqual(rampEngine.state().actualVoltageMV, 12_000)
        XCTAssertFalse(rampEngine.state().isRamping)

        // 策略 3：需手动确认后上电（OCP 解除后保持关闭，确认后才上电）
        let manualEngine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
            setVoltageMV: 12_000, currentLimitMA: 500, outputEnabled: true, ocpEnabled: true, benchLoadMA: 800, recoveryPolicy: .manualResetRequired
        ))
        XCTAssertTrue(manualEngine.state().ocpTripped)
        try manualEngine.setBenchLoad(milliamps: 100)
        manualEngine.clearOCPAndRecover()
        XCTAssertFalse(manualEngine.state().ocpTripped)
        XCTAssertFalse(manualEngine.state().outputEnabled)
        XCTAssertTrue(manualEngine.state().pendingManualRecovery)
        XCTAssertTrue(manualEngine.state().recentLogs.contains(where: { $0.kind == .recoveryDeferredManual }))

        manualEngine.confirmManualPowerOn()
        XCTAssertTrue(manualEngine.state().outputEnabled)
        XCTAssertFalse(manualEngine.state().pendingManualRecovery)
        XCTAssertEqual(manualEngine.state().actualVoltageMV, 12_000)
    }

    func testPowerDomainBranchIsolationPreservesPersistentState() throws {
        let engine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
            setVoltageMV: 12_000, currentLimitMA: 2_000, outputEnabled: true, boundNetName: "VM_RAIL"
        ))
        engine.attachBranch(PowerDomainBranch(
            id: "motor-branch",
            name: "电机驱动支路",
            netName: "VM_RAIL",
            kind: .motorDriver,
            connected: true,
            affectedByPowerLoss: true,
            staticLoadMA: 300,
            persistentState: ["trim": "cal-a"],
            volatileState: ["pwm": "enabled"]
        ))
        engine.attachBranch(PowerDomainBranch(
            id: "flash-branch",
            name: "W25Q64 NOR Flash",
            netName: "VM_RAIL",
            kind: .nonVolatileStorage,
            connected: true,
            affectedByPowerLoss: true,
            staticLoadMA: 40,
            persistentState: ["sector0_sha": "abc123", "records": "42"],
            volatileState: ["cache": "warm"]
        ))
        engine.attachBranch(PowerDomainBranch(
            id: "aux-sensor",
            name: "独立供电传感器",
            netName: "VDD_3V3",
            kind: .analogSensor,
            connected: true,
            affectedByPowerLoss: true,
            staticLoadMA: 20,
            persistentState: ["offset": "-0.02V"],
            volatileState: ["running": "yes"]
        ))

        // 断开电机支路：仅清空电机支路易失态，绝不清空其他设备或本设备的持久状态，也不影响 Flash 易失态
        engine.setBranchConnected(id: "motor-branch", connected: false)
        let afterDisconnect = engine.state()
        let motorRt = try XCTUnwrap(afterDisconnect.branches.first(where: { $0.id == "motor-branch" }))
        let flashRt = try XCTUnwrap(afterDisconnect.branches.first(where: { $0.id == "flash-branch" }))
        let auxRt = try XCTUnwrap(afterDisconnect.branches.first(where: { $0.id == "aux-sensor" }))

        XCTAssertFalse(motorRt.connected)
        XCTAssertTrue(motorRt.volatileState.isEmpty)
        XCTAssertEqual(motorRt.persistentState["trim"], "cal-a")

        XCTAssertTrue(flashRt.powered)
        XCTAssertEqual(flashRt.persistentState["sector0_sha"], "abc123")
        XCTAssertEqual(flashRt.persistentState["records"], "42")
        XCTAssertEqual(flashRt.volatileState["cache"], "warm")

        XCTAssertEqual(auxRt.persistentState["offset"], "-0.02V")
        XCTAssertEqual(auxRt.volatileState["running"], "yes")
    }

    func testUnmodeledMCUDoesNotClaimBrownOutReset() throws {
        let engine = VirtualPowerSupplyEngine(config: DCPowerSupplyConfiguration(
            setVoltageMV: 5_000, currentLimitMA: 1_000, outputEnabled: true, underVoltageThresholdMV: 4_200, boundNetName: "VDD_SYS"
        ))
        // 未接入供电模型的 MCU
        engine.attachBranch(PowerDomainBranch(
            id: "mcu-unmodeled",
            name: "STM32F407（未接入供电模型）",
            netName: "VDD_SYS",
            kind: .mcuCore,
            connected: true,
            affectedByPowerLoss: false,
            powerModelAttached: false,
            brownOutThresholdMV: 2_700
        ))
        // 显式接入供电模型的 MCU
        engine.attachBranch(PowerDomainBranch(
            id: "mcu-modeled",
            name: "STM32F103（已接入供电模型）",
            netName: "VDD_SYS",
            kind: .mcuCore,
            connected: true,
            affectedByPowerLoss: true,
            powerModelAttached: true,
            brownOutThresholdMV: 2_700
        ))

        // 降低电源轨电压至 2.0 V（低于 2.7 V BOR）
        try engine.setVoltage(millivolts: 2_000)
        let lowState = engine.state()
        let unmodeled = try XCTUnwrap(lowState.branches.first(where: { $0.id == "mcu-unmodeled" }))
        let modeled = try XCTUnwrap(lowState.branches.first(where: { $0.id == "mcu-modeled" }))

        XCTAssertEqual(unmodeled.mcuResetClaim, .notClaimedUnmodeledMCU)
        XCTAssertNotEqual(unmodeled.mcuResetClaim, .brownOutReset)
        XCTAssertEqual(modeled.mcuResetClaim, .brownOutReset)
        XCTAssertTrue(lowState.recentLogs.contains(where: { $0.kind == .mcuBrownOutNotClaimed }))
        XCTAssertTrue(lowState.recentLogs.contains(where: { $0.kind == .mcuBrownOutReset }))
    }
}
