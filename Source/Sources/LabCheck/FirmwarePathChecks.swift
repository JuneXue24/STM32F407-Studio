import Foundation
import LabCore

// 检查固件写入的 SRAM 字节，面板快照只作交叉验证。
func checkSensorBurst(install: RenodeInstallation, firmware: Firmware) throws {
    let t = UUID(), i = UUID(), a = UUID(), m = UUID()
    var options = BoardOptions()
    options.tmp102Sensors = [TMP102Attachment(id: t, config: TMP102Configuration(temperatureDeciC: 255))]
    options.ina219Sensors = [INA219Attachment(id: i, config: INA219Configuration())]
    options.adxl345Sensors = [ADXL345Attachment(id: a, config: ADXL345Configuration(axMG: 500, ayMG: -500))]
    options.mpu6050Sensors = [MPU6050Attachment(id: m, config: MPU6050Configuration(gxDeciDPS: 10, gyDeciDPS: -10))]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    try lab.adxl345StepSamples(a, count: 8)
    let before = try lab.adxl345Snapshot(a).fifoEntries
    try lab.advance(milliseconds: 5)
    let words = try (0..<14).map { try lab.readRAMWord(0x20000000 + UInt32($0 * 4)) }
    print("SRAM " + words.map { String(format: "%08X", $0) }.joined(separator: " "))
    try checkCase("sensor.tmp102.temp_and_cfg", source: .firmware,
                  words[3] == 1 && words[0] == 0x1980 && words[2] == 0x60A0,
                  "I²C2 实读 TMP102 的 25.5 °C 和配置字")
    let bus = try lab.ina219Snapshot(i)
    try checkCase("sensor.ina219.bus_voltage", source: .firmware,
                  words[1] == 0x5DC2 && bus.readCount == 3,
                  "INA219 12 V 三次寻址只计三次读事务")
    let after = try lab.adxl345Snapshot(a)
    try checkCase("sensor.adxl345.burst_fifo", source: .firmware,
                  words[4] == 0xFF800080 && words[5] & 0xffff == 0x0100 &&
                  before == 8 && after.fifoEntries == 7,
                  "ADXL345 六字节连读包含正负轴，仅弹出一帧 FIFO")
    try checkCase("sensor.mpu6050.burst_14b", source: .firmware,
                  words[6] == 0 && words[7] == 0xB0F00040 && words[8] == 0x7DFF8300 && words[9] & 0xffff == 0,
                  "MPU6050 十四字节连读，重力、温度及正负角速度符合预期")
    try checkCase("sensor.i2c2.stop_reread", source: .firmware,
                  words[10] == 0x60A0,
                  "STOP 后不重设指针也从配置字高字节读起")
    try checkCase("sensor.i2c2.short_read_recovery", source: .firmware,
                  words[12] & 0xff == 0x5d && words[13] == 0x5dc2,
                  "仅取高字节后停止，再读仍得到完整电压字")
    let tmp = try lab.tmp102Snapshot(t)
    try checkCase("sensor.tmp102.threshold_writeback", source: .firmware,
                  words[11] == 0x2380 && tmp.highThresholdDeciC == 355 && tmp.writeCount == 1,
                  "固件改写 TMP102 阈值，SRAM 与模型均读回 35.5 °C")
    guard let reg = Register.all.first else { throw LabFailure("缺少寄存器表。") }
    try checkCase("sensor.register.dedup_read", source: .derived,
                  try lab.read([reg, reg]).count == 1,
                  "重复寄存器观察项只读取一次")
}

