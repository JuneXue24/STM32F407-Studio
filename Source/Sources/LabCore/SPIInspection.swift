import Foundation

public struct NORWritePlan {
    public let range: Range<Int>
    public var pages: Int { ((range.upperBound-1) >> 8) - (range.lowerBound >> 8) + 1 }

    public init?(address: Int, count: Int) {
        guard (0..<MediaChip.nor.imageSize).contains(address), count > 0,
              count <= MediaChip.nor.imageSize - address else { return nil }
        range = address..<(address + count)
    }

    public func chunk(_ index: Int) -> Range<Int>? {
        guard (0..<pages).contains(index) else { return nil }
        let page = (range.lowerBound & ~255) + index * 256
        return max(page,range.lowerBound)..<min(page+256,range.upperBound)
    }
}

public extension NORTransaction {
    var diagnosis: String? {
        if trailingBits > 0 { return "片选提前释放，最后一个字节只采到 \(trailingBits)/8 位。请补齐时钟。" }
        if [2,3,11,0x20,0x52,0xd8].contains(opcode), length < 4 {
            return "地址不完整，仅发送 \(length-1)/3 字节。请从高位开始发送 24 位地址。"
        }
        if opcode == 11 && length == 4 { return "快速读取缺少 1 个空字节及后续数据时钟。" }
        if isTransfer && payloadCount == 0 {
            return opcode == 2 ? "页编程没有数据。检查长度变量能否表示 256。" : "未提供读数据的时钟，请继续发送空字节。"
        }
        if [5,0x35,0x15,0x9f].contains(opcode), length == 1 { return "只发送了指令，需要继续提供时钟才能读到响应。" }
        if rejected {
            switch result {
            case "BUSY": return "芯片仍忙。先用 05h 轮询 BUSY 清零，再重新发送指令。"
            case "NO_WEL": return "未写使能。每段写入前都要单独发送 06h 并释放片选。"
            case "PROTECTED": return "目标区域受保护，请核对 SR1 和 SR2 的保护范围。"
            case "SRL_LOCK", "SRP_LOCK": return "状态寄存器已锁定，请检查 SRL、SRP 和 /WP。"
            case "INCOMPLETE": return "帧长度不符合指令要求，请核对片选边界和字节数。"
            default: return "芯片处于休眠状态。"
            }
        }
        if wraps, let address {
            let room = 256 - (address & 255)
            return "页内回绕。首段最多 \(room) B，第 \(room+1) 字节会回到 " +
                String(format: "0x%06X", address & ~255) + "。跨页写入请分段。"
        }
        return nil
    }

    func phase(at index: Int) -> String {
        if index == 0 { return "指令" }
        if [2,3,11,0x20,0x52,0xd8,0x90].contains(opcode), (1...3).contains(index) {
            return ["地址 A23–16","地址 A15–8","地址 A7–0"][index-1]
        }
        if opcode == 11 && index == 4 { return "空字节" }
        if isTransfer, let addr = destination(index-header) {
            return (opcode == 2 ? "发送" : "读回") + String(format: " [%d] · 0x%06X", index-header, addr)
        }
        if [5,0x35,0x15].contains(opcode) { return "状态寄存器" }
        if opcode == 0x9f && index <= 3 { return ["厂商 ID", "存储类型", "容量代码"][index-1] }
        return "数据"
    }
}

// Match a recorded CS interval and check each sampling edge against the peripheral's byte log.
// A decoded byte by itself cannot establish a clock period.
public struct SPICapture {
    public static var config: TraceConfig {
        let pins = ["PA5","PA7","PA6","PB14"].compactMap(Pin.init).map(TraceSource.gpio)
        return TraceConfig(sources: pins + [TraceSource.buses[5]])
    }
    public let samples: [Int64]
    public let interval: ClosedRange<Int64>
    public let signals: [TraceSeries]

    public init?(_ tx: NORTransaction, frame: TraceFrame, config: TraceConfig) {
        guard tx.gpioMode != nil, tx.trailingBits == 0,
              Set(config.sources.map(\.id)).isSuperset(of: [5,7,6,30,261]),
              frame.initial.count > 261, frame.omitted == 0,
              let match = StorageSnapshot.spiInterval(tx.rawEvent, in: frame),
              match.time >= max(frame.start,frame.availableFrom), match.end <= frame.end, match.time < match.end
        else { return nil }
        let signals = Self.config.sources.prefix(4).map { frame.series($0) }
        let times = signals[0].events.filter {
            $0.value == 1 && $0.time >= match.time && $0.time <= match.end
        }.map(\.time)
        guard tx.length <= times.count / 8, times.count == tx.length * 8 else { return nil }
        for (n, time) in times.enumerated() {
            guard (n == 0 || time > times[n-1]), signals[3].value(at: time) == 0 else { return nil }
            if n/8 < tx.tx.count {
                let shift = 7 - n % 8
                guard signals[1].value(at: time) == Int32((tx.tx[n/8] >> shift) & 1),
                      signals[2].value(at: time) == Int32((tx.rx[n/8] >> shift) & 1) else { return nil }
            }
        }
        self.signals = signals
        samples = times
        interval = match.time...match.end
    }

    public func window(byte: Int) -> ClosedRange<Int64>? {
        guard (0..<(samples.count/8)).contains(byte) else { return nil }
        let first = byte*8
        let last = first+7
        let start = first == 0 ? interval.lowerBound : samples[first-1]+(samples[first]-samples[first-1])/2
        let end = last+1 == samples.count ? interval.upperBound : samples[last]+(samples[last+1]-samples[last])/2
        return start...end
    }
}
