import Foundation

/// 支持的工业 CAN 收发器芯片型号。
public enum CANTransceiverChip: String, Codable, CaseIterable, Identifiable, Sendable {
    case tja1050 = "TJA1050"
    case sn65hvd230 = "SN65HVD230"
    case mcp2551 = "MCP2551"

    public var id: Self { self }
    public var title: String { rawValue }
}

/// CAN 收发器工作模式。
public enum CANTransceiverMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal
    case silent
    case standby

    public var id: Self { self }
    public var title: String {
        switch self {
        case .normal: return "正常收发"
        case .silent: return "静默只听"
        case .standby: return "待机关闭"
        }
    }
}

/// STM32F407 bxCAN 收发器与虚拟 CAN 总线配置。
public struct CANConfiguration: Codable, Equatable, Sendable {
    /// 控制器编号：1 = CAN1（0x40006400），2 = CAN2（0x40006800）。
    public var controller: Int = 1
    public var chip: CANTransceiverChip = .tja1050
    /// 虚拟 CAN 总线名称；同名的 CAN1/CAN2 或虚拟节点接入同一条差分总线。
    public var busName: String = "CAN-Bus-1"
    public var txPin: String = "PA12"
    public var rxPin: String = "PA11"
    public var bitrateKbps: Int = 500
    public var terminationEnabled: Bool = true
    public var mode: CANTransceiverMode = .normal

    public static let standardBitrates = [50, 100, 125, 250, 500, 1000]

    public static func legalPinPairs(for controller: Int) -> [(tx: String, rx: String)] {
        controller == 1
            ? [("PA12", "PA11"), ("PB9", "PB8"), ("PD1", "PD0")]
            : [("PB13", "PB12"), ("PB6", "PB5")]
    }

    public init(controller: Int = 1, chip: CANTransceiverChip = .tja1050, busName: String = "CAN-Bus-1",
                txPin: String? = nil, rxPin: String? = nil, bitrateKbps: Int = 500,
                terminationEnabled: Bool = true, mode: CANTransceiverMode = .normal) {
        self.controller = controller
        self.chip = chip
        self.busName = busName
        let defaults = Self.legalPinPairs(for: controller).first ?? ("PA12", "PA11")
        self.txPin = txPin ?? defaults.tx
        self.rxPin = rxPin ?? defaults.rx
        self.bitrateKbps = bitrateKbps
        self.terminationEnabled = terminationEnabled
        self.mode = mode
    }

    public func checked() throws -> Self {
        guard (1...2).contains(controller) else {
            throw LabFailure("STM32F407 仅支持 CAN1 或 CAN2 控制器。")
        }
        let cleanedBus = busName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(cleanedBus.count),
              cleanedBus.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else {
            throw LabFailure("虚拟 CAN 总线名称须为 1–32 位字母、数字、连字符或下划线。")
        }
        guard let tx = Pin(txPin), let rx = Pin(rxPin) else {
            throw LabFailure("CAN\(controller) 引脚格式无效。")
        }
        let legal = Self.legalPinPairs(for: controller)
        guard legal.contains(where: { $0.tx == tx.description && $0.rx == rx.description }) else {
            let hints = legal.map { "\($0.tx)/\($0.rx)" }.joined(separator: "、")
            throw LabFailure("CAN\(controller) 的 AF9 引脚组合须为 \(hints)。")
        }
        guard Self.standardBitrates.contains(bitrateKbps) else {
            throw LabFailure("CAN 波特率须为 50–1000 kbps 标准值。")
        }
        return CANConfiguration(
            controller: controller,
            chip: chip,
            busName: cleanedBus,
            txPin: tx.description,
            rxPin: rx.description,
            bitrateKbps: bitrateKbps,
            terminationEnabled: terminationEnabled,
            mode: mode
        )
    }

    private enum CodingKeys: String, CodingKey {
        case controller, chip, busName, txPin, rxPin, bitrateKbps, terminationEnabled, mode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        controller = try c.decodeIfPresent(Int.self, forKey: .controller) ?? 1
        chip = try c.decodeIfPresent(CANTransceiverChip.self, forKey: .chip) ?? .tja1050
        busName = try c.decodeIfPresent(String.self, forKey: .busName) ?? "CAN-Bus-1"
        let defaults = Self.legalPinPairs(for: controller).first ?? ("PA12", "PA11")
        txPin = try c.decodeIfPresent(String.self, forKey: .txPin) ?? defaults.tx
        rxPin = try c.decodeIfPresent(String.self, forKey: .rxPin) ?? defaults.rx
        bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps) ?? 500
        terminationEnabled = try c.decodeIfPresent(Bool.self, forKey: .terminationEnabled) ?? true
        mode = try c.decodeIfPresent(CANTransceiverMode.self, forKey: .mode) ?? .normal
    }
}

