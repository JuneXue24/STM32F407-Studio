import Foundation

public struct ModuleSpec: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var kind: ModuleKind
    public var pin = "PA4"
    public var activeHigh = true
    public var address = 72
    public var uart = 2
    public var enabled = true
    public var notes = ""
    public var lesson: LessonConfiguration?
    public var initialActive = false
    public var encoder: EncoderConfiguration?
    public var rs485: RS485Configuration?
    public var modbusSlave: ModbusSlaveConfiguration?
    public var usbRS485: USBRS485Configuration?
    public var can: CANConfiguration?
    public var usbCAN: USBCANConfiguration?
    public var canNode: VirtualCANNodeConfiguration?
    public var tmp102: TMP102Configuration?
    public var ina180: INA180Configuration?
    public var ina219: INA219Configuration?
    public var adxl345: ADXL345Configuration?
    public var mpu6050: MPU6050Configuration?
    public var voltageDivider: VoltageDividerConfiguration?
    public var tb6612: TB6612Configuration?
    public var dcMotor: DCMotorConfiguration?
    public var motorEncoder: MotorEncoderConfiguration?
    public var dcPowerSupply: DCPowerSupplyConfiguration?
    public var motorBench: MotorBenchConfiguration?
    public var externalSRAM: ExternalSRAMConfiguration?
    public var usbFlashDrive: USBFlashDriveConfiguration?
    public var powerCut: PowerCutConfiguration?
    public var w5500: W5500Configuration?
    public var ethernetPHY: EthernetPHYConfiguration?
    public var virtualSwitch: VirtualSwitchConfiguration?
    public var networkAssistant: NetworkAssistantConfiguration?
    public var mqttLab: MQTTConfiguration?
    public var modbusTCP: ModbusTCPConfiguration?
    public var i2sController: I2SConfiguration?
    public var inmp441: INMP441Configuration?
    public var wm8978: WM8978Configuration?
    public var spectrumAnalyzer: SpectrumAnalyzerConfiguration?
    enum CodingKeys: String, CodingKey { case name,kind,pin,activeHigh,address,uart,enabled,id,notes,lesson,initialActive,encoder,rs485,modbusSlave,usbRS485,can,usbCAN,canNode,tmp102,ina180,ina219,adxl345,mpu6050,voltageDivider,tb6612,dcMotor,motorEncoder,dcPowerSupply,motorBench,externalSRAM,usbFlashDrive,powerCut,w5500,ethernetPHY,virtualSwitch,networkAssistant,mqttLab,modbusTCP,i2sController,inmp441,wm8978,spectrumAnalyzer }
    public static func template(_ kind: ModuleKind) -> Self {
        let names: [ModuleKind: String] = [.servo: "SG90 舵机", .digitalInput: "门磁开关",
            .digitalOutput: "外接指示灯", .i2c: "I²C 传感器", .spi: "SPI 从机", .uart: "Wi-Fi 串口终端",
            .rs485: "MAX3485 收发器", .modbusTempHumidity: "RS485 温湿度变送器", .usbRS485: "USB-RS485 虚拟主站",
            .canTransceiver: "TJA1050 CAN 收发器", .usbCAN: "USB-CAN 总线分析仪",
            .virtualCANNode: "虚拟 CAN 节点", .tmp102: "TMP102 温度传感器", .ina180: "INA180 电流检测放大器", .ina219: "INA219 功率检测传感器", .adxl345: "ADXL345 三轴加速度计", .mpu6050: "MPU6050 六轴运动传感器", .voltageDivider: "电压分压模块", .tb6612fng: "TB6612FNG 双路电机驱动", .dcGearedMotor: "GA25-370 直流减速电机", .motorEncoder: "AB 相编码器 / 霍尔传感器", .dcPowerSupply: "可调直流实验电源", .motorBench: "电机综合实验台", .externalSRAM: "IS62WV51216 外部 SRAM", .usbFlashDrive: "USB U 盘 (MSC)", .powerCutController: "可控断电装置", .w5500: "W5500 以太网控制器", .ethernetPHY: "LAN8720A 以太网 PHY", .virtualSwitch: "虚拟以太网交换机", .networkAssistant: "TCP/UDP 网络调试助手", .mqttLab: "MQTT 3.1.1 实验环境", .modbusTCP: "Modbus TCP 工业联调", .i2sController: "I²S 音频控制器", .inmp441: "INMP441 数字麦克风", .wm8978: "WM8978 音频编解码器", .spectrumAnalyzer: "FFT 频谱分析仪"]
        let pins: [ModuleKind: String] = [.flameSensor: "PD4", .infraredSensor: "PD2", .digitalOutput: "PC4", .voltageDivider: "PA1", .tb6612fng: "PD12", .motorEncoder: "PB8"]
        return Self(name: names[kind] ?? kind.title, kind: kind, pin: pins[kind] ?? "PA4",
                    activeHigh: kind != .flameSensor && kind != .infraredSensor,
                    lesson: kind.lesson.map(LessonConfiguration.init),
                    encoder: kind == .rotaryEncoder ? EncoderConfiguration() : nil,
                    rs485: kind == .rs485 ? RS485Configuration() : nil,
                    modbusSlave: kind == .modbusTempHumidity ? ModbusSlaveConfiguration() : nil,
                    usbRS485: kind == .usbRS485 ? USBRS485Configuration() : nil,
                    can: kind == .canTransceiver ? CANConfiguration() : nil,
                    usbCAN: kind == .usbCAN ? USBCANConfiguration() : nil,
                    canNode: kind == .virtualCANNode ? VirtualCANNodeConfiguration() : nil,
                    tmp102: kind == .tmp102 ? TMP102Configuration() : nil,
                    ina180: kind == .ina180 ? INA180Configuration() : nil,
                    ina219: kind == .ina219 ? INA219Configuration() : nil,
                    adxl345: kind == .adxl345 ? ADXL345Configuration() : nil,
                    mpu6050: kind == .mpu6050 ? MPU6050Configuration() : nil,
                    voltageDivider: kind == .voltageDivider ? VoltageDividerConfiguration() : nil,
                    tb6612: kind == .tb6612fng ? TB6612Configuration() : nil,
                    dcMotor: kind == .dcGearedMotor ? DCMotorConfiguration() : nil,
                    motorEncoder: kind == .motorEncoder ? MotorEncoderConfiguration() : nil,
                    dcPowerSupply: kind == .dcPowerSupply ? DCPowerSupplyConfiguration() : nil,
                    motorBench: kind == .motorBench ? MotorBenchConfiguration() : nil,
                    externalSRAM: kind == .externalSRAM ? ExternalSRAMConfiguration() : nil,
                    usbFlashDrive: kind == .usbFlashDrive ? USBFlashDriveConfiguration() : nil,
                    powerCut: kind == .powerCutController ? PowerCutConfiguration() : nil,
                    w5500: kind == .w5500 ? W5500Configuration() : nil,
                    ethernetPHY: kind == .ethernetPHY ? EthernetPHYConfiguration() : nil,
                    virtualSwitch: kind == .virtualSwitch ? VirtualSwitchConfiguration() : nil,
                    networkAssistant: kind == .networkAssistant ? NetworkAssistantConfiguration() : nil,
                    mqttLab: kind == .mqttLab ? MQTTConfiguration() : nil,
                    modbusTCP: kind == .modbusTCP ? ModbusTCPConfiguration() : nil,
                    i2sController: kind == .i2sController ? I2SConfiguration() : nil,
                    inmp441: kind == .inmp441 ? INMP441Configuration() : nil,
                    wm8978: kind == .wm8978 ? WM8978Configuration() : nil,
                    spectrumAnalyzer: kind == .spectrumAnalyzer ? SpectrumAnalyzerConfiguration() : nil)
    }
    public var wiring: String {
        switch kind {
        case .photoresistor, .mq2:
            guard let config = lesson, let pin = config.pins.first.flatMap(Pin.init),
                  let channel = LessonConfiguration.adc1Channel(for: pin) else { return "ADC1" }
            let analog = "AO \(pin) · ADC1_IN\(channel)"
            return config.digitalPin.isEmpty ? analog : analog + " · DO \(config.digitalPin)"
        case .ultrasonic,.rgb,.servo:
            let labels=kind == .ultrasonic ? ["TRIG","ECHO"] : kind == .rgb ? ["R","G","B"]:["PWM"]
            return zip(labels,lesson?.pins ?? []).map{ $0+" "+$1 }.joined(separator:" · ")
        case .rotaryEncoder:
            let e = encoder ?? EncoderConfiguration()
            return "CLK \(e.clockPin) · DT \(e.dataPin) · SW \(e.switchPin) · \(e.dwellMS) ms"
        case .flameSensor, .infraredSensor, .digitalInput, .digitalOutput: return "\(pin) · \(activeHigh ? "高":"低")电平有效"
        case .i2c: return String(format:"J11 · I²C2 · 0x%02X",address)
        case .spi: return "J12 · SPI2 · PB12 /CS"
        case .uart: return uart == 1 ? "J8 · USART1 · PA9 / PA10":"J10 / J9 · USART2 · PA2 / PA3"
        case .rs485:
            let r = rs485 ?? RS485Configuration()
            let bus = r.uart == 1 ? "USART1 (PA9/PA10)" : "USART2 (PA2/PA3)"
            let dir = r.sharedRe ? "DE+/RE \(r.dePin)" : "DE \(r.dePin) · /RE \(r.rePin)"
            return "\(r.chip.rawValue) · \(bus) · \(dir)" + (r.terminationEnabled ? " · 120 Ω" : "")
        case .modbusTempHumidity:
            let m = modbusSlave ?? ModbusSlaveConfiguration()
            return String(format: "RS485 (USART%d) · 从站 0x%02X · %.1f °C / %.1f%%RH",
                          m.uart, m.slaveAddress, Double(m.temperatureDeciC) / 10.0, Double(m.humidityDeciRH) / 10.0)
        case .usbRS485:
            let u = usbRS485 ?? USBRS485Configuration()
            return "RS485 (USART\(u.uart)) · \(u.baudRate) bps · 虚拟主站 · \(u.faultMode.title)"
        case .canTransceiver:
            let c = can ?? CANConfiguration()
            return "\(c.chip.rawValue) · CAN\(c.controller) (\(c.txPin)/\(c.rxPin)) · \(c.busName) · \(c.bitrateKbps) kbps" + (c.terminationEnabled ? " · 120 Ω" : "")
        case .usbCAN:
            let u = usbCAN ?? USBCANConfiguration()
            let modeText = u.listenOnly ? "只听监控" : "正常收发"
            let filterText = u.filterEnabled ? "过滤(\(u.filters.filter(\.enabled).count))" : "全通监控"
            return "USB-CAN · \(u.busName) · \(u.bitrateKbps) kbps · \(modeText) · \(filterText)"
        case .virtualCANNode:
            let n = canNode ?? VirtualCANNodeConfiguration()
            let idStr = n.extended ? String(format: "0x%08X", n.txId) : String(format: "0x%03X", n.txId)
            let periodStr = n.periodMS > 0 ? "周期 \(n.periodMS)ms" : "手动发帧"
            return "\(n.nodeName) · \(n.busName) · TX \(idStr) · \(periodStr)" + (n.autoRespond ? " · 自动应答" : "")
        case .tmp102:
            let t = tmp102 ?? TMP102Configuration()
            let base = String(format: "J11 · I²C2 · 0x%02X · %.1f °C (%.1f–%.1f °C)",
                              t.address, Double(t.temperatureDeciC) / 10.0,
                              Double(t.lowThresholdDeciC) / 10.0, Double(t.highThresholdDeciC) / 10.0)
            return t.alertPin.isEmpty ? base : base + " · ALERT \(t.alertPin)"
        case .ina180:
            let cfg = ina180 ?? INA180Configuration()
            let ch = Pin(cfg.outputPin).flatMap(LessonConfiguration.adc1Channel).map { "ADC1_IN\($0)" } ?? "ADC1"
            return "OUT \(cfg.outputPin) (\(ch)) · \(cfg.gain.title) · R_shunt \(cfg.shuntMilliOhm) mΩ"
        case .ina219:
            let cfg = ina219 ?? INA219Configuration()
            return String(format: "J11 · I²C2 · 0x%02X · %.2f V · %d mA · %d mΩ",
                          cfg.address, Double(cfg.busVoltageMV) / 1000.0, cfg.currentMA, cfg.shuntMilliOhm)
        case .adxl345:
            let cfg = adxl345 ?? ADXL345Configuration()
            let base = String(format: "J11 · I²C2 · 0x%02X · %@ · %@", cfg.address, cfg.range.title, cfg.fifoMode.title)
            return cfg.int1Pin.isEmpty ? base : base + " · INT1 \(cfg.int1Pin)"
        case .mpu6050:
            let cfg = mpu6050 ?? MPU6050Configuration()
            let base = String(format: "J11 · I²C2 · 0x%02X · %@ / %@", cfg.address, cfg.accelRange.title, cfg.gyroRange.title)
            return cfg.intPin.isEmpty ? base : base + " · INT \(cfg.intPin)"
        case .voltageDivider:
            let cfg = voltageDivider ?? VoltageDividerConfiguration()
            let ch = Pin(cfg.outputPin).flatMap(LessonConfiguration.adc1Channel).map { "ADC1_IN\($0)" } ?? "ADC1"
            let r1 = VoltageDividerModel.formatResistance(cfg.r1Ohm)
            let r2 = VoltageDividerModel.formatResistance(cfg.r2Ohm)
            return String(format: "VOUT %@ (%@) · R1 %@ / R2 %@ · %.2f×", cfg.outputPin, ch, r1, r2, VoltageDividerModel.scaleFactor(r1Ohm: cfg.r1Ohm, r2Ohm: cfg.r2Ohm))
        case .tb6612fng:
            let cfg = tb6612 ?? TB6612Configuration()
            let stbyText = cfg.stbyPin.isEmpty ? "STBY 常高" : "STBY \(cfg.stbyPin)"
            return String(format: "VM %.1fV · A(%@/%@/%@) · B(%@/%@/%@) · %@", Double(cfg.supplyMV) / 1000.0, cfg.pwmaPin, cfg.ain1Pin, cfg.ain2Pin, cfg.pwmbPin, cfg.bin1Pin, cfg.bin2Pin, stbyText)
        case .dcGearedMotor:
            let cfg = dcMotor ?? DCMotorConfiguration()
            return String(format: "TB6612 %@ · %.1fV · %d:1 · %d RPM · τ=%dms", cfg.channel.shortLabel, Double(cfg.ratedVoltageMV) / 1000.0, cfg.gearRatio, cfg.noLoadRPM, cfg.timeConstantMS)
        case .motorEncoder:
            let cfg = motorEncoder ?? MotorEncoderConfiguration()
            let pinsText = cfg.sensorKind == .abQuadrature
                ? (cfg.pinZ.isEmpty ? "A \(cfg.pinA) · B \(cfg.pinB)" : "A \(cfg.pinA) · B \(cfg.pinB) · Z \(cfg.pinZ)")
                : (cfg.pinZ.isEmpty ? "HALL \(cfg.pinA)" : "HALL \(cfg.pinA) · Z \(cfg.pinZ)")
            let mountText = cfg.mountedOnRotor ? "转子端" : "输出轴"
            return "\(cfg.channel.shortLabel) · \(cfg.sensorKind.shortLabel) · \(pinsText) · \(cfg.pulsesPerRev) PPR (\(mountText))"
        case .dcPowerSupply:
            let cfg = dcPowerSupply ?? DCPowerSupplyConfiguration()
            let modeText = cfg.ocpEnabled ? "OCP 关断" : "CC 限流"
            return String(format: "VM %.2fV · 限流 %.2fA · %@", Double(cfg.setVoltageMV) / 1000.0, Double(cfg.currentLimitMA) / 1000.0, modeText)
        case .motorBench:
            let cfg = motorBench ?? MotorBenchConfiguration()
            let modeText = cfg.pidEnabled ? "PID 目标 \(cfg.targetRPM) RPM" : "观测联动"
            return String(format: "%@ · %@ · 过流 %dmA · 过温 %.1f°C", cfg.channel.shortLabel, modeText, cfg.overcurrentThresholdMA, Double(cfg.overtempThresholdDeciC) / 10.0)
        case .externalSRAM:
            let cfg = externalSRAM ?? ExternalSRAMConfiguration()
            let gate = cfg.strictFSMC ? "严格 BCR 门控" : "直通访问"
            return "\(cfg.model.title) · FSMC \(cfg.subbank.shortLabel) (\(cfg.subbank.baseAddressHex)) · \(cfg.model.capacityText) · \(gate)"
        case .usbFlashDrive:
            let cfg = usbFlashDrive ?? USBFlashDriveConfiguration()
            let wp = cfg.writeProtect ? " · 写保护" : ""
            return "J7 · OTG_FS (PA11/PA12) · USB Host MSC · \(cfg.capacity.pickerTitle) · \(cfg.vidPidText)\(wp)"
        case .powerCutController:
            let cfg = powerCut ?? PowerCutConfiguration()
            let pvd = cfg.pvdPin.isEmpty ? "" : " · PVD \(cfg.pvdPin)"
            return "\(cfg.target.title) · \(cfg.triggerMode.title) (\(cfg.cutAtPercent)%) · \(cfg.corruptionMode.title)\(pvd)"
        case .w5500:
            let cfg = w5500 ?? W5500Configuration()
            let intStr = cfg.intPin.isEmpty ? "" : " · INTn \(cfg.intPin)"
            return "J12 · SPI2 · SCSn \(cfg.csPin)" + intStr + " · \(cfg.ipAddress) · \(cfg.macAddress)"
        case .ethernetPHY:
            let cfg = ethernetPHY ?? EthernetPHYConfiguration()
            return "原生 ETH (0x40028000) · " + cfg.summary + " · \(cfg.ipAddress)"
        case .virtualSwitch:
            let cfg = virtualSwitch ?? VirtualSwitchConfiguration()
            return cfg.summary
        case .networkAssistant:
            let cfg = networkAssistant ?? NetworkAssistantConfiguration()
            return "\(cfg.assistantName) · \(cfg.localIP) · \(cfg.sessions.count) 路 TCP/UDP 会话" + (cfg.autoEcho ? " · 自动回显" : "")
        case .mqttLab:
            let cfg = mqttLab ?? MQTTConfiguration()
            return "\(cfg.brokerName) · \(cfg.brokerIP):\(cfg.brokerPort) · \(cfg.clientId) · \(cfg.subscriptions.count) 条订阅" + (cfg.autoReconnect ? " · 自动重连" : "")
        case .modbusTCP:
            let cfg = modbusTCP ?? ModbusTCPConfiguration()
            return "\(cfg.serverName) · \(cfg.listenIP):\(cfg.listenPort) · Unit \(cfg.unitId) · \(cfg.faultMode.title)"
        case .i2sController:
            let cfg = i2sController ?? I2SConfiguration()
            let mck = cfg.mckEnabled && !cfg.mckPin.isEmpty ? " · MCK \(cfg.mckPin)" : ""
            let dma = cfg.dmaEnabled ? " · DMA \(cfg.dmaMode == .circular ? "循环" : "单次")" : ""
            return "\(cfg.bus.shortLabel) · WS \(cfg.wsPin) · CK \(cfg.ckPin) · SD \(cfg.sdPin)\(mck) · \(cfg.sampleRate.title)\(dma)"
        case .inmp441:
            let cfg = inmp441 ?? INMP441Configuration()
            return String(format: "%@ · %@ · %@ · %.0f dB SPL · %d Hz", cfg.bus.shortLabel, cfg.channel.shortLabel, cfg.source.title, cfg.splDb, cfg.frequencyHz)
        case .wm8978:
            let cfg = wm8978 ?? WM8978Configuration()
            return String(format: "J11 · I²C2 0x%02X · %@ · %@ %@ · HP %d / SPK %d", cfg.i2cAddress, cfg.bus.shortLabel, cfg.audioFormat.title, cfg.wordLength.title, cfg.headphoneVolume, cfg.speakerVolume)
        case .spectrumAnalyzer:
            let cfg = spectrumAnalyzer ?? SpectrumAnalyzerConfiguration()
            return "\(cfg.source.shortLabel) · \(cfg.fftSize.title) · \(cfg.windowFunction.shortLabel) · \(cfg.sampleRateHz) Hz"
        }
    }
}
extension ModuleSpec {
    private enum LegacyKeys: String, CodingKey { case mqtt }

