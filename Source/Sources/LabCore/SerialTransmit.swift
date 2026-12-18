import Foundation

/// Live settings and the last transfer are intentionally separate. An ISR can
/// clear the flags, load a new address and change the bytes after a completion.
public struct SerialTransmit: Sendable {
    public enum Phase: String, Sendable { case none, active, stopped, done, error }
    public let uart: Int
    public let stream: DMAStream
    public let control, peripheral, memory, cr1, flags: UInt32
    public let dmat: Bool
    public let remaining: Int
    public let phase: Phase
    public let total, moved: Int
    public let origin, initialControl: UInt32
    public let bytes: Data

    public var enabled: Bool { control & 1 != 0 }
    public var channel: UInt32 { (control >> 25) & 7 }
    public var dataRegister: UInt32 { uart == 1 ? 0x40011004 : 0x40004404 }

    public init(uart: Int, report: String) throws {
        let f = report.split(separator: " ")
        guard (1...2).contains(uart), let route = DMAStream(3 - uart, 8 - uart), f.count == 13,
              let cr = UInt32(f[0]), let left = UInt16(f[1]), let par = UInt32(f[2]),
              let m0 = UInt32(f[3]), let cr1 = UInt32(f[4]), ["0","128"].contains(f[5]),
              let flags = UInt32(f[6]), flags & ~UInt32(0x3d) == 0,
              let phase = Phase(rawValue: String(f[7])), let total = UInt16(f[8]),
              let moved = UInt16(f[9]), moved <= total, let origin = UInt32(f[10]),
              let initial = UInt32(f[11]) else { throw LabFailure("发送 DMA 快照无效。") }
        let preview = try LineEnding.none.decodeHex(f[12] == "-" ? "" : String(f[12]), maximum: 256)
        guard preview.count == min(256, Int(moved)),
              phase != .none || (total == 0 && moved == 0),
              phase != .done || (total > 0 && moved == total) else {
            throw LabFailure("发送 DMA 记录与已搬运字节数不一致。")
        }
        self.uart = uart
        stream = route
        control = cr
        remaining = Int(left)
        peripheral = par
        memory = m0
        self.cr1 = cr1
        dmat = f[5] == "128"
        self.flags = flags
        self.phase = phase
        self.total = Int(total)
        self.moved = Int(moved)
        self.origin = origin
        initialControl = initial
        bytes = preview
    }

    public var priority: UInt32 { (control >> 16) & 3 }
    public var unconfigured: Bool {
        phase == .none && !dmat && control == 0 && remaining == 0 && peripheral == 0 && memory == 0 && flags == 0
    }

    // Only compare live state with an in-flight transfer. After TC, firmware
    // can legitimately clear the flags or reconfigure the stream.
    public var compatibilityIssue: String? {
        if phase == .active && (!enabled || control != initialControl || remaining + moved != total) {
            return "仿真状态异常：正在发送的配置或计数与启动记录不一致，请保留发送历史和固件版本。"
        }
        if control & 0x47b00 != 0 {
            return "仿真兼容性限制：串口发送模型仅支持字节宽度、固定外设地址、普通单缓冲模式。"
        }
        return nil
    }

    public var issues: [String] {
        if unconfigured { return [] }
        var result: [String] = []
        if cr1 & 0x2000 == 0 { result.append("CR1.UE 未开启串口。") }
        if cr1 & 8 == 0 { result.append("CR1.TE 未开启发送器。") }
        if !dmat { result.append("CR3.DMAT 未开启，发送请求会等待。") }
        if peripheral != dataRegister {
            result.append(String(format: "PAR 应指向 USART%d_DR，地址 0x%08X。", uart, dataRegister))
        }
        if channel != 4 { result.append("CHSEL 应选择通道 4。") }
        if control & 0xc0 != 0x40 { result.append("DIR 应设为内存到外设。") }
        if let compatibilityIssue { result.append(compatibilityIssue) }
        let increment = control & 0x400 != 0
        if !increment && remaining > 1 { result.append("MINC 关闭，将重复读取同一地址。") }
        let span = increment ? max(1, remaining) : 1
        if !Board.sram.contains(memory) || span > Int(Board.sram.upperBound - memory) {
            result.append("M0AR 或发送范围超出 DMA 可访问的 128 KiB SRAM。")
        }
        if !enabled && phase != .done && phase != .error { result.append("数据流 EN 为 0。") }
        if remaining == 0 && phase != .done { result.append("NDTR 为 0，请检查装载长度。") }
        if flags & 8 != 0 {
            if phase == .error && (initialControl >> 25) & 7 != 4 {
                result.append("TEIF：启动时选择了 CH\((initialControl >> 25) & 7)，发送需要 CH4。")
            } else if compatibilityIssue != nil {
                result.append("TEIF：仿真模型拒绝了本次传输。")
            } else {
                result.append("TEIF 已置位，请核对传输配置和地址。")
            }
        }
        return result
    }
}

public extension LabSession {
    func serialTransmit(_ uart: Int) throws -> SerialTransmit {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        return try SerialTransmit(uart: uart, report: tagged("sysbus.rx\(uart) TransmitSnapshot", "TXDMA_"))
    }
}
