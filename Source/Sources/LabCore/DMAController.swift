import Foundation

/// STM32F407 DMA 传输方向（SxCR.DIR[7:6]）。
public enum DMADirection: Int, Equatable, Sendable {
    case p2m = 0
    case m2p = 1
    case m2m = 2
    case reserved = 3

    public var label: String {
        switch self {
        case .p2m: return "外设 → 内存"
        case .m2p: return "内存 → 外设"
        case .m2m: return "内存 → 内存"
        case .reserved: return "保留"
        }
    }
}

/// STM32F407 DMA 数据流工作模式。
public enum DMAWorkMode: String, Equatable, Sendable {
    case normal = "normal"
    case circular = "circular"
    case doubleBuffer = "double_buffer"

    public var label: String {
        switch self {
        case .normal: return "普通"
        case .circular: return "循环"
        case .doubleBuffer: return "双缓冲"
        }
    }
}

/// 数据流在仿真器中的路径归属：原生 DMA 仅观察，缺失路径由通用引擎接管，禁止双重搬运。
public enum DMAPathOwnership: String, Equatable, Sendable {
    case idle = "idle"
    case observeNative = "observe_native"
    case managedCopy = "managed_copy"
    case managedTX = "managed_tx"
    case managedSPI = "managed_spi"
    case managedI2C = "managed_i2c"
    case directSDIO = "direct_sdio"
}

/// DMA 配置与运行时错误码（禁止静默修正通道或越界地址）。
public enum DMAStreamError: String, Equatable, Sendable {
    case none = "none"
    case dma1M2MUnsupported = "dma1_m2m_unsupported"
    case invalidChannel = "invalid_channel"
    case outOfBounds = "out_of_bounds"
    case misaligned = "misaligned"
    case zeroNDTR = "zero_ndtr"
    case widthMismatch = "width_mismatch"
    case illegalDirection = "illegal_direction"
    case midTransferDisable = "mid_transfer_disable"
    case i2cNack = "i2c_nack"
}

/// 单个 DMA Stream 的完整配置、运行状态、计数与路径归属快照。
public struct DMAStreamRecord: Identifiable, Equatable, Sendable {
    public let controller: Int
    public let index: Int
    public let pathOwnership: DMAPathOwnership
    public let requestSource: String
    public let channel: Int
    public let priority: Int
    public let direction: DMADirection
    public let workMode: DMAWorkMode
    public let enabled: Bool
    public let peripheralBits: Int
    public let memoryBits: Int
    public let peripheralIncrement: Bool
    public let memoryIncrement: Bool
    public let peripheralAddress: UInt32
    public let memory0Address: UInt32
    public let memory1Address: UInt32
    public let initialCount: Int
    public let remainingCount: Int
    public let statusFlags: UInt32
    public let htCount: Int
    public let tcCount: Int
    public let teCount: Int
    public let switchCount: Int
    public let abortCount: Int
    public let lastError: DMAStreamError

    public var id: String { "DMA\(controller)_S\(index)" }
    public var stream: DMAStream? { DMAStream(controller, index) }
    public var feif: Bool { (statusFlags & 0x01) != 0 }
    public var dmeif: Bool { (statusFlags & 0x04) != 0 }
    public var teif: Bool { (statusFlags & 0x08) != 0 }
    public var htif: Bool { (statusFlags & 0x10) != 0 }
    public var tcif: Bool { (statusFlags & 0x20) != 0 }
}

/// 单个 DMA 控制器（DMA1 或 DMA2）全部 8 个 Stream 的运行时快照。
public struct DMAControllerSnapshot: Equatable, Sendable {
    public let controller: Int
    public let streams: [DMAStreamRecord]

    public func stream(_ index: Int) -> DMAStreamRecord? {
        streams.first { $0.index == index }
    }