/// 传入 Renode 会话的 CAN 收发器挂载描述。
public struct CANAttachment: Sendable {
    public let id: UUID
    public let config: CANConfiguration

    public init(id: UUID, config: CANConfiguration) {
        self.id = id
        self.config = config
    }

    var controllerDevice: String { config.controller == 1 ? "can1" : "can2" }
    var busDevice: String {
        let safe = config.busName.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" }
        return "canBus_" + String(safe)
    }
}

/// CAN 报文帧记录（标准 11 位或扩展 29 位 ID）。
public struct CANFrame: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timeNS: Int64
    public let direction: String
    public let identifier: UInt32
    public let isExtended: Bool
    public let isRemote: Bool
    public let dlc: Int
    public let data: Data

    public init(id: Int, timeNS: Int64, direction: String, identifier: UInt32,
                isExtended: Bool, isRemote: Bool, dlc: Int, data: Data) {
        self.id = id
        self.timeNS = timeNS
        self.direction = direction
        self.identifier = identifier
        self.isExtended = isExtended
        self.isRemote = isRemote
        self.dlc = dlc
        self.data = data
    }

    public var idText: String {
        isExtended ? String(format: "0x%08X (EXT)", identifier) : String(format: "0x%03X (STD)", identifier)
    }

    public var hexData: String {
        isRemote ? "RTR" : data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// 单个 bxCAN 控制器与收发器只读诊断快照。
public struct CANControllerSnapshot: Equatable, Sendable {
    public let controller: Int
    public let chip: String
    public let transceiverMode: CANTransceiverMode
    public let controllerState: String
    public let loopback: Bool
    public let silent: Bool
    public let nominalKbps: Int
    public let txCount: Int
    public let rxCount: Int
    public let filteredOut: Int
    public let droppedTx: Int
    public let droppedRx: Int
    public let overruns: Int
    public let fifo0Count: Int
    public let fifo1Count: Int
    public let frames: [CANFrame]

    public var stateTitle: String {
        switch controllerState {
        case "INIT": return "初始化 (INIT)"
        case "SLEEP": return "休眠 (SLEEP)"
        case "NORMAL":
            if loopback && silent { return "静默回环" }
            if loopback { return "回环 (LBKM)" }
            if silent { return "静默 (SILM)" }
            return "正常 (NORMAL)"
        default: return controllerState
        }
    }

    public static func parse(_ raw: String) throws -> Self {
        let sections = raw.split(separator: "|", omittingEmptySubsequences: false)
        guard let head = sections.first else { throw LabFailure("CAN 快照为空。") }
        let fields = head.split(separator: " ")
        guard fields.count == 15,
              let ctrl = Int(fields[0]), (1...2).contains(ctrl),
              let mode = CANTransceiverMode(rawValue: String(fields[2])),
              let lb = Int(fields[4]), let sil = Int(fields[5]),
              let kbps = Int(fields[6]),
              let tx = Int(fields[7]), let rx = Int(fields[8]),
              let filt = Int(fields[9]), let dTx = Int(fields[10]),
              let dRx = Int(fields[11]), let ovr = Int(fields[12]),
              let f0 = Int(fields[13]), let f1 = Int(fields[14]) else {
            throw LabFailure("CAN 状态快照格式无效。")
        }
        let frames: [CANFrame] = sections.dropFirst().compactMap { entry in
            let parts = entry.split(separator: " ")
            guard parts.count == 8,
                  let seq = Int(parts[0]),
                  let stamp = Int64(parts[1]),
                  let idVal = UInt32(parts[3], radix: 16),
                  let ext = Int(parts[4]),
                  let rtr = Int(parts[5]),
                  let dlc = Int(parts[6]) else { return nil }
            let hex = String(parts[7])
            let payload: Data
            if hex == "-" { payload = Data() }
            else if let decoded = try? LineEnding.none.decodeHex(hex, maximum: 8) { payload = decoded }
            else { return nil }
            return CANFrame(
                id: seq,
                timeNS: stamp,
                direction: String(parts[2]),
                identifier: idVal,
                isExtended: ext == 1,
                isRemote: rtr == 1,
                dlc: dlc,
                data: payload
            )
        }
        return CANControllerSnapshot(
            controller: ctrl,
            chip: String(fields[1]),
            transceiverMode: mode,
            controllerState: String(fields[3]),
            loopback: lb == 1,
            silent: sil == 1,
            nominalKbps: kbps,
            txCount: tx,
            rxCount: rx,
            filteredOut: filt,
            droppedTx: dTx,
            droppedRx: dRx,
            overruns: ovr,
            fifo0Count: f0,
            fifo1Count: f1,
            frames: frames
        )
    }
}
