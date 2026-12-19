import LabCore
import Foundation

enum AnalysisPreset: String, CaseIterable {
    case rs485 = "RS485 方向与串口"
    case gpio = "LED1 与 KEY1", servo = "SG90 PWM", ranging = "超声波", analog = "ADC 双通道"
    case encoder = "旋转编码器", eeprom = "I²C EEPROM", spi = "SPI 通信", uart = "USART1"

    static func example(_ item: Example) -> Self {
        switch item {
        case .rs485: return .rs485
        case .gpio, .irq, .debugger, .rtos, .syncLab, .diagnosis: return .gpio
        case .exti: return .encoder
        case .pwm: return .servo
        case .ranging: return .ranging
        case .analog, .dma, .dma4: return .analog
        case .serial, .idle, .rates, .flow, .transmit: return .uart
        case .i2c, .ack: return .eeprom
        case .spi, .bulk, .cross, .erase, .pages, .nor, .protect: return .spi
        }
    }

    func settings(for modules: [ModuleSpec], current: InstrumentSettings) throws -> InstrumentSettings {
        var updated = current
        let enabled = modules.filter(\.enabled)
        func pins(_ kind: ModuleKind) throws -> [TraceSource] {
            guard let module = enabled.first(where: { $0.kind == kind }) else {
                throw LabFailure("请先接入\(kind.title)。")
            }
            return module.assignments.map { .gpio($0.pin) }
        }
        func gpio(_ names: [String]) -> [TraceSource] { names.compactMap(Pin.init).map(TraceSource.gpio) }
        let sources: [TraceSource]
        switch self {
        case .gpio: sources = gpio(["PC4", "PA0"])
        case .servo: sources = try pins(.servo)
        case .ranging: sources = try pins(.ultrasonic)
        case .analog:
            sources = enabled.compactMap { item in
                guard item.kind.lesson?.isAnalog == true, let pin = item.assignments.first?.pin else { return nil }
                return TraceSource.analog(pin)
            }.prefix(2).map { $0 }
            guard sources.count == 2 else { throw LabFailure("请接入两个 AO 模块。") }
        case .encoder: sources = try pins(.rotaryEncoder)
        case .eeprom: sources = gpio(["PB6","PB7"]) + [TraceSource.buses[4]]
        case .spi:
            if enabled.contains(where: { $0.kind == .spi }) {
                let bus = try pins(.spi)
                sources = [bus[1], bus[3], bus[2], bus[0]]
            } else { sources = gpio(["PA5","PA7","PA6","PB14"]) + [TraceSource.buses[5]] }
        case .rs485:
            guard let line = enabled.first(where: { $0.kind == .rs485 }) else { throw LabFailure("请先接入 RS485 模块。") }
            let offset = (line.uart - 1) * 2
            sources = line.assignments.map { .gpio($0.pin) } + Array(TraceSource.buses.dropFirst(offset).prefix(2))
        case .uart: sources = gpio(["PA9","PA10"]) + Array(TraceSource.buses.prefix(2))
        }
        updated.logic = [.encoder, .eeprom, .spi, .uart, .rs485].contains(self)
        var config = TraceConfig(sources: sources)
        config.windowNS = self == .analog ? 1_000_000_000 : 100_000_000
        if updated.logic {
            config.bufferMiB = current.logicConfig.bufferMiB
            updated.logicConfig = config
            updated.logicZoom = 0
            updated.decoder = self == .eeprom ? "I²C" : self == .spi ? "SPI" : "UART"
            updated.decoderPins = Array((sources.filter(\.isDigital).map(Optional.some) + [nil,nil,nil,nil]).prefix(4))
        } else {
            config.bufferMiB = current.scopeConfig.bufferMiB
            updated.scopeConfig = config
            updated.scopeZoom = 0
        }
        return updated
    }
}
