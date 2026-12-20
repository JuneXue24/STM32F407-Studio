import Foundation
import LabCore

/// v0.23.1 GPIO 复用、上下拉与开漏验收路径：
/// 1) 板载低有效 LED1 (PC4) 与按键输入 (KEY1/PA0、KEY2/PE2) 核对 ODR/IDR 与极性；
/// 2) PB6/PB7 软 I²C 开漏两端同时释放 -> 板上上拉生效，IDR=1 且逻辑分析仪为高；
/// 3) 单端拉低（MCU 主动拉低 PB7 以及外部器件拉低 PB7）-> 区分 ODR 锁存与实际线电平，核对逻辑分析仪边沿；
/// 4) 撤掉 PB7 外部上拉且无内部上下拉 -> 标记浮空（floating），禁止误判高电平；
/// 5) PB6 配置非法复用 AF5 -> 按 STM32F407VET6 板型报错并列出合法 AF；
/// 6) PB7 推挽输出高 + 外部强拉低 -> 检出推挽总线冲突并给出冲突提示。
func checkGPIOWire(install: RenodeInstallation, firmware: Firmware) throws {
    let session = try LabSession(install: install, firmware: firmware)
    try session.advance(milliseconds: 5)

    // 1. 板载低有效 LED1 与按键输入
    let marker = try session.readRAMWord(0x2000_0000)
    let snapInit = try session.snapshot()
    let pc4Init = try session.inspectPin(Pin("PC4")!)
    try session.key(Board.keys[0], pressed: true)  // KEY1 -> PA0 = 1
    try session.key(Board.keys[1], pressed: true)  // KEY2 -> PE2 = 0
    try session.advance(milliseconds: 5)
    let gpioaIDR = try session.readRAMWord(0x2000_0010)
    let gpioeIDR = try session.readRAMWord(0x2000_001C)
    let pa0Pressed = try session.inspectPin(Pin("PA0")!)
    let pe2Pressed = try session.inspectPin(Pin("PE2")!)
    try session.key(Board.keys[0], pressed: false)
    try session.key(Board.keys[1], pressed: false)
    try session.advance(milliseconds: 5)

    try checkCase(
        "gpio.led_and_keys.polarity_and_idr",
        source: .firmware,
        marker == 0x4750494F
            && snapInit.leds[0] == true
            && !pc4Init.outputHigh
            && pc4Init.outputType == .pushPull
            && (gpioaIDR & 1) == 1 && pa0Pressed.inputHigh
            && (gpioeIDR & (1 << 2)) == 0 && !pe2Pressed.inputHigh,
        "板载低有效 LED1 (PC4 ODR=0 点亮) 与 KEY1 (PA0=1)/KEY2 (PE2=0) 输入 IDR 全部吻合"
    )

    // 2. PB6/PB7 开漏两端同时释放（板上上拉生效）
    let pb6Rel = try session.inspectPin(Pin("PB6")!)
    let pb7Rel = try session.inspectPin(Pin("PB7")!)
    let gpiobIDRRel = try session.readRAMWord(0x2000_0014)
    let gpiobODRRel = try session.readRAMWord(0x2000_0020)
    try checkCase(
        "gpio.i2c_od.both_released_high",
        source: .firmware,
        pb6Rel.outputType == .openDrain && pb7Rel.outputType == .openDrain
            && pb6Rel.outputHigh && pb7Rel.outputHigh
            && pb6Rel.inputHigh && pb7Rel.inputHigh
            && pb7Rel.resolution.lineState == .high
            && (gpiobODRRel & 0xC0) == 0xC0
            && (gpiobIDRRel & 0xC0) == 0xC0,
        "PB6/PB7 开漏两端同时释放：ODR=0xC0，板上上拉使 IDR=0xC0 且线电平为高"
    )

    // 3. 单端拉低（MCU 拉低 + 外设拉低）及逻辑分析仪边沿
    try session.key(Board.keys[2], pressed: true)  // KEY3 -> Phase 1: MCU 拉低 PB7
    try session.advance(milliseconds: 5)
    let pb7McuLow = try session.inspectPin(Pin("PB7")!)
    let gpiobIDRMcuLow = try session.readRAMWord(0x2000_0014)
    let gpiobODRMcuLow = try session.readRAMWord(0x2000_0020)
    try session.key(Board.keys[2], pressed: false) // 回到 Phase 0: MCU 释放 PB7
    try session.advance(milliseconds: 5)

    // 外设单端拉低 PB7：ODR7=1（MCU 释放），IDR7=0（外设拉低）
    try session.setExternalDrive(port: "B", pin: 7, drive: -1)
    try session.advance(milliseconds: 5)
    let pb7ExtLow = try session.inspectPin(Pin("PB7")!)
    let gpiobIDRExtLow = try session.readRAMWord(0x2000_0014)
    let gpiobODRExtLow = try session.readRAMWord(0x2000_0020)
    try session.setExternalDrive(port: "B", pin: 7, drive: 0)
    try session.advance(milliseconds: 5)

    try checkCase(
        "gpio.i2c_od.single_end_low",
        source: .firmware,
        !pb7McuLow.outputHigh && !pb7McuLow.inputHigh
            && (gpiobODRMcuLow & 0x80) == 0 && (gpiobIDRMcuLow & 0x80) == 0
            && pb7ExtLow.outputHigh && !pb7ExtLow.inputHigh
            && (gpiobODRExtLow & 0x80) == 0x80 && (gpiobIDRExtLow & 0x80) == 0
            && pb7ExtLow.resolution.mcuDrive == .highZ
            && pb7ExtLow.resolution.externalDrive == .driveLow
            && pb7ExtLow.resolution.lineState == .low,
        "PB7 单端拉低：MCU 拉低时 ODR=0/IDR=0；外设拉低时 ODR=1/IDR=0，准确区分锁存与线电平"
    )

    // 4. 撤掉上拉 -> 浮空标记（禁止误判高电平）
    try session.setExternalPull(port: "B", pin: 7, pull: 0)
    try session.advance(milliseconds: 5)
    let pb7Float = try session.inspectPin(Pin("PB7")!)
    let gpiobIDRFloat = try session.readRAMWord(0x2000_0014)
    try session.setExternalPull(port: "B", pin: 7, pull: 1)
    try session.advance(milliseconds: 5)

    try checkCase(
        "gpio.i2c_od.pullup_removed_floating",
        source: .firmware,
        pb7Float.outputHigh
            && !pb7Float.inputHigh
            && (gpiobIDRFloat & 0x80) == 0
            && pb7Float.resolution.isFloating
            && pb7Float.resolution.lineState == .floating
            && !pb7Float.warnings.isEmpty,
        "撤掉 PB7 外部上拉且 PUPDR=0 后，IDR=0 并明确标记开漏浮空告警"
    )

    // 5 & 6. 错误复用（PB6=AF5）与推挽冲突（PB7 推挽高 + 外部强拉低）
    try session.key(Board.keys[3], pressed: true) // KEY4 -> Phase 2
    try session.setExternalDrive(port: "B", pin: 7, drive: -1)
    try session.advance(milliseconds: 5)
    let pb6BadAF = try session.inspectPin(Pin("PB6")!)
    let pb7Conflict = try session.inspectPin(Pin("PB7")!)
    let gpiobAFRL = try session.readRAMWord(0x2000_002C)
    try session.setExternalDrive(port: "B", pin: 7, drive: 0)
    try session.key(Board.keys[3], pressed: false)

    try checkCase(
        "gpio.af.invalid_assignment",
        source: .firmware,
        pb6BadAF.pinMode == .alternate
            && pb6BadAF.alternate == 5
            && ((gpiobAFRL >> 24) & 0xF) == 5
            && !pb6BadAF.afValidation.isValid
            && pb6BadAF.afValidation.warning != nil,
        "PB6 错误复用 AF5 被按 STM32F407VET6 板型检出并列出合法 AF 选项"
    )

    try checkCase(
        "gpio.pushpull.contention_conflict",
        source: .firmware,
        pb7Conflict.outputType == .pushPull
            && pb7Conflict.outputHigh
            && pb7Conflict.resolution.isPushPullConflict
            && pb7Conflict.resolution.lineState == .conflict
            && (pb7Conflict.wireSnapshot?.conflictCount ?? 0) >= 1
            && !pb7Conflict.warnings.isEmpty,
        "PB7 推挽输出高与外部强拉低同时驱动，检出推挽总线冲突并记录冲突计数"
    )
}
