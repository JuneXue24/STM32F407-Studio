import Foundation

public enum WiringValidator {
    private static let analogExclusions: Set<String> = [
        "PA5", "PA6", "PA7", "PB0", "PB1", "PB6", "PB7", "PB14", "PB15", "PC13",
        "PD4", "PD5", "PD7", "PD11", "PE5", "PE6"
    ]

    public static func validate(_ group: [ModuleSpec]) throws -> [ModuleSpec] {
        guard Set(group.map(\.id)).count == group.count else { throw LabFailure("模块 ID 重复，请检查配置。") }
        let result = try group.map { original -> ModuleSpec in
            var m = original
            m.name = m.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...80).contains(m.name.count) else { throw LabFailure("模块名称需要 1–80 个字符。") }
            if let kind = m.kind.lesson {
                let cfg = try (m.lesson ?? LessonConfiguration(kind)).checked(for: kind)
                if m.enabled, kind.isAnalog, let pin = cfg.wiringPins.first(where: analogExclusions.contains) {
                    throw LabFailure("\(pin) 已连接板载存储或显示电路。")
                }
                m.lesson = cfg
            } else if m.kind == .rotaryEncoder {
                m.encoder = try (m.encoder ?? EncoderConfiguration()).checked()
            } else if m.kind == .rs485 {
                let checked = try (m.rs485 ?? RS485Configuration()).checked()
                m.rs485 = checked
                m.uart = checked.uart
            } else if m.kind == .modbusTempHumidity {
                let checked = try (m.modbusSlave ?? ModbusSlaveConfiguration()).checked()
                m.modbusSlave = checked
                m.uart = checked.uart
                m.address = checked.slaveAddress
            } else if m.kind == .usbRS485 {
                let checked = try (m.usbRS485 ?? USBRS485Configuration()).checked()
                m.usbRS485 = checked
                m.uart = checked.uart
            } else if m.kind == .canTransceiver {
                let checked = try (m.can ?? CANConfiguration()).checked()
                m.can = checked
            } else if m.kind == .usbCAN {
                let checked = try (m.usbCAN ?? USBCANConfiguration()).checked()
                m.usbCAN = checked
            } else if m.kind == .virtualCANNode {
                let checked = try (m.canNode ?? VirtualCANNodeConfiguration()).checked()
                m.canNode = checked
            } else if m.kind == .tmp102 {
                let checked = try (m.tmp102 ?? TMP102Configuration()).checked()
                m.tmp102 = checked
                m.address = checked.address
            } else if m.kind == .ina180 {
                let checked = try (m.ina180 ?? INA180Configuration()).checked()
                if m.enabled, analogExclusions.contains(checked.outputPin) {
                    throw LabFailure("\(checked.outputPin) 已连接板载存储或显示电路。")
                }
                m.ina180 = checked
                m.pin = checked.outputPin
            } else if m.kind == .ina219 {
                let checked = try (m.ina219 ?? INA219Configuration()).checked()
                m.ina219 = checked
                m.address = checked.address
            } else if m.kind == .adxl345 {
                let checked = try (m.adxl345 ?? ADXL345Configuration()).checked()
                m.adxl345 = checked
                m.address = checked.address
            } else if m.kind == .mpu6050 {
                let checked = try (m.mpu6050 ?? MPU6050Configuration()).checked()
                m.mpu6050 = checked
                m.address = checked.address
            } else if m.kind == .voltageDivider {
                let checked = try (m.voltageDivider ?? VoltageDividerConfiguration()).checked()
                if m.enabled, analogExclusions.contains(checked.outputPin) {
                    throw LabFailure("\(checked.outputPin) 已连接板载存储或显示电路。")
                }
                m.voltageDivider = checked
                m.pin = checked.outputPin
            } else if m.kind == .tb6612fng {
                let checked = try (m.tb6612 ?? TB6612Configuration()).checked()
                m.tb6612 = checked
                m.pin = checked.pwmaPin
            } else if m.kind == .dcGearedMotor {
                let checked = try (m.dcMotor ?? DCMotorConfiguration()).checked()
                m.dcMotor = checked
            } else if m.kind == .motorEncoder {
                let checked = try (m.motorEncoder ?? MotorEncoderConfiguration()).checked()
                m.motorEncoder = checked
                m.pin = checked.pinA
            } else if m.kind == .dcPowerSupply {
                let checked = try (m.dcPowerSupply ?? DCPowerSupplyConfiguration()).checked()
                m.dcPowerSupply = checked
            } else if m.kind == .motorBench {
                let checked = try (m.motorBench ?? MotorBenchConfiguration()).checked()
                m.motorBench = checked
            } else if m.kind == .externalSRAM {
                let checked = try (m.externalSRAM ?? ExternalSRAMConfiguration()).checked()
                m.externalSRAM = checked
            } else if m.kind == .usbFlashDrive {
                let checked = try (m.usbFlashDrive ?? USBFlashDriveConfiguration()).checked()
                m.usbFlashDrive = checked
            } else if m.kind == .powerCutController {
                let checked = try (m.powerCut ?? PowerCutConfiguration()).checked()
                m.powerCut = checked
                if !checked.pvdPin.isEmpty { m.pin = checked.pvdPin }
            } else if m.kind == .w5500 {
                let checked = try (m.w5500 ?? W5500Configuration()).checked()
                m.w5500 = checked
                m.pin = checked.csPin
            } else if m.kind == .ethernetPHY {
                let checked = try (m.ethernetPHY ?? EthernetPHYConfiguration()).checked()
                m.ethernetPHY = checked
                if !checked.resetPin.isEmpty { m.pin = checked.resetPin }
            } else if m.kind == .virtualSwitch {
                let checked = try (m.virtualSwitch ?? VirtualSwitchConfiguration()).checked()
                m.virtualSwitch = checked
            } else if m.kind == .networkAssistant {
                let checked = try (m.networkAssistant ?? NetworkAssistantConfiguration()).checked()
                m.networkAssistant = checked
            } else if m.kind == .mqttLab {
                let checked = try (m.mqttLab ?? MQTTConfiguration()).checked()
                m.mqttLab = checked
            } else if m.kind == .modbusTCP {
                let checked = try (m.modbusTCP ?? ModbusTCPConfiguration()).checked()
                m.modbusTCP = checked
            } else if m.kind == .i2sController {
                let checked = try (m.i2sController ?? I2SConfiguration()).checked()
                m.i2sController = checked
                m.pin = checked.wsPin
            } else if m.kind == .inmp441 {
                let checked = try (m.inmp441 ?? INMP441Configuration()).checked()
                m.inmp441 = checked
            } else if m.kind == .wm8978 {
                let checked = try (m.wm8978 ?? WM8978Configuration()).checked()
                m.wm8978 = checked
                m.address = checked.i2cAddress
            } else if m.kind == .spectrumAnalyzer {
                let checked = try (m.spectrumAnalyzer ?? SpectrumAnalyzerConfiguration()).checked()
                m.spectrumAnalyzer = checked
            } else if m.kind.isGPIO {
                guard let pin = Pin(m.pin) else { throw LabFailure("\(m.name) 的 GPIO 无效，例如 PD4。") }
                m.pin = pin.description
            } else if m.kind == .i2c && !(8...119).contains(m.address) {
                throw LabFailure("I²C 地址须在 0x08–0x77 之间。")
            } else if m.kind == .uart && !(1...2).contains(m.uart) {
                throw LabFailure("仅支持 USART1 和 USART2。")
            }
            return m
        }
        var rs485Ports = [Int: String]()
        for m in result where m.enabled && m.kind == .rs485 {
            let port = m.rs485?.uart ?? m.uart
            if let existing = rs485Ports[port] {
                throw LabFailure("USART\(port) 已接入 RS485 收发器（\(existing)），请更换串口通道或先断开其中一个。")
            }
            rs485Ports[port] = m.name
        }
        var slaveAddrs = [Int: [Int: String]]()
        for m in result where m.enabled && m.kind == .modbusTempHumidity {
            let cfg = m.modbusSlave ?? ModbusSlaveConfiguration()
            guard rs485Ports[cfg.uart] != nil else {
                throw LabFailure("\(m.name) 需先在 USART\(cfg.uart) 接入已启用的 RS485 收发器（MAX3485 / SP3485）。")
            }
            if let existing = slaveAddrs[cfg.uart]?[cfg.slaveAddress] {
                throw LabFailure("USART\(cfg.uart) RS485 总线上从站地址 \(cfg.slaveAddress) 冲突（\(existing) 与 \(m.name)）。")
            }
            slaveAddrs[cfg.uart, default: [:]][cfg.slaveAddress] = m.name
        }
        var usbMasters = [Int: String]()
        for m in result where m.enabled && m.kind == .usbRS485 {
            let cfg = m.usbRS485 ?? USBRS485Configuration()
            guard rs485Ports[cfg.uart] != nil else {
                throw LabFailure("\(m.name) 需先在 USART\(cfg.uart) 接入已启用的 RS485 收发器（MAX3485 / SP3485）。")
            }
            if let existing = usbMasters[cfg.uart] {
                throw LabFailure("USART\(cfg.uart) RS485 总线已接入 USB-RS485 虚拟主站（\(existing)），请勿重复接入。")
            }
            usbMasters[cfg.uart] = m.name
        }
        var canControllers = [Int: String]()
        var activeCANBuses = Set<String>()
        for m in result where m.enabled && m.kind == .canTransceiver {
            let cfg = m.can ?? CANConfiguration()
            if let existing = canControllers[cfg.controller] {
                throw LabFailure("CAN\(cfg.controller) 已接入收发器（\(existing)），请改用另一路 CAN 或先断开其中一个。")
            }
            canControllers[cfg.controller] = m.name
            activeCANBuses.insert(cfg.busName)
        }
        var usbCANBuses = [String: String]()
        for m in result where m.enabled && m.kind == .usbCAN {
            let cfg = m.usbCAN ?? USBCANConfiguration()
            guard activeCANBuses.contains(cfg.busName) else {
                throw LabFailure("\(m.name) 需先在虚拟总线「\(cfg.busName)」上接入已启用的 CAN 收发器（CAN1 或 CAN2）。")
            }
            if let existing = usbCANBuses[cfg.busName] {
                throw LabFailure("虚拟 CAN 总线「\(cfg.busName)」已接入 USB-CAN 分析仪（\(existing)），请勿重复接入。")
            }
            usbCANBuses[cfg.busName] = m.name
        }
        var canNodeNames = [String: [String: String]]()
        for m in result where m.enabled && m.kind == .virtualCANNode {
            let cfg = m.canNode ?? VirtualCANNodeConfiguration()
            guard activeCANBuses.contains(cfg.busName) else {
                throw LabFailure("\(m.name) 需先在虚拟总线「\(cfg.busName)」上接入已启用的 CAN 收发器（CAN1 或 CAN2）。")
            }
            if let existing = canNodeNames[cfg.busName]?[cfg.nodeName] {
                throw LabFailure("虚拟 CAN 总线「\(cfg.busName)」上节点名称「\(cfg.nodeName)」冲突（\(existing) 与 \(m.name)）。")
            }
            canNodeNames[cfg.busName, default: [:]][cfg.nodeName] = m.name
        }
        var i2c2Addresses = [Int: String]()
        for m in result where m.enabled && (m.kind == .i2c || m.kind == .tmp102 || m.kind == .ina219 || m.kind == .adxl345 || m.kind == .mpu6050 || m.kind == .wm8978) {
            let addr = m.kind == .tmp102 ? (m.tmp102?.address ?? m.address)
                : m.kind == .ina219 ? (m.ina219?.address ?? m.address)
                : m.kind == .adxl345 ? (m.adxl345?.address ?? m.address)
                : m.kind == .mpu6050 ? (m.mpu6050?.address ?? m.address)
                : m.kind == .wm8978 ? (m.wm8978?.i2cAddress ?? 0x1A) : m.address
            if let existing = i2c2Addresses[addr] {
                throw LabFailure(String(format: "I²C2 总线 7 位地址 0x%02X 冲突（%@ 与 %@）。", addr, existing, m.name))
            }
            i2c2Addresses[addr] = m.name
        }
        let hasTB6612 = result.contains { $0.enabled && $0.kind == .tb6612fng }
        var dcMotorChannels = [DCMotorChannel: String]()
        for m in result where m.enabled && m.kind == .dcGearedMotor {
            guard hasTB6612 else {
                throw LabFailure("\(m.name) 需先接入已启用的 TB6612FNG 双路电机驱动器。")
            }
            let ch = m.dcMotor?.channel ?? .channelA
            if let existing = dcMotorChannels[ch] {
                throw LabFailure("TB6612FNG \(ch.shortLabel) 已挂载电机（\(existing)），请改用另一通道或先断开其中一个。")
            }
            dcMotorChannels[ch] = m.name
        }
        var motorEncoderChannels = [DCMotorChannel: String]()
        for m in result where m.enabled && m.kind == .motorEncoder {
            let ch = m.motorEncoder?.channel ?? .channelA
            guard dcMotorChannels[ch] != nil else {
                throw LabFailure("\(m.name) 需先在 \(ch.shortLabel) 接入已启用的直流减速电机。")
            }
            if let existing = motorEncoderChannels[ch] {
                throw LabFailure("\(ch.shortLabel) 直流减速电机已挂载编码器/霍尔传感器（\(existing)），请勿重复接入。")
            }
            motorEncoderChannels[ch] = m.name
        }
        var activePSU: String?
        for m in result where m.enabled && m.kind == .dcPowerSupply {
            if let existing = activePSU {
                throw LabFailure("实验台已接入可调直流电源（\(existing)），请勿重复接入多台主电源。")
            }
            activePSU = m.name
        }
        var motorBenchChannels = [DCMotorChannel: String]()
        for m in result where m.enabled && m.kind == .motorBench {
            let ch = m.motorBench?.channel ?? .channelA
            guard dcMotorChannels[ch] != nil else {
                throw LabFailure("\(m.name) 需先在 \(ch.shortLabel) 接入已启用的直流减速电机。")
            }
            if let existing = motorBenchChannels[ch] {
                throw LabFailure("\(ch.shortLabel) 已挂载电机综合实验台（\(existing)），请勿重复接入。")
            }
            motorBenchChannels[ch] = m.name
        }
        var fsmcSubbanks = [FSMCBank1Subbank: String]()
        for m in result where m.enabled && m.kind == .externalSRAM {
            let bank = m.externalSRAM?.subbank ?? .ne3
            if let existing = fsmcSubbanks[bank] {
                throw LabFailure("FSMC Bank1 \(bank.shortLabel) (\(bank.baseAddressHex)) 已挂载外部 SRAM（\(existing)），请更换片选区间或先断开其中一个。")
            }
            fsmcSubbanks[bank] = m.name
        }
        var activeUSBFlashDrive: String?
        for m in result where m.enabled && m.kind == .usbFlashDrive {
            if let existing = activeUSBFlashDrive {
                throw LabFailure("板载 USB OTG_FS (J7) 已接入 USB U 盘（\(existing)），请勿同时接入多个 U 盘。")
            }
            activeUSBFlashDrive = m.name
        }
        var activePowerCut: String?
        for m in result where m.enabled && m.kind == .powerCutController {
            if let existing = activePowerCut {
                throw LabFailure("实验台已接入可控断电装置（\(existing)），请勿重复接入多台断电控制器。")
            }
            activePowerCut = m.name
        }
        var activeW5500: String?
        for m in result where m.enabled && m.kind == .w5500 {
            if let existing = activeW5500 {
                throw LabFailure("SPI2 总线已接入 W5500 以太网控制器（\(existing)），请勿重复接入。")
            }
            activeW5500 = m.name
        }
        var activeEthPHY: String?
        for m in result where m.enabled && m.kind == .ethernetPHY {
            if let existing = activeEthPHY {
                throw LabFailure("STM32F407 原生 ETH MAC (0x40028000) 已接入以太网 PHY（\(existing)），请勿重复接入。")
            }
            activeEthPHY = m.name
        }
        var activeVirtualSwitch: String?
        for m in result where m.enabled && m.kind == .virtualSwitch {
            if let existing = activeVirtualSwitch {
                throw LabFailure("实验台已接入虚拟以太网交换机（\(existing)），请勿重复接入多台交换机。")
            }
            activeVirtualSwitch = m.name
        }
        var activeNetworkAssistant: String?
        for m in result where m.enabled && m.kind == .networkAssistant {
            if let existing = activeNetworkAssistant {
                throw LabFailure("实验台已接入网络调试助手（\(existing)），请勿重复接入多个实例。")
            }
            activeNetworkAssistant = m.name
        }
        var activeMQTTLab: String?
        for m in result where m.enabled && m.kind == .mqttLab {
            if let existing = activeMQTTLab {
                throw LabFailure("实验台已接入 MQTT 实验环境（\(existing)），请勿重复接入多个实例。")
            }
            activeMQTTLab = m.name
        }
        var activeModbusTCP: String?
        for m in result where m.enabled && m.kind == .modbusTCP {
            if let existing = activeModbusTCP {
                throw LabFailure("实验台已接入 Modbus TCP 工业联调设备（\(existing)），请勿重复接入多个实例。")
            }
            activeModbusTCP = m.name
        }
        var i2sBuses = [I2SBus: String]()
        for m in result where m.enabled && m.kind == .i2sController {
            let bus = m.i2sController?.bus ?? .i2s3
            if let existing = i2sBuses[bus] {
                throw LabFailure("\(bus.shortLabel) 已接入音频控制器（\(existing)），请切换另一路 I²S 或先断开其中一个。")
            }
            i2sBuses[bus] = m.name
        }
        var inmp441Slots = [String: String]()
        for m in result where m.enabled && m.kind == .inmp441 {
            let cfg = m.inmp441 ?? INMP441Configuration()
            guard i2sBuses[cfg.bus] != nil else {
                throw LabFailure("\(m.name) 需先在 \(cfg.bus.shortLabel) 接入已启用的 I²S 音频控制器。")
            }
            let slotKey = "\(cfg.bus.rawValue)_\(cfg.channel.rawValue)"
            if let existing = inmp441Slots[slotKey] {
                throw LabFailure("\(cfg.bus.shortLabel) 的\(cfg.channel.shortLabel)已挂载 INMP441 麦克风（\(existing)），立体声双麦请将第二颗 L/R 设为另一声道。")
            }
            inmp441Slots[slotKey] = m.name
        }
        for m in result where m.enabled && m.kind == .wm8978 {
            let cfg = m.wm8978 ?? WM8978Configuration()
            guard i2sBuses[cfg.bus] != nil else {
                throw LabFailure("\(m.name) 需先在 \(cfg.bus.shortLabel) 接入已启用的 I²S 音频控制器。")
            }
        }
        var activeSpectrum: String?
        for m in result where m.enabled && m.kind == .spectrumAnalyzer {
            if let existing = activeSpectrum {
                throw LabFailure("实验台已接入频谱分析仪（\(existing)），请勿重复接入多个实例。")
            }
            activeSpectrum = m.name
        }
        let registry = PinRegistry(result)
        for pin in registry.owners.keys.sorted(by: { $0.description < $1.description }) {
            let uses = registry.owners[pin, default: []].filter { !$0.passive }
            let isSharedI2C2 = (pin.description == "PB10" || pin.description == "PB11")
                && uses.allSatisfy { $0.role == .busSignal && ($0.signal == "SCL" || $0.signal == "SDA") }
            if uses.count > 1 && !isSharedI2C2 {
                let names = uses.map { "\($0.owner) · \($0.signal)" }.joined(separator: "、")
                throw LabFailure("\(pin) 接线冲突：\(names)。请换脚或先断开其中一个模块。")
            }
        }
        return result
    }
}
