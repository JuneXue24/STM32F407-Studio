import Foundation

public enum PinRole: String, Sendable {
    case boardReserved, externalInputDriver, peripheralOutput, analogInput, busSignal, passiveProbe
}

public struct PinAssignment: Sendable {
    public let pin: Pin
    public let owner: String
    public let signal: String
    public let role: PinRole
    public var passive: Bool { role == .passiveProbe }
}

extension ModuleSpec {
    public var assignments: [PinAssignment] {
        let names: [String], signals: [String]
        switch kind {
        case .flameSensor, .infraredSensor, .digitalInput: names = [pin]; signals = ["DO"]
        case .digitalOutput: names = [pin]; signals = ["探头"]
        case .rotaryEncoder: names = encoder?.pins ?? []; signals = ["CLK", "DT", "SW"]
        case .i2c: names = ["PB10", "PB11"]; signals = ["SCL", "SDA"]
        case .spi: names = ["PB12", "PB13", "PC2", "PC3"]; signals = ["CS", "SCK", "MISO", "MOSI"]
        case .uart: names = uart == 1 ? ["PA9", "PA10"] : ["PA2", "PA3"]; signals = ["TX", "RX"]
        case .rs485:
            let r = rs485 ?? RS485Configuration()
            names = r.uartPins + r.controlPins
            signals = ["DI/TX", "RO/RX"] + (r.sharedRe ? ["DE+/RE"] : ["DE", "/RE"])
        case .modbusTempHumidity, .usbRS485, .usbCAN, .virtualCANNode, .dcGearedMotor, .dcPowerSupply, .motorBench, .externalSRAM, .usbFlashDrive, .virtualSwitch, .networkAssistant, .mqttLab, .modbusTCP, .inmp441, .spectrumAnalyzer:
            names = []; signals = []
        case .powerCutController:
            let cfg = powerCut ?? PowerCutConfiguration()
            if cfg.pvdPin.isEmpty { names = []; signals = [] }
            else { names = [cfg.pvdPin]; signals = ["PVD"] }
        case .w5500:
            let cfg = w5500 ?? W5500Configuration()
            var n = [cfg.csPin, "PB13", "PC2", "PC3"]
            var s = ["SCSn", "SCK", "MISO", "MOSI"]
            if !cfg.intPin.isEmpty { n.append(cfg.intPin); s.append("INTn") }
            if !cfg.rstPin.isEmpty { n.append(cfg.rstPin); s.append("RSTn") }
            names = n; signals = s
        case .ethernetPHY:
            let cfg = ethernetPHY ?? EthernetPHYConfiguration()
            if cfg.resetPin.isEmpty { names = []; signals = [] }
            else { names = [cfg.resetPin]; signals = ["nRST"] }
        case .i2sController:
            let cfg = i2sController ?? I2SConfiguration()
            var n = [cfg.wsPin, cfg.ckPin, cfg.sdPin]
            var s = ["WS", "CK", "SD"]
            if cfg.mckEnabled && !cfg.mckPin.isEmpty { n.append(cfg.mckPin); s.append("MCK") }
            names = n; signals = s
        case .canTransceiver:
            let c = can ?? CANConfiguration()
            names = [c.txPin, c.rxPin]; signals = ["CAN\(c.controller)_TX", "CAN\(c.controller)_RX"]
        case .tmp102:
            let t = tmp102 ?? TMP102Configuration()
            if t.alertPin.isEmpty { names = ["PB10", "PB11"]; signals = ["SCL", "SDA"] }
            else { names = ["PB10", "PB11", t.alertPin]; signals = ["SCL", "SDA", "ALERT"] }
        case .ina180:
            let cfg = ina180 ?? INA180Configuration()
            names = [cfg.outputPin]; signals = ["OUT"]
        case .ina219, .wm8978:
            names = ["PB10", "PB11"]; signals = ["SCL", "SDA"]
        case .adxl345:
            let cfg = adxl345 ?? ADXL345Configuration()
            if cfg.int1Pin.isEmpty { names = ["PB10", "PB11"]; signals = ["SCL", "SDA"] }
            else { names = ["PB10", "PB11", cfg.int1Pin]; signals = ["SCL", "SDA", "INT1"] }
        case .mpu6050:
            let cfg = mpu6050 ?? MPU6050Configuration()
            if cfg.intPin.isEmpty { names = ["PB10", "PB11"]; signals = ["SCL", "SDA"] }
            else { names = ["PB10", "PB11", cfg.intPin]; signals = ["SCL", "SDA", "INT"] }
        case .voltageDivider:
            let cfg = voltageDivider ?? VoltageDividerConfiguration()
            names = [cfg.outputPin]; signals = ["VOUT"]
        case .tb6612fng:
            let cfg = tb6612 ?? TB6612Configuration()
            let baseNames = [cfg.pwmaPin, cfg.ain1Pin, cfg.ain2Pin, cfg.pwmbPin, cfg.bin1Pin, cfg.bin2Pin]
            let baseSignals = ["PWMA", "AIN1", "AIN2", "PWMB", "BIN1", "BIN2"]
            if cfg.stbyPin.isEmpty { names = baseNames; signals = baseSignals }
            else { names = baseNames + [cfg.stbyPin]; signals = baseSignals + ["STBY"] }
        case .motorEncoder:
            let cfg = motorEncoder ?? MotorEncoderConfiguration()
            var n = [cfg.pinA]
            var s = [cfg.sensorKind == .abQuadrature ? "A" : "HALL"]
            if cfg.sensorKind == .abQuadrature && !cfg.pinB.isEmpty { n.append(cfg.pinB); s.append("B") }
            if !cfg.pinZ.isEmpty { n.append(cfg.pinZ); s.append("Z") }
            names = n; signals = s
        case .rgb: names = lesson?.wiringPins ?? []; signals = ["R", "G", "B"]
        case .ultrasonic: names = lesson?.wiringPins ?? []; signals = ["TRIG", "ECHO"]
        case .servo: names = lesson?.wiringPins ?? []; signals = ["PWM"]
        case .photoresistor, .mq2: names = lesson?.wiringPins ?? []; signals = ["AO", "DO"]
        }
        return zip(names, signals).compactMap { text, signal in
            guard let pin = Pin(text) else { return nil }
            let role: PinRole
            switch kind {
            case .digitalOutput, .uart: role = .passiveProbe
            case .rs485: role = (signal == "DI/TX" || signal == "RO/RX") ? .passiveProbe : .peripheralOutput
            case .i2c, .spi, .canTransceiver, .ina219, .i2sController, .wm8978: role = .busSignal
            case .w5500:
                if signal == "SCK" || signal == "MISO" || signal == "MOSI" { role = .busSignal }
                else if signal == "INTn" { role = .externalInputDriver }
                else { role = .peripheralOutput }
            case .tmp102, .adxl345, .mpu6050: role = (signal == "SCL" || signal == "SDA") ? .busSignal : .externalInputDriver
            case .ina180, .voltageDivider: role = .analogInput
            case .rgb, .servo, .tb6612fng, .ethernetPHY: role = .peripheralOutput
            case .ultrasonic where signal == "TRIG": role = .peripheralOutput
            case .mq2, .photoresistor: role = signal == "AO" ? .analogInput : .externalInputDriver
            default: role = .externalInputDriver
            }
            return PinAssignment(pin: pin, owner: name, signal: signal, role: role)
        }
    }
}

