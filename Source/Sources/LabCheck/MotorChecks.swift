import Foundation
import LabCore

/// TB6612FNG 双路电机驱动端到端检查（需真实 Renode 环境）。
/// 验证挂载于 PD12/PD13 + GPIO 的 XYDTB6612FNG：STBY 门控、双路正转/反转/短接制动、0% PWM 自动制动、VM 调压与复位。
func checkTB6612(install: RenodeInstallation, firmware: Firmware) throws {
    let driverId = UUID()
    let config = TB6612Configuration()
    var options = BoardOptions()
    options.tb6612Drivers = [TB6612Attachment(id: driverId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 5)

    // 强制使能 STBY，设置通道 A 正转 75%（+9.00 V），通道 B 反转 50%（-6.00 V）
    try session.tb6612SetStandbyOverride(driverId, state: 1)
    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "cw", dutyPermille: 750)
    try session.tb6612SetChannelOverride(driverId, channel: 1, mode: "ccw", dutyPermille: 500)
    let runSnap = try session.tb6612Snapshot(driverId)
    try check(runSnap.standbyActive
              && runSnap.channelA.mode == .cw && runSnap.channelA.effectiveMV == 9000
              && runSnap.channelB.mode == .ccw && runSnap.channelB.effectiveMV == -6000,
              "TB6612FNG 在 12.0 V 下通道 A 正转 75% (+9.00 V)、通道 B 反转 50% (-6.00 V)")

    // 通道 A 切至短接制动，通道 B PWM 降为 0% 自动进入短接制动
    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "brake", dutyPermille: 500)
    try session.tb6612SetChannelOverride(driverId, channel: 1, mode: "ccw", dutyPermille: 0)
    let brakeSnap = try session.tb6612Snapshot(driverId)
    try check(brakeSnap.channelA.mode == .brake && brakeSnap.channelA.effectiveMV == 0
              && brakeSnap.channelB.mode == .brake && brakeSnap.channelB.effectiveMV == 0,
              "短接制动及 0% PWM 占空比均使双路输出归零并进入短接制动状态")

    // STBY 拉低强制双路进入高阻待机
    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "cw", dutyPermille: 800)
    try session.tb6612SetStandbyOverride(driverId, state: 0)
    let stbySnap = try session.tb6612Snapshot(driverId)
    try check(!stbySnap.standbyActive && stbySnap.channelA.mode == .standby && stbySnap.channelB.mode == .standby && stbySnap.channelA.effectiveMV == 0,
              "STBY=0 时双路强制进入高阻待机且输出电压归零")

    // 调整 VM 电压至 7.4 V 并恢复使能
    try session.tb6612SetSupply(driverId, millivolts: 7400)
    try session.tb6612SetStandbyOverride(driverId, state: 1)
    let vmSnap = try session.tb6612Snapshot(driverId)
    try check(vmSnap.supplyMV == 7400 && vmSnap.channelA.effectiveMV == 5920,
              "调压至 7.4 V 后 80% 正转有效电压更新为 +5.92 V")

    // 复位恢复默认配置并清除覆盖
    try session.tb6612Reset(driverId)
    let resetSnap = try session.tb6612Snapshot(driverId)
    try check(resetSnap.supplyMV == 12_000 && !resetSnap.channelA.overridden && !resetSnap.channelB.overridden && resetSnap.updates == 0,
              "TB6612FNG 复位后恢复 12.0 V、退出手动覆盖并清零计数")
}

