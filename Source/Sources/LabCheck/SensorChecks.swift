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

/// INA180 电流检测放大器端到端检查（需真实 Renode 环境）。
/// 验证挂载于 ADC1 (PA4 / ADC1_IN4) 的 XYDINA180：线性电流放大、增益切换、饱和钳位与复位联动。
func checkINA180(install: RenodeInstallation, firmware: Firmware) throws {
    let sensorId = UUID()
    let config = INA180Configuration(outputPin: "PA4", gain: .a1, shuntMilliOhm: 100, currentMA: 500, vrefMV: 3300)
    var options = BoardOptions()
    options.ina180Sensors = [INA180Attachment(id: sensorId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    let initial = try session.ina180Snapshot(sensorId)
    try check(initial.currentMA == 500 && initial.outputMV == 1000 && initial.adcRaw == 1241 && !initial.saturated,
              "INA180A1 (20 V/V, 100 mΩ) 在 500 mA 时输出 1000 mV，ADC1 原始值 1241")

    // 切换至 INA180A2 (50 V/V)：500 mA * 100 mΩ * 50 = 2500 mV
    try session.ina180SetGain(sensorId, gain: .a2)
    try session.advance(milliseconds: 2)
    let gainSnap = try session.ina180Snapshot(sensorId)
    try check(gainSnap.gain == .a2 && gainSnap.outputMV == 2500 && gainSnap.adcRaw == 3102 && !gainSnap.saturated,
              "在线切换至 INA180A2 (50 V/V) 后输出 2500 mV，ADC1 同步更新至 3102")

    // 增大电流至 1000 mA：1000 mA * 100 mΩ * 50 = 5000 mV -> 饱和钳位至 3300 mV / 4095
    try session.ina180SetCurrent(sensorId, currentMA: 1000)
    try session.advance(milliseconds: 2)
    let satSnap = try session.ina180Snapshot(sensorId)
    try check(satSnap.saturated && satSnap.outputMV == 3300 && satSnap.adcRaw == 4095,
              "超量程电流 1000 mA 触发输出饱和，钳位至 3300 mV (ADC1 = 4095)")

    // 更换小阻值采样电阻 20 mΩ：1000 mA * 20 mΩ * 50 = 1000 mV -> 退出饱和
    try session.ina180SetShunt(sensorId, milliOhm: 20)
    try session.advance(milliseconds: 2)
    let shuntSnap = try session.ina180Snapshot(sensorId)
    try check(!shuntSnap.saturated && shuntSnap.outputMV == 1000 && shuntSnap.adcRaw == 1241,
              "更换为 20 mΩ 采样电阻后退出饱和，输出回落至 1000 mV")

    try session.ina180Reset(sensorId)
    try session.advance(milliseconds: 2)
    let resetSnap = try session.ina180Snapshot(sensorId)
    try check(resetSnap.currentMA == 500 && resetSnap.gain == .a1 && resetSnap.shuntMilliOhm == 100 && resetSnap.updates == 0,
              "INA180 复位后恢复初始电流、增益与采样电阻配置")
}

/// INA219 I²C 电压/电流/功率传感器端到端检查（需真实 Renode 环境）。
/// 验证挂载于 I²C2 (0x40) 的 XYDINA219：总线电压、双向电流、功率寄存器、校准清零与复位。
func checkINA219(install: RenodeInstallation, firmware: Firmware) throws {
    let sensorId = UUID()
    let config = INA219Configuration(address: 0x40, busVoltageMV: 12_000, currentMA: 500, shuntMilliOhm: 100, calibration: 4096)
    var options = BoardOptions()
    options.ina219Sensors = [INA219Attachment(id: sensorId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    // 12 V / 4 mV = 3000 counts; 500 mA * 100 mΩ = 50 mV -> 5000 LSB; Current = 5000 * 4096 / 4096 = 5000 (500 mA); Power = 5000 * 3000 / 5000 = 3000 (6.00 W)
    let initial = try session.ina219Snapshot(sensorId)
    try check(initial.shuntRegister == 5000 && initial.currentRegister == 5000 && initial.powerRegister == 3000 && !initial.mathOverflow,
              "INA219 初始 12.00 V / 500 mA (6.00 W) 寄存器 SHUNT=5000、CUR=5000、PWR=3000")

    // 双向反向电流 -800 mA，总线升压至 24 V
    try session.ina219SetBusVoltage(sensorId, millivolts: 24_000)
    try session.ina219SetCurrent(sensorId, currentMA: -800)
    try session.advance(milliseconds: 2)
    let revSnap = try session.ina219Snapshot(sensorId)
    try check(revSnap.shuntRegister == -8000 && revSnap.currentRegister == -8000 && revSnap.powerRegister == 9600,
              "双向电流 -800 mA @ 24.00 V 时 SHUNT=-8000、CUR=-8000、PWR=9600 (19.20 W)")

    // 校准清零时 Current / Power 寄存器归零
    try session.ina219SetCalibration(sensorId, calibration: 0)
    try session.advance(milliseconds: 2)
    let zeroCal = try session.ina219Snapshot(sensorId)
    try check(zeroCal.calibrationRegister == 0 && zeroCal.currentRegister == 0 && zeroCal.powerRegister == 0,
              "校准寄存器清零后 Current 与 Power 寄存器输出 0")

    try session.ina219Reset(sensorId)
    try session.advance(milliseconds: 2)
    let resetSnap = try session.ina219Snapshot(sensorId)
    try check(resetSnap.busVoltageMV == 12_000 && resetSnap.currentMA == 500 && resetSnap.calibrationRegister == 4096,
              "INA219 复位后恢复初始电压、电流与校准寄存器")
}

/// ADXL345 三轴加速度计端到端检查（需真实 Renode 环境）。
/// 验证挂载于 I²C2 (0x53) 的 XYDADXL345：三轴姿态设置、FIFO 水位触发与溢出、正弦振动模拟与复位。
func checkADXL345(install: RenodeInstallation, firmware: Firmware) throws {
    let sensorId = UUID()
    let config = ADXL345Configuration(
        address: 0x53,
        range: .g4,
        fullResolution: true,
        fifoMode: .stream,
        watermark: 8,
        axMG: 0,
        ayMG: 0,
        azMG: 1000,
        vibrationAmplitudeMG: 0,
        vibrationFreqHz: 25,
        vibrationAxis: .z,
        int1Pin: "PB5"
    )
    var options = BoardOptions()
    options.adxl345Sensors = [ADXL345Attachment(id: sensorId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    let initial = try session.adxl345Snapshot(sensorId)
    try check(initial.azMG == 1000 && initial.range == .g4 && initial.fullResolution && initial.measuring,
              "ADXL345 初始水平静置 Z=+1000 mg，±4g 全分辨率且处于测量模式")

    // 步进 10 次采样触发 Watermark (8)
    try session.adxl345StepSamples(sensorId, count: 10)
    let wmSnap = try session.adxl345Snapshot(sensorId)
    let pb5High = try session.pins([Pin("PB5")!])["PB5"]
    try check(wmSnap.fifoEntries >= 8 && wmSnap.watermarkReached && wmSnap.int1High && pb5High == true,
              "采样超过水位阈值 (8) 后触发 Watermark 标志并拉高 INT1 (PB5)")

    // 继续步进 32 次采样触发 Stream 模式 FIFO 覆盖溢出
    try session.adxl345StepSamples(sensorId, count: 32)
    let ovrSnap = try session.adxl345Snapshot(sensorId)
    try check(ovrSnap.fifoEntries == 32 && ovrSnap.overrunFlag && ovrSnap.overrunCount > 0,
              "Stream 模式下超过 32 槽位触发 FIFO 覆盖并置位 Overrun 标志")

    // 开启 Z 轴 1000 mg @ 25 Hz 振动模拟并步进采样
    try session.adxl345SetVibration(sensorId, amplitudeMG: 1000, freqHz: 25, axis: .z)
    try session.adxl345StepSamples(sensorId, count: 4)
    let vibSnap = try session.adxl345Snapshot(sensorId)
    try check(vibSnap.vibrationAmplitudeMG == 1000 && vibSnap.vibrationFreqHz == 25 && vibSnap.vibrationAxis == .z,
              "在线开启 Z 轴 1.00g @ 25 Hz 正弦振动模拟成功")

    try session.adxl345Reset(sensorId)
    let resetSnap = try session.adxl345Snapshot(sensorId)
    try check(resetSnap.fifoEntries == 0 && resetSnap.overrunCount == 0 && resetSnap.azMG == 1000,
              "ADXL345 复位后清空 FIFO 队列、溢出计数并恢复初始静置姿态")
}

/// MPU6050 六轴运动传感器端到端检查（需真实 Renode 环境）。
/// 验证挂载于 I²C2 (0x68) 的 XYDMPU6050：姿态角重力投影、陀螺仪角速度、运动冲击中断 (INT/PB4)、清中断与复位。
func checkMPU6050(install: RenodeInstallation, firmware: Firmware) throws {
    let sensorId = UUID()
    let config = MPU6050Configuration(
        address: 0x68,
        accelRange: .g2,
        gyroRange: .dps250,
        pitchDeg: 0,
        rollDeg: 0,
        yawDeg: 0,
        gxDeciDPS: 0,
        gyDeciDPS: 0,
        gzDeciDPS: 0,
        temperatureDeciC: 250,
        motionThresholdMG: 200,
        intPin: "PB4"
    )
    var options = BoardOptions()
    options.mpu6050Sensors = [MPU6050Attachment(id: sensorId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    let initial = try session.mpu6050Snapshot(sensorId)
    try check(initial.azMG == 1000 && initial.pitchDeg == 0 && initial.rollDeg == 0 && initial.awake,
              "MPU6050 初始水平静置 Z=+1000 mg 且处于唤醒状态")

    // 调整俯仰角 Pitch=30°：ax = -sin(30°)*1000 = -500 mg, az = cos(30°)*1000 = 866 mg
    try session.mpu6050SetAttitude(sensorId, pitchDeg: 30, rollDeg: 0, yawDeg: 45)
    let tiltSnap = try session.mpu6050Snapshot(sensorId)
    try check(tiltSnap.pitchDeg == 30 && tiltSnap.yawDeg == 45 && abs(tiltSnap.axMG + 500) <= 2 && abs(tiltSnap.azMG - 866) <= 2,
              "俯仰角 Pitch=30° 时三轴重力投影精确更新为 ax≈-500 mg、az≈+866 mg")

    // 触发 +1500 mg 运动冲击中断并检查 INT (PB4) 拉高
    try session.mpu6050TriggerShock(sensorId, impulseMG: 1500)
    let shockSnap = try session.mpu6050Snapshot(sensorId)
    let pb4High = try session.pins([Pin("PB4")!])["PB4"]
    try check(shockSnap.motionDetected && shockSnap.intHigh && pb4High == true,
              "触发运动冲击后置位 MOT_INT 标志并拉高 INT 引脚 (PB4)")

    // 清除中断锁存
    try session.mpu6050ClearInterrupt(sensorId)
    let clearedSnap = try session.mpu6050Snapshot(sensorId)
    let pb4Low = try session.pins([Pin("PB4")!])["PB4"]
    try check(!clearedSnap.motionDetected && !clearedSnap.intHigh && pb4Low == false,
              "清除中断锁存后 INT_STATUS 归零且 PB4 恢复低电平")

    // 复位检查
    try session.mpu6050Reset(sensorId)
    let resetSnap = try session.mpu6050Snapshot(sensorId)
    try check(resetSnap.pitchDeg == 0 && resetSnap.rollDeg == 0 && resetSnap.azMG == 1000 && resetSnap.interruptCount == 0,
              "MPU6050 复位后恢复初始水平姿态与中断计数器清零")
}

/// 电压分压模块端到端检查（需真实 Renode 环境）。
/// 验证挂载于 ADC1 (PA1 / ADC1_IN1) 的 XYDVoltageDivider：5:1 分压、过压钳位、在线切换 10:1 电阻与复位。
func checkVoltageDivider(install: RenodeInstallation, firmware: Firmware) throws {
    let dividerId = UUID()
    let config = VoltageDividerConfiguration(outputPin: "PA1", r1Ohm: 30_000, r2Ohm: 7_500, inputVoltageMV: 12_000, vrefMV: 3300)
    var options = BoardOptions()
    options.voltageDividers = [VoltageDividerAttachment(id: dividerId, config: config)]

    let session = try LabSession(install: install, firmware: firmware, options: options) { print($0) }
    try session.advance(milliseconds: 10)

    // 12,000 mV * 7500 / 37500 = 2400 mV -> ADC1 = round(2400 * 4095 / 3300) = 2978; I_div = 320 uA; R_th = 6000 Ohm
    let initial = try session.voltageDividerSnapshot(dividerId)
    try check(initial.outputMV == 2400 && initial.adcRaw == 2978 && initial.dividerCurrentUA == 320 && initial.theveninOhm == 6000 && !initial.overVoltage,
              "5:1 分压 (30k/7.5k) 在 12.00 V 时输出 2400 mV，ADC1=2978，支路电流 320 µA，等效阻抗 6.0 kΩ")

    // 输入升压至 24.00 V：理想输出 4800 mV -> 过压钳位至 3300 mV / ADC1 = 4095
    try session.voltageDividerSetInputVoltage(dividerId, millivolts: 24_000)
    try session.advance(milliseconds: 2)
    let ovSnap = try session.voltageDividerSnapshot(dividerId)
    try check(ovSnap.overVoltage && ovSnap.outputMV == 3300 && ovSnap.adcRaw == 4095,
              "5:1 分压输入 24.00 V 触发过压钳位，输出限幅 3300 mV (ADC1 = 4095)")

    // 在线切换为 10:1 (90k / 10k)：24.00 V -> 2400 mV，退出过压钳位
    try session.voltageDividerSetResistors(dividerId, r1Ohm: 90_000, r2Ohm: 10_000)
    try session.advance(milliseconds: 2)
    let ratio10Snap = try session.voltageDividerSnapshot(dividerId)
    try check(!ratio10Snap.overVoltage && ratio10Snap.outputMV == 2400 && ratio10Snap.adcRaw == 2978 && ratio10Snap.theveninOhm == 9000,
              "在线切换为 10:1 (90k/10k) 后退出过压，24.00 V 输出 2400 mV，R_th = 9.0 kΩ")

    try session.voltageDividerReset(dividerId)
    try session.advance(milliseconds: 2)
    let resetSnap = try session.voltageDividerSnapshot(dividerId)
    try check(resetSnap.inputVoltageMV == 12_000 && resetSnap.r1Ohm == 30_000 && resetSnap.r2Ohm == 7_500 && resetSnap.updates == 0,
              "电压分压模块复位后恢复初始 12.00 V 与 30k/7.5k 电阻配置")
}
