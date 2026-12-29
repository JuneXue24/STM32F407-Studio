import Foundation

/// Explicitly selected simulation only. Never represent a real fingerprint or persistent identity.
public enum MG200Mode: String, CaseIterable, Sendable {
    case off, normal, absent, stale, checksum, timeout

    public var title: String {
        switch self {
        case .off: "未连接"
        case .normal: "自动按放 · 正常应答"
        case .absent: "无手指"
        case .stale: "注册时返回旧 0x51"
        case .checksum: "注册应答校验错误"
        case .timeout: "注册无应答"
        }
    }
}

public struct MG200Report: Sendable {
    public let mode: MG200Mode
    public let manual: Bool
    public var scenario: String { manual ? "三次手动按放 · 其余自动" : mode.title }
    public let powered, detected: Bool
    public let registered: Int
    public let rejected: Int
    public let received, transmitted: Data
    public let events: [MG200Event]
    public let transitions: [String]
    public let requests: Int
    public let pending: Int

    // Snapshot header, then (time_us, tag, value) records. Only tag 1 represents bytes actually
    // delivered to the virtual USART. Partial replies must remain visible.
    public init(mode: MG200Mode, snapshot: Data, manual: Bool = false) throws {
        guard snapshot.count >= 9, snapshot.count <= 9 + 6*65536, (snapshot.count-9).isMultiple(of: 6) else {
            throw LabFailure("MG200 采样长度异常。")
        }
        let bytes = Array(snapshot)
        guard mode != .off, bytes[0] == 2, bytes[1] <= 1, bytes[2] <= bytes[1],
              bytes[5] <= 8, bytes[6] == 0, bytes[4] == 0 || (bytes[4] == 1 && bytes[3] == 0) else { throw LabFailure("MG200 记录溢出或格式异常。") }
        self.manual = manual
        self.mode = mode
        powered = bytes[1] == 1
        detected = bytes[2] == 1
        registered = Int(bytes[3]) + Int(bytes[4])*256
        pending = Int(bytes[5])
        rejected = Int(bytes[7]) + Int(bytes[8])*256
        var lines = [String](), frame = [UInt8](), rx = Data()
        var tx = Data(), log = [MG200Event]()
        var count = 0
        var time: UInt32 = 0
        var expected: UInt8?
        func record(_ s: String) {
            if lines.count < 128 { lines.append("\(time) µs · " + s) }
            else if lines.count == 128 { lines.append("仅显示前 128 条记录。") }
        }
        func flush() {
            if !frame.isEmpty { record("RX 不完整 · \(frame.count)/8 字节"); frame.removeAll() }
        }
        for i in stride(from: 9, to: bytes.count, by: 6) {
            var stamp: UInt32 = 0
            for j in 0..<4 { stamp |= UInt32(bytes[i+j]) << (8*j) }
            guard stamp >= time, let kind = MG200Event.Kind(rawValue: bytes[i+4]) else {
                throw LabFailure("MG200 事件类型或时间顺序异常。")
            }
            time = stamp
            let value = bytes[i+5]
            if (kind == .power || kind == .detect) && value > 1 {
                throw LabFailure("MG200 GPIO 电平异常。")
            }
            log.append(MG200Event(us: stamp, kind: kind, value: value))
            switch kind {
            case .command:
                flush()
                expected = value
                count += 1
                record(String(format: "TX 请求 0x%02X", value))
            case .rx:
                rx.append(value)
                frame.append(value)
                if frame.count == 8 {
                    let hex = frame.map { String(format: "%02X", $0) }.joined(separator: " ")
                    let check = frame[1...5].reduce(UInt8(0), &+)
                    var status = String(format: "状态 0x%02X · 参数 %d", frame[4], frame[5])
                    if !frame.starts(with: [0x6c,0x62,0x63]) { status = "帧头或地址错误" }
                    else if let expected, frame[3] != expected {
                        status = String(format: "命令不匹配（4）· 期望 0x%02X，收到 0x%02X", expected, frame[3])
                    }
                    else if check != frame[7] {
                        status = String(format: "校验错误（5）· 期望 0x%02X，收到 0x%02X", check, frame[7])
                    } else if frame[6] != 0 { status = "预留字节非零" }
                    record("RX \(hex) · \(status)")
                    frame.removeAll(keepingCapacity: true)
                }
            case .power:
                flush()
                record("PC1 " + (value == 0 ? "断电" : "上电"))
            case .detect: record("PC0 " + (value == 0 ? "松开" : "按下"))
            case .drop: record("注册应答已按设置丢弃")
            case .reject: record("请求无效或模块忙，未应答")
            case .tx: tx.append(value)
            }
        }
        flush()
        events = log
        transmitted = tx
        received = rx
        transitions = lines
        requests = count
    }

    public var csv: Data {
        var text = "time_us,event,value_hex\n"
        for e in events {
            text += "\(e.us),\(e.kind)," + String(format: "0x%02X\n", e.value)
        }
        return Data(text.utf8)
    }

    public var summary: String {
        "MG200 · \(scenario) · PC1 \(powered ? 1 : 0) · PC0 \(detected ? 1 : 0) · 请求 \(requests) · RX \(received.count) B · 已登记 \(registered) 个 ID · 拒绝 \(rejected) · 待发 \(pending) B"
    }
}

public struct MG200Event: Sendable {
    public enum Kind: UInt8, Sendable {
        case command, rx, power, detect, drop, reject, tx
    }
    public let us: UInt32
    public let kind: Kind
    public let value: UInt8
}

extension SmartLockRun {
    public func validateMG200() throws {
        guard let mg = mg200, let last = samples.last, last.exception == 0, warnings.isEmpty,
              mg.powered, mg.detected == (mg.mode != .absent), mg.pending == 0 else { throw LabFailure("MG200 自检异常或应答未结束。") }
        if manualTouches {
            let edges = mg.events.filter { $0.kind == .detect }.prefix(6)
            guard edges.map(\.value) == [1, 0, 1, 0, 1, 0],
                  edges.map({ Int($0.us) }) == Self.touchTimes.map({ $0 * 1000 }),
                  samples.map(\.milliseconds) == Self.touchTimes + [100],
                  samples.map(\.ram4) == [0, 8, 8, 16, 16, 24, 136] else {
                throw LabFailure("手动按放的 PC0 边沿或 USART6 分段计数异常。")
            }
        }
        let expected: (code: UInt32, requests: Int, bytes: Int, templates: Int)
        switch mg.mode {
        case .off: throw LabFailure("MG200 自检需要连接模型。")
        case .absent: expected = (0xb2,1,8,0)
        case .stale: expected = (4,4,32,1)
        case .checksum: expected = (5,4,32,1)
        case .timeout: expected = (6,4,24,1)
        case .normal: expected = (0x200,17,136,0)
        }
        guard last.ram0 == expected.code, mg.requests == expected.requests, mg.received.count == expected.bytes,
              last.ram4 == UInt32(expected.bytes), last.ram18 == UInt32(expected.bytes / 8),
              mg.events.filter({ $0.kind == .drop }).count == (mg.mode == .timeout ? 1 : 0),
              mg.registered == expected.templates, mg.rejected == 0,
              uart6.count == expected.requests * 7, mg.transmitted == uart6, last.hclk == 84_000_000 else {
            throw LabFailure("MG200 自检失败，固件结果 \(hex(last.ram0))，接收 \(last.ram4) B，IDLE \(last.ram18) 次。\(mg.summary)")
        }
    }
}
