import Foundation

public enum ExternalSRAMModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case is62wv25616
    case is62wv51216
    case is62wv102416

    public var id: Self { self }

    public var title: String {
        switch self {
        case .is62wv25616: return "IS62WV25616"
        case .is62wv51216: return "IS62WV51216"
        case .is62wv102416: return "IS62WV102416"
        }
    }

    public var sizeBytes: Int {
        switch self {
        case .is62wv25616: return 512 * 1024
        case .is62wv51216: return 1024 * 1024
        case .is62wv102416: return 2 * 1024 * 1024
        }
    }

    public var capacityText: String {
        switch self {
        case .is62wv25616: return "512 KiB (256K × 16)"
        case .is62wv51216: return "1 MiB (512K × 16)"
        case .is62wv102416: return "2 MiB (1M × 16)"
        }
    }

    public var addressLines: Int {
        switch self {
        case .is62wv25616: return 18
        case .is62wv51216: return 19
        case .is62wv102416: return 20
        }
    }

    public var addressLineRangeText: String {
        "A0–A\(addressLines - 1)"
    }

    public var pickerTitle: String {
        "\(title) · \(capacityText)"
    }
}

public enum FSMCBank1Subbank: String, CaseIterable, Codable, Identifiable, Sendable {
    case ne2
    case ne3
    case ne4

    public var id: Self { self }

    public var bankNumber: Int {
        switch self {
        case .ne2: return 2
        case .ne3: return 3
        case .ne4: return 4
        }
    }

    public var baseAddress: UInt32 {
        switch self {
        case .ne2: return 0x6400_0000
        case .ne3: return 0x6800_0000
        case .ne4: return 0x6C00_0000
        }
    }

    public var baseAddressHex: String {
        String(format: "0x%08X", baseAddress)
    }

    public var chipSelectPin: String {
        switch self {
        case .ne2: return "PG9"
        case .ne3: return "PG10"
        case .ne4: return "PG12"
        }
    }

    public var bcrAddress: UInt32 {
        0xA000_0000 + UInt32(bankNumber - 1) * 8
    }

    public var btrAddress: UInt32 {
        bcrAddress + 4
    }

    public var title: String {
        "Bank1 NE\(bankNumber) (\(baseAddressHex) · \(chipSelectPin))"
    }

    public var shortLabel: String {
        "NE\(bankNumber)"
    }
}

public enum ExternalSRAMInitPattern: String, CaseIterable, Codable, Identifiable, Sendable {
    case zero
    case ff
    case aa55
    case ramp

    public var id: Self { self }

    public var title: String {
        switch self {
        case .zero: return "全 0x00 清零"
        case .ff: return "全 0xFF 填充"
        case .aa55: return "0x55/0xAA 棋盘格"
        case .ramp: return "地址递增 (0x00–0xFF)"
        }
    }
}

public struct ExternalSRAMConfiguration: Codable, Hashable, Sendable {
    public var model: ExternalSRAMModel
    public var subbank: FSMCBank1Subbank
    public var strictFSMC: Bool
    public var writeProtect: Bool
    public var initPattern: ExternalSRAMInitPattern

    public init(
        model: ExternalSRAMModel = .is62wv51216,
        subbank: FSMCBank1Subbank = .ne3,
        strictFSMC: Bool = false,
        writeProtect: Bool = false,
        initPattern: ExternalSRAMInitPattern = .zero
    ) {
        self.model = model
        self.subbank = subbank
        self.strictFSMC = strictFSMC
        self.writeProtect = writeProtect
        self.initPattern = initPattern
    }

    public var endAddress: UInt32 {
        subbank.baseAddress + UInt32(model.sizeBytes - 1)
    }

    public var addressRangeText: String {
        String(format: "0x%08X–0x%08X", subbank.baseAddress, endAddress)
    }

    public func checked() throws -> Self {
        return self
    }
}

public struct ExternalSRAMAttachment: Sendable, Hashable {
    public let id: UUID
    public let config: ExternalSRAMConfiguration

    public init(id: UUID, config: ExternalSRAMConfiguration) {
        self.id = id
        self.config = config
    }

    public var device: String {
        "extSram\(config.subbank.bankNumber)"
    }
}

public enum ExternalSRAMTiming {
    /// 根据 STM32F407 FSMC 异步 SRAM 时序公式估算单次访问周期（ns）：
    /// T_access ≈ (ADDSET + DATAST + 2) / HCLK_MHz * 1000
    public static func accessTimeNS(addset: Int, datast: Int, hclkMHz: Int = 168) -> Double {
        let safeHclk = max(1, hclkMHz)
        let cycles = max(1, addset) + max(1, datast) + 2
        return (Double(cycles) / Double(safeHclk)) * 1000.0
    }

    public static func dataWidthLabel(mwid: Int) -> String {
        switch mwid {
        case 0: return "8-bit"
        case 1: return "16-bit"
        default: return "保留(\(mwid))"
        }
    }
}

public struct ExternalSRAMSnapshot: Sendable, Equatable {
    public let bank: Int
    public let sizeBytes: Int
    public let mbken: Bool
    public let wren: Bool
    public let mwid: Int
    public let addset: Int
    public let datast: Int
    public let readOps: Int
    public let writeOps: Int
    public let byteOps: Int
    public let halfwordOps: Int
    public let wordOps: Int
    public let rejectedOps: Int
    public let nonZeroBytes: Int
    public let writeProtect: Bool
    public let strictFSMC: Bool
    public let lastOp: String
    public let lastOffset: UInt32
    public let lastValue: UInt32

    public var dataWidthLabel: String {
        ExternalSRAMTiming.dataWidthLabel(mwid: mwid)
    }

    public var estimatedAccessNS: Double {
        ExternalSRAMTiming.accessTimeNS(addset: addset, datast: datast)
    }

    public var lastOpLabel: String {
        switch lastOp {
        case "read": return "读"
        case "write": return "写"
        case "rejected": return "被拒"
        default: return "空闲"
        }
    }

    public static func parse(_ raw: String) throws -> Self {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard parts.count == 19,
              let bank = Int(parts[0]),
              let sizeBytes = Int(parts[1]),
              let mbken = Int(parts[2]),
              let wren = Int(parts[3]),
              let mwid = Int(parts[4]),
              let addset = Int(parts[5]),
              let datast = Int(parts[6]),
              let readOps = Int(parts[7]),
              let writeOps = Int(parts[8]),
              let byteOps = Int(parts[9]),
              let halfwordOps = Int(parts[10]),
              let wordOps = Int(parts[11]),
              let rejectedOps = Int(parts[12]),
              let nonZeroBytes = Int(parts[13]),
              let writeProtect = Int(parts[14]),
              let strictFSMC = Int(parts[15]),
              let lastOffset = UInt32(parts[17], radix: 16),
              let lastValue = UInt32(parts[18], radix: 16)
        else {
            throw LabFailure("无法解析外部 SRAM 状态快照。")
        }
        return Self(
            bank: bank,
            sizeBytes: sizeBytes,
            mbken: mbken != 0,
            wren: wren != 0,
            mwid: mwid,
            addset: addset,
            datast: datast,
            readOps: readOps,
            writeOps: writeOps,
            byteOps: byteOps,
            halfwordOps: halfwordOps,
            wordOps: wordOps,
            rejectedOps: rejectedOps,
            nonZeroBytes: nonZeroBytes,
            writeProtect: writeProtect != 0,
            strictFSMC: strictFSMC != 0,
            lastOp: String(parts[16]),
            lastOffset: lastOffset,
            lastValue: lastValue
        )
    }
}
