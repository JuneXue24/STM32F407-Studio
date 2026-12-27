import Foundation

/// Cold-boot overlap of GPIO configuration with internal timer output.
public struct SmartLockMuxTrace: Sendable {
    public struct Event: Sendable, Equatable {
        public let timeNS: UInt64
        public let pb4, pb3: SmartLockIO.PinMux

        var summary: String {
            "复用变化 +\(timeNS) ns · PB4 MODER=\(pb4.mode.rawValue) AFRL=\(pb4.af) · PB3 MODER=\(pb3.mode.rawValue) AFRL=\(pb3.af)"
        }
    }

    public let count: UInt64
    public let events: [Event]
    public let pb4MatchedNS, pb4HighNS, pb3MatchedNS, pb3HighNS: UInt64

    public var summary: String {
        "复用变化 \(count) 次 · 匹配期间通道为高 · PB4 \(pb4HighNS) ns · PB3 \(pb3HighNS) ns"
    }

    var lines: [String] {
        let scope = count > UInt64(events.count) ? "仅列最近 \(events.count) 次，统计覆盖全程" : "按写入顺序"
        return ["复用变化共 \(count) 次 · \(scope)",
                "PB4 匹配 \(pb4MatchedNS) ns · 其中 TIM3 CH1 为高 \(pb4HighNS) ns",
                "PB3 匹配 \(pb3MatchedNS) ns · 其中 TIM2 CH2 为高 \(pb3HighNS) ns"] + events.map(\.summary)
    }

    init(row: String, duration: UInt64, pb4: SmartLockIO.PinMux, pb3: SmartLockIO.PinMux,
         tim3High: UInt64, tim2High: UInt64) throws {
        let records = row.dropFirst("MUX_".count).split(separator: ";", omittingEmptySubsequences: false)
        let fields = records[0].split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 6, UInt64(fields[0]) == duration, let total = UInt64(fields[1]),
              UInt64(records.count - 1) == min(total, 32),
              let match4 = UInt64(fields[2]), let high4 = UInt64(fields[3]),
              let match3 = UInt64(fields[4]), let high3 = UInt64(fields[5]) else {
            throw LabFailure("F401 复用变化记录缺失或格式无效。")
        }

        // Reset is AF0 on both pins. After truncation only the interval before
        // the oldest retained event is unknown. Bound its contribution too.
        var previous = Event(timeNS: 0, pb4: .init(pin: 4, moder: 0x280, afrl: 0),
                             pb3: .init(pin: 3, moder: 0x280, afrl: 0))
        var known4: UInt64 = 0, known3: UInt64 = 0, unknown: UInt64 = 0
        var history: [Event] = []
        func accumulate(to time: UInt64) {
            if previous.pb4.status == .matched { known4 += time - previous.timeNS }
            if previous.pb3.status == .matched { known3 += time - previous.timeNS }
        }
        for record in records.dropFirst() {
            let parts = record.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 3, let time = UInt64(parts[0]), time >= previous.timeNS, time <= duration,
                  let mode = UInt32(parts[1]), mode < 16, let af = UInt32(parts[2]), af < 256 else {
                throw LabFailure("F401 复用变化时刻或引脚字段无效。")
            }
            let event = Event(timeNS: time, pb4: .init(pin: 4, moder: mode << 6, afrl: af << 12),
                              pb3: .init(pin: 3, moder: mode << 6, afrl: af << 12))
            if total > 32 && history.isEmpty {
                unknown = time
            } else {
                guard previous.pb4 != event.pb4 || previous.pb3 != event.pb3 else {
                    throw LabFailure("F401 复用变化记录重复。")
                }
                accumulate(to: time)
            }
            history.append(event)
            previous = event
        }
        accumulate(to: duration)
        func valid(_ matched: UInt64, _ high: UInt64, _ timer: UInt64, _ known: UInt64) -> Bool {
            (known...known + unknown).contains(matched) && high <= min(timer, matched)
                && timer - high <= duration - matched
        }
        guard previous.pb4 == pb4, previous.pb3 == pb3,
              valid(match4, high4, tim3High, known4), valid(match3, high3, tim2High, known3) else {
            throw LabFailure("F401 复用记录与末态或通道时长不符。")
        }
        count = total
        events = history
        pb4MatchedNS = match4
        pb4HighNS = high4
        pb3MatchedNS = match3
        pb3HighNS = high3
    }
}

extension SmartLockIO {
    /// One row per retained write, then the final state and whole-window totals.
    /// Only fixed labels and numeric values from the observer enter this file.
    public var muxCSV: Data {
        let totals = ["total_changes", "retained_changes", "omitted_changes", "truncated",
                      "pb4_matched_ns", "tim3_ch1_high_while_matched_ns",
                      "pb3_matched_ns", "tim2_ch2_high_while_matched_ns"]
        let columns = ["record", "sequence", "time_ns",
                       "pb4_moder", "pb4_afrl", "pb4_matched",
                       "pb3_moder", "pb3_afrl", "pb3_matched"] + totals
        func fields(_ pin: PinMux) -> [String] {
            [String(pin.mode.rawValue), String(pin.af), pin.status == .matched ? "1" : "0"]
        }

        let omitted = mux.count - UInt64(mux.events.count)
        let blanks = Array(repeating: "", count: totals.count)
        var rows = [columns]
        for (index, event) in mux.events.enumerated() {
            let sequence = omitted + UInt64(index + 1)
            let entry = ["change", String(sequence), String(event.timeNS)]
            rows.append(entry + fields(event.pb4) + fields(event.pb3) + blanks)
        }
        let summary = ["summary", "", String(UInt64(milliseconds) * 1_000_000)]
        let counts = [String(mux.count), String(mux.events.count), String(omitted), omitted > 0 ? "1" : "0"]
        let times = [mux.pb4MatchedNS, mux.pb4HighNS, mux.pb3MatchedNS, mux.pb3HighNS].map { String($0) }
        rows.append(summary + fields(pb4) + fields(pb3) + counts + times)
        let text = rows.map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
        return Data(text.utf8)
    }
}