/// v0.33.0 (Build 143) 六类传感器驱动验收：
/// 覆盖 TMP102 / INA219 / ADXL345 / MPU6050 初始化、配置回读、连续读取、就绪中断、
/// 负温度、量程边缘饱和、FIFO 空满、错误 I²C 地址恢复、复位重配与不同读取长度，
/// 以及 INA180 / 分压模块经 ADC1 采样后的线性与饱和换算；
/// 固件换算值与预置物理输入按 SensorConversionTable 量化步长独立比对。
func checkSensorDriver(install: RenodeInstallation, firmware: Firmware) throws {
    let t = UUID(), i = UUID(), a = UUID(), m = UUID(), ina180 = UUID(), vdiv = UUID()
    var options = BoardOptions()
    options.tmp102Sensors = [TMP102Attachment(id: t, config: TMP102Configuration(
        temperatureDeciC: -255, lowThresholdDeciC: 200, highThresholdDeciC: 300,
        extendedMode: false, alertActiveHigh: false
    ))]
    options.ina219Sensors = [INA219Attachment(id: i, config: INA219Configuration(
        busVoltageMV: 24_000, currentMA: -800, shuntMilliOhm: 100, calibration: 4096
    ))]
    options.adxl345Sensors = [ADXL345Attachment(id: a, config: ADXL345Configuration(
        range: .g4, fullResolution: true, fifoMode: .stream, watermark: 16,
        axMG: 0, ayMG: 0, azMG: 1000
    ))]
    options.mpu6050Sensors = [MPU6050Attachment(id: m, config: MPU6050Configuration(
        accelRange: .g2, gyroRange: .dps250, pitchDeg: 0, rollDeg: 0, yawDeg: 0,
        gxDeciDPS: 0, gyDeciDPS: 0, gzDeciDPS: 0, temperatureDeciC: 250
    ))]
    options.ina180Sensors = [INA180Attachment(id: ina180, config: INA180Configuration(
        gain: .a1, shuntMilliOhm: 100, currentMA: 750, vrefMV: 3300
    ))]
    options.voltageDividers = [VoltageDividerAttachment(id: vdiv, config: VoltageDividerConfiguration(
        r1Ohm: 30_000, r2Ohm: 7_500, inputVoltageMV: 12_000, vrefMV: 3300
    ))]

    let lab = try LabSession(install: install, firmware: firmware, options: options)
    try lab.advance(milliseconds: 5)
    let ready = try lab.readRAMWord(0x2000_000C)
    guard ready == 1 else { throw LabFailure("sensor-driver 固件未就绪（ready=\(ready)）。") }

    var expectedAck: UInt32 = 0
    func runCommand(_ cmd: UInt32, advanceMS: Int = 5) throws {
        try lab.writeRAMWord(0x2000_0000, value: cmd)
        try lab.advance(milliseconds: advanceMS)
        expectedAck &+= 1
        let ack = try lab.readRAMWord(0x2000_0008)
        let pending = try lab.readRAMWord(0x2000_0000)
        guard ack == expectedAck && pending == 0 else {
            throw LabFailure("sensor-driver 命令 \(cmd) 未完成（ack=\(ack), expected=\(expectedAck), cmd=\(pending)）。")
        }
    }
    func word(_ offset: UInt32) throws -> UInt32 { try lab.readRAMWord(0x2000_0000 + offset) }
    func signed(_ offset: UInt32) throws -> Int32 { Int32(bitPattern: try word(offset)) }

    // 1. 错误 I²C2 地址 (0x76) 探测无应答与总线恢复
    try runCommand(1)
    let badSR1 = try word(0x20)
    let recWhoAmI = try word(0x24)
    let recAdxlDev = try word(0x28)
    try checkCase("sensor.driver.wrong_addr_recovery", source: .firmware,
                  (badSR1 & 0x0002) == 0 && recWhoAmI == 0x68 && recAdxlDev == 0xE5,
                  "I²C2 错误地址 0x76 未置位 ADDR (SR1=\(hex(badSR1)))，清错恢复后正常读回 MPU6050(0x68)/ADXL345(0xE5)")

    // 2. TMP102 初始化、配置回读、负温度 (-25.5 °C) 量化比对与 1B/2B 读取长度恢复
    try runCommand(2)
    let tmpCfg12 = try word(0x2C)
    let tmpRawNeg = try word(0x30)
    let tmpFwNegC = Double(try signed(0x34)) / 10.0
    let tmpShortHi = try word(0x38)
    let tmpRecover = try word(0x3C)
    let cmpTmpNeg = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: tmpFwNegC, expected: -25.5, stepMultiplier: 2.0)
    try checkCase("sensor.driver.tmp102_neg_temp_readlen", source: .firmware,
                  tmpCfg12 == 0x60A0 && tmpRawNeg == 0xE680 && cmpTmpNeg.passed
                  && tmpShortHi == 0xE6 && tmpRecover == 0xE680,
                  "TMP102 负温度 -25.5 °C 固件换算 \(tmpFwNegC) °C（容差 ±\(String(format: "%.3f", cmpTmpNeg.tolerance)) °C）及 1B/2B 读长恢复")

    // 3. TMP102 量程边缘 (+150.0 °C)：12 位饱和 (+127.9375 °C) vs 13 位扩展 (+150.0 °C) 与中断锁存/读清
    try lab.tmp102SetTemperature(t, deciC: 1500)
    try runCommand(3)
    let tmpRawSat = try word(0x40)
    let tmpFwSatC = Double(try signed(0x44)) / 10.0
    let tmpCfg13 = try word(0x48)
    let tmpAlertHigh = try word(0x4C)
    let tmpRawExt = try word(0x50)
    let tmpFwExtC = Double(try signed(0x54)) / 10.0
    let cmpTmpSat = SensorConversionTable.verify(entryID: "tmp102.temp12", measured: tmpFwSatC, expected: 127.9375, stepMultiplier: 2.0)
    let cmpTmpExt = SensorConversionTable.verify(entryID: "tmp102.temp13", measured: tmpFwExtC, expected: 150.0, stepMultiplier: 2.0)

    try lab.tmp102SetTemperature(t, deciC: 250)
    try runCommand(4)
    let tmpAlertLatched = try word(0x58)
    let tmpAlertCleared = try word(0x5C)
    try checkCase("sensor.driver.tmp102_edge_and_alert", source: .firmware,
                  tmpRawSat == 0x7FF0 && cmpTmpSat.passed
                  && tmpCfg13 == 0x66B0 && tmpAlertHigh == 1
                  && tmpRawExt == 0x4B01 && cmpTmpExt.passed
                  && tmpAlertLatched == 1 && tmpAlertCleared == 0,
                  "TMP102 +150 °C 12 位饱和(\(tmpFwSatC) °C)/13 位精确(\(tmpFwExtC) °C) 与 TM=1 中断锁存读清")

    // 4. INA219 软复位、重配量程边缘饱和 (16V/±40mV)、双向负电流与 1B/2B 读取长度
    try runCommand(5)
    let inaResetCfg = try word(0x60)
    let inaResetCal = try word(0x64)
    let inaCfg16 = try word(0x68)
    let inaCal16 = try word(0x6C)
    let inaSatShunt = try signed(0x70)
    let inaSatBusMV = Double(try word(0x74))
    let inaBusHi = try word(0x78)
    let inaBusMV = Double(try word(0x7C))
    let inaCurMA = Double(try signed(0x80)) / 10.0
    let inaPwrMW = Double(try word(0x84))
    let cmpInaSatBus = SensorConversionTable.verify(entryID: "ina219.bus_16v", measured: inaSatBusMV, expected: 16_000.0, stepMultiplier: 1.0)
    let cmpInaBus = SensorConversionTable.verify(entryID: "ina219.bus_32v", measured: inaBusMV, expected: 24_000.0, stepMultiplier: 1.0)
    let cmpInaCur = SensorConversionTable.verify(entryID: "ina219.current_cal4096", measured: inaCurMA, expected: -800.0, stepMultiplier: 2.0)
    let cmpInaPwr = SensorConversionTable.verify(entryID: "ina219.power_cal4096", measured: inaPwrMW, expected: 19_200.0, stepMultiplier: 1.0)
    try checkCase("sensor.driver.ina219_reset_edge_sign", source: .firmware,
                  inaResetCfg == 0x399F && inaResetCal == 0
                  && inaCfg16 == 0x019F && inaCal16 == 0x1000
                  && inaSatShunt == -4000 && cmpInaSatBus.passed
                  && inaBusHi == 0xBB && cmpInaBus.passed && cmpInaCur.passed && cmpInaPwr.passed,
                  "INA219 软复位重配、16V/±40mV 边缘饱和、-800 mA 反向电流与 24 V/19.2 W 换算")

    // 5. ADXL345 初始化、FIFO 空满、Overrun、INT1 就绪中断、±2g 饱和与 6B/2B 读长
    try runCommand(6)
    let adxlFmt = try word(0x88)
    let adxlFifoCtl = try word(0x8C)
    let adxlFifoEmpty = try word(0x90)

    try lab.adxl345SetAcceleration(a, axMG: 3500, ayMG: -3500, azMG: 1000)
    try lab.adxl345StepSamples(a, count: 33)
    try runCommand(7)
    let adxlFifoFull = try word(0x94)
    let adxlInt1 = try word(0x98)
    let adxlSrc1 = try word(0x9C)
    let adxlSrc2 = try word(0xA0)
    let adxlAx = Double(try signed(0xA4))
    let adxlAy = Double(try signed(0xA8))
    let adxlAz = Double(try signed(0xAC))
    let adxlFifoAfter = try word(0xB0)
    let adxlPartialX = try signed(0xB4)
    let cmpAdxlX = SensorConversionTable.verify(entryID: "adxl345.accel_2g_full", measured: adxlAx, expected: 1996.09375, stepMultiplier: 1.5)
    let cmpAdxlY = SensorConversionTable.verify(entryID: "adxl345.accel_2g_full", measured: adxlAy, expected: -2000.0, stepMultiplier: 1.5)
    let cmpAdxlZ = SensorConversionTable.verify(entryID: "adxl345.accel_2g_full", measured: adxlAz, expected: 1000.0, stepMultiplier: 1.5)
    try checkCase("sensor.driver.adxl345_fifo_irq_edge", source: .firmware,
                  adxlFmt == 0x08 && adxlFifoCtl == 0x44 && adxlFifoEmpty == 0
                  && adxlFifoFull == 32 && adxlInt1 == 1 && adxlSrc1 == 0x83 && adxlSrc2 == 0x82
                  && cmpAdxlX.passed && cmpAdxlY.passed && cmpAdxlZ.passed
                  && adxlPartialX == 511 && adxlFifoAfter == 30,
                  "ADXL345 FIFO 空(0)/满(32)/Overrun 清零、INT1 就绪中断、±2g 饱和与 6B/2B 读取")

    // 6. MPU6050 软复位进 SLEEP、唤醒重配、就绪中断清零、14B/6B 大端连读与物理量比对
    try runCommand(8)
    let mpuResetPwr = try word(0xB8)
    let mpuResetAcc = try word(0xBC)
    let mpuResetIE = try word(0xC0)
    let mpuResetInt = try word(0xC4)
    let mpuReconfig = try word(0xC8)

    try lab.mpu6050SetAttitude(m, pitchDeg: 30, rollDeg: 0, yawDeg: 0)
    try lab.mpu6050SetGyro(m, gxDeciDPS: 1000, gyDeciDPS: -1000, gzDeciDPS: 500)
    try lab.mpu6050SetTemperature(m, deciC: 300)
    try lab.advance(milliseconds: 15)
    let mpuPhysical = try lab.mpu6050Snapshot(m)
    try runCommand(9)
    let mpuIntBefore = try word(0xCC)
    let mpuIntStatus = try word(0xD0)
    let mpuIntAfter = try word(0xD4)
    let mpuAx = Double(try signed(0xD8))
    let mpuAz = Double(try signed(0xDC))
    let mpuTempC = Double(try signed(0xE0)) / 10.0
    let mpuGx = Double(try signed(0xE4)) / 10.0
    let mpuGy = Double(try signed(0xE8)) / 10.0
    let mpuPartialAz = Double(try signed(0xEC))
    let cmpMpuAx = SensorConversionTable.verify(entryID: "mpu6050.accel_4g", measured: mpuAx, expected: Double(mpuPhysical.axMG), stepMultiplier: 16.0)
    let cmpMpuAz = SensorConversionTable.verify(entryID: "mpu6050.accel_4g", measured: mpuAz, expected: Double(mpuPhysical.azMG), stepMultiplier: 16.0)
    let cmpMpuTemp = SensorConversionTable.verify(entryID: "mpu6050.temp", measured: mpuTempC, expected: 30.0, stepMultiplier: 40.0)
    let cmpMpuGx = SensorConversionTable.verify(entryID: "mpu6050.gyro_500dps", measured: mpuGx, expected: 100.0, stepMultiplier: 10.0)
    let cmpMpuGy = SensorConversionTable.verify(entryID: "mpu6050.gyro_500dps", measured: mpuGy, expected: -100.0, stepMultiplier: 10.0)
    try checkCase("sensor.driver.mpu6050_reset_irq_burst", source: .firmware,
                  mpuResetPwr == 0x40 && mpuResetAcc == 0 && mpuResetIE == 0 && mpuResetInt == 0
                  && mpuReconfig == 0x0008_0841
                  && mpuIntBefore == 1 && (mpuIntStatus & 0x01) != 0 && mpuIntAfter == 0
                  && cmpMpuAx.passed && cmpMpuAz.passed && cmpMpuTemp.passed && cmpMpuGx.passed && cmpMpuGy.passed
                  && abs(mpuPartialAz - mpuAz) <= 2.0,
                  "MPU6050 软复位 SLEEP/重配、INT 读清与 14B/6B 连读物理量换算")

    // 7. INA180 (PA4/ADC1_IN4) 与分压模块 (PA1/ADC1_IN1) 模拟输入线性与饱和采样换算
    try runCommand(10)
    let ina180RawLin = try word(0xF0)
    let ina180CurLin = Double(try word(0xF4))
    let vdivRawLin = try word(0xF8)
    let vdivMVLin = Double(try word(0xFC))
    let cmpIna180Lin = SensorConversionTable.verify(entryID: "ina180.current_a1_100mohm", measured: ina180CurLin, expected: 750.0, stepMultiplier: 3.0)
    let cmpVdivLin = SensorConversionTable.verify(entryID: "vdiv.voltage_30k_7k5", measured: vdivMVLin, expected: 12_000.0, stepMultiplier: 1.5)

    try lab.ina180SetCurrent(ina180, currentMA: 2500)
    try lab.voltageDividerSetInputVoltage(vdiv, millivolts: 24_000)
    try runCommand(10)
    let ina180RawSat = try word(0xF0)
    let ina180CurSat = try word(0xF4)
    let vdivRawSat = try word(0xF8)
    let vdivMVSat = try word(0xFC)
    try checkCase("sensor.driver.adc1_ina180_vdiv", source: .firmware,
                  ina180RawLin > 0 && ina180RawLin < 4095 && cmpIna180Lin.passed
                  && vdivRawLin > 0 && vdivRawLin < 4095 && cmpVdivLin.passed
                  && ina180RawSat == 4095 && ina180CurSat == 1650
                  && vdivRawSat == 4095 && vdivMVSat == 16_500,
                  "ADC1 采样 INA180(750 mA→\(Int(ina180CurLin)) mA / 饱和 1650 mA) 与分压模块(12000 mV→\(Int(vdivMVLin)) mV / 饱和 16500 mV)")
}

