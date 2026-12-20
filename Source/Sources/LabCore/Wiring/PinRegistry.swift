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

/// 单个引脚上的合法外设复用功能描述（用于按板型校验 AF 编号）。
public struct AlternateFunctionOption: Equatable, Hashable, Sendable {
    public let af: Int
    public let peripheral: String
    public let signal: String
    public let openDrainRecommended: Bool

    public init(af: Int, peripheral: String, signal: String, openDrainRecommended: Bool = false) {
        self.af = af
        self.peripheral = peripheral
        self.signal = signal
        self.openDrainRecommended = openDrainRecommended
    }

    public var label: String { "AF\(af) \(peripheral)_\(signal)" }
}

/// 按板型（STM32F407VET6 / STM32F103C8T6）校验 GPIO 复用号的结果。
public enum AlternateFunctionValidation: Equatable, Sendable {
    case notApplicable
    case valid(AlternateFunctionOption)
    case invalidAF(pin: Pin, af: Int, allowed: [AlternateFunctionOption])
    case unsupportedOnProfile(BoardProfile, String)

    public var isValid: Bool {
        switch self {
        case .notApplicable, .valid: return true
        case .invalidAF, .unsupportedOnProfile: return false
        }
    }

    public var warning: String? {
        switch self {
        case .notApplicable, .valid:
            return nil
        case .invalidAF(let pin, let af, let allowed):
            if allowed.isEmpty {
                return "\(pin) 在当前板型上未定义 AF\(af) 外设复用"
            }
            let list = allowed.map(\.label).joined(separator: " / ")
            return "\(pin) 配置了非法复用 AF\(af)（合法选项：\(list)）"
        case .unsupportedOnProfile(_, let reason):
            return reason
        }
    }
}

