import Foundation

public enum ModbusCRC16 {
    public static func compute(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    public static func append(to payload: Data) -> Data {
        var result = payload
        let crc = compute(payload)
        result.append(UInt8(crc & 0xFF))
        result.append(UInt8(crc >> 8))
        return result
    }

    public static func verify(_ frame: Data) -> Bool {
        guard frame.count >= 4 else { return false }
        let expected = compute(frame.dropLast(2))
        let lo = UInt16(frame[frame.index(frame.endIndex, offsetBy: -2)])
        let hi = UInt16(frame[frame.index(frame.endIndex, offsetBy: -1)])
        return expected == (lo | (hi << 8))
    }
}

public struct ModbusSlaveConfiguration: Codable, Equatable, Sendable {
    public var uart: Int = 2
    public var slaveAddress: Int = 1
    public var temperatureDeciC: Int = 250
    public var humidityDeciRH: Int = 550
    public var responseDelayUS: Int = 500
    public var registers: [Int: UInt16] = [:]

    public init(uart: Int = 2, slaveAddress: Int = 1, temperatureDeciC: Int = 250,
                humidityDeciRH: Int = 550, responseDelayUS: Int = 500,
                registers: [Int: UInt16] = [:]) {
        self.uart = uart
        self.slaveAddress = slaveAddress
        self.temperatureDeciC = temperatureDeciC
        self.humidityDeciRH = humidityDeciRH
        self.responseDelayUS = responseDelayUS
        self.registers = registers
    }

    public func checked() throws -> Self {
        guard (1...2).contains(uart) else {
            throw LabFailure("Modbus RTU 从站仅支持挂接 USART1 或 USART2 对应的 RS485 总线。")
        }
        guard (1...247).contains(slaveAddress) else {
            throw LabFailure("Modbus RTU 从站地址须在 1–247 之间。")
        }
        guard (-400...1250).contains(temperatureDeciC) else {
            throw LabFailure("初始温度须在 -40.0 °C 至 125.0 °C 之间。")
        }
        guard (0...1000).contains(humidityDeciRH) else {
            throw LabFailure("初始湿度须在 0.0%RH 至 100.0%RH 之间。")
        }
        guard (100...50000).contains(responseDelayUS) else {
            throw LabFailure("从站应答延迟须在 100–50000 µs 之间。")
        }
        for key in registers.keys {
            guard (0..<16).contains(key) else {
                throw LabFailure("自定义寄存器地址须在 0x0000–0x000F 之间。")
            }
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case uart, slaveAddress, temperatureDeciC, humidityDeciRH, responseDelayUS, registers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uart = try c.decodeIfPresent(Int.self, forKey: .uart) ?? 2
        slaveAddress = try c.decodeIfPresent(Int.self, forKey: .slaveAddress) ?? 1
        temperatureDeciC = try c.decodeIfPresent(Int.self, forKey: .temperatureDeciC) ?? 250
        humidityDeciRH = try c.decodeIfPresent(Int.self, forKey: .humidityDeciRH) ?? 550
        responseDelayUS = try c.decodeIfPresent(Int.self, forKey: .responseDelayUS) ?? 500
        registers = try c.decodeIfPresent([Int: UInt16].self, forKey: .registers) ?? [:]
    }
}

public struct ModbusSlaveAttachment: Sendable {
    public let id: UUID
    public let config: ModbusSlaveConfiguration

    public init(id: UUID, config: ModbusSlaveConfiguration) {
        self.id = id
        self.config = config
    }

    var device: String { "modbus" + id.uuidString.replacingOccurrences(of: "-", with: "") }
}

public struct ModbusSlaveEvent: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let kind: String
    public let detail: Int

    public init(id: Int, timeNS: Int64, kind: String, detail: Int) {
        self.id = id
        self.timeNS = timeNS
        self.kind = kind
        self.detail = detail
    }

    public var summary: String {
        switch kind {
        case "REQ_FC": return String(format: "收到功能码 0x%02X", detail)
        case "RESP": return "返回 \(detail) 字节响应"
        case "CRC_ERR": return String(format: "CRC-16 校验错误 (0x%04X)", detail)
        case "EXC": return String(format: "异常响应 FC 0x%02X · 码 0x%02X", (detail >> 8) & 0xFF, detail & 0xFF)
        case "WRITE_REG": return String(format: "写寄存器 0x%04X = 0x%04X", (detail >> 16) & 0xFFFF, detail & 0xFFFF)
        case "WRITE_MULTI": return String(format: "批量写 0x%04X 起 %d 项", (detail >> 8) & 0xFF, detail & 0xFF)
        default: return "\(kind) (\(detail))"
        }
    }
}

public struct ModbusSlaveSnapshot: Equatable, Sendable {
    public let slaveAddress: Int
    public let temperatureDeciC: Int
    public let humidityDeciRH: Int
    public let requests: Int
    public let responses: Int
    public let crcErrors: Int
    public let exceptions: Int
    public let registers: [UInt16]
    public let events: [ModbusSlaveEvent]

    public var temperatureText: String {
        String(format: "%.1f °C", Double(temperatureDeciC) / 10.0)
    }

    public var humidityText: String {
        String(format: "%.1f %%RH", Double(humidityDeciRH) / 10.0)
    }

    public static func registerLabel(_ address: Int) -> String {
        switch address {
        case 0: return "湿度 (0.1%RH)"
        case 1: return "温度 (0.1°C)"
        case 2: return "从站地址"
        case 3: return "波特率编码"
        case 4: return "温度校准"
        case 5: return "湿度校准"
        default: return String(format: "保持寄存器 0x%04X", address)
        }
    }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("Modbus 从站快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 8,
              let addr = Int(fields[0]),
              let temp = Int(fields[1]),
              let hum = Int(fields[2]),
              let req = Int(fields[3]),
              let resp = Int(fields[4]),
              let crc = Int(fields[5]),
              let exc = Int(fields[6]) else {
            throw LabFailure("Modbus 从站快照格式无效。")
        }
        let regs = fields[7].split(separator: ",").compactMap { UInt16($0, radix: 16) }
        guard regs.count == 16 else { throw LabFailure("Modbus 从站寄存器数量无效。") }
        let events: [ModbusSlaveEvent] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 4,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let detail = Int(parts[3]) else { return nil }
            return ModbusSlaveEvent(id: seq, timeNS: stamp, kind: String(parts[2]), detail: detail)
        }
        return ModbusSlaveSnapshot(
            slaveAddress: addr,
            temperatureDeciC: temp,
            humidityDeciRH: hum,
            requests: req,
            responses: resp,
            crcErrors: crc,
            exceptions: exc,
            registers: regs,
            events: events
        )
    }
}
