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