    /// 解析 `DMAINV_<controller>|<s0>;<s1>;...;<s7>`
    public static func parse(_ raw: String) throws -> DMAControllerSnapshot {
        let cleaned = raw.hasPrefix("DMAINV_") ? String(raw.dropFirst(7)) : raw
        let parts = cleaned.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let controller = Int(parts[0]), (1...2).contains(controller) else {
            throw LabFailure("DMA 控制器快照头部无效。")
        }
        let items = parts[1].split(separator: ";", omittingEmptySubsequences: true)
        guard items.count == 8 else {
            throw LabFailure("DMA 控制器快照数据流数量无效。")
        }
        var records: [DMAStreamRecord] = []
        for item in items {
            let f = item.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 24,
                  let idx = Int(f[0]), (0...7).contains(idx),
                  let ownership = DMAPathOwnership(rawValue: String(f[1])),
                  let ch = Int(f[3]), (0...7).contains(ch),
                  let pl = Int(f[4]), (0...3).contains(pl),
                  let dirRaw = Int(f[5]), let dir = DMADirection(rawValue: dirRaw),
                  let mode = DMAWorkMode(rawValue: String(f[6])),
                  let en = Int(f[7]),
                  let pbits = Int(f[8]), [8, 16, 32].contains(pbits),
                  let mbits = Int(f[9]), [8, 16, 32].contains(mbits),
                  let pinc = Int(f[10]), let minc = Int(f[11]),
                  let par = UInt32(f[12], radix: 16),
                  let m0 = UInt32(f[13], radix: 16),
                  let m1 = UInt32(f[14], radix: 16),
                  let initCnt = Int(f[15]), initCnt >= 0,
                  let remCnt = Int(f[16]), remCnt >= 0,
                  let status = UInt32(f[17], radix: 16),
                  let ht = Int(f[18]), ht >= 0,
                  let tc = Int(f[19]), tc >= 0,
                  let te = Int(f[20]), te >= 0,
                  let sw = Int(f[21]), sw >= 0,
                  let ab = Int(f[22]), ab >= 0,
                  let err = DMAStreamError(rawValue: String(f[23])) else {
                throw LabFailure("DMA 数据流快照项格式无效。")
            }
            records.append(DMAStreamRecord(
                controller: controller,
                index: idx,
                pathOwnership: ownership,
                requestSource: String(f[2]),
                channel: ch,
                priority: pl,
                direction: dir,
                workMode: mode,
                enabled: en != 0,
                peripheralBits: pbits,
                memoryBits: mbits,
                peripheralIncrement: pinc != 0,
                memoryIncrement: minc != 0,
                peripheralAddress: par,
                memory0Address: m0,
                memory1Address: m1,
                initialCount: initCnt,
                remainingCount: remCnt,
                statusFlags: status,
                htCount: ht,
                tcCount: tc,
                teCount: te,
                switchCount: sw,
                abortCount: ab,
                lastError: err
            ))
        }
        return DMAControllerSnapshot(controller: controller, streams: records)
    }
}

/// STM32F407 RM0090 通用 DMA 传输合法性校验器（显式拒绝非法通道、DMA1 M2M、越界/CCM 与未对齐地址）。
public enum DMATransferValidator {
    public static func isValidSRAM(_ address: UInt32, length: UInt64) -> Bool {
        guard length > 0 else { return false }
        let start = UInt64(address)
        return start >= 0x2000_0000 && start + length <= 0x2002_0000
    }

    public static func isValidReadMemory(_ address: UInt32, length: UInt64) -> Bool {
        guard length > 0 else { return false }
        let start = UInt64(address)
        let inSRAM = start >= 0x2000_0000 && start + length <= 0x2002_0000
        let inFlash = start >= 0x0800_0000 && start + length <= 0x0810_0000
        return inSRAM || inFlash
    }

    public static func requestSourceLabel(controller: Int, stream: Int, channel: Int, direction: DMADirection, par: UInt32) -> String {
        if direction == .m2m { return "MEM2MEM" }
        if controller == 2 && (stream == 0 || stream == 4) && par == 0x4001_204C {
            return channel == 0 ? "ADC1" : "ADC1(CH\(channel)!)"
        }
        if controller == 2 && (stream == 3 || stream == 6) && par == 0x4001_2C80 {
            return channel == 4 ? "SDIO" : "SDIO(CH\(channel)!)"
        }
        if controller == 2 && par == 0x4001_1004 {
            if direction == .m2p && stream == 7 { return channel == 4 ? "USART1_TX" : "USART1_TX(CH\(channel)!)" }
            if direction == .p2m && (stream == 2 || stream == 5) { return channel == 4 ? "USART1_RX" : "USART1_RX(CH\(channel)!)" }
        }
        if controller == 2 && par == 0x4001_300C {
            if direction == .m2p && (stream == 3 || stream == 5) { return channel == 3 ? "SPI1_TX" : "SPI1_TX(CH\(channel)!)" }
            if direction == .p2m && (stream == 0 || stream == 2) { return channel == 3 ? "SPI1_RX" : "SPI1_RX(CH\(channel)!)" }
        }
        if controller == 1 && par == 0x4000_4404 {
            if direction == .m2p && stream == 6 { return channel == 4 ? "USART2_TX" : "USART2_TX(CH\(channel)!)" }
            if direction == .p2m && stream == 5 { return channel == 4 ? "USART2_RX" : "USART2_RX(CH\(channel)!)" }
        }
        if controller == 1 && par == 0x4000_5410 {
            if direction == .m2p && (stream == 6 || stream == 7) { return channel == 1 ? "I2C1_TX" : "I2C1_TX(CH\(channel)!)" }
            if direction == .p2m && (stream == 0 || stream == 5) { return channel == 1 ? "I2C1_RX" : "I2C1_RX(CH\(channel)!)" }
        }
        if controller == 1 && par == 0x4000_5810 {
            if direction == .m2p && stream == 7 { return channel == 7 ? "I2C2_TX" : "I2C2_TX(CH\(channel)!)" }
            if direction == .p2m && (stream == 2 || stream == 3) { return channel == 7 ? "I2C2_RX" : "I2C2_RX(CH\(channel)!)" }
        }
        return "CH\(channel)"
    }

