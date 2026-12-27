import Foundation

/// Read only while stopped. No GPIO routing, destructive register reads or UART data.
public struct SmartLockIO: Sendable {
    public struct Channel: Sendable {
        public let timer: TimerBaseSnapshot
        public let state: TimerChannelState
        public let edges: UInt64
        public let highNS: UInt64

        var summary: String {
            let mode = state.isPWM ? "PWM\(state.ocm - 5)" : "CCxS=\(state.ccxs) OCxM=\(state.ocm)"
            return "TIM\(timer.instance) CH\(state.id) · CEN=\(timer.enabled ? 1 : 0) CCxE=\(state.enabled ? 1 : 0) · \(mode) · PSC=\(timer.psc) ARR=\(timer.arr) CCR=\(state.ccr)"
        }
    }

    /// GPIOB configuration at the last pause. The fields do not describe past
    /// routing or electrical levels. STM32F401xD/E DS10086, Port B AF table.
    public struct PinMux: Equatable, Sendable {
        public enum Status: String, Sendable {
            case matched = "复用匹配"
            case notAlternate = "未启用复用"
            case differentAF = "复用不匹配"
        }

        public let pin: Int
        public let mode: PinMode
        public let af: Int
        public var expectedAF: Int { pin == 4 ? 2 : 1 }
        public var status: Status {
            guard mode == .alternate else { return .notAlternate }
            return af == expectedAF ? .matched : .differentAF
        }

        init(pin: Int, moder: UInt32, afrl: UInt32) {
            self.pin = pin
            // The two-bit field covers exactly the four PinMode cases.
            mode = PinMode(rawValue: Int((moder >> (2 * pin)) & 3))!
            af = Int((afrl >> (4 * pin)) & 15)
        }

        var summary: String {
            let target = pin == 4 ? "TIM3 CH1" : "TIM2 CH2"
            return "PB\(pin) 末态 · MODER=\(mode.rawValue) AFRL=\(af) · \(target) 需要 AF\(expectedAF) · \(status.rawValue)"
        }
    }

    public let pb4, pb3: PinMux
    public let mux: SmartLockMuxTrace
    public let milliseconds: Int
    public let tim3ch1, tim2ch2: Channel
    public let usart2Bytes: UInt64
    public let bothHighNS: UInt64

    public var lines: [String] {
        ["内部通道 · \(milliseconds) ms 末态 · 未模拟引脚选路或外接设备",
         tim3ch1.summary, tim2ch2.summary, "USART2 TX · 本次累计 \(usart2Bytes) 字节",
         "全程统计 · TIM3 CH1 边沿 \(tim3ch1.edges) 次，高 \(tim3ch1.highNS) ns",
         "全程统计 · TIM2 CH2 边沿 \(tim2ch2.edges) 次，高 \(tim2ch2.highNS) ns",
         "两路同时为高 · 累计 \(bothHighNS) ns", pb4.summary, pb3.summary] + mux.lines
    }

    static let platform = """

    txCount: Lab.XYDTransmitCount @ sysbus
        uart: usart2
    activity: Lab.XYDSmartActivity @ sysbus
    timer3:
        Channel1 -> activity@0
    timer2:
        Channel2 -> activity@1

    """

    static let command = "sysbus.timer3 Snapshot; sysbus.timer3 ChannelSnapshot; sysbus.timer2 Snapshot; sysbus.timer2 ChannelSnapshot; sysbus.txCount Snapshot; sysbus.activity Snapshot; sysbus.activity MuxSnapshot"

    init(response: String, milliseconds: Int, pbMode: UInt32, pbAFRL: UInt32) throws {
        pb4 = PinMux(pin: 4, moder: pbMode, afrl: pbAFRL)
        pb3 = PinMux(pin: 3, moder: pbMode, afrl: pbAFRL)
        let rows = response.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("TIM_") || $0.hasPrefix("TIMCH_") || $0.hasPrefix("TXCOUNT_")
                || $0.hasPrefix("IOACT_") || $0.hasPrefix("MUX_") }
        guard rows.count == 7, rows[6].hasPrefix("MUX_"), rows[4].hasPrefix("TXCOUNT_"), rows[5].hasPrefix("IOACT_"),
              let bytes = UInt64(rows[4].dropFirst("TXCOUNT_".count)) else {
            throw LabFailure("F401 内部通道快照缺失或格式无效。")
        }
        // The observer spans this entire cold boot. The two high intervals
        // may overlap but their union can never exceed the elapsed time.
        let fields = rows[5].dropFirst("IOACT_".count).split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 8, (1...2000).contains(milliseconds),
              let duration = UInt64(fields[0]), duration == UInt64(milliseconds) * 1_000_000,
              let overlap = UInt64(fields[1]), let first = UInt64(fields[3]), let second = UInt64(fields[6]),
              first <= duration, second <= duration, overlap <= min(first, second),
              first - overlap <= duration - second else {
            throw LabFailure("F401 定时器累计时间不一致。")
        }

