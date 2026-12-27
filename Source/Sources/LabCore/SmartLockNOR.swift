import Foundation

/// U10 has a known pinout but no verified part number. Share the F407 capacity table.
public enum SmartNORMode: CaseIterable, RawRepresentable, Hashable, Sendable {
    case off, chip(NORFlashModel), absent

    public static var allCases: [Self] { [.off] + NORFlashModel.allCases.map(Self.chip) + [.absent] }

    public init?(rawValue: String) {
        switch rawValue {
        case "off": self = .off
        case "absent": self = .absent
        default:
            guard let chip = NORFlashModel(rawValue: rawValue) else { return nil }
            self = .chip(chip)
        }
    }

    public var rawValue: String {
        switch self {
        case .off: "off"
        case .absent: "absent"
        case .chip(let chip): chip.rawValue
        }
    }

    public var capacity: Int? {
        guard case .chip(let chip) = self else { return nil }
        return chip.capacityBytes
    }

    public var title: String {
        switch self {
        case .off: "未接入模型"
        case .absent: "设备断开 · MISO 高"
        case .chip(let chip): "模拟 " + chip.summary
        }
    }

    var platform: String {
        guard self != .off else { return "" }
        // In the disconnected scenario only the SPI byte count is observed.
        let geometry: NORFlashModel
        if case .chip(let chip) = self { geometry = chip } else { geometry = .w25q16 }
        return """

        nor: Lab.XYDNor @ spi1
            capacityBytes: \(geometry.capacityBytes)
            jedecCapacityId: \(geometry.jedecCapacityID)
            deviceId: \(geometry.deviceID)
            Disconnected: \(self == .absent)
        gpioPortA:
            4 -> nor@0

        """
    }
}

public struct SmartNORReport: Sendable {
    public let mode: SmartNORMode
    public let bytes, reads, programs, erases, missingWEL, rejectedBusy, status: UInt32

    public init(mode: SmartNORMode, reply: String) throws {
        let lines = reply.components(separatedBy: .newlines).filter { $0.hasPrefix("NORCOUNTS_ ") }
        guard mode != .off, lines.count == 1 else { throw LabFailure("缺少唯一的 SPI Flash 计数记录。") }
        let fields = lines[0].split(separator: " ").dropFirst()
        let values = fields.compactMap { UInt32($0) }
        guard fields.count == 7, values.count == 7, values[6] <= 255, values[1] <= values[0],
              mode != .absent || values.dropFirst().allSatisfy({ $0 == 0 }) else {
            throw LabFailure("SPI Flash 计数与场景不符。")
        }
        self.mode = mode
        (bytes, reads, programs, erases, missingWEL, rejectedBusy, status) =
            (values[0], values[1], values[2], values[3], values[4], values[5], values[6])
    }

    public var summary: String {
        "SPI1 · " + mode.title + " · 片选期间 \(bytes) B · 读取 \(reads) B · 编程 \(programs) 次 · 擦除 \(erases) 次"
    }

    public var details: String {
        if mode == .absent { return "设备未连接，选中时返回 0xFF。" }
        return String(format: "SR1 0x%02X · 缺少写使能 %u 次 · 忙时拒绝 %u 次", status, missingWEL, rejectedBusy)
    }

    public func validateProbe(_ row: SmartLockSample, warnings: String) throws {
        let expected: Bool
        switch mode {
        case .chip(let chip):
            expected = row.ram0 == 0x2501 && row.ram4 == chip.jedecID && row.ram18 == 0xc35a6900
                && reads == 8 && programs == 3 && erases == 1 && missingWEL == 1 && rejectedBusy == 4 && status == 0
        case .absent:
            expected = bytes == 6 && row.ram0 == 0xaf && row.ram4 == 0xffffff && row.ram18 == 0
        case .off: expected = false
        }
        guard expected, row.exception == 0, warnings.isEmpty else {
            throw LabFailure("SPI Flash 自检失败，请核对 JEDEC、页边界、写使能、忙状态与擦除结果。")
        }
    }
}