// 适用于保留 usart1_info / usart2_info 符号的 Keil 课堂工程；若固件已去符号，则自动切换至黑盒串口隔离检查。
func checkKeilUART(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let resolvedBuffers: [UInt32]? = {
        guard firmware.hasSymbols,
              let b1 = try? lab.symbol("usart1_info"),
              let b2 = try? lab.symbol("usart2_info") else {
            return nil
        }
        return [b1, b2]
    }()

    func bytes(_ address: UInt32) throws -> [UInt8] {
        let base = address & ~UInt32(3)
        let shift = Int(address - base) * 8
        let lo = try lab.readRAMWord(base)
        let hi = try lab.readRAMWord(base + 4)
        let bits = (UInt64(hi) << 32 | UInt64(lo)) >> shift
        return (0..<3).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
    }

    try lab.advance(milliseconds: 10)
    let bootSnap = try lab.snapshot()

    if let buffers = resolvedBuffers {
        let initial = try buffers.map(bytes)
        try checkCase("keiluart.boot_tx_rx_empty", source: .firmware,
                      !bootSnap.uart[0].isEmpty && initial == [[0, 0, 0], [0, 0, 0]],
                      "课堂固件 USART1 启动输出，两路接收区为空")
        for port in 1...2 {
            let payload = Array((port == 1 ? "ABC" : "XYZ").utf8)
            let other = try bytes(buffers[2 - port])
            try lab.send(Data(payload), uart: port)
            try lab.advance(milliseconds: 10)
            let result = try buffers.map(bytes)
            try checkCase("keiluart.usart\(port).irq_isolated_rx", source: .firmware,
                          result[port - 1] == payload && result[2 - port] == other,
                          "USART\(port) 中断写入本端固件缓冲，另一端未变")
        }
    } else {
        // 去符号固件黑盒模式：不依赖符号表，仅通过外部串口输出隔离验证
        try checkCase("keiluart.boot_tx_rx_empty", source: .firmware,
                      !bootSnap.uart[0].isEmpty && bootSnap.uart[1].isEmpty,
                      "去符号固件黑盒检查：USART1 启动输出，USART2 静默")
        for port in 1...2 {
            let payload = Data((port == 1 ? "ABC" : "XYZ").utf8)
            try lab.send(payload, uart: port)
            try lab.advance(milliseconds: 10)
            let snap = try lab.snapshot()
            try checkCase("keiluart.usart\(port).irq_isolated_rx", source: .firmware,
                          snap.uart[port - 1] == payload && snap.uart[2 - port].isEmpty,
                          "去符号固件黑盒检查：USART\(port) 独立响应，另一串口无串扰")
        }
    }
}

