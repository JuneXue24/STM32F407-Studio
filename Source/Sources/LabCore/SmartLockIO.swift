import Foundation

/// Read only while stopped. No GPIO routing, destructive register reads or UART data.
public struct SmartLockIO: Sendable {
    public struct Channel: Sendable {
        public let timer: TimerBaseSnapshot
        public let state: TimerChannelState

        var summary: String {
            let mode = state.isPWM ? "PWM\(state.ocm - 5)" : "CCxS=\(state.ccxs) OCxM=\(state.ocm)"
            return "TIM\(timer.instance) CH\(state.id) · CEN=\(timer.enabled ? 1 : 0) CCxE=\(state.enabled ? 1 : 0) · \(mode) · PSC=\(timer.psc) ARR=\(timer.arr) CCR=\(state.ccr)"
        }
    }

    public let milliseconds: Int
    public let tim3ch1, tim2ch2: Channel
    public let usart2Bytes: UInt64

    public var lines: [String] {
        ["内部通道 · \(milliseconds) ms 末态 · 未模拟引脚选路或外接设备",
         tim3ch1.summary, tim2ch2.summary, "USART2 TX · 本次累计 \(usart2Bytes) 字节"]
    }

    static let command = "sysbus.timer3 Snapshot; sysbus.timer3 ChannelSnapshot; sysbus.timer2 Snapshot; sysbus.timer2 ChannelSnapshot; sysbus.txCount Snapshot"

    init(response: String, milliseconds: Int) throws {
        let rows = response.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("TIM_") || $0.hasPrefix("TIMCH_") || $0.hasPrefix("TXCOUNT_") }
        guard rows.count == 5, rows[4].hasPrefix("TXCOUNT_"),
              let bytes = UInt64(rows[4].dropFirst("TXCOUNT_".count)) else {
            throw LabFailure("F401 内部通道快照缺失或格式无效。")
        }
        func channel(at index: Int, timer: Int, id: Int) throws -> Channel {
            guard rows[index].hasPrefix("TIM_\(timer) "), rows[index+1].hasPrefix("TIMCH_\(timer) ") else {
                throw LabFailure("F401 定时器快照顺序错误。")
            }
            let base = try TimerBaseSnapshot.parse(rows[index])
            let channels = try TimerChannelSnapshot.parse(rows[index+1]).channels
            guard channels.map(\.id) == [1,2,3,4] else { throw LabFailure("F401 定时器通道编号错误。") }
            return Channel(timer: base, state: channels[id-1])
        }
        self.milliseconds = milliseconds
        tim3ch1 = try channel(at: 0, timer: 3, id: 1)
        tim2ch2 = try channel(at: 2, timer: 2, id: 2)
        usart2Bytes = bytes
    }
}
