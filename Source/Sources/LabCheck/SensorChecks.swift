import Foundation
import LabCore

/// TMP102 I²C 温度传感器端到端检查（需真实 Renode 环境）。
/// 验证挂载于 I²C2 (0x48) 的 XYDTMP102：温度调节、T_HIGH/T_LOW 迟滞告警翻转、ALERT 引脚电平变化与复位行为。
func checkTMP102(install: RenodeInstallation, firmware: Firmware) throws {
    let sensorId = UUID()
    let config = TMP102Configuration(
        address: 0x48,
        temperatureDeciC: 250,
        lowThresholdDeciC: 300,
        highThresholdDeciC: 400,
        extendedMode: false,
        alertActiveHigh: false,
        alertPin: "PE1"
    )
    var options = BoardOptions()
    options.tmp102Sensors = [TMP102Attachment(id: sensorId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    let initial = try session.tmp102Snapshot(sensorId)
    try check(initial.temperatureDeciC == 250 && !initial.alertActive && initial.alertPinHigh,
              "TMP102 初始温度 25.0 °C，未触发告警（POL=0 时 ALERT 空闲高电平）")

    // 升温超过 T_HIGH (40.0 °C) 触发告警
    try session.tmp102SetTemperature(sensorId, deciC: 450)
    try session.advance(milliseconds: 5)
    let highSnap = try session.tmp102Snapshot(sensorId)
    let pe1Low = try session.pins([Pin("PE1")!])["PE1"]
    try check(highSnap.temperatureDeciC == 450 && highSnap.alertActive && !highSnap.alertPinHigh && pe1Low == false,
              "升温至 45.0 °C >= T_HIGH 触发告警，ALERT 拉低 PE1 且 AL 位清零")

    // 降温至迟滞区间 (35.0 °C，介于 T_LOW 30.0 和 T_HIGH 40.0 之间) 保持告警
    try session.tmp102SetTemperature(sensorId, deciC: 350)
    try session.advance(milliseconds: 5)
    let hystSnap = try session.tmp102Snapshot(sensorId)
    try check(hystSnap.alertActive && !hystSnap.alertPinHigh,
              "降温至 35.0 °C 位于迟滞带内，保持告警状态防止抖动")

    // 降温至 T_LOW 以下 (28.0 °C) 解除告警
    try session.tmp102SetTemperature(sensorId, deciC: 280)
    try session.advance(milliseconds: 5)
    let lowSnap = try session.tmp102Snapshot(sensorId)
    let pe1High = try session.pins([Pin("PE1")!])["PE1"]
    try check(!lowSnap.alertActive && lowSnap.alertPinHigh && pe1High == true && lowSnap.alertTransitions == 2,
              "降温至 28.0 °C <= T_LOW 解除告警，ALERT 恢复高电平")

    // 调整阈值并复位
    try session.tmp102SetThresholds(sensorId, lowDeciC: 150, highDeciC: 200)
    try session.advance(milliseconds: 2)
    try check(try session.tmp102Snapshot(sensorId).alertActive,
              "在线调低阈值至 15.0/20.0 °C 后，当前 28.0 °C 立即触发告警")

    try session.tmp102Reset(sensorId)
    try session.advance(milliseconds: 2)
    let resetSnap = try session.tmp102Snapshot(sensorId)
    try check(resetSnap.temperatureDeciC == 250 && !resetSnap.alertActive && resetSnap.alertTransitions == 0,
              "TMP102 复位后恢复初始温度、默认阈值与计数器清零")
}