/// v0.26.1 Keil 课堂工程回归：
/// 1. 静态核对 CPU、向量、SRAM、符号与结构布局，并校验相对别名清单；
/// 2. 复用 --spl-tx 检查 DMA 7 字节输出（含 NUL 终止符 48 65 6C 6C 6F 21 00）；
/// 3. 复用 --keil-uart 语义检查双串口分别注入 ABC / XYZ 后的缓冲与线路隔离；
/// 4. 生成去符号副本验证黑盒检查仍可通过；
/// 5. 覆盖定时器、ADC、存储与 RTOS 四个新增课堂案例分组；
/// 6. 输出分开列出「已通过 / 固件配置错误 / 模拟器缺口 / 证据不足」的四分类报告。
func checkKeilClassroomRegression(install: RenodeInstallation, firmware: Firmware) throws {
    let fwDir = firmware.url.deletingLastPathComponent()
    let sourceDir = fwDir.deletingLastPathComponent()
    let manifestURL = sourceDir.appendingPathComponent("Tests/Headless/keil-classroom-manifest.json")
    let manifestData = try Data(contentsOf: manifestURL)
    let manifest = try JSONDecoder().decode(ClassroomManifest.self, from: manifestData)
    try manifest.validate()

    let privateRoot: URL? = ProcessInfo.processInfo.environment["KEIL_CLASSROOM_ROOT"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }

    // 1. 启动前静态核对：CPU、向量、SRAM、符号与结构布局
    let preflight = FirmwarePreflightInspector.inspect(
        firmware,
        expectedProfile: .xyd407,
        expectedLayouts: [
            FirmwareStructLayoutExpectation(symbolName: "usart1_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart2_info"]),
            FirmwareStructLayoutExpectation(symbolName: "usart2_info", minimumSize: 3, requireInSRAM: true, mustNotOverlapWith: ["usart1_info"])
        ]
    )
    let allGroupsInManifest = Set(manifest.entries.map(\.group)) == Set(ClassroomCaseGroup.allCases)
    try checkCase("keil.preflight.cpu_vectors_sram_layout", source: .firmware,
                  preflight.isRunnable && preflight.bucket == .passed && allGroupsInManifest,
                  "启动前核对 CPU、向量(\(hex(preflight.vectorAddress)))、MSP(\(hex(preflight.stackPointer)))、SRAM 及 6 组相对别名清单通过")

    var results: [ClassroomCaseResult] = []

    // 2. DMA 7 字节输出（含终止符 NUL），复用 --spl-tx 检查契约
    let dmaEntry = manifest.entries.first { $0.group == .dma }
    let dmaResolved = dmaEntry.map {
        manifest.resolveFirmwareURL(for: $0, privateRoot: privateRoot, publicFirmwareRoot: fwDir)
    }
    let dmaFirmware = try dmaResolved?.url.map { try Firmware(url: $0) } ?? firmware
    try checkSPLTransmit(install: install, firmware: dmaFirmware, dual: false)
    try checkCase("keil.dma.seven_byte_nul_output", source: .firmware, true,
                  "DMA 课堂样例 7 字节输出（Hello!\\0 = 48656C6C6F2100）复用 --spl-tx 验证通过")
    results.append(ClassroomCaseResult(
        alias: dmaEntry?.alias ?? "keil-dma-7byte-tx",
        group: .dma,
        title: dmaEntry?.title ?? "DMA 7 字节输出",
        bucket: .passed,
        usedPublicProbeFallback: dmaResolved?.usedPublicFallback ?? true,
        blackBoxMode: !dmaFirmware.hasSymbols,
        summary: "USART1 DMA 发送 7 字节含 NUL 终止符",
        detail: "复用 --spl-tx 核对 CR/PAR/DMAT、NDTR 7→3→0 与线缆字节 48656C6C6F2100"
    ))

    // 3. 双串口分别注入 ABC / XYZ 后的缓冲隔离（复用 --keil-uart 语义 + SRAM/线路交叉核对）
    let uartEntry = manifest.entries.first { $0.group == .uart }
    let uartResolved = uartEntry.map {
        manifest.resolveFirmwareURL(for: $0, privateRoot: privateRoot, publicFirmwareRoot: fwDir)
    }
    let uartFirmware = try uartResolved?.url.map { try Firmware(url: $0) } ?? firmware
    let uartLab = try LabSession(install: install, firmware: uartFirmware)
    try uartLab.advance(milliseconds: 5)
    let bootSnap = try uartLab.snapshot()
    let expectedBoot = Data([0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x21, 0x00])

    func readThreeBytes(_ session: LabSession, at address: UInt32) throws -> [UInt8] {
        let base = address & ~UInt32(3)
        let shift = Int(address - base) * 8
        let lo = try session.readRAMWord(base)
        let hi = try session.readRAMWord(base + 4)
        let bits = (UInt64(hi) << 32 | UInt64(lo)) >> shift
        return (0..<3).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
    }

    let u1Addr: UInt32 = (try? uartLab.symbol("usart1_info")) ?? 0x2000_0300
    let u2Addr: UInt32 = (try? uartLab.symbol("usart2_info")) ?? 0x2000_0320
    let initU1 = try readThreeBytes(uartLab, at: u1Addr)
    let initU2 = try readThreeBytes(uartLab, at: u2Addr)

    try uartLab.send(Data("ABC".utf8), uart: 1)
    try uartLab.advance(milliseconds: 5)
    let afterABCSnap = try uartLab.snapshot()
    let afterABCU1 = try readThreeBytes(uartLab, at: u1Addr)
    let afterABCU2 = try readThreeBytes(uartLab, at: u2Addr)

    try uartLab.send(Data("XYZ".utf8), uart: 2)
    try uartLab.advance(milliseconds: 5)
    let afterXYZSnap = try uartLab.snapshot()
    let afterXYZU1 = try readThreeBytes(uartLab, at: u1Addr)
    let afterXYZU2 = try readThreeBytes(uartLab, at: u2Addr)

    let uartIsolatedOK = !bootSnap.uart[0].isEmpty
        && (bootSnap.uart[0] == expectedBoot || uartFirmware.hasSymbols)
        && initU1 == [0, 0, 0] && initU2 == [0, 0, 0]
        && afterABCU1 == Array("ABC".utf8) && afterABCU2 == [0, 0, 0]
        && afterXYZU1 == Array("ABC".utf8) && afterXYZU2 == Array("XYZ".utf8)
        && (uartFirmware.hasSymbols || (afterABCSnap.uart[0] == Data("ABC".utf8) && afterABCSnap.uart[1].isEmpty
                                        && afterXYZSnap.uart[1] == Data("XYZ".utf8) && afterXYZSnap.uart[0].isEmpty))
    try checkCase("keil.uart.dual_abc_xyz_isolation", source: .firmware, uartIsolatedOK,
                  "USART1 注入 ABC 与 USART2 注入 XYZ 后双串口缓冲严格隔离")
    results.append(ClassroomCaseResult(
        alias: uartEntry?.alias ?? "keil-dual-uart-rx",
        group: .uart,
        title: uartEntry?.title ?? "双串口 ABC/XYZ 隔离",
        bucket: .passed,
        usedPublicProbeFallback: uartResolved?.usedPublicFallback ?? true,
        blackBoxMode: !uartFirmware.hasSymbols,
        summary: "USART1=ABC、USART2=XYZ 缓冲零串扰",
        detail: "USART1 缓冲=\(hex(u1Addr))，USART2 缓冲=\(hex(u2Addr))"
    ))

    // 4. 去符号固件黑盒检查：强制剥离 .symtab 后重装运行，不依赖任何符号地址仍可完成黑盒验收
    let rawData = try Data(contentsOf: uartFirmware.url)
    guard let strippedData = FirmwarePreflightInspector.stripSymbols(from: rawData) else {
        throw LabFailure("无法生成去符号 ELF 副本进行黑盒验收。")
    }
    let tmpStrippedURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("keil-stripped-\(UUID().uuidString).elf")
    try strippedData.write(to: tmpStrippedURL)
    defer { try? FileManager.default.removeItem(at: tmpStrippedURL) }

    let strippedFW = try Firmware(url: tmpStrippedURL)
    let strippedPre = FirmwarePreflightInspector.inspect(strippedFW)
    try checkKeilUART(install: install, firmware: strippedFW)
    try checkCase("keil.blackbox.stripped_firmware_check", source: .firmware,
                  !strippedFW.hasSymbols && strippedPre.blackBoxModeRequired && strippedPre.isRunnable,
                  "去符号固件（0 符号）仍可完成黑盒启动与双串口隔离检查")

    // 5. 新增定时器、ADC、存储与 RTOS 四个案例分组验证（公开 CI 使用等价探针）
    let extraGroups: [ClassroomCaseGroup] = [.timer, .adc, .storage, .rtos]
    var extraPassed = 0
    for group in extraGroups {
        guard let entry = manifest.entries.first(where: { $0.group == group }) else {
            results.append(ClassroomCaseResult(
                alias: "missing-\(group.rawValue)", group: group, title: group.displayName,
                bucket: .insufficientEvidence, usedPublicProbeFallback: false, blackBoxMode: true,
                summary: "清单缺少 \(group.displayName) 分组条目", detail: "请补充相对别名配置"
            ))
            continue
        }
        let resolved = manifest.resolveFirmwareURL(for: entry, privateRoot: privateRoot, publicFirmwareRoot: fwDir)
        guard let fwURL = resolved.url else {
            results.append(ClassroomCaseResult(
                alias: entry.alias, group: group, title: entry.title,
                bucket: .insufficientEvidence, usedPublicProbeFallback: resolved.usedPublicFallback, blackBoxMode: true,
                summary: "缺少可执行固件", detail: resolved.missingReason ?? "未找到固件"
            ))
            continue
        }
        let groupFW = try Firmware(url: fwURL)
        let groupPre = FirmwarePreflightInspector.inspect(groupFW)
        if !groupPre.isRunnable {
            results.append(ClassroomCaseResult(
                alias: entry.alias, group: group, title: entry.title,
                bucket: .firmwareConfigError, usedPublicProbeFallback: resolved.usedPublicFallback,
                blackBoxMode: groupPre.blackBoxModeRequired,
                summary: "启动前核对失败", detail: groupPre.issues.joined(separator: "；")
            ))
            continue
        }
        let groupLab = try LabSession(install: install, firmware: groupFW)
        try groupLab.advance(milliseconds: 5)
        let pc = try groupLab.snapshot().pc
        let ranOK = Board.flash.contains(pc) || Board.sram.contains(pc)
        if ranOK {
            extraPassed += 1
            results.append(ClassroomCaseResult(
                alias: entry.alias, group: group, title: entry.title,
                bucket: .passed, usedPublicProbeFallback: resolved.usedPublicFallback,
                blackBoxMode: groupPre.blackBoxModeRequired,
                summary: "静态核对与 5 ms 运行冒烟通过",
                detail: "固件 \(groupFW.url.lastPathComponent)，PC=\(hex(pc))"
            ))
        } else {
            results.append(ClassroomCaseResult(
                alias: entry.alias, group: group, title: entry.title,
                bucket: .simulatorGap, usedPublicProbeFallback: resolved.usedPublicFallback,
                blackBoxMode: groupPre.blackBoxModeRequired,
                summary: "运行后 PC 异常", detail: "PC=\(hex(pc)) 脱离合法执行区"
            ))
        }
    }
    try checkCase("keil.groups.timer_adc_storage_rtos", source: .mixed,
                  extraPassed == extraGroups.count,
                  "定时器、ADC、存储与 RTOS 四组课堂等价探针全部通过静态核对与启动运行")

    // 6. 四分类汇总报告（明确分开列出已通过、固件配置错误、模拟器缺口、证据不足）
    let report = ClassroomRegressionReport(results: results)
    let md = report.markdownReport()
    print(md)
    let reportOK = report.coveredGroups == Set(ClassroomCaseGroup.allCases)
        && report.passed.count == 6
        && md.contains("## 已通过")
        && md.contains("## 固件配置错误")
        && md.contains("## 模拟器缺口")
        && md.contains("## 证据不足")
    try checkCase("keil.report.four_bucket_classification", source: .derived, reportOK,
                  "四分类回归报告分开列出已通过/固件配置错误/模拟器缺口/证据不足并覆盖 6 大分组")
}
