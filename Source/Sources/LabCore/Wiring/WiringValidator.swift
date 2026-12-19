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
            } else if m.kind.isGPIO {
                guard let pin = Pin(m.pin) else { throw LabFailure("\(m.name) 的 GPIO 无效，例如 PD4。") }
                m.pin = pin.description
            } else if m.kind == .i2c && !(8...119).contains(m.address) {
                throw LabFailure("I²C 地址须在 0x08–0x77 之间。")
            } else if m.kind == .rs485 {
                guard (1...2).contains(m.uart), let de = Pin(m.pin), let re = Pin(m.receiverPin ?? m.pin) else {
                    throw LabFailure("检查 USART1/2 和方向脚，例如 PB8。")
                }
                m.pin = de.description
                m.receiverPin = re == de ? nil : re.description
            } else if m.kind == .uart && !(1...2).contains(m.uart) {
                throw LabFailure("仅支持 USART1 和 USART2。")
            }
            return m
        }
        // 板载 UART 引脚已保留，单独检查同一串口上的有源收发器。
        var ports = Set<Int>()
        for m in result where m.enabled && m.kind == .rs485 {
            guard ports.insert(m.uart).inserted else { throw LabFailure("USART\(m.uart) 已接入 RS485 收发器。") }
        }
        let registry = PinRegistry(result)
        for pin in registry.owners.keys.sorted(by: { $0.description < $1.description }) {
            let uses = registry.owners[pin, default: []].filter { !$0.passive }
            if uses.count > 1 {
                let names = uses.map { "\($0.owner) · \($0.signal)" }.joined(separator: "、")
                throw LabFailure("\(pin) 接线冲突：\(names)。请换脚或先断开其中一个模块。")
            }
        }
        return result
    }
}
