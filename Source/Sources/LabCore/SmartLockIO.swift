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

    public let milliseconds: Int
    public let tim3ch1, tim2ch2: Channel
    public let usart2Bytes: UInt64
    public let bothHighNS: UInt64

    public var lines: [String] {
        ["内部通道 · \(milliseconds) ms 末态 · 未模拟引脚选路或外接设备",
         tim3ch1.summary, tim2ch2.summary, "USART2 TX · 本次累计 \(usart2Bytes) 字节",
         "全程统计 · TIM3 CH1 边沿 \(tim3ch1.edges) 次，高 \(tim3ch1.highNS) ns",
         "全程统计 · TIM2 CH2 边沿 \(tim2ch2.edges) 次，高 \(tim2ch2.highNS) ns",
         "两路同时为高 · 累计 \(bothHighNS) ns"]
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

    static let command = "sysbus.timer3 Snapshot; sysbus.timer3 ChannelSnapshot; sysbus.timer2 Snapshot; sysbus.timer2 ChannelSnapshot; sysbus.txCount Snapshot; sysbus.activity Snapshot"

    init(response: String, milliseconds: Int) throws {
        let rows = response.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("TIM_") || $0.hasPrefix("TIMCH_") || $0.hasPrefix("TXCOUNT_") || $0.hasPrefix("IOACT_") }
        guard rows.count == 6, rows[4].hasPrefix("TXCOUNT_"), rows[5].hasPrefix("IOACT_"),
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
        bothHighNS = overlap
        usart2Bytes = bytes
    }
}
