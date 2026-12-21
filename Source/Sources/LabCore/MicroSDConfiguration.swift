import Foundation

public enum MicroSDCapacity: String, CaseIterable, Codable, Sendable, Identifiable {
    case mb32 = "32m"
    case mb128 = "128m"
    case mb512 = "512m"
    case gb2 = "2g"
    case gb4 = "4g"
    case gb16 = "16g"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .mb32: return "32 MiB (FAT16 · SDSC)"
        case .mb128: return "128 MiB (FAT32 · SDSC)"
        case .mb512: return "512 MiB (FAT32 · SDSC)"
        case .gb2: return "2 GiB (FAT32 · SDSC)"
        case .gb4: return "4 GiB (FAT32 · SDHC)"
        case .gb16: return "16 GiB (FAT32 · SDHC)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .mb32: return "32 MiB"
        case .mb128: return "128 MiB"
        case .mb512: return "512 MiB"
        case .gb2: return "2 GiB"
        case .gb4: return "4 GiB"
        case .gb16: return "16 GiB"
        }
    }

    public var capacityBytes: UInt64 {
        switch self {
        case .mb32: return 32 * 1024 * 1024
        case .mb128: return 128 * 1024 * 1024
        case .mb512: return 512 * 1024 * 1024
        case .gb2: return 2 * 1024 * 1024 * 1024
        case .gb4: return 4 * 1024 * 1024 * 1024
        case .gb16: return 16 * 1024 * 1024 * 1024
        }
    }

    public var totalSectors: UInt32 {
        UInt32(capacityBytes / 512)
    }

    /// SDHC (>= 4 GiB) uses CSD v2.0 and 512-byte block addressing in CMD17/18/24/25.
    public var isHighCapacity: Bool {
        capacityBytes > 2 * 1024 * 1024 * 1024
    }

    public var cardTypeLabel: String {
        isHighCapacity ? "SDHC (CSD v2.0 · 块寻址)" : "SDSC (CSD v1.0 · 字节寻址)"
    }

    public var recommendedFileSystem: String {
        self == .mb32 ? "FAT16" : "FAT32"
    }

    /// Keep legacy `tf.img` filename for default 32 MiB card; isolate larger sparse images by capacity.
    public var imageFilename: String {
        self == .mb32 ? "tf.img" : "tf-\(rawValue).img"
    }

    /// Maximum supported custom image size (32 GiB).
    public static let maxCustomImageBytes: UInt64 = 32 * 1024 * 1024 * 1024
    public static let minCustomImageBytes: UInt64 = 512 * 1024
}

public enum SDIOBusWidth: Int, Sendable, Equatable {
    case oneBit = 1
    case fourBit = 4

    public var label: String {
        self == .fourBit ? "4-bit (D0–D3)" : "1-bit (D0)"
    }
}

public enum SDIOCardState: Int, Sendable, Equatable {
    case idle = 0
    case ready = 1
    case ident = 2
    case standby = 3
    case transfer = 4
    case data = 5
    case receive = 6
    case programming = 7
    case disconnected = 8

    public var label: String {
        switch self {
        case .idle: return "IDLE"
        case .ready: return "READY"
        case .ident: return "IDENT"
        case .standby: return "STBY"
        case .transfer: return "TRAN"
        case .data: return "DATA"
        case .receive: return "RCV"
        case .programming: return "PRG"
        case .disconnected: return "DIS"
        }
    }
}

public struct SDIOSnapshot: Sendable, Equatable {
    public let inserted: Bool
    public let capacityBytes: UInt64
    public let highCapacity: Bool
    public let busWidth: SDIOBusWidth
    public let cardState: SDIOCardState
    public let lastCommand: Int
    public let commandCount: Int
    public let readBlocks: Int
    public let writeBlocks: Int
    public let dmaRxBlocks: Int
    public let dmaTxBlocks: Int
    public let dmaRxBytes: UInt64
    public let dmaTxBytes: UInt64
    public let lastLBA: UInt32
    public let dctrl: UInt32
    public let sta: UInt32
    public let clkcr: UInt32
    public let errorCount: Int
    public let readOnly: Bool
    public let timeoutInjected: Bool

