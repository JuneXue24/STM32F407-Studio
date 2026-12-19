import Foundation

/// USB-RS485 总线异常注入类型。
public enum RS485FaultMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case crc
    case timeout
    case noise
    case collision
    case delay

    public var id: Self { self }

    public var title: String {
        switch self {
        case .none: return "正常总线"
        case .crc: return "CRC 篡改"
        case .timeout: return "静默超时"
        case .noise: return "总线噪声"
        case .collision: return "总线冲突"
        case .delay: return "额外延迟"
        }
    }

    public var detail: String {
        switch self {
        case .none: return "不注入异常，按标准 Modbus RTU 透传。"
        case .crc: return "翻转帧尾 CRC 高字节，验证接收端 CRC 校验拒绝。"
        case .timeout: return "拦截并静默丢弃帧，模拟断线或从站无响应超时。"
        case .noise: return "在帧前注入干扰字节，验证帧同步与异常过滤。"
        case .collision: return "在 MCU 发送首字节时注入冲突字节，触发收发器争用告警。"
        case .delay: return "对虚拟从站应答叠加额外延迟，验证主站超时门限。"
        }
    }
}

/// USB-RS485 虚拟主站与总线监控配置。
public struct USBRS485Configuration: Codable, Equatable, Sendable {
    public var uart: Int = 2
    public var baudRate: Int = 115200
    public var responseTimeoutUS: Int = 20000
    public var faultMode: RS485FaultMode = .none
    public var faultOneShot: Bool = true
    public var faultDelayUS: Int = 5000
    public var faultNoiseByte: Int = 0xFF

    public init(uart: Int = 2, baudRate: Int = 115200, responseTimeoutUS: Int = 20000,
                faultMode: RS485FaultMode = .none, faultOneShot: Bool = true,
                faultDelayUS: Int = 5000, faultNoiseByte: Int = 0xFF) {
        self.uart = uart
        self.baudRate = baudRate
        self.responseTimeoutUS = responseTimeoutUS
        self.faultMode = faultMode
        self.faultOneShot = faultOneShot
        self.faultDelayUS = faultDelayUS
        self.faultNoiseByte = faultNoiseByte
    }

    public func checked() throws -> Self {
        guard (1...2).contains(uart) else {
            throw LabFailure("USB-RS485 虚拟主站仅支持挂接 USART1 或 USART2 对应的 RS485 总线。")
        }
        guard [2400, 4800, 9600, 19200, 38400, 57600, 115200].contains(baudRate) else {
            throw LabFailure("USB-RS485 波特率须为 2400–115200 标准值。")
        }
        guard (1000...500000).contains(responseTimeoutUS) else {
            throw LabFailure("响应超时须在 1,000–500,000 µs 之间。")
        }
        guard (100...500000).contains(faultDelayUS) else {
            throw LabFailure("异常注入延迟须在 100–500,000 µs 之间。")
        }
        guard (0...255).contains(faultNoiseByte) else {
            throw LabFailure("噪声字节须在 0x00–0xFF 之间。")
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case uart, baudRate, responseTimeoutUS, faultMode, faultOneShot, faultDelayUS, faultNoiseByte
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uart = try c.decodeIfPresent(Int.self, forKey: .uart) ?? 2
        baudRate = try c.decodeIfPresent(Int.self, forKey: .baudRate) ?? 115200
        responseTimeoutUS = try c.decodeIfPresent(Int.self, forKey: .responseTimeoutUS) ?? 20000
        faultMode = try c.decodeIfPresent(RS485FaultMode.self, forKey: .faultMode) ?? .none
        faultOneShot = try c.decodeIfPresent(Bool.self, forKey: .faultOneShot) ?? true
        faultDelayUS = try c.decodeIfPresent(Int.self, forKey: .faultDelayUS) ?? 5000
        faultNoiseByte = try c.decodeIfPresent(Int.self, forKey: .faultNoiseByte) ?? 0xFF
    }
}

/// 标准 Modbus RTU 主站请求帧构造器（自动附加低字节在前的 CRC-16）。
public enum ModbusMasterFrameBuilder {
    public static func readHoldingRegisters(slave: Int, start: Int, count: Int) throws -> Data {
        try readRegisters(functionCode: 0x03, slave: slave, start: start, count: count)
    }

    public static func readInputRegisters(slave: Int, start: Int, count: Int) throws -> Data {
        try readRegisters(functionCode: 0x04, slave: slave, start: start, count: count)
    }

    private static func readRegisters(functionCode: UInt8, slave: Int, start: Int, count: Int) throws -> Data {
        guard (1...247).contains(slave) else { throw LabFailure("读寄存器请求须指定有效从站地址（1–247）。") }
        guard (0...0xFFFF).contains(start) else { throw LabFailure("起始寄存器地址超界。") }
        guard (1...125).contains(count) else { throw LabFailure("单次读取寄存器数量须在 1–125 之间。") }
        return ModbusCRC16.append(to: Data([
            UInt8(slave), functionCode,
            UInt8((start >> 8) & 0xFF), UInt8(start & 0xFF),
            UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)
        ]))
    }