/// 直流减速电机端到端检查（需真实 Renode 环境）。
/// 验证挂载于 TB6612FNG 通道 A 的 GA25-370 直流减速电机：启动冲击电流与一阶惯性加速、稳态负载降速、能耗短接制动、机械堵转与复位。
func checkDCMotor(install: RenodeInstallation, firmware: Firmware) throws {
    let driverId = UUID()
    let motorId = UUID()
    var options = BoardOptions()
    options.tb6612Drivers = [TB6612Attachment(id: driverId, config: TB6612Configuration())]
    options.dcMotors = [DCMotorAttachment(id: motorId, config: DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA))]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.tb6612SetStandbyOverride(driverId, state: 1)
    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "cw", dutyPermille: 1000)

    try session.dcMotorStep(motorId, milliseconds: 10)
    let startSnap = try session.dcMotorSnapshot(motorId)
    try check(startSnap.peakInrushMA >= 2500 && startSnap.outputRPM > 10 && startSnap.outputRPM < 120 && startSnap.phase == .starting,
              "直流减速电机启动阶段出现高冲击电流并按惯性时间常数加速")

    try session.dcMotorStep(motorId, milliseconds: 600)
    let runSnap = try session.dcMotorSnapshot(motorId)
    try check(abs(runSnap.outputRPM - 297.0) < 10.0 && runSnap.phase == .running && runSnap.currentMA < 600 && runSnap.revolutionsMilli > 0,
              "直流减速电机进入稳态运行，反电动势回落电枢电流并累计转数")

    try session.dcMotorSetLoad(motorId, loadTorqueMilliNm: 250)
    try session.dcMotorStep(motorId, milliseconds: 600)
    let loadSnap = try session.dcMotorSnapshot(motorId)
    try check(abs(loadSnap.outputRPM - 165.0) < 10.0 && loadSnap.mechanicalPowerMW > 3000,
              "外部负载增至 250 mN·m 后转速稳定下降至约 165 RPM")

    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "brake", dutyPermille: 0)
    try session.dcMotorStep(motorId, milliseconds: 250)
    let brakeSnap = try session.dcMotorSnapshot(motorId)
    try check(abs(brakeSnap.outputRPM) < 2.0 && brakeSnap.phase == .idle,
              "TB6612FNG 短接制动使电机在 250 ms 内快速停转")

    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "cw", dutyPermille: 1000)
    try session.dcMotorSetStalled(motorId, stalled: true)
    try session.dcMotorStep(motorId, milliseconds: 50)
    let stallSnap = try session.dcMotorSnapshot(motorId)
    try check(stallSnap.stalled && stallSnap.phase == .stalled && stallSnap.outputRPM == 0 && stallSnap.currentMA >= 2900,
              "机械堵转故障下转速归零且电枢电流升至约 3.0 A")

    try session.dcMotorReset(motorId)
    let resetSnap = try session.dcMotorSnapshot(motorId)
    try check(!resetSnap.stalled && resetSnap.outputRPM == 0 && resetSnap.revolutionsMilli == 0,
              "直流减速电机复位后清除堵转、转速与累计圈数")
}

/// AB 相编码器与霍尔测速传感器端到端检查（需真实 Renode 环境）。
/// 验证挂载于直流减速电机通道 A 的 XYDMotorEncoder：正反转自动反馈、4 倍频计数、测速与方向识别、手动脉冲步进及复位。
func checkMotorEncoder(install: RenodeInstallation, firmware: Firmware) throws {
    let driverId = UUID()
    let motorId = UUID()
    let encId = UUID()
    var options = BoardOptions()
    options.tb6612Drivers = [TB6612Attachment(id: driverId, config: TB6612Configuration())]
    options.dcMotors = [DCMotorAttachment(id: motorId, config: DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA))]
    options.motorEncoders = [MotorEncoderAttachment(id: encId, config: MotorEncoderConfiguration())]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.tb6612SetStandbyOverride(driverId, state: 1)
    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "cw", dutyPermille: 1000)
    try session.dcMotorStep(motorId, milliseconds: 350)

    let cwSnap = try session.motorEncoderSnapshot(encId)
    try check(cwSnap.effectivePPR == 330 && cwSnap.direction == .cw && cwSnap.signedCount > 100
              && cwSnap.measuredRPM > 100.0 && cwSnap.frequencyHz > 500,
              "AB 相编码器在电机正转时自动累计正交 4 倍频计数、测速并识别 CW 方向")

    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "ccw", dutyPermille: 1000)
    try session.dcMotorStep(motorId, milliseconds: 600)
    let ccwSnap = try session.motorEncoderSnapshot(encId)
    try check(ccwSnap.direction == .ccw && ccwSnap.measuredRPM < -100.0 && ccwSnap.signedCount < cwSnap.signedCount,
              "电机切至反转后编码器自动识别 CCW 方向并反向递减计数")

    try session.tb6612SetChannelOverride(driverId, channel: 0, mode: "brake", dutyPermille: 0)
    try session.dcMotorStep(motorId, milliseconds: 300)
    let stopSnap = try session.motorEncoderSnapshot(encId)
    try check(stopSnap.direction == .stopped && abs(stopSnap.measuredRPM) < 0.5 && stopSnap.frequencyHz == 0,
              "电机短接制动停转后编码器测速与频率归零并显示静止")

    let beforePulse = stopSnap.signedCount
    try session.motorEncoderPulseSteps(encId, steps: 4)
    let pulseCW = try session.motorEncoderSnapshot(encId)
    try session.motorEncoderPulseSteps(encId, steps: -2)
    let pulseCCW = try session.motorEncoderSnapshot(encId)
    try check(pulseCW.signedCount == beforePulse + 4 && pulseCW.direction == .cw
              && pulseCCW.signedCount == beforePulse + 2 && pulseCCW.direction == .ccw,
              "手动正反向脉冲步进正确更新正交相态、方向与累计计数")

    try session.motorEncoderReset(encId)
    let resetSnap = try session.motorEncoderSnapshot(encId)
    try check(resetSnap.signedCount == 0 && resetSnap.indexCount == 0 && resetSnap.direction == .stopped && resetSnap.updates == 0,
              "编码器复位后清零计数值、Z 索引圈数与电平状态")
}

