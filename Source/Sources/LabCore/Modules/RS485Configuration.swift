import Foundation

public enum RS485TransceiverChip: String, Codable, CaseIterable, Identifiable, Sendable {
    case max3485 = "MAX3485"
    case sp3485 = "SP3485"

    public var id: Self { self }
    public var title: String { rawValue }
}

public struct RS485Configuration: Codable, Equatable, Sendable {
    public var chip: RS485TransceiverChip = .max3485
    public var uart: Int = 2
    public var dePin: String = "PA4"
    public var rePin: String = ""
    public var terminationEnabled: Bool = true
    public var turnaroundUS: Int = 50

    public init(chip: RS485TransceiverChip = .max3485, uart: Int = 2, dePin: String = "PA4",
                rePin: String = "", terminationEnabled: Bool = true, turnaroundUS: Int = 50) {
        self.chip = chip
        self.uart = uart
        self.dePin = dePin
        self.rePin = rePin
        self.terminationEnabled = terminationEnabled
        self.turnaroundUS = turnaroundUS
    }

    public var sharedRe: Bool {
        rePin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var controlPins: [String] {
        sharedRe ? [dePin] : [dePin, rePin]
    }

    public var uartPins: [String] {
        uart == 1 ? ["PA9", "PA10"] : ["PA2", "PA3"]
    }

    public func checked() throws -> Self {
        guard (1...2).contains(uart) else {
            throw LabFailure("RS485 收发器仅支持连接 USART1 或 USART2。")
        }
        guard let de = Pin(dePin) else {
            throw LabFailure("RS485 的 DE 引脚无效，例如 PA4。")
        }
        let trimmedRe = rePin.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedRe = ""
        if !trimmedRe.isEmpty {
            guard let re = Pin(trimmedRe) else {
                throw LabFailure("RS485 的 /RE 引脚无效，例如 PB5。")
            }
            guard re != de else {
                throw LabFailure("独立 /RE 引脚不能与 DE 相同；若短接 DE 与 /RE，请留空 /RE。")
            }
            resolvedRe = re.description
        }
        guard (0...5000).contains(turnaroundUS) else {
            throw LabFailure("方向切换保护时间须在 0–5000 µs 之间。")
        }
        return RS485Configuration(
            chip: chip,
            uart: uart,
            dePin: de.description,
            rePin: resolvedRe,
            terminationEnabled: terminationEnabled,
            turnaroundUS: turnaroundUS
        )
    }

    private enum CodingKeys: String, CodingKey {
        case chip, uart, dePin, rePin, terminationEnabled, turnaroundUS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chip = try c.decodeIfPresent(RS485TransceiverChip.self, forKey: .chip) ?? .max3485
        uart = try c.decodeIfPresent(Int.self, forKey: .uart) ?? 2
        dePin = try c.decodeIfPresent(String.self, forKey: .dePin) ?? "PA4"
        rePin = try c.decodeIfPresent(String.self, forKey: .rePin) ?? ""
        terminationEnabled = try c.decodeIfPresent(Bool.self, forKey: .terminationEnabled) ?? true
        turnaroundUS = try c.decodeIfPresent(Int.self, forKey: .turnaroundUS) ?? 50
    }
}

public struct RS485Attachment: Sendable {
    public let id: UUID
    public let config: RS485Configuration

    public init(id: UUID, config: RS485Configuration) {
        self.id = id
        self.config = config
    }

    var device: String { "rs485" + id.uuidString.replacingOccurrences(of: "-", with: "") }
}

public enum RS485Direction: String, Sendable {
    case receive = "接收 (RX)"
    case transmit = "发送 (TX)"
    case loopback = "本地回显 (DE=1, /RE=0)"
    case highZ = "高阻 (DE=0, /RE=1)"

    public static func from(deHigh: Bool, reEnabled: Bool) -> Self {
        switch (deHigh, reEnabled) {
        case (true, true): return .loopback
        case (true, false): return .transmit
        case (false, true): return .receive
        case (false, false): return .highZ
        }
    }
}

public struct RS485Event: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let kind: String
    public let payload: Int

    public init(id: Int, timeNS: Int64, kind: String, payload: Int) {
        self.id = id
        self.timeNS = timeNS
        self.kind = kind
        self.payload = payload
    }

    public var summary: String {
        switch kind {
        case "TX": return String(format: "总线发送 0x%02X", payload)
        case "RX": return String(format: "总线接收 0x%02X", payload)
        case "ECHO": return String(format: "本地回显 0x%02X", payload)
        case "DROP_NO_DE": return String(format: "DE=0 丢弃发送 0x%02X", payload)
        case "TRUNCATE_DE": return "DE 提前拉低（余约 \(payload) µs）"
        case "COLLISION": return String(format: "总线冲突丢弃 0x%02X", payload)
        case "RX_MASKED": return String(format: "/RE=1 屏蔽接收 0x%02X", payload)
        case "DIR_TX": return "方向切换 → 发送 (TX)"
        case "DIR_RX": return "方向切换 → 接收 (RX)"
        case "DIR_LOOPBACK": return "方向切换 → 本地回显"
        case "DIR_HIGHZ": return "方向切换 → 高阻关闭"
        default: return "\(kind) (\(payload))"
        }
    }
}

public struct RS485Snapshot: Equatable, Sendable {
    public let deHigh: Bool
    public let reEnabled: Bool
    public let direction: RS485Direction
    public let txBytes: Int
    public let rxBytes: Int
    public let droppedNoDE: Int
    public let truncatedDE: Int
    public let echoBytes: Int
    public let collisions: Int
    public let maskedRx: Int
    public let busData: Data
    public let events: [RS485Event]

    public init(deHigh: Bool, reEnabled: Bool, txBytes: Int, rxBytes: Int, droppedNoDE: Int,
                truncatedDE: Int, echoBytes: Int, collisions: Int, maskedRx: Int,
                busData: Data, events: [RS485Event]) {
        self.deHigh = deHigh
        self.reEnabled = reEnabled
        self.direction = RS485Direction.from(deHigh: deHigh, reEnabled: reEnabled)
        self.txBytes = txBytes
        self.rxBytes = rxBytes
        self.droppedNoDE = droppedNoDE
        self.truncatedDE = truncatedDE
        self.echoBytes = echoBytes
        self.collisions = collisions
        self.maskedRx = maskedRx
        self.busData = busData
        self.events = events
    }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("RS485 状态快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 10,
              let de = Int(fields[0]), let re = Int(fields[1]),
              let tx = Int(fields[2]), let rx = Int(fields[3]),
              let drop = Int(fields[4]), let trunc = Int(fields[5]),
              let echo = Int(fields[6]), let coll = Int(fields[7]),
              let masked = Int(fields[8]) else {
            throw LabFailure("RS485 状态数据格式无效。")
        }
        let hexField = String(fields[9])
        let busData: Data = hexField == "-" ? Data() : try LineEnding.none.decodeHex(hexField, maximum: 256)
        let events: [RS485Event] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 4,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let payload = Int(parts[3]) else { return nil }
            return RS485Event(id: seq, timeNS: stamp, kind: String(parts[2]), payload: payload)
        }
        return RS485Snapshot(
            deHigh: de != 0,
            reEnabled: re != 0,
            txBytes: tx,
            rxBytes: rx,
            droppedNoDE: drop,
            truncatedDE: trunc,
            echoBytes: echo,
            collisions: coll,
            maskedRx: masked,
            busData: busData,
            events: events
        )
    }
}
