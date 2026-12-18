import Foundation

public struct IdleFrame: Identifiable, Sendable {
    public let id: Int
    public let time: Int64
    public let lastByteTime: Int64?
    public var observationDelay: Int64? { lastByteTime.map { time - $0 } }
    public let stream: Int
    public let remaining: Int
    public let count: Int
    public let interruptEnabled: Bool
    public let bytes: Data
    public let rejectedRequests: Int?
    public let crc: IdleCRC
    public let eventRange: ClosedRange<Int>?
    public let layout: IdleLayout?

    init(_ text: Substring) throws {
        let f = text.split(separator: " ")
        guard [7,8,9,11,12].contains(f.count), let id = Int(f[0]), id > 0, let stamp = Int64(f[1]), stamp >= 0,
              let stream = Int(f[2]), [2,5].contains(stream), let left = Int(f[3]), (0...65535).contains(left),
              let count = Int(f[4]), count >= 0, ["0","1"].contains(f[5]) else { throw LabFailure("IDLE 记录无效。") }
        if f.count >= 8 {
            guard let last = Int64(f[7]), count == 0 ? last == -1 : (0...stamp).contains(last) else {
                throw LabFailure("IDLE 末字节时间无效。")
            }
            lastByteTime = last == -1 ? nil : last
        } else {
            lastByteTime = nil
        }
        if f.count >= 9 {
            guard let refused = Int(f[8]), refused >= 0 else { throw LabFailure("IDLE 拒绝次数无效。") }
            rejectedRequests = refused
        } else {
            rejectedRequests = nil
        }
        if f.count >= 11 {
            guard let start = Int(f[9]), let end = Int(f[10]),
                  (start == -1 && end == -1) || (count > 0 && start >= 0 && start <= end && end < Int.max)
            else { throw LabFailure("IDLE 事件序号范围无效。") }
            eventRange = start == -1 ? nil : start...end
        } else {
            eventRange = nil
        }
        if f.count == 12 && f[11] != "-" {
            guard eventRange != nil, rejectedRequests == 0 else { throw LabFailure("IDLE 布局缺少有效帧。") }
            layout = try IdleLayout(f[11])
        } else {
            layout = nil
        }
        self.id = id
        time = stamp
        self.stream = stream
        remaining = left
        self.count = count
        interruptEnabled = f[5] == "1"
        let limit = f.count >= 9 ? 256 : 128
        bytes = try LineEnding.none.decodeHex(f[6] == "-" ? "" : String(f[6]), maximum: limit)
        guard bytes.count == min(limit, count) else { throw LabFailure("IDLE 数据长度不一致。") }
        crc = IdleCRC(bytes: bytes, count: count, rejected: rejectedRequests ?? 0)
    }

    public static func crc16(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xffff
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = crc & 1 == 0 ? crc >> 1 : (crc >> 1) ^ 0xa001 }
        }
        return crc
    }

    public var modbus: String {
        if crc == .rejected { return "有 DMA 请求被拒，无法核对整帧 CRC。" }
        if crc == .truncated { return "仅保留前 \(bytes.count) B，无法核对整帧 CRC。" }
        guard count >= 4 else { return "至少需要地址、功能码和 2 B CRC。" }
        let code = bytes[1]
        let name: [UInt8:String] = [1:"读线圈",2:"读离散输入",3:"读保持寄存器",4:"读输入寄存器",
                                    5:"写单个线圈",6:"写单个寄存器",15:"写多个线圈",16:"写多个寄存器"]
        var output = String(format: "站号 %d · 功能码 %02X", Int(bytes[0]), Int(code))
        if code & 128 != 0, count == 5 { output += String(format: " · 异常码 %02X", Int(bytes[2])) }
        else if let label = name[code] { output += " · " + label }
        switch crc {
        case .valid(let value):
            output += String(format: " · CRC 正确 0x%04X", Int(value))
        case .mismatch(let received, let calculated):
            output += String(format: " · CRC 错误，收到 0x%04X，计算值 0x%04X", Int(received), Int(calculated))
        default: break
        }
        return output
    }
}