/// STM32F407VET6 (LQFP100, DS8626 Table 9) 与 STM32F103C8T6 按板型引脚复用表。
public enum PinAlternateFunctions {
    private static let f407Table: [String: [AlternateFunctionOption]] = [
        // Port A
        "PA0":  [.init(af: 1, peripheral: "TIM2", signal: "CH1_ETR"), .init(af: 2, peripheral: "TIM5", signal: "CH1"), .init(af: 8, peripheral: "UART4", signal: "TX")],
        "PA1":  [.init(af: 1, peripheral: "TIM2", signal: "CH2"), .init(af: 2, peripheral: "TIM5", signal: "CH2"), .init(af: 8, peripheral: "UART4", signal: "RX"), .init(af: 11, peripheral: "ETH", signal: "RMII_REF_CLK")],
        "PA2":  [.init(af: 1, peripheral: "TIM2", signal: "CH3"), .init(af: 2, peripheral: "TIM5", signal: "CH3"), .init(af: 3, peripheral: "TIM9", signal: "CH1"), .init(af: 7, peripheral: "USART2", signal: "TX"), .init(af: 11, peripheral: "ETH", signal: "MDIO")],
        "PA3":  [.init(af: 1, peripheral: "TIM2", signal: "CH4"), .init(af: 2, peripheral: "TIM5", signal: "CH4"), .init(af: 3, peripheral: "TIM9", signal: "CH2"), .init(af: 7, peripheral: "USART2", signal: "RX")],
        "PA4":  [.init(af: 5, peripheral: "SPI1", signal: "NSS"), .init(af: 6, peripheral: "I2S3", signal: "WS"), .init(af: 7, peripheral: "USART2", signal: "CK")],
        "PA5":  [.init(af: 1, peripheral: "TIM2", signal: "CH1_ETR"), .init(af: 3, peripheral: "TIM8", signal: "CH1N"), .init(af: 5, peripheral: "SPI1", signal: "SCK")],
        "PA6":  [.init(af: 1, peripheral: "TIM1", signal: "BKIN"), .init(af: 2, peripheral: "TIM3", signal: "CH1"), .init(af: 5, peripheral: "SPI1", signal: "MISO"), .init(af: 9, peripheral: "TIM13", signal: "CH1")],
        "PA7":  [.init(af: 1, peripheral: "TIM1", signal: "CH1N"), .init(af: 2, peripheral: "TIM3", signal: "CH2"), .init(af: 5, peripheral: "SPI1", signal: "MOSI"), .init(af: 9, peripheral: "TIM14", signal: "CH1"), .init(af: 11, peripheral: "ETH", signal: "RMII_CRS_DV")],
        "PA8":  [.init(af: 0, peripheral: "RCC", signal: "MCO1"), .init(af: 1, peripheral: "TIM1", signal: "CH1"), .init(af: 4, peripheral: "I2C3", signal: "SCL", openDrainRecommended: true), .init(af: 10, peripheral: "OTG_FS", signal: "SOF")],
        "PA9":  [.init(af: 1, peripheral: "TIM1", signal: "CH2"), .init(af: 7, peripheral: "USART1", signal: "TX")],
        "PA10": [.init(af: 1, peripheral: "TIM1", signal: "CH3"), .init(af: 7, peripheral: "USART1", signal: "RX"), .init(af: 10, peripheral: "OTG_FS", signal: "ID")],
        "PA11": [.init(af: 1, peripheral: "TIM1", signal: "CH4"), .init(af: 7, peripheral: "USART1", signal: "CTS"), .init(af: 9, peripheral: "CAN1", signal: "RX"), .init(af: 10, peripheral: "OTG_FS", signal: "DM")],
        "PA12": [.init(af: 1, peripheral: "TIM1", signal: "ETR"), .init(af: 7, peripheral: "USART1", signal: "RTS"), .init(af: 9, peripheral: "CAN1", signal: "TX"), .init(af: 10, peripheral: "OTG_FS", signal: "DP")],
        "PA13": [.init(af: 0, peripheral: "SYS", signal: "JTMS_SWDIO")],
        "PA14": [.init(af: 0, peripheral: "SYS", signal: "JTCK_SWCLK")],
        "PA15": [.init(af: 0, peripheral: "SYS", signal: "JTDI"), .init(af: 1, peripheral: "TIM2", signal: "CH1_ETR"), .init(af: 5, peripheral: "SPI1", signal: "NSS"), .init(af: 6, peripheral: "I2S3", signal: "WS")],
        // Port B
        "PB0":  [.init(af: 1, peripheral: "TIM1", signal: "CH2N"), .init(af: 2, peripheral: "TIM3", signal: "CH3"), .init(af: 3, peripheral: "TIM8", signal: "CH2N")],
        "PB1":  [.init(af: 1, peripheral: "TIM1", signal: "CH3N"), .init(af: 2, peripheral: "TIM3", signal: "CH4"), .init(af: 3, peripheral: "TIM8", signal: "CH3N")],
        "PB3":  [.init(af: 0, peripheral: "SYS", signal: "JTDO_SWO"), .init(af: 1, peripheral: "TIM2", signal: "CH2"), .init(af: 5, peripheral: "SPI1", signal: "SCK"), .init(af: 6, peripheral: "I2S3", signal: "CK")],
        "PB4":  [.init(af: 0, peripheral: "SYS", signal: "NJTRST"), .init(af: 2, peripheral: "TIM3", signal: "CH1"), .init(af: 5, peripheral: "SPI1", signal: "MISO"), .init(af: 6, peripheral: "SPI3", signal: "MISO")],
        "PB5":  [.init(af: 2, peripheral: "TIM3", signal: "CH2"), .init(af: 4, peripheral: "I2C1", signal: "SMBA"), .init(af: 5, peripheral: "SPI1", signal: "MOSI"), .init(af: 6, peripheral: "I2S3", signal: "SD"), .init(af: 9, peripheral: "CAN2", signal: "RX")],
        "PB6":  [.init(af: 2, peripheral: "TIM4", signal: "CH1"), .init(af: 4, peripheral: "I2C1", signal: "SCL", openDrainRecommended: true), .init(af: 7, peripheral: "USART1", signal: "TX"), .init(af: 9, peripheral: "CAN2", signal: "TX")],
        "PB7":  [.init(af: 2, peripheral: "TIM4", signal: "CH2"), .init(af: 4, peripheral: "I2C1", signal: "SDA", openDrainRecommended: true), .init(af: 7, peripheral: "USART1", signal: "RX"), .init(af: 12, peripheral: "FSMC", signal: "NL")],
        "PB8":  [.init(af: 2, peripheral: "TIM4", signal: "CH3"), .init(af: 3, peripheral: "TIM10", signal: "CH1"), .init(af: 4, peripheral: "I2C1", signal: "SCL", openDrainRecommended: true), .init(af: 9, peripheral: "CAN1", signal: "RX"), .init(af: 12, peripheral: "SDIO", signal: "D4")],
        "PB9":  [.init(af: 2, peripheral: "TIM4", signal: "CH4"), .init(af: 3, peripheral: "TIM11", signal: "CH1"), .init(af: 4, peripheral: "I2C1", signal: "SDA", openDrainRecommended: true), .init(af: 5, peripheral: "SPI2", signal: "NSS"), .init(af: 9, peripheral: "CAN1", signal: "TX")],
        "PB10": [.init(af: 1, peripheral: "TIM2", signal: "CH3"), .init(af: 4, peripheral: "I2C2", signal: "SCL", openDrainRecommended: true), .init(af: 5, peripheral: "SPI2", signal: "SCK"), .init(af: 7, peripheral: "USART3", signal: "TX")],
        "PB11": [.init(af: 1, peripheral: "TIM2", signal: "CH4"), .init(af: 4, peripheral: "I2C2", signal: "SDA", openDrainRecommended: true), .init(af: 7, peripheral: "USART3", signal: "RX"), .init(af: 11, peripheral: "ETH", signal: "RMII_TX_EN")],
        "PB12": [.init(af: 1, peripheral: "TIM1", signal: "BKIN"), .init(af: 5, peripheral: "SPI2", signal: "NSS"), .init(af: 7, peripheral: "USART3", signal: "CK"), .init(af: 9, peripheral: "CAN2", signal: "RX"), .init(af: 11, peripheral: "ETH", signal: "RMII_TXD0")],
        "PB13": [.init(af: 1, peripheral: "TIM1", signal: "CH1N"), .init(af: 5, peripheral: "SPI2", signal: "SCK"), .init(af: 7, peripheral: "USART3", signal: "CTS"), .init(af: 9, peripheral: "CAN2", signal: "TX"), .init(af: 11, peripheral: "ETH", signal: "RMII_TXD1")],
        "PB14": [.init(af: 1, peripheral: "TIM1", signal: "CH2N"), .init(af: 3, peripheral: "TIM8", signal: "CH2N"), .init(af: 5, peripheral: "SPI2", signal: "MISO"), .init(af: 9, peripheral: "TIM12", signal: "CH1")],
        "PB15": [.init(af: 1, peripheral: "TIM1", signal: "CH3N"), .init(af: 3, peripheral: "TIM8", signal: "CH3N"), .init(af: 5, peripheral: "SPI2", signal: "MOSI"), .init(af: 9, peripheral: "TIM12", signal: "CH2")],
        // Port C
        "PC1":  [.init(af: 11, peripheral: "ETH", signal: "MDC")],
        "PC2":  [.init(af: 5, peripheral: "SPI2", signal: "MISO")],
        "PC3":  [.init(af: 5, peripheral: "SPI2", signal: "MOSI")],
        "PC4":  [.init(af: 11, peripheral: "ETH", signal: "RMII_RXD0")],
        "PC5":  [.init(af: 11, peripheral: "ETH", signal: "RMII_RXD1")],
        "PC6":  [.init(af: 2, peripheral: "TIM3", signal: "CH1"), .init(af: 3, peripheral: "TIM8", signal: "CH1"), .init(af: 5, peripheral: "I2S2", signal: "MCK"), .init(af: 8, peripheral: "USART6", signal: "TX"), .init(af: 12, peripheral: "SDIO", signal: "D6")],
        "PC7":  [.init(af: 2, peripheral: "TIM3", signal: "CH2"), .init(af: 3, peripheral: "TIM8", signal: "CH2"), .init(af: 6, peripheral: "I2S3", signal: "MCK"), .init(af: 8, peripheral: "USART6", signal: "RX"), .init(af: 12, peripheral: "SDIO", signal: "D7")],
        "PC8":  [.init(af: 2, peripheral: "TIM3", signal: "CH3"), .init(af: 3, peripheral: "TIM8", signal: "CH3"), .init(af: 12, peripheral: "SDIO", signal: "D0")],
        "PC9":  [.init(af: 0, peripheral: "RCC", signal: "MCO2"), .init(af: 2, peripheral: "TIM3", signal: "CH4"), .init(af: 3, peripheral: "TIM8", signal: "CH4"), .init(af: 4, peripheral: "I2C3", signal: "SDA", openDrainRecommended: true), .init(af: 12, peripheral: "SDIO", signal: "D1")],
        "PC10": [.init(af: 6, peripheral: "I2S3", signal: "CK"), .init(af: 7, peripheral: "USART3", signal: "TX"), .init(af: 8, peripheral: "UART4", signal: "TX"), .init(af: 12, peripheral: "SDIO", signal: "D2")],
        "PC11": [.init(af: 6, peripheral: "SPI3", signal: "MISO"), .init(af: 7, peripheral: "USART3", signal: "RX"), .init(af: 8, peripheral: "UART4", signal: "RX"), .init(af: 12, peripheral: "SDIO", signal: "D3")],
        "PC12": [.init(af: 6, peripheral: "I2S3", signal: "SD"), .init(af: 7, peripheral: "USART3", signal: "CK"), .init(af: 8, peripheral: "UART5", signal: "TX"), .init(af: 12, peripheral: "SDIO", signal: "CK")],
        // Port D
        "PD0":  [.init(af: 9, peripheral: "CAN1", signal: "RX"), .init(af: 12, peripheral: "FSMC", signal: "D2")],
        "PD1":  [.init(af: 9, peripheral: "CAN1", signal: "TX"), .init(af: 12, peripheral: "FSMC", signal: "D3")],
        "PD2":  [.init(af: 2, peripheral: "TIM3", signal: "ETR"), .init(af: 8, peripheral: "UART5", signal: "RX"), .init(af: 12, peripheral: "SDIO", signal: "CMD")],
        "PD4":  [.init(af: 7, peripheral: "USART2", signal: "RTS"), .init(af: 12, peripheral: "FSMC", signal: "NOE")],
        "PD5":  [.init(af: 7, peripheral: "USART2", signal: "TX"), .init(af: 12, peripheral: "FSMC", signal: "NWE")],
        "PD6":  [.init(af: 7, peripheral: "USART2", signal: "RX"), .init(af: 12, peripheral: "FSMC", signal: "NWAIT")],
        "PD7":  [.init(af: 7, peripheral: "USART2", signal: "CK"), .init(af: 12, peripheral: "FSMC", signal: "NE1")],
        "PD8":  [.init(af: 7, peripheral: "USART3", signal: "TX"), .init(af: 12, peripheral: "FSMC", signal: "D13")],
        "PD9":  [.init(af: 7, peripheral: "USART3", signal: "RX"), .init(af: 12, peripheral: "FSMC", signal: "D14")],
        "PD10": [.init(af: 7, peripheral: "USART3", signal: "CK"), .init(af: 12, peripheral: "FSMC", signal: "D15")],
        "PD11": [.init(af: 7, peripheral: "USART3", signal: "CTS"), .init(af: 12, peripheral: "FSMC", signal: "A16")],
        "PD12": [.init(af: 2, peripheral: "TIM4", signal: "CH1"), .init(af: 7, peripheral: "USART3", signal: "RTS"), .init(af: 12, peripheral: "FSMC", signal: "A17")],
        "PD13": [.init(af: 2, peripheral: "TIM4", signal: "CH2"), .init(af: 12, peripheral: "FSMC", signal: "A18")],
        "PD14": [.init(af: 2, peripheral: "TIM4", signal: "CH3"), .init(af: 12, peripheral: "FSMC", signal: "D0")],
        "PD15": [.init(af: 2, peripheral: "TIM4", signal: "CH4"), .init(af: 12, peripheral: "FSMC", signal: "D1")],
        // Port E
        "PE7":  [.init(af: 1, peripheral: "TIM1", signal: "ETR"), .init(af: 12, peripheral: "FSMC", signal: "D4")],
        "PE8":  [.init(af: 1, peripheral: "TIM1", signal: "CH1N"), .init(af: 12, peripheral: "FSMC", signal: "D5")],
        "PE9":  [.init(af: 1, peripheral: "TIM1", signal: "CH1"), .init(af: 12, peripheral: "FSMC", signal: "D6")],
        "PE10": [.init(af: 1, peripheral: "TIM1", signal: "CH2N"), .init(af: 12, peripheral: "FSMC", signal: "D7")],
        "PE11": [.init(af: 1, peripheral: "TIM1", signal: "CH2"), .init(af: 12, peripheral: "FSMC", signal: "D8")],
        "PE12": [.init(af: 1, peripheral: "TIM1", signal: "CH3N"), .init(af: 12, peripheral: "FSMC", signal: "D9")],
        "PE13": [.init(af: 1, peripheral: "TIM1", signal: "CH3"), .init(af: 12, peripheral: "FSMC", signal: "D10")],
        "PE14": [.init(af: 1, peripheral: "TIM1", signal: "CH4"), .init(af: 12, peripheral: "FSMC", signal: "D11")],
        "PE15": [.init(af: 1, peripheral: "TIM1", signal: "BKIN"), .init(af: 12, peripheral: "FSMC", signal: "D12")],
    ]

