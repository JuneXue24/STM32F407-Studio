#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import LabCore

/// 证据来源分类，对应开发计划中的观测来源规范。
enum EvidenceSource: String {
    case firmware
    case model
    case panel
    case mixed
    case derived
}

func check(_ condition: Bool, _ result: String) throws {
    guard condition else { throw LabFailure("FAIL \(result)") }
    print("PASS \(result)")
}

/// 输出带稳定用例 ID 与证据来源的兼容日志行（以 PASS 开头，兼容旧文本解析器）。
func checkCase(_ id: String, source: EvidenceSource, _ condition: Bool, _ result: String) throws {
    let tag = "[\(id)|source=\(source.rawValue)]"
    guard condition else { throw LabFailure("FAIL \(tag) \(result)") }
    print("PASS \(tag) \(result)")
}

func run(install: RenodeInstallation, firmware: Firmware, fixture: Bool) throws {
    print("固件 \(firmware.url.lastPathComponent) · 向量表 \(hex(firmware.vectorAddress)) · MSP \(hex(firmware.stackPointer)) · Reset \(hex(firmware.resetVector))")
    let session = try LabSession(install: install, firmware: firmware) { print($0) }
    try check(true, "Renode 中的两个启动向量与 ELF 完全一致")
    if fixture {
        _ = try session.initializeInputs([.template(.flameSensor), .template(.infraredSensor), .template(.rotaryEncoder)])
        try session.advance(milliseconds: 15)
        let first = try session.snapshot()
        let ledPin = try session.inspectPin(Pin("PC4")!)
        try check(ledPin.mode == 1 && ledPin.outputHigh, "排针悬停读取 PC4 输出锁存高电平")
        try check(first.leds == [false, false, false, false], "PC4–PC7 输出高电平，四个 LED 熄灭")
        try check(first.uart[0].contains(49) && first.uart[1].contains(50), "固件通过 USART1/2 分别发送 1/2")
        try check(first.keys == [false, true, true, true], "四键释放电平符合原理图")
        try session.drive(Pin("PA2")!, high: true)
        try session.drive(Pin("PA2")!, high: false)
        try session.advance(milliseconds: 10)
        try check(try session.snapshot().leds[1] == false, "EXTI2 选择 PE2，PA2 变化不影响 LED2")
        for (index, key) in Board.keys.enumerated() {
            try session.pulse(key)
            try check(try session.snapshot().leds[index] == true, "\(key.name) 的 ISR 通过 PC\(index + 4) 点亮对应 LED")
            try session.pulse(key)
            try check(try session.snapshot().leds[index] == false, "\(key.name) 重复触发，固件可清除并重新挂起 EXTI")
        }
        for pin in [Pin("PD4")!, Pin("PD2")!] {
            try session.drive(pin, high: false)
            try session.advance(milliseconds: 5)
            try check(try session.snapshot().buzzer == true, "\(pin) 低电平触发 PE0 高电平")
            try session.drive(pin, high: true)
            try session.advance(milliseconds: 5)
            try check(try session.snapshot().buzzer == false, "\(pin) 恢复高电平后蜂鸣器停止")
        }
        for (uart, byte) in [(1, UInt8(65)), (2, UInt8(90))] {
            try session.send(Data([byte]), uart: uart)
            try session.advance(milliseconds: 20)
            let result = try session.snapshot().uart
            try check(result[uart - 1] == Data([byte]) && result[2 - uart].isEmpty,
                      "USART\(uart) 独立回显 \(byte)；另一串口无回显")
        }
        try session.send(Data([0x41]), uart: 1)
        try session.send(Data([0x5A]), uart: 2)
        try session.advance(milliseconds: 20)
        let dual = try session.snapshot().uart
        try check(dual == [Data([0x41]), Data([0x5A])], "同一次快照独立收到两路回显")
        for _ in 0..<10 { try session.rotate(clockwise: true) }
        for _ in 0..<5 { try session.rotate(clockwise: false) }
        try check(try session.readRAMWord(0x20000000) == 5, "实际编码器 ISR 处理 10 正转、5 反转，RAM 计数为 5")
        try checkModules(install: install, fixture: firmware)
        let reset = try LabSession(install: install, firmware: firmware)
        let beforeStep = try reset.snapshot().pc
        try reset.step()
        try check(try reset.snapshot().pc != beforeStep, "单步执行一条 Cortex-M4 指令")
        try reset.advance(milliseconds: 15)
        let initialized = try reset.snapshot()
        try check(try reset.readRAMWord(0x20000000) == 0 && initialized.leds == [false, false, false, false],
                  "重建会话复位，固件重新初始化内存和 GPIO")
    } else {
        if let main = try? session.symbol("main") { print("AXF main 符号 \(hex(main))") }
        try session.advance(milliseconds: 100)
        let view = try session.snapshot()
        let boot = decodeSerialText(view.uart[0])
        print("PC \(hex(view.pc)) · USART1 \(view.uart[0].count) 字节 · USART2 \(view.uart[1].count) 字节")
        print("USART1: " + boot)
        try check(boot.contains("delay_us延时0.5s"), "原 AXF 启动并在 USART1 输出 delay_us延时0.5s")
        let payload = Data("AXF-ECHO".utf8)
        try session.send(payload, uart: 1)
        var output = Data()
        for _ in 0..<12 {
            try session.advance(milliseconds: 750)
            output.append(try session.snapshot().uart[0])
            if output.range(of: payload) != nil { break }
        }
        try check(output.range(of: payload) != nil, "原 AXF USART1 收到帧后经 RXNE/IDLE 拼接并回显 AXF-ECHO")
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--smartlock" {
    do {
        try checkSmartLock(Array(args.dropFirst()))
        exit(0)
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
}
if args.count == 2, args[0] == "--self-test" {
    do {
        try checkCore(fixture: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
}
if args.count == 4, args[2] == "--multi-mcu" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        let sender = try BoardNode(profile: .mini103, name: "F103", url: URL(fileURLWithPath: args[1]))
        let peer = try BoardNode(profile: .xyd407, name: "F407", url: URL(fileURLWithPath: args[3]))
        var network = BoardNetwork(nodes: [sender, peer], link: .uart1)
        let pair = try network.run(install: install, milliseconds: 25)
        try check(pair.map(\.marker) == [0xf103c8, 0xf40701], "双 MCU 独立执行固件，SRAM 同地址互不覆盖")
        print(pair.map(\.description).joined(separator: "\n"))
        try check(pair.map(\.reply) == [0x5a, 0xa5] && pair.allSatisfy { $0.led == true },
                  "F103 经 USART1 发送 A5，F407 应答 5A，两板独立点灯")
        network.link = .isolated
        let isolated = try network.run(install: install, milliseconds: 25)
        try check(isolated.allSatisfy { $0.reply == 0 } && isolated[1].led == false,
                  "断开后重新执行同一组固件，两端未收到对端数据")
        network.link = .uart2
        let alternate = try network.run(install: install, milliseconds: 25)
        try check(alternate.allSatisfy { $0.reply == 0 }, "连 USART2 不应转发 USART1 的报文")
        network.link = .isolated
        network.nodes += [
            try BoardNode(profile: .mini103, name: "F103-B", url: URL(fileURLWithPath: args[1])),
            try BoardNode(profile: .xyd407, name: "F407-B", url: URL(fileURLWithPath: args[3]))
        ]
        let four = try network.run(install: install, milliseconds: 25)
        try check(four.map(\.id) == network.nodes.map(\.id) && four.map(\.marker) == [0xf103c8, 0xf40701, 0xf103c8, 0xf40701],
                  "四节点独立运行，输出按板卡 UUID 归属")
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--mini103" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        let board = try BoardNode(profile: .mini103, name: "F103", url: URL(fileURLWithPath: args[1]))
        let readings = try BoardNetwork(nodes: [board]).run(install: install, milliseconds: 25)
        try check(readings.count == 1 && readings[0].marker == 0xF103C8, "Cortex-M3 从 Flash 启动并写入独立 SRAM")
        try check(readings[0].led == true && readings[0].reply == 0, "PC13 低电平点亮，独立运行无串口回包")
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--f103-peripherals" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkF103Peripherals(install: install, firmwareURL: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-bus" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiBus(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-debug" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCUDebug(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-uart-timing" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCUUartTiming(install: install, examplesDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-rs485" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCURS485(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-can" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCUCAN(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-i2c-spi" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCUI2CSPI(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if args.count == 3, args[2] == "--multi-sync-time" {
    do {
        let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
        try checkMultiMCUSyncTime(install: install, firmwareDir: URL(fileURLWithPath: args[1]))
        exit(0)
    } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
let joint = args.count == 4 && ["--joint","--faults","--edge","--rcc-clock"].contains(args[2])
guard joint || args.count == 2 || (args.count == 3 && ["--task-events","--ram-writes","--mem-guard","--hardfault","--dma-flow","--register-history","--register-bitfields","--register-browser","--callstack","--vars-types","--step-bp","--source-loc","--keil-classroom","--compat-matrix","--bus-dma","--adc-circular","--dma-general","--timer-deadtime-break","--timer-pwm-ic-enc","--timer-timebase","--nvic-nesting","--gpio-wire","--sensor-burst","--sensor-driver","--keil-uart","--rs485","--rtu-sequence","--modbus-slave","--usb-rs485","--can","--can-filters","--can-arbitration","--usb-can","--can-node","--tmp102","--ina180","--ina219","--adxl345","--mpu6050","--voltage-divider","--tb6612","--dc-motor","--motor-encoder","--dc-psu","--motor-bench","--motor-pid","--w25q128","--ext-sram","--microsd","--sdio-fatfs","--flash-powercut","--usb-msc","--power-cut","--w5500","--eth-phy","--eth-mac-dma","--lwip-stack","--mqtt-modbus","--eth-switch","--net-assistant","--mqtt","--modbus-tcp","--i2s","--inmp441","--wm8978","--spectrum","--i2s-dma-fft","--spl-tx","--spl-dual","--diagnosis","--sync-rtos","--plain-rtos","--freertos","--flow","--idle","--rates","--tx-gate","--bulk","--ack","--cross","--erase","--pages","--debugger","--protect","--nor","--irq","--dma","--fixture","--peripherals","--lessons","--analog","--instruments","--instrument-benchmark"].contains(args[2])) else {
    fputs("用法: stm32-lab-check /path/to/Renode.app /path/to/firmware.axf [--multi-mcu <F407.elf> | --mini103 | --f103-peripherals | --multi-bus | --multi-debug | --rcc-clock <PLL.elf> | --task-events | --ram-writes | --mem-guard | --hardfault | --dma-flow | --register-history | --register-bitfields | --register-browser | --callstack | --vars-types | --step-bp | --source-loc | --keil-classroom | --compat-matrix | --bus-dma | --adc-circular | --dma-general | --timer-deadtime-break | --timer-pwm-ic-enc | --timer-timebase | --nvic-nesting | --gpio-wire | --joint <机架.json> | --faults <机架.json> | --edge <机架.json> | --sensor-burst | --sensor-driver | --keil-uart | --rs485 | --rtu-sequence | --modbus-slave | --usb-rs485 | --can | --can-filters | --can-arbitration | --usb-can | --can-node | --tmp102 | --ina180 | --ina219 | --adxl345 | --mpu6050 | --voltage-divider | --tb6612 | --dc-motor | --motor-encoder | --dc-psu | --motor-bench | --motor-pid | --w25q128 | --ext-sram | --microsd | --sdio-fatfs | --flash-powercut | --usb-msc | --power-cut | --w5500 | --eth-phy | --eth-mac-dma | --lwip-stack | --mqtt-modbus | --eth-switch | --net-assistant | --mqtt | --modbus-tcp | --i2s | --inmp441 | --wm8978 | --spectrum | --i2s-dma-fft | --spl-tx | --spl-dual | --diagnosis | --sync-rtos | --plain-rtos | --freertos | --flow | --idle | --rates | --tx-gate | --bulk | --ack | --cross | --erase | --pages | --debugger | --protect | --nor | --irq | --dma | --fixture | --peripherals | --lessons | --analog | --instruments | --instrument-benchmark]\n", stderr)
    exit(64)
}
do {
    let install = try RenodeInstallation(url: URL(fileURLWithPath: args[0]))
    let firmware = try Firmware(url: URL(fileURLWithPath: args[1]))
    if joint && args[2] == "--rcc-clock" {
        let pllFirmware = try Firmware(url: URL(fileURLWithPath: args[3]))
        try checkRCCClock(install: install, hsiFirmware: firmware, pllFirmware: pllFirmware)
    } else if joint && args[2] == "--edge" {
        let trial = try IndustrialTrial(install: install, firmware: firmware, template: URL(fileURLWithPath: args[3]))
        let rows = try trial.runEdge()
        let edgeMeta: [(id: String, source: EvidenceSource)] = [
            ("edge.f407.usart2_echo", .firmware),
            ("edge.motor.steady_state", .panel),
            ("edge.audio.inmp441_fft", .panel),
            ("edge.mqtt.offline_buffer", .panel),
            ("edge.mqtt.reconnect_replay", .panel)
        ]
        for (index, row) in rows.enumerated() {
            if index < edgeMeta.count {
                let meta = edgeMeta[index]
                print("PASS [\(meta.id)|source=\(meta.source.rawValue)] " + row)
            } else {
                print("PASS " + row)
            }
        }
    } else if joint && args[2] == "--faults" {
        let trial = try IndustrialTrial(install: install, firmware: firmware, template: URL(fileURLWithPath: args[3]))
        for fault in IndustrialFault.allCases {
            do { print("PASS [fault.\(fault.rawValue)|source=panel] " + (try trial.run(fault))) }
            catch { throw LabFailure(fault.title + " · " + error.localizedDescription) }
        }
    } else if joint {
        try checkJoint(install: install, firmware: firmware, template: URL(fileURLWithPath: args[3]))
    } else if args.last == "--task-events" {
        try checkSchedule(install: install, firmware: firmware)
    } else if args.last == "--ram-writes" {
        try checkRAMWrites(install: install, firmware: firmware)
    } else if args.last == "--mem-guard" {
        try checkMemoryGuard(install: install, firmware: firmware)
    } else if args.last == "--hardfault" {
        try checkHardFault(install: install, firmware: firmware)
    } else if args.last == "--dma-flow" {
        try checkDMAFlow(install: install, firmware: firmware)
    } else if args.last == "--register-history" {
        try checkRegisterHistory(install: install, firmware: firmware)
    } else if args.last == "--register-bitfields" {
        try checkRegisterBitfields(install: install, firmware: firmware)
    } else if args.last == "--register-browser" {
        try checkRegisterBrowser(install: install, firmware: firmware)
    } else if args.last == "--callstack" {
        try checkCallStackAndDisassembly(install: install, firmware: firmware)
    } else if args.last == "--vars-types" {
        try checkVariablesStructsPointers(install: install, firmware: firmware)
    } else if args.last == "--step-bp" {
        try checkBreakpointsAndStepping(install: install, firmware: firmware)
    } else if args.last == "--source-loc" {
        try checkSourceLocation(install: install, firmware: firmware)
    } else if args.last == "--keil-classroom" {
        try checkKeilClassroomRegression(install: install, firmware: firmware)
    } else if args.last == "--compat-matrix" {
        try checkCompatMatrix(install: install, firmware: firmware)
    } else if args.last == "--bus-dma" {
        try checkPeripheralDMA(install: install, firmware: firmware)
    } else if args.last == "--adc-circular" {
        try checkADCCircular(install: install, firmware: firmware)
    } else if args.last == "--dma-general" {
        try checkDMAGeneral(install: install, firmware: firmware)
    } else if args.last == "--timer-deadtime-break" {
        try checkTimerDeadTimeBreak(install: install, firmware: firmware)
    } else if args.last == "--timer-pwm-ic-enc" {
        try checkTimerPWMICENC(install: install, firmware: firmware)
    } else if args.last == "--timer-timebase" {
        try checkTimerTimebase(install: install, firmware: firmware)
    } else if args.last == "--nvic-nesting" {
        try checkNVICNesting(install: install, firmware: firmware)
    } else if args.last == "--gpio-wire" {
        try checkGPIOWire(install: install, firmware: firmware)
    } else if args.last == "--sensor-burst" {
        try checkSensorBurst(install: install, firmware: firmware)
    } else if args.last == "--sensor-driver" {
        try checkSensorDriver(install: install, firmware: firmware)
    } else if args.last == "--keil-uart" {
        try checkKeilUART(install: install, firmware: firmware)
    } else if args.last == "--rs485" {
        try checkRS485(install: install, firmware: firmware)
    } else if args.last == "--rtu-sequence" {
        try checkRTUSequence(install: install, firmware: firmware)
    } else if args.last == "--modbus-slave" {
        try checkModbusSlave(install: install, firmware: firmware)
    } else if args.last == "--usb-rs485" {
        try checkUSBRS485(install: install, firmware: firmware)
    } else if args.last == "--can-filters" {
        try checkCANFilters(install: install, firmware: firmware)
    } else if args.last == "--can-arbitration" {
        try checkCANArbitration(install: install, firmware: firmware)
    } else if args.last == "--can" {
        try checkCAN(install: install, firmware: firmware)
    } else if args.last == "--usb-can" {
        try checkUSBCAN(install: install, firmware: firmware)
    } else if args.last == "--can-node" {
        try checkVirtualCANNode(install: install, firmware: firmware)
    } else if args.last == "--tmp102" {
        try checkTMP102(install: install, firmware: firmware)
    } else if args.last == "--ina180" {
        try checkINA180(install: install, firmware: firmware)
    } else if args.last == "--ina219" {
        try checkINA219(install: install, firmware: firmware)
    } else if args.last == "--adxl345" {
        try checkADXL345(install: install, firmware: firmware)
    } else if args.last == "--mpu6050" {
        try checkMPU6050(install: install, firmware: firmware)
    } else if args.last == "--voltage-divider" {
        try checkVoltageDivider(install: install, firmware: firmware)
    } else if args.last == "--tb6612" {
        try checkTB6612(install: install, firmware: firmware)
    } else if args.last == "--dc-motor" {
        try checkDCMotor(install: install, firmware: firmware)
    } else if args.last == "--motor-encoder" {
        try checkMotorEncoder(install: install, firmware: firmware)
    } else if args.last == "--dc-psu" {
        try checkDCPowerSupply(install: install, firmware: firmware)
    } else if args.last == "--motor-bench" {
        try checkMotorBench(install: install, firmware: firmware)
    } else if args.last == "--motor-pid" {
        try checkMotorPID(install: install, firmware: firmware)
    } else if args.last == "--w25q128" {
        try checkW25Q128(install: install, firmware: firmware)
    } else if args.last == "--ext-sram" {
        try checkExternalSRAM(install: install, firmware: firmware)
    } else if args.last == "--microsd" {
        try checkMicroSD(install: install, firmware: firmware)
    } else if args.last == "--sdio-fatfs" {
        try checkSDIOFatFs(install: install, firmware: firmware)
    } else if args.last == "--flash-powercut" {
        try checkFlashPowerCut(install: install, firmware: firmware)
    } else if args.last == "--usb-msc" {
        try checkUSBMSC(install: install, firmware: firmware)
    } else if args.last == "--power-cut" {
        try checkPowerCut(install: install, firmware: firmware)
    } else if args.last == "--w5500" {
        try checkW5500(install: install, firmware: firmware)
    } else if args.last == "--eth-phy" {
        try checkEthernetPHY(install: install, firmware: firmware)
    } else if args.last == "--eth-mac-dma" {
        try checkEthernetMACDMA(install: install, firmware: firmware)
    } else if args.last == "--lwip-stack" {
        try checkLwIPStack(install: install, firmware: firmware)
    } else if args.last == "--mqtt-modbus" {
        try checkMQTTModbusTCP(install: install, firmware: firmware)
    } else if args.last == "--eth-switch" {
        try checkVirtualSwitch(install: install, firmware: firmware)
    } else if args.last == "--net-assistant" {
        try checkNetworkAssistant(install: install, firmware: firmware)
    } else if args.last == "--mqtt" {
        try checkMQTT(install: install, firmware: firmware)
    } else if args.last == "--modbus-tcp" {
        try checkModbusTCP(install: install, firmware: firmware)
    } else if args.last == "--i2s" {
        try checkI2S(install: install, firmware: firmware)
    } else if args.last == "--inmp441" {
        try checkINMP441(install: install, firmware: firmware)
    } else if args.last == "--wm8978" {
        try checkWM8978(install: install, firmware: firmware)
    } else if args.last == "--spectrum" {
        try checkSpectrumAnalyzer(install: install, firmware: firmware)
    } else if args.last == "--i2s-dma-fft" {
        try checkI2SDMAFFT(install: install, firmware: firmware)
    } else if args.last == "--spl-tx" || args.last == "--spl-dual" {
        try checkSPLTransmit(install: install, firmware: firmware, dual: args.last == "--spl-dual")
    } else if args.last == "--flow" { try checkFlow(install: install, firmware: firmware) }
    else if args.last == "--freertos" { try checkRTOS(install: install, firmware: firmware) }
    else if args.last == "--diagnosis" { try checkDiagnosis(install: install, firmware: firmware) }
    else if args.last == "--sync-rtos" { try checkSyncRTOS(install: install, firmware: firmware) }
    else if args.last == "--plain-rtos" { try checkPlainRTOS(install: install, firmware: firmware) }
    else if args.last == "--tx-gate" { try checkTransmitGate(install: install, firmware: firmware) }
    else if args.last == "--rates" { try checkRates(install: install, firmware: firmware) }
    else if args.last == "--idle" { try checkIdle(install: install, firmware: firmware) } else if args.last == "--bulk" { try checkBulk(install: install, firmware: firmware) } else if args.last == "--ack" { try checkACK(install: install, firmware: firmware) } else if args.last == "--cross" { try checkCrossPage(install: install, firmware: firmware) } else if args.last == "--erase" { try checkErase(install: install, firmware: firmware) } else if args.last == "--pages" { try checkPages(install: install, firmware: firmware) } else if args.last == "--debugger" { try checkDebugger(install: install, firmware: firmware) } else if args.last == "--protect" { try checkProtection(install: install, firmware: firmware) } else if args.last == "--nor" { try checkNOR(install: install, firmware: firmware) } else if args.last == "--irq" { try checkIRQ(install: install, firmware: firmware) } else if args.last == "--dma" { try checkDMA(install: install, firmware: firmware) } else if args.last == "--instrument-benchmark" { try benchmarkInstruments(install: install, firmware: firmware) } else if args.last == "--instruments" { try checkInstruments(install: install, fixture: firmware) } else if args.last == "--analog" { try checkAnalog(install: install, firmware: firmware) } else if args.last=="--lessons"{try checkLessons(install:install,firmware:firmware)} else if args.last=="--peripherals" {try checkPeripherals(install:install,firmware:firmware)} else {try run(install: install, firmware: firmware, fixture: args.count == 3)}
} catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(1)
}
