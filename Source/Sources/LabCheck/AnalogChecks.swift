import Foundation
import LabCore

func checkAnalog(install: RenodeInstallation, firmware: Firmware) throws {
    let light = LessonAttachment(id: UUID(), kind: .photoresistor, config: .init(.photoresistor))
    var gasConfig = LessonConfiguration(.mq2)
    gasConfig.digitalPin = "PE1"
    let gas = LessonAttachment(id: UUID(), kind: .mq2, config: gasConfig)
    var options = BoardOptions()
    options.inserted = false
    options.lessons = [light, gas]
    let session = try LabSession(install: install, firmware: firmware, options: options)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000010) >= 8, "SWSTART 重复触发双通道 ADC1 扫描，固件从 ADC_IRQn 每次读取两个值")
    try check(try session.readRAMWord(0x20000000) == 2048, "PC0 / ADC1_IN10 的 1650 mV 读为 2048")
    try check(try session.readRAMWord(0x20000004) == 1229, "PC1 / ADC1_IN11 的 990 mV 读为 1229")
    try check(try session.readRAMWord(0x2000000c) == 1, "MQ-2 低于阈值时，低有效 DO 的空闲电平为高")

    let firstReport = try session.snapshot().uart[0]
    try check(decodeSerialText(firstReport).contains("LDR=2048 MQ2=1229 DO=1"), "USART1 上报固件采样结果")

    try session.setAnalogLevel(light.id, level: 80)
    try session.setAnalogLevel(gas.id, level: 60)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000000) == 819, "光照升至 80% 后，反向 AO 的 ADC 码降至 819")
    try check(try session.readRAMWord(0x20000004) == 2457, "气体相对强度达 60% 时，AO 独立升至 ADC 码 2457")
    try check(try session.readRAMWord(0x2000000c) == 0, "等于阈值时 DO 输出低电平，固件真实采样到 PE1")

    try session.setAnalogLevel(gas.id, level: 0)
    try session.advance(milliseconds: 8)
    try check(try session.readRAMWord(0x20000004) == 0 && session.readRAMWord(0x2000000c) == 1,
              "降低气体强度后 AO 和 DO 同时恢复")
}