    /// 依据 STM32F407 RM0090 规则核对通道、方向、数据宽度、对齐与 SRAM/Flash 边界。
    public static func validate(
        controller: Int,
        stream: Int,
        cr: UInt32,
        ndtr: UInt32,
        par: UInt32,
        m0ar: UInt32,
        m1ar: UInt32 = 0
    ) -> DMAStreamError {
        let dirRaw = Int((cr >> 6) & 3)
        guard let dir = DMADirection(rawValue: dirRaw), dir != .reserved else {
            return .illegalDirection
        }
        let count = UInt64(ndtr & 0xFFFF)
        guard count > 0 else { return .zeroNDTR }
        let psizeCode = Int((cr >> 11) & 3)
        let msizeCode = Int((cr >> 13) & 3)
        guard psizeCode < 3, msizeCode < 3 else { return .widthMismatch }
        let pBytes = UInt64(1 << psizeCode)
        let mBytes = UInt64(1 << msizeCode)
        let pinc = (cr & (1 << 9)) != 0
        let minc = (cr & (1 << 10)) != 0
        let dbm = (cr & (1 << 18)) != 0
        let chsel = Int((cr >> 25) & 7)

        let mSpan = minc ? count * mBytes : mBytes
        if m0ar % UInt32(mBytes) != 0 { return .misaligned }
        let m0Valid = (dir == .m2p) ? isValidReadMemory(m0ar, length: mSpan) : isValidSRAM(m0ar, length: mSpan)
        if !m0Valid { return .outOfBounds }
        if dbm {
            if m1ar % UInt32(mBytes) != 0 { return .misaligned }
            if !isValidSRAM(m1ar, length: mSpan) { return .outOfBounds }
        }

        if dir == .m2m {
            if controller == 1 { return .dma1M2MUnsupported }
            if psizeCode != msizeCode { return .widthMismatch }
            let pSpan = pinc ? count * pBytes : pBytes
            if par % UInt32(pBytes) != 0 { return .misaligned }
            if !isValidReadMemory(par, length: pSpan) { return .outOfBounds }
            return .none
        }

        // 外设通道合法性检查（禁止静默修正通道）
        if controller == 2 && par == 0x4001_204C {
            if !((stream == 0 || stream == 4) && dir == .p2m && chsel == 0) { return .invalidChannel }
        } else if controller == 2 && par == 0x4001_2C80 {
            if !((stream == 3 || stream == 6) && chsel == 4) { return .invalidChannel }
        } else if controller == 2 && par == 0x4001_1004 {
            if dir == .m2p && !(stream == 7 && chsel == 4) { return .invalidChannel }
            if dir == .p2m && !((stream == 2 || stream == 5) && chsel == 4) { return .invalidChannel }
        } else if controller == 2 && par == 0x4001_300C {
            if dir == .m2p && !((stream == 3 || stream == 5) && chsel == 3) { return .invalidChannel }
            if dir == .p2m && !((stream == 0 || stream == 2) && chsel == 3) { return .invalidChannel }
        } else if controller == 1 && par == 0x4000_4404 {
            if dir == .m2p && !(stream == 6 && chsel == 4) { return .invalidChannel }
            if dir == .p2m && !(stream == 5 && chsel == 4) { return .invalidChannel }
        } else if controller == 1 && par == 0x4000_5410 {
            if dir == .m2p && !((stream == 6 || stream == 7) && chsel == 1) { return .invalidChannel }
            if dir == .p2m && !((stream == 0 || stream == 5) && chsel == 1) { return .invalidChannel }
        } else if controller == 1 && par == 0x4000_5810 {
            if dir == .m2p && !(stream == 7 && chsel == 7) { return .invalidChannel }
            if dir == .p2m && !((stream == 2 || stream == 3) && chsel == 7) { return .invalidChannel }
        }

        return .none
    }
}

public extension LabSession {
    /// 获取 DMA1 或 DMA2 全部 8 个 Stream 的通用传输配置、计数与状态快照。
    func dmaControllerSnapshot(_ controller: Int) throws -> DMAControllerSnapshot {
        guard (1...2).contains(controller) else { throw LabFailure("DMA 控制器编号无效（仅支持 1 或 2）。") }
        let device = controller == 2 ? "rx1" : "rx2"
        let raw = try tagged("sysbus.\(device) StreamInventory", "DMAINV_")
        return try DMAControllerSnapshot.parse(raw)
    }

    /// 获取 DMA1 与 DMA2 全部 16 个 Stream 的统一快照。
    func allDMAStreams() throws -> [DMAStreamRecord] {
        try dmaControllerSnapshot(1).streams + dmaControllerSnapshot(2).streams
    }
}