        func channel(at index: Int, timer: Int, id: Int, field: Int, highNS: UInt64) throws -> Channel {
            guard rows[index].hasPrefix("TIM_\(timer) "), rows[index+1].hasPrefix("TIMCH_\(timer) ") else {
                throw LabFailure("F401 定时器快照顺序错误。")
            }
            let base = try TimerBaseSnapshot.parse(rows[index])
            let channels = try TimerChannelSnapshot.parse(rows[index+1]).channels
            guard channels.map(\.id) == [1,2,3,4] else { throw LabFailure("F401 定时器通道编号错误。") }
            let state = channels[id-1]
            // Both lines start low on a cold boot. Cross-check the event
            // receiver against the independently queried timer output.
            guard let edges = UInt64(fields[field]), let last = UInt64(fields[field+2]),
                  last == edges % 2, (last == 1) == state.outputLevel,
                  edges > 0 || highNS == 0 else {
                throw LabFailure("F401 定时器边沿与末态不符。")
            }
            return Channel(timer: base, state: state, edges: edges, highNS: highNS)
        }
        self.milliseconds = milliseconds
        tim3ch1 = try channel(at: 0, timer: 3, id: 1, field: 2, highNS: first)
        tim2ch2 = try channel(at: 2, timer: 2, id: 2, field: 5, highNS: second)
        mux = try SmartLockMuxTrace(row: rows[6], duration: duration, pb4: pb4, pb3: pb3,
                                    tim3High: first, tim2High: second)
        bothHighNS = overlap
        usart2Bytes = bytes
    }
}

/// Signals.S only configures virtual registers. No external device is connected.
public enum SmartLockSignalProbe: String, CaseIterable, Sendable {
    case continuous, stopped, matched, gpio, mismatch, switching

    public var asset: String {
        switch self {
        case .continuous: "SmartLockContinuousProbe"
        case .stopped: "SmartLockStoppedProbe"
        case .matched: "SmartLockMatchedProbe"
        case .gpio: "SmartLockGPIOProbe"
        case .mismatch: "SmartLockMismatchProbe"
        case .switching: "SmartLockSwitchingProbe"
        }
    }

    public var title: String {
        switch self {
        case .continuous: "持续输出"
        case .stopped: "首次更新后关闭"
        case .matched: "PB4 与 PB3 复用匹配"
        case .gpio: "AF 编号匹配，但处于 GPIO 输出模式"
        case .mismatch: "PB4 误选 AF5，PB3 匹配"
        case .switching: "暂时切换 PB4 与 PB3 后恢复"
        }
    }

    public func validate(_ run: SmartLockRun) throws {
        guard let io = run.internalIO, run.samples.count == 1, run.samples.first?.exception == 0,
              run.uart1.isEmpty, run.uart6.isEmpty, run.warnings.isEmpty else {
            throw LabFailure("双定时器自检缺少观测，或处理器、串口隔离与告警检查失败。")
        }
        try validate(io)
    }

    func validate(_ io: SmartLockIO) throws {
        let expected: (PinMode, Int, Int)
        switch self {
        case .continuous, .stopped: expected = (.alternate, 0, 0)
        case .matched, .switching: expected = (.alternate, 2, 1)
        case .gpio: expected = (.output, 2, 1)
        case .mismatch: expected = (.alternate, 5, 1)
        }
        guard io.pb4.mode == expected.0, io.pb3.mode == expected.0,
              io.pb4.af == expected.1, io.pb3.af == expected.2 else {
            throw LabFailure("PB4 / PB3 复用配置与所选实验不符，请查看详情。")
        }
        if self == .switching {
            guard io.mux.events.map(\.timeNS) == [0, 1_000_000, 2_000_000, 3_000_000, 3_000_000],
                  io.mux.pb4MatchedNS == 998_000_000, io.mux.pb4HighNS == 249_500_000,
                  io.mux.pb3MatchedNS == 999_000_000, io.mux.pb3HighNS == 749_250_000 else {
                throw LabFailure("PB4 / PB3 暂时切换或复用匹配时长与实验预期不符。")
            }
        }
        let running = self != .stopped
        let cycles: UInt64 = running ? 1_000 : 1
        guard io.milliseconds == 1_000, io.usart2Bytes == 4,
              io.bothHighNS == 250_000 * cycles else {
            throw LabFailure("双定时器自检的时长、USART2 字节数或同时为高时间不符。")
        }
        func verify(_ channel: SmartLockIO.Channel, width: UInt32) throws {
            let timer = channel.timer, state = channel.state
            guard timer.enabled == running, state.enabled == running,
                  timer.psc == 83, timer.arr == 999, state.ccxs == 0, state.ocm == 6,
                  state.ccr == (running ? width : 0),
                  channel.edges == (running ? 2_001 : 4),
                  channel.highNS == UInt64(width) * 1_000 * cycles else {
                throw LabFailure("TIM\(timer.instance) CH\(state.id) 的末态或累计活动不符合「\(title)」预期。")
            }
        }
        try verify(io.tim3ch1, width: 250)
        try verify(io.tim2ch2, width: 750)
    }
}
