import Foundation

public enum ModuleKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case flameSensor, infraredSensor, rotaryEncoder, ultrasonic, rgb, servo, photoresistor, mq2
    case digitalInput, digitalOutput, i2c, spi, uart, rs485, modbusTempHumidity, usbRS485, canTransceiver, usbCAN, virtualCANNode, tmp102, ina180, ina219, adxl345, mpu6050, voltageDivider, tb6612fng, dcGearedMotor, motorEncoder, dcPowerSupply, motorBench, externalSRAM, usbFlashDrive, powerCutController, w5500, ethernetPHY, virtualSwitch, networkAssistant, mqttLab, modbusTCP, i2sController, inmp441, wm8978, spectrumAnalyzer

    public var id: Self { self }
    public var lesson: LessonKind? { LessonKind(rawValue: rawValue) }
    public var drivesInput: Bool { self == .digitalInput || self == .flameSensor || self == .infraredSensor }
    public var isGPIO: Bool { drivesInput || self == .digitalOutput }
    public var title: String { display.0 }
    public var icon: String { display.1 }

    private var display: (String, String) {
        switch self {
        case .flameSensor: return ("火焰传感器", "flame")
        case .infraredSensor: return ("红外避障传感器", "sensor")
        case .rotaryEncoder: return ("旋转编码器", "dial.medium")
        case .photoresistor: return ("光敏电阻", "sun.max")
        case .mq2: return ("MQ-2 烟雾与可燃气体", "smoke")
        case .ultrasonic: return ("超声波测距", "wave.3.right")
        case .rgb: return ("RGB 灯", "lightbulb.led")
        case .servo: return ("舵机", "gauge.with.dots.needle.50percent")
        case .digitalInput: return ("数字输入", "switch.2")
        case .digitalOutput: return ("数字输出探头", "lightbulb")
        case .i2c: return ("I²C 寄存器从机", "memorychip")
        case .spi: return ("SPI 寄存器从机", "cpu")
        case .uart: return ("UART 终端", "terminal")
        case .rs485: return ("RS485 收发器", "cable.connector.horizontal")
        case .modbusTempHumidity: return ("RS485 温湿度变送器", "thermometer.medium")
        case .usbRS485: return ("USB-RS485 虚拟主站", "point.3.connected.trianglepath.dotted")
        case .canTransceiver: return ("CAN 收发器", "arrow.left.arrow.right.square")
        case .usbCAN: return ("USB-CAN 分析仪", "waveform.path.ecg.rectangle")
        case .virtualCANNode: return ("虚拟 CAN 节点", "point.3.filled.connected.trianglepath.dotted")
        case .tmp102: return ("TMP102 温度传感器", "thermometer.high")
        case .ina180: return ("INA180 电流检测放大器", "bolt.circle")
        case .ina219: return ("INA219 功率检测传感器", "gauge.with.dots.needle.67percent")
        case .adxl345: return ("ADXL345 三轴加速度计", "move.3d")
        case .mpu6050: return ("MPU6050 六轴运动传感器", "gyroscope")
        case .voltageDivider: return ("电压分压模块", "divide.circle")
        case .tb6612fng: return ("TB6612FNG 双路电机驱动", "gearshape.2")
        case .dcGearedMotor: return ("直流减速电机", "fanblades")
        case .motorEncoder: return ("AB 相编码器 / 霍尔传感器", "waveform.path")
        case .dcPowerSupply: return ("可调直流电源", "bolt.square")
        case .motorBench: return ("电机综合实验台", "dial.high")
        case .externalSRAM: return ("IS62WV51216 外部 SRAM", "memorychip.fill")
        case .usbFlashDrive: return ("USB U 盘 (MSC)", "externaldrive.connected.to.line.below")
        case .powerCutController: return ("可控断电装置", "bolt.slash.circle")
        case .w5500: return ("W5500 以太网控制器", "network")
        case .ethernetPHY: return ("LAN8720 以太网 PHY", "cable.connector.horizontal")
        case .virtualSwitch: return ("虚拟以太网交换机", "point.3.connected.trianglepath.dotted")
        case .networkAssistant: return ("网络调试助手", "arrow.up.arrow.down.circle")
        case .mqttLab: return ("MQTT 实验环境", "antenna.radiowaves.left.and.right")
        case .modbusTCP: return ("Modbus TCP 工业联调", "server.rack")
        case .i2sController: return ("I²S 音频控制器", "waveform")
        case .inmp441: return ("INMP441 数字麦克风", "mic.fill")
        case .wm8978: return ("WM8978 音频编解码器", "hifispeaker.2.fill")
        case .spectrumAnalyzer: return ("FFT 频谱分析仪", "waveform.path.ecg")
        }
    }
}