    public static func writeSingleRegister(slave: Int, address: Int, value: UInt16) throws -> Data {
        guard (0...247).contains(slave) else { throw LabFailure("从站地址须在 0–247 之间（0 为广播）。") }
        guard (0...0xFFFF).contains(address) else { throw LabFailure("寄存器地址超界。") }
        return ModbusCRC16.append(to: Data([
            UInt8(slave), 0x06,
            UInt8((address >> 8) & 0xFF), UInt8(address & 0xFF),
            UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)
        ]))
    }

    public static func writeMultipleRegisters(slave: Int, start: Int, values: [UInt16]) throws -> Data {
        guard (0...247).contains(slave) else { throw LabFailure("从站地址须在 0–247 之间（0 为广播）。") }
        guard (0...0xFFFF).contains(start) else { throw LabFailure("起始寄存器地址超界。") }
        guard (1...123).contains(values.count) else { throw LabFailure("连续写入寄存器数量须在 1–123 之间。") }
        var body = Data([
            UInt8(slave), 0x10,
            UInt8((start >> 8) & 0xFF), UInt8(start & 0xFF),
            UInt8((values.count >> 8) & 0xFF), UInt8(values.count & 0xFF),
            UInt8(values.count * 2)
        ])
        for v in values {
            body.append(UInt8((v >> 8) & 0xFF))
            body.append(UInt8(v & 0xFF))
        }
        return ModbusCRC16.append(to: body)
    }
}

/// 传入 Renode 会话的 USB-RS485 虚拟主站挂载描述。
public struct USBRS485Attachment: Sendable {
    public let id: UUID
    public let config: USBRS485Configuration

    public init(id: UUID, config: USBRS485Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "usbrs485" + id.uuidString.replacingOccurrences(of: "-", with: "") }
}

/// USB-RS485 总线捕获帧记录。
public struct USBRS485Frame: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let source: String
    public let crcValid: Bool
    public let data: Data

    public init(id: Int, timeNS: Int64, source: String, crcValid: Bool, data: Data) {
        self.id = id
        self.timeNS = timeNS
        self.source = source
        self.crcValid = crcValid
        self.data = data
    }

    public var sourceTitle: String {
        switch source {
        case "MASTER": return "主站发"
        case "SLAVE": return "从站答"
        case "MCU": return "MCU 发"
        case "FAULT": return "异常注入"
        case "TIMEOUT": return "响应超时"
        default: return source
        }
    }

    public var hexText: String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var summary: String {
        if source == "TIMEOUT" { return "等待从站/MCU 响应超时" }
        guard data.count >= 2 else { return hexText.isEmpty ? "空帧" : hexText }
        let addr = data[0], fc = data[1]
        if (fc & 0x80) != 0, data.count >= 3 {
            return String(format: "从站 0x%02X 异常 FC0x%02X 码 0x%02X", addr, fc & 0x7F, data[2])
        }
        return String(format: "节点 0x%02X · FC0x%02X · %d 字节%@", addr, fc, data.count, crcValid ? "" : " · CRC 错")
    }
}

/// USB-RS485 虚拟主站与总线监控只读快照。
public struct USBRS485Snapshot: Equatable, Sendable {
    public let txFrames: Int
    public let rxFrames: Int
    public let timeouts: Int
    public let crcErrors: Int
    public let injectedFaults: Int
    public let faultMode: RS485FaultMode
    public let faultOneShot: Bool
    public let faultDelayUS: Int
    public let faultNoiseByte: Int
    public let activeNodes: [Int]
    public let frames: [USBRS485Frame]

    public init(txFrames: Int, rxFrames: Int, timeouts: Int, crcErrors: Int, injectedFaults: Int,
                faultMode: RS485FaultMode, faultOneShot: Bool, faultDelayUS: Int, faultNoiseByte: Int,
                activeNodes: [Int], frames: [USBRS485Frame]) {
        self.txFrames = txFrames
        self.rxFrames = rxFrames
        self.timeouts = timeouts
        self.crcErrors = crcErrors
        self.injectedFaults = injectedFaults
        self.faultMode = faultMode
        self.faultOneShot = faultOneShot
        self.faultDelayUS = faultDelayUS
        self.faultNoiseByte = faultNoiseByte
        self.activeNodes = activeNodes
        self.frames = frames
    }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("USB-RS485 快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 10,
              let tx = Int(fields[0]), let rx = Int(fields[1]),
              let to = Int(fields[2]), let crc = Int(fields[3]),
              let inj = Int(fields[4]),
              let mode = RS485FaultMode(rawValue: String(fields[5])),
              let oneShot = Int(fields[6]),
              let delayUS = Int(fields[7]),
              let noise = Int(fields[8]),
              [tx, rx, to, crc, inj].allSatisfy({ $0 >= 0 }) else {
            throw LabFailure("USB-RS485 快照头格式无效。")
        }
        let nodesField = String(fields[9])
        let nodes: [Int] = nodesField == "-" ? [] : nodesField.split(separator: ",").compactMap { Int($0) }
        let frames: [USBRS485Frame] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 5,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let ok = Int(parts[3]) else { return nil }
            let hex = String(parts[4])
            let data: Data
            if hex == "-" {
                data = Data()
            } else if let decoded = try? LineEnding.none.decodeHex(hex, maximum: 256) {
                data = decoded
            } else {
                return nil
            }
            return USBRS485Frame(id: seq, timeNS: stamp, source: String(parts[2]), crcValid: ok == 1, data: data)
        }
        return USBRS485Snapshot(
            txFrames: tx,
            rxFrames: rx,
            timeouts: to,
            crcErrors: crc,
            injectedFaults: inj,
            faultMode: mode,
            faultOneShot: oneShot == 1,
            faultDelayUS: delayUS,
            faultNoiseByte: noise,
            activeNodes: nodes,
            frames: frames
        )
    }
}