    public init(
        inserted: Bool,
        capacityBytes: UInt64,
        highCapacity: Bool,
        busWidth: SDIOBusWidth,
        cardState: SDIOCardState,
        lastCommand: Int,
        commandCount: Int,
        readBlocks: Int,
        writeBlocks: Int,
        dmaRxBlocks: Int,
        dmaTxBlocks: Int,
        dmaRxBytes: UInt64,
        dmaTxBytes: UInt64,
        lastLBA: UInt32,
        dctrl: UInt32,
        sta: UInt32,
        clkcr: UInt32,
        errorCount: Int,
        readOnly: Bool = false,
        timeoutInjected: Bool = false
    ) {
        self.inserted = inserted
        self.capacityBytes = capacityBytes
        self.highCapacity = highCapacity
        self.busWidth = busWidth
        self.cardState = cardState
        self.lastCommand = lastCommand
        self.commandCount = commandCount
        self.readBlocks = readBlocks
        self.writeBlocks = writeBlocks
        self.dmaRxBlocks = dmaRxBlocks
        self.dmaTxBlocks = dmaTxBlocks
        self.dmaRxBytes = dmaRxBytes
        self.dmaTxBytes = dmaTxBytes
        self.lastLBA = lastLBA
        self.dctrl = dctrl
        self.sta = sta
        self.clkcr = clkcr
        self.errorCount = errorCount
        self.readOnly = readOnly
        self.timeoutInjected = timeoutInjected
    }

    public var dmaEnabled: Bool { (dctrl & (1 << 3)) != 0 }
    public var transferActive: Bool { (dctrl & 1) != 0 }
    public var isWideBusClock: Bool { ((clkcr >> 11) & 3) == 1 }

    public var capacityText: String {
        if capacityBytes >= 1024 * 1024 * 1024 {
            let gb = Double(capacityBytes) / Double(1024 * 1024 * 1024)
            return String(format: "%.1f GiB", gb)
        }
        let mb = Double(capacityBytes) / Double(1024 * 1024)
        return String(format: "%.0f MiB", mb)
    }

    public static func parse(_ raw: String) throws -> SDIOSnapshot {
        let fields = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard (fields.count == 18 || fields.count >= 20),
              let ins = Int(fields[0]),
              let cap = UInt64(fields[1]),
              let hc = Int(fields[2]),
              let bw = Int(fields[3]),
              let st = Int(fields[4]),
              let lastCmd = Int(fields[5]),
              let cmdCnt = Int(fields[6]),
              let rdBlk = Int(fields[7]),
              let wrBlk = Int(fields[8]),
              let dmaRxBlk = Int(fields[9]),
              let dmaTxBlk = Int(fields[10]),
              let dmaRxB = UInt64(fields[11]),
              let dmaTxB = UInt64(fields[12]),
              let lba = UInt32(fields[13]),
              let dctrl = UInt32(fields[14], radix: 16),
              let sta = UInt32(fields[15], radix: 16),
              let clkcr = UInt32(fields[16], radix: 16),
              let errCnt = Int(fields[17]) else {
            throw LabFailure("SDIO 状态快照格式无效：\(raw)")
        }
        let ro = fields.count >= 20 ? (Int(fields[18]) ?? 0) != 0 : false
        let to = fields.count >= 20 ? (Int(fields[19]) ?? 0) != 0 : false
        return SDIOSnapshot(
            inserted: ins != 0,
            capacityBytes: cap,
            highCapacity: hc != 0,
            busWidth: bw == 4 ? .fourBit : .oneBit,
            cardState: SDIOCardState(rawValue: st) ?? .idle,
            lastCommand: lastCmd,
            commandCount: cmdCnt,
            readBlocks: rdBlk,
            writeBlocks: wrBlk,
            dmaRxBlocks: dmaRxBlk,
            dmaTxBlocks: dmaTxBlk,
            dmaRxBytes: dmaRxB,
            dmaTxBytes: dmaTxB,
            lastLBA: lba,
            dctrl: dctrl,
            sta: sta,
            clkcr: clkcr,
            errorCount: errCnt,
            readOnly: ro,
            timeoutInjected: to
        )
    }
}