public struct SerialDMAState: Sendable {
    public let uart: Int
    public let stream: DMAStream
    public let control, peripheral, memory, fifo, cr1, cr3: UInt32
    public let capacity, remaining, received, wraps, rejected, pending, first: Int
    public let bytes: Data
    public let secondMemory: UInt32
    public let secondBytes: Data
    public var isDouble: Bool { control & (1 << 18) != 0 }
    public var bank: Int { isDouble && control & (1 << 19) != 0 ? 1 : 0 }
    public let frames: [IdleFrame]
    public var circular: Bool { control & 256 != 0 }
    public var enabled: Bool { control & 1 != 0 }
    public var idleEnabled: Bool { cr1 & 16 != 0 }
    public var channel: Int { Int(control >> 25 & 7) }
    public var cursor: Int? {
        guard capacity > 0, remaining > 0, remaining <= capacity, enabled, !bytes.isEmpty else { return nil }
        return capacity - remaining
    }
    public var priority: UInt32 { (control >> 16) & 3 }
    public var unconfigured: Bool {
        cr3 & 64 == 0 && control == 0 && peripheral == 0 && memory == 0 && secondMemory == 0 &&
        capacity == 0 && remaining == 0 && received == 0 && pending == 0 && rejected == 0
    }
    public var warnings: [String] {
        if unconfigured { return [] }
        var issues: [String] = []
        if cr1 & 0x2004 != 0x2004 { issues.append("请开启 USART 和接收器（UE、RE）。") }
        if cr3 & 64 == 0 { issues.append("CR3.DMAR 未开启，接收请求不会送到 DMA。") }
        if !idleEnabled { issues.append("IDLEIE 未开启，固件需要轮询 IDLE。") }
        if !enabled { issues.append(!circular && capacity > 0 && remaining == 0 ? "普通模式接收完成，请重新装载。" : "DMA 数据流未使能。") }
        if channel != 4 { issues.append("USART\(uart) RX 应选 CH4。") }
        if peripheral != (uart == 1 ? 0x40011004 : 0x40004404) { issues.append("PAR 未指向 USART\(uart)_DR。") }
        if control & 0x7ec0 != 0x400 || fifo & 4 != 0 { issues.append("仿真兼容性限制：接收模型仅支持外设到内存、字节宽度、MINC、直接模式。") }
        if capacity == 0 || remaining > capacity { issues.append("请检查 NDTR 初始长度。") }
        if !Board.sram.contains(memory) || capacity > Int(Board.sram.upperBound - memory) {
            issues.append("缓冲区超出 SRAM，DMA 无法访问 CCM。已阻止该接收请求。")
        }
        if isDouble {
            if !Board.sram.contains(secondMemory) || capacity > Int(Board.sram.upperBound - secondMemory) {
                issues.append("M1 缓冲区超出 SRAM，请检查 M1AR 和 NDTR。")
            } else if abs(Int(memory) - Int(secondMemory)) < capacity {
                issues.append("M0 与 M1 地址重叠，旧数据可能被覆盖。")
            }
        }
        if rejected > 0 { issues.append("配置无效或缓冲区已满，累计拒绝 \(rejected) 次请求。") }
        return issues
    }

    public init(uart: Int, report: String) throws {
        let parts = report.split(separator: "|")
        guard (1...2).contains(uart), let header = parts.first, parts.count <= 33 else {
            throw LabFailure("串口 DMA 快照无效。")
        }
        let f = header.split(separator: " ")
        let values = f.prefix(14).compactMap { Int($0) }
        guard (f.count == 15 || f.count == 17), values.count == 14, values.allSatisfy({ $0 >= 0 }),
              values.prefix(9).allSatisfy({ $0 <= Int(UInt32.max) }),
              (uart == 1 ? [2,5] : [5]).contains(values[0]), let stream = DMAStream(3-uart,values[0]),
              values[2] <= 65535, values[3] <= 65535, values[13] <= 65535 else {
            throw LabFailure("串口 DMA 参数无效。")
        }
        self.uart = uart
        self.stream = stream
        control = UInt32(values[1])
        capacity = values[2]
        remaining = values[3]
        peripheral = UInt32(values[4])
        memory = UInt32(values[5])
        fifo = UInt32(values[6])
        cr1 = UInt32(values[7])
        cr3 = UInt32(values[8])
        received = values[9]
        wraps = values[10]
        rejected = values[11]
        pending = values[12]
        first = values[13]
        bytes = try LineEnding.none.decodeHex(f[14] == "-" ? "" : String(f[14]), maximum: 64)
        guard bytes.isEmpty || (first + bytes.count <= capacity && Board.sram.contains(memory)
            && capacity <= Int(Board.sram.upperBound-memory)) else { throw LabFailure("DMA 预览范围无效。") }
        if f.count == 17 {
            guard let address = UInt32(f[15]) else { throw LabFailure("M1 地址无效。") }
            secondMemory = address
            secondBytes = try LineEnding.none.decodeHex(f[16] == "-" ? "" : String(f[16]), maximum: 64)
            guard secondBytes.isEmpty || (control & (1 << 18) != 0 && first + secondBytes.count <= capacity
                && Board.sram.contains(address) && capacity <= Int(Board.sram.upperBound - address)) else {
                throw LabFailure("M1 预览范围无效。")
            }
        } else {
            secondMemory = 0
            secondBytes = Data()
        }
        frames = try parts.dropFirst().reversed().map(IdleFrame.init)
        guard frames.allSatisfy({ uart == 1 || $0.stream == 5 }),
              zip(frames, frames.dropFirst()).allSatisfy({ $0.id > $1.id }) else {
            throw LabFailure("IDLE 数据流或帧序号无效。")
        }
    }
}

public extension LabSession {
    func serialDMA(_ uart: Int) throws -> SerialDMAState {
        guard (1...2).contains(uart) else { throw LabFailure("串口编号无效。") }
        return try SerialDMAState(uart: uart, report: tagged("sysbus.rx\(uart) Snapshot", "RXDMA_"))
    }
}