/// 可调直流电源端到端检查（需真实 Renode 环境）。
/// 验证 XYDDCPowerSupply 恒压 CV、恒流限流降压 CC 联动 TB6612FNG、过流保护 OCP 锁存与解除、电能累计及复位。
func checkDCPowerSupply(install: RenodeInstallation, firmware: Firmware) throws {
    let psuId = UUID()
    let driverId = UUID()
    let motorId = UUID()
    var options = BoardOptions()
    options.dcPowerSupplies = [DCPowerSupplyAttachment(id: psuId, config: DCPowerSupplyConfiguration(setVoltageMV: 12_000, currentLimitMA: 2_000))]
    options.tb6612Drivers = [TB6612Attachment(id: driverId, config: TB6612Configuration())]
    options.dcMotors = [DCMotorAttachment(id: motorId, config: DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA))]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.dcPowerSupplySetBenchLoad(psuId, milliamps: 500)
    try session.dcPowerSupplyStep(psuId, milliseconds: 1000)
    let cvSnap = try session.dcPowerSupplySnapshot(psuId)
    try check(cvSnap.mode == .cv && cvSnap.actualVoltageMV == 12_000 && cvSnap.actualCurrentMA == 500
              && cvSnap.powerMW == 6_000 && cvSnap.energyDeciMWh >= 16,
              "可调直流电源恒压输出 12.0 V / 0.50 A (6.00 W) 并正确累计电能")

    try session.dcPowerSupplySetCurrentLimit(psuId, milliamps: 1_000)
    try session.dcPowerSupplySetBenchLoad(psuId, milliamps: 2_000)
    let ccSnap = try session.dcPowerSupplySnapshot(psuId)
    let drvCC = try session.tb6612Snapshot(driverId)
    try check(ccSnap.mode == .cc && ccSnap.actualCurrentMA == 1_000 && ccSnap.actualVoltageMV == 6_000 && drvCC.supplyMV == 6_000,
              "超限时进入恒流限流 CC 模式并将输出及 TB6612FNG VM 降压至 6.00 V")

    try session.dcPowerSupplySetOCP(psuId, enabled: true)
    let ocpSnap = try session.dcPowerSupplySnapshot(psuId)
    let drvOCP = try session.tb6612Snapshot(driverId)
    try check(ocpSnap.mode == .ocp && ocpSnap.actualVoltageMV == 0 && ocpSnap.actualCurrentMA == 0 && drvOCP.supplyMV == 0,
              "启用 OCP 过流保护后触发锁存关断并切断 TB6612FNG 供电")

    try session.dcPowerSupplySetBenchLoad(psuId, milliamps: 200)
    try session.dcPowerSupplyClearOCP(psuId)
    let recSnap = try session.dcPowerSupplySnapshot(psuId)
    try check(recSnap.mode == .cv && recSnap.actualVoltageMV == 12_000 && recSnap.actualCurrentMA == 200,
              "降低负载并解除 OCP 后恢复 12.0 V 恒压输出")

    try session.dcPowerSupplyReset(psuId)
    let resetSnap = try session.dcPowerSupplySnapshot(psuId)
    try check(resetSnap.setVoltageMV == 12_000 && resetSnap.energyDeciMWh == 0 && resetSnap.updates == 0,
              "可调直流电源复位后恢复默认配置并清零电能与峰值计数")
}

