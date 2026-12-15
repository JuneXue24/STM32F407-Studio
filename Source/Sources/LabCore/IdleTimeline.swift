import Foundation

/// Immutable view of the events observed from the first RX request through the
/// firmware's IDLE read. IRQs in the interval are observations, not causal links.
public struct IdleTimeline: Sendable {
    public let uart: Int
    public let frame: IdleFrame
    public let stream: DMAStream
    public let events: [DMAFlowEvent]
    public let range: ClosedRange<Int>
    public let dropped: Int
    public var partial: Bool { dropped > range.lowerBound }

    public init(uart: Int, frame: IdleFrame, flow: DMAFlow) throws {
        guard (1...2).contains(uart), uart == 1 || frame.stream == 5,
              let stream = DMAStream(3 - uart, frame.stream), let range = frame.eventRange else {
            throw LabFailure("此帧没有可定位的单流事件区间。")
        }
        guard range.upperBound >= flow.dropped else {
            throw LabFailure("这帧的事件已全部被覆盖。帧字节仍可在接收缓冲区查看。")
        }
        let matches = flow.events.filter {
            range.contains($0.id) && $0.stream == stream && ($0.mode == "RX" || $0.mode == "IRQ")
        }
        guard let last = matches.last, last.id == range.upperBound,
              last.action == "IDLE", last.time == frame.time, last.remaining == frame.remaining,
              !matches.dropLast().contains(where: { $0.action == "IDLE" }) else {
            throw LabFailure("时间轴与帧末的 IDLE 记录不一致，请刷新接收缓冲区。")
        }
        self.uart = uart
        self.frame = frame
        self.stream = stream
        self.range = range
        self.events = matches
        self.dropped = flow.dropped
    }

    public func count(_ action: String) -> Int {
        events.filter { $0.action == action }.count
    }

    public func csv() -> String {
        var text = "uart,frame_sequence,frame_bytes,first_sequence,idle_sequence,partial," + DMAFlow.csvHeader + "\r\n"
        let prefix = [String(uart), String(frame.id), String(frame.count), String(range.lowerBound),
                      String(range.upperBound), partial ? "1" : "0"]
        for event in events {
            text += (prefix + event.columns(dropped: dropped)).joined(separator: ",") + "\r\n"
        }
        return text
    }
}
