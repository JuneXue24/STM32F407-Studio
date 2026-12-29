import Foundation

public enum RC522Mode: String, CaseIterable, Sendable {
    case off, card, absent, bcc, timeout
    public var title: String {
        switch self {
        case .off: "未连接"
        case .card: "虚拟卡 12 34 56 78"
        case .absent: "无卡 · TimerIRq"
        case .bcc: "防冲突 BCC 错误"
        case .timeout: "无完成标志 · 轮询超时"
        }
    }
}

public struct RC522Report: Sendable {
    public let mode: RC522Mode
    public let guided: Bool
    public var scenario: String { guided ? "放卡 → 移卡 → 再放卡" : mode.title }
    public let released: Bool
    public let antenna, reads, writes, ignored: Int
    private let events: [(us: Int, tag: Int)]

    // Stable tag order shared with XYDMFRC522. Never export user FIFO contents.
    private static let labels = ["", "PD2 复位", "PD2 释放", "软件复位", "天线开启", "天线关闭",
        "REQA 寻卡", "WUPA 唤醒", "ATQA 04 00", "防冲突 · UID 12 34 56 78 · BCC 08",
        "计算 CRC_A", "选卡 · SAK 08", "TimerIRq · 无应答", "未置完成或计时标志",
        "防冲突 · BCC 09（预期 08）", "帧错误或不支持的命令", "FIFO 溢出", "天线未开启", "HLTA 休眠", "放入教学卡", "移开教学卡"]

    public init(mode: RC522Mode, snapshot: Data, guided: Bool = false) throws {
        guard mode != .off, (16...40976).contains(snapshot.count), (snapshot.count-16) % 5 == 0 else {
            throw LabFailure("MFRC522 记录长度或场景无效。")
        }
        let b = Array(snapshot)
        guard b[0] == 1, b[1] == 0, b[2] <= 1, b[3] <= 3 else {
            throw LabFailure("MFRC522 记录溢出或格式不匹配。")
        }
        func word(_ i: Int) -> Int {
            Int(b[i]) | Int(b[i+1]) << 8 | Int(b[i+2]) << 16 | Int(b[i+3]) << 24
        }
        self.guided = guided
        self.mode = mode
        released = b[2] == 1
        antenna = Int(b[3])
        reads = word(4)
        writes = word(8)
        ignored = word(12)
        var log: [(us: Int, tag: Int)] = []
        for i in stride(from: 16, to: b.count, by: 5) {
            let t = word(i), tag = Int(b[i+4])
            guard t >= (log.last?.us ?? 0), tag > 0, tag < (guided ? Self.labels.count : 19) else {
                throw LabFailure("MFRC522 事件或时间顺序异常。")
            }
            log.append((t,tag))
        }
        events = log
    }

    public var summary: String {
        let status = !released ? "复位中" : antenna == 3 ? "天线开" : "天线未全开"
        let requests = events.filter { $0.tag == 6 || $0.tag == 7 }.count
        return "MFRC522 · \(scenario) · \(status) · 读 \(reads) / 写 \(writes) · 寻卡 \(requests) 次"
    }

    public var details: [String] {
        var lines = ["忽略 \(ignored) 个未选中或复位期间的 SPI 字节"]
        lines += events.prefix(128).map { "\($0.us) µs · " + Self.labels[$0.tag] }
        if events.count > 128 { lines.append("仅显示前 128 条，完整记录见 CSV。") }
        return lines
    }

    public var csv: Data {
        var text = "time_us,scenario,event\n"
        for event in events { text += "\(event.us),\(guided ? "guided" : mode.rawValue),\(Self.labels[event.tag])\n" }
        return Data(text.utf8)
    }

    public func validateProbe(_ sample: SmartLockSample, warnings: String) throws {
        if guided {
            let placed = [19, 6, 8, 9, 10, 11, 10, 18, 12]
            let times = events.filter { $0.tag >= 19 }.map(\.us)
            guard mode == .card, warnings.isEmpty, released, antenna == 3, sample.exception == 0,
                  sample.ram0 == 0x522, sample.ram4 == 0x12345678, sample.ram18 == 4,
                  events.map(\.tag) == [2, 4] + placed + [20, 6, 12] + placed,
                  times == SmartLockRun.cardTimes.map({ $0 * 1000 }) else {
                throw LabFailure("分步读卡的 SPI3 事件、时间或固件结果异常。")
            }
            return
        }
        let expected: (result: UInt32, uid: UInt32, polls: UInt32, tags: [Int])
        switch mode {
        case .off: throw LabFailure("读卡自检需要连接 MFRC522。")
        case .card: expected = (0x522,0x12345678,6,[8,9,10,11,10,18,12,6,12,7,8])
        case .absent: expected = (1,0,1,[12])
        case .bcc: expected = (2,0,2,[8,14])
        case .timeout: expected = (0x60,0,600,[13])
        }
        guard warnings.isEmpty, sample.exception == 0, sample.ram0 == expected.result,
              sample.ram4 == expected.uid, sample.ram18 == expected.polls,
              released, antenna == 3, reads > 0, writes > 0, ignored == 4,
              events.map(\.tag) == [2,1,2,3,16,4,7] + expected.tags else {
            throw LabFailure("MFRC522 自检未通过 · 结果 \(hex(sample.ram0)) · UID \(hex(sample.ram4)) · 轮询 \(sample.ram18) 次。")
        }
    }
}