/// 电机综合实验台端到端检查（需真实 Renode 环境）。
/// 验证 XYDMotorBench 跨阶段联动：PID 闭环定速、壳温上升推送 TMP102、电流功率推送 INA219、偏心强振动推送 ADXL345、堵转过流自动切断与解除恢复。
func checkMotorBench(install: RenodeInstallation, firmware: Firmware) throws {
    let psuId = UUID()
    let driverId = UUID()
    let motorId = UUID()
    let tmpId = UUID()
    let ina219Id = UUID()
    let adxlId = UUID()
    let benchId = UUID()

    var options = BoardOptions()
    options.dcPowerSupplies = [DCPowerSupplyAttachment(id: psuId, config: DCPowerSupplyConfiguration(setVoltageMV: 12_000, currentLimitMA: 3_000))]
    options.tb6612Drivers = [TB6612Attachment(id: driverId, config: TB6612Configuration())]
    options.dcMotors = [DCMotorAttachment(id: motorId, config: DCMotorPreset.ga25_370.makeConfiguration(channel: .channelA))]
    options.tmp102Sensors = [TMP102Attachment(id: tmpId, config: TMP102Configuration())]
    options.ina219Sensors = [INA219Attachment(id: ina219Id, config: INA219Configuration())]
    options.adxl345Sensors = [ADXL345Attachment(id: adxlId, config: ADXL345Configuration())]
    options.motorBenches = [MotorBenchAttachment(id: benchId, config: MotorBenchConfiguration(channel: .channelA, pidEnabled: true, targetRPM: 200))]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.motorBenchStep(benchId, milliseconds: 1500)
    let pidSnap = try session.motorBenchSnapshot(benchId)
    let tmpSnap = try session.tmp102Snapshot(tmpId)
    let pwrSnap = try session.ina219Snapshot(ina219Id)
    try check(pidSnap.pidEnabled && !pidSnap.faultLatched && abs(pidSnap.measuredRPM - 200.0) < 15.0
              && tmpSnap.temperatureDeciC >= 250 && pwrSnap.busVoltageMV == 12_000,
              "电机综合实验台 PID 闭环稳定收敛至约 200 RPM，并同步推送温升至 TMP102 与总线电压至 INA219")

    try session.motorBenchSetImbalance(benchId, enabled: true)
    try session.motorBenchStep(benchId, milliseconds: 200)
    let vibSnap = try session.motorBenchSnapshot(benchId)
    let adxlSnap = try session.adxl345Snapshot(adxlId)
    try check(vibSnap.vibrationAmpMG >= 400 && adxlSnap.vibrationAmplitudeMG == vibSnap.vibrationAmpMG,
              "开启机械偏心故障后振动幅值放大并实时同步至 ADXL345 加速度计")

    try session.dcMotorSetStalled(motorId, stalled: true)
    try session.motorBenchStep(benchId, milliseconds: 100)
    let ocSnap = try session.motorBenchSnapshot(benchId)
    let drvSnap = try session.tb6612Snapshot(driverId)
    try check(ocSnap.faultLatched && ocSnap.faultReason == .overcurrent && drvSnap.channelA.mode == .brake,
              "电机堵转触发过流保护锁存并自动将 TB6612FNG 切入短接制动")

    try session.dcMotorSetStalled(motorId, stalled: false)
    try session.motorBenchClearFault(benchId)
    try session.motorBenchStep(benchId, milliseconds: 1000)
    let recSnap = try session.motorBenchSnapshot(benchId)
    try check(!recSnap.faultLatched && recSnap.measuredRPM > 100.0,
              "解除堵转并复位故障锁存后 PID 闭环恢复正常调速")

    try session.motorBenchReset(benchId)
    let resetSnap = try session.motorBenchSnapshot(benchId)
    try check(!resetSnap.faultLatched && resetSnap.updates == 0,
              "电机综合实验台复位后清除故障与计数器")
}
