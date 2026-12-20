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

// 仅适用于保留 usart1_info / usart2_info 符号，且结构首字段为接收缓冲区的 Keil 课堂工程。
func checkKeilUART(install: RenodeInstallation, firmware: Firmware) throws {
    let lab = try LabSession(install: install, firmware: firmware)
    let buffers = try [1, 2].map { try lab.symbol("usart\($0)_info") }
    func bytes(_ address: UInt32) throws -> [UInt8] {
        let base = address & ~UInt32(3)
        let shift = Int(address - base) * 8
        let lo = try lab.readRAMWord(base)
        let hi = try lab.readRAMWord(base + 4)
        let bits = (UInt64(hi) << 32 | UInt64(lo)) >> shift
        return (0..<3).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
    }
    try lab.advance(milliseconds: 10)
    let initial = try buffers.map(bytes)
    try checkCase("keiluart.boot_tx_rx_empty", source: .firmware,
                  try !lab.snapshot().uart[0].isEmpty && initial == [[0,0,0],[0,0,0]],
                  "课堂固件 USART1 启动输出，两路接收区为空")
    for port in 1...2 {
        let payload = Array((port == 1 ? "ABC" : "XYZ").utf8)
        let other = try bytes(buffers[2-port])
        try lab.send(Data(payload), uart: port)
        try lab.advance(milliseconds: 10)
        let result = try buffers.map(bytes)
        try checkCase("keiluart.usart\(port).irq_isolated_rx", source: .firmware,
                      result[port-1] == payload && result[2-port] == other,
                      "USART\(port) 中断写入本端固件缓冲，另一端未变")
    }
}