    public static func options(for pin: Pin, profile: BoardProfile = .xyd407) -> [AlternateFunctionOption] {
        switch profile {
        case .xyd407:
            return f407Table[pin.description] ?? []
        case .mini103:
            // STM32F103C8T6 使用 AFIO_MAPR 重映射，不使用 F4 的 4 位 AF0–AF15 编号。
            switch pin.description {
            case "PA9":  return [.init(af: 0, peripheral: "USART1", signal: "TX")]
            case "PA10": return [.init(af: 0, peripheral: "USART1", signal: "RX")]
            case "PA2":  return [.init(af: 0, peripheral: "USART2", signal: "TX")]
            case "PA3":  return [.init(af: 0, peripheral: "USART2", signal: "RX")]
            case "PB6":  return [.init(af: 0, peripheral: "I2C1", signal: "SCL", openDrainRecommended: true)]
            case "PB7":  return [.init(af: 0, peripheral: "I2C1", signal: "SDA", openDrainRecommended: true)]
            default: return []
            }
        }
    }

    public static func validate(pin: Pin, af: Int, profile: BoardProfile = .xyd407) -> AlternateFunctionValidation {
        switch profile {
        case .mini103:
            if af != 0 {
                return .unsupportedOnProfile(.mini103, "STM32F103C8T6 不使用 AF0–AF15 复用编号（请检查 AFIO_MAPR），收到 AF\(af)")
            }
            if let match = options(for: pin, profile: .mini103).first {
                return .valid(match)
            }
            return .invalidAF(pin: pin, af: af, allowed: [])
        case .xyd407:
            let allowed = options(for: pin, profile: .xyd407)
            if let match = allowed.first(where: { $0.af == af }) {
                return .valid(match)
            }
            return .invalidAF(pin: pin, af: af, allowed: allowed)
        }
    }
}