public struct PinRegistry {
    public private(set) var owners = [Pin: [PinAssignment]]()

    public init(_ modules: [ModuleSpec], probes: [TraceSource] = []) {
        for pin in Board.reserved {
            let device = (Board.leds + Board.keys + [Board.buzzer]).first { $0.pin == pin }
            let owner = device?.name ?? (Board.uartPins.contains(pin) ? "板载串口" : "调试 / 晶振")
            owners[pin] = [PinAssignment(pin: pin, owner: owner, signal: "板载", role: .boardReserved)]
        }
        for probe in probes where !probe.isBus {
            if let pin = Pin(String(probe.name.prefix { $0 != " " })) {
                owners[pin, default: []].append(PinAssignment(pin: pin, owner: "仪器", signal: probe.name, role: .passiveProbe))
            }
        }
        for module in modules where module.enabled {
            for assignment in module.assignments { owners[assignment.pin, default: []].append(assignment) }
        }
    }

    public func occupied(_ pin: Pin) -> Bool { owners[pin]?.contains { !$0.passive } == true }

    public static func shared(_ pin: Pin) -> String? {
        switch pin.description {
        case "PD2", "PC8", "PC9", "PC10", "PC11", "PC12": return "TF / SDIO"
        case "PA5", "PA6", "PA7", "PB14": return "NOR / SPI1"
        case "PB6", "PB7": return "EEPROM / I²C1"
        case "PD0", "PD1", "PD4", "PD5", "PD7", "PD8", "PD9", "PD10", "PD11", "PD14", "PD15",
             "PE7", "PE8", "PE9", "PE10", "PE11", "PE12", "PE13", "PE14", "PE15": return "TFT 并口"
        case "PB0", "PB1", "PB15", "PC13", "PE5", "PE6": return "显示与触摸"
        default: return nil
        }
    }
}