    public init(from decoder:Decoder)throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        let kind=try c.decode(ModuleKind.self,forKey:.kind)
        self = .template(kind)
        if kind == .rotaryEncoder { encoder = try c.decodeIfPresent(EncoderConfiguration.self, forKey: .encoder) ?? EncoderConfiguration() }
        if kind == .rs485 { rs485 = try c.decodeIfPresent(RS485Configuration.self, forKey: .rs485) ?? RS485Configuration() }
        if kind == .modbusTempHumidity { modbusSlave = try c.decodeIfPresent(ModbusSlaveConfiguration.self, forKey: .modbusSlave) ?? ModbusSlaveConfiguration() }
        if kind == .usbRS485 { usbRS485 = try c.decodeIfPresent(USBRS485Configuration.self, forKey: .usbRS485) ?? USBRS485Configuration() }
        if kind == .canTransceiver { can = try c.decodeIfPresent(CANConfiguration.self, forKey: .can) ?? CANConfiguration() }
        if kind == .usbCAN { usbCAN = try c.decodeIfPresent(USBCANConfiguration.self, forKey: .usbCAN) ?? USBCANConfiguration() }
        if kind == .virtualCANNode { canNode = try c.decodeIfPresent(VirtualCANNodeConfiguration.self, forKey: .canNode) ?? VirtualCANNodeConfiguration() }
        if kind == .tmp102 { tmp102 = try c.decodeIfPresent(TMP102Configuration.self, forKey: .tmp102) ?? TMP102Configuration() }
        if kind == .ina180 { ina180 = try c.decodeIfPresent(INA180Configuration.self, forKey: .ina180) ?? INA180Configuration() }
        if kind == .ina219 { ina219 = try c.decodeIfPresent(INA219Configuration.self, forKey: .ina219) ?? INA219Configuration() }
        if kind == .adxl345 { adxl345 = try c.decodeIfPresent(ADXL345Configuration.self, forKey: .adxl345) ?? ADXL345Configuration() }
        if kind == .mpu6050 { mpu6050 = try c.decodeIfPresent(MPU6050Configuration.self, forKey: .mpu6050) ?? MPU6050Configuration() }
        if kind == .voltageDivider { voltageDivider = try c.decodeIfPresent(VoltageDividerConfiguration.self, forKey: .voltageDivider) ?? VoltageDividerConfiguration() }
        if kind == .tb6612fng { tb6612 = try c.decodeIfPresent(TB6612Configuration.self, forKey: .tb6612) ?? TB6612Configuration() }
        if kind == .dcGearedMotor { dcMotor = try c.decodeIfPresent(DCMotorConfiguration.self, forKey: .dcMotor) ?? DCMotorConfiguration() }
        if kind == .motorEncoder { motorEncoder = try c.decodeIfPresent(MotorEncoderConfiguration.self, forKey: .motorEncoder) ?? MotorEncoderConfiguration() }
        if kind == .dcPowerSupply { dcPowerSupply = try c.decodeIfPresent(DCPowerSupplyConfiguration.self, forKey: .dcPowerSupply) ?? DCPowerSupplyConfiguration() }
        if kind == .motorBench { motorBench = try c.decodeIfPresent(MotorBenchConfiguration.self, forKey: .motorBench) ?? MotorBenchConfiguration() }
        if kind == .externalSRAM { externalSRAM = try c.decodeIfPresent(ExternalSRAMConfiguration.self, forKey: .externalSRAM) ?? ExternalSRAMConfiguration() }
        if kind == .usbFlashDrive { usbFlashDrive = try c.decodeIfPresent(USBFlashDriveConfiguration.self, forKey: .usbFlashDrive) ?? USBFlashDriveConfiguration() }
        if kind == .powerCutController { powerCut = try c.decodeIfPresent(PowerCutConfiguration.self, forKey: .powerCut) ?? PowerCutConfiguration() }
        if kind == .w5500 { w5500 = try c.decodeIfPresent(W5500Configuration.self, forKey: .w5500) ?? W5500Configuration() }
        if kind == .ethernetPHY { ethernetPHY = try c.decodeIfPresent(EthernetPHYConfiguration.self, forKey: .ethernetPHY) ?? EthernetPHYConfiguration() }
        if kind == .virtualSwitch { virtualSwitch = try c.decodeIfPresent(VirtualSwitchConfiguration.self, forKey: .virtualSwitch) ?? VirtualSwitchConfiguration() }
        if kind == .networkAssistant { networkAssistant = try c.decodeIfPresent(NetworkAssistantConfiguration.self, forKey: .networkAssistant) ?? NetworkAssistantConfiguration() }
        if kind == .mqttLab {
            // 兼容初版模板的 mqtt 字段，保存统一使用 mqttLab。
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            mqttLab = try c.decodeIfPresent(MQTTConfiguration.self, forKey: .mqttLab)
                ?? legacy.decodeIfPresent(MQTTConfiguration.self, forKey: .mqtt) ?? MQTTConfiguration()
        }
        if kind == .modbusTCP { modbusTCP = try c.decodeIfPresent(ModbusTCPConfiguration.self, forKey: .modbusTCP) ?? ModbusTCPConfiguration() }
        if kind == .i2sController { i2sController = try c.decodeIfPresent(I2SConfiguration.self, forKey: .i2sController) ?? I2SConfiguration() }
        if kind == .inmp441 { inmp441 = try c.decodeIfPresent(INMP441Configuration.self, forKey: .inmp441) ?? INMP441Configuration() }
        if kind == .wm8978 { wm8978 = try c.decodeIfPresent(WM8978Configuration.self, forKey: .wm8978) ?? WM8978Configuration() }
        if kind == .spectrumAnalyzer { spectrumAnalyzer = try c.decodeIfPresent(SpectrumAnalyzerConfiguration.self, forKey: .spectrumAnalyzer) ?? SpectrumAnalyzerConfiguration() }
        initialActive = try c.decodeIfPresent(Bool.self, forKey: .initialActive) ?? false
        notes=try c.decodeIfPresent(String.self,forKey:.notes) ?? ""
        if let lessonKind = kind.lesson, c.contains(.lesson), try !c.decodeNil(forKey: .lesson) {
            lesson = try LessonConfiguration(from: c.superDecoder(forKey: .lesson), defaults: lessonKind)
        }
        id=try c.decodeIfPresent(UUID.self,forKey:.id) ?? UUID()
        name=try c.decode(String.self,forKey:.name)
        pin=try c.decodeIfPresent(String.self,forKey:.pin) ?? pin
        address=try c.decodeIfPresent(Int.self,forKey:.address) ?? address
        activeHigh=try c.decodeIfPresent(Bool.self,forKey:.activeHigh) ?? activeHigh
        uart=try c.decodeIfPresent(Int.self,forKey:.uart) ?? uart
        enabled=try c.decodeIfPresent(Bool.self,forKey:.enabled) ?? enabled
    }
}
public struct ModuleFile: Codable, Sendable {
    public init(modules: [ModuleSpec]) { self.modules = modules }
    public var version = 1
    public var modules: [ModuleSpec]
}
