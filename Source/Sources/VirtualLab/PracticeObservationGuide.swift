import LabCore
import SwiftUI

/// Read-only prompts for the bundled teaching probes. The validator remains in LabCore.
struct PracticeObservationGuide: View {
    struct Topic: Identifiable {
        let outcome: PracticeOutcome
        var id: UInt8 { outcome.rawValue }

        var moments: [Int] {
            switch outcome {
            case .finger: SmartLockRun.touchTimes
            case .reader: SmartLockRun.cardTimes
            case .keyboard: KeypadPractice.times
            case .voice: VoiceCheckpoint.times(.normal)
            case .inverted: VoiceCheckpoint.times(.inverted)
            case .stuck: VoiceCheckpoint.times(.stuck)
            case .silent: VoiceCheckpoint.times(.silent)
            }
        }

        var instructions: [String] {
            switch outcome {
            case .finger:
                ["按放", "移开", "按放", "移开", "按放", "移开"]
            case .reader:
                ["放卡", "移开", "再放卡"]
            case .keyboard:
                ["按下所选预设", "保持并观察", "释放"]
            case .voice, .inverted, .stuck, .silent:
                Array(repeating: "观察 PC4 与反馈事件后继续", count: moments.count)
            }
        }

        // SmartLockRun advances the guided reader by 5 ms before checking each acknowledgement.
        var scanChecks: [Int] {
            guard outcome == .reader else { return [] }
            return moments.map { $0 + 5 }
        }

        var schedule: [Int] {
            Array(Set(moments + scanChecks)).sorted()
        }

        func followingTime(_ step: Int, in pass: PracticeProgress.Pass) -> Int? {
            guard moments.indices.contains(step) else { return nil }
            if scanChecks.indices.contains(step) { return scanChecks[step] }
            if moments.indices.contains(step + 1) { return moments[step + 1] }
            guard let end = pass.rows.last?.milliseconds, end > moments[step] else { return nil }
            return end
        }

        func checkLabel(at time: Int) -> String? {
            guard let index = scanChecks.firstIndex(of: time) else { return nil }
            guard instructions.indices.contains(index) else { return nil }
            return "第 \(index + 1) 轮扫描后 · " + instructions[index]
        }

        var focus: String {
            switch outcome {
            case .finger: "观察前三次按放的检测变化与 USART6 分段计数。正常结束时应答队列为空，接收共 136 字节。"
            case .reader: "比较放卡、移卡和再放卡时的模拟 SPI3 事件及教学固件确认。分步预设末次轮询计数为 4。"
            case .keyboard: "观察保持期间的非零读取和释放后的状态。教学预期为 130 次完整读取，其中 69 至 71 次非零。"
            case .voice: "高忙低闲。观察两次模拟播放、忙时拒绝与两个合成任务标记。"
            case .inverted: "低忙高闲。和正常模式对照 PC4 极性，末次结果字相同，反馈电平记录不同。"
            case .stuck: "观察持续忙与超时分支。预期有一次忙时拒绝，无合成任务标记。"
            case .silent: "观察未出现忙信号时的分支。模型记录无应答，无合成任务标记。"
            }
        }

        var expected: UInt32 {
            switch outcome {
            case .finger: 0x200
            case .reader: 0x522
            case .keyboard: 0x3116
            case .voice, .inverted: 0x400F
            case .stuck: 0xE2
            case .silent: 0xE1
            }
        }
    }

    private struct Snapshot: Equatable {
        let recent: PracticeProgress.Pass?
        let prior: PracticeProgress.Pass?

        init(pair: PracticePassComparison.Pair) {
            recent = pair.after
            prior = pair.before
        }

        init(_ progress: PracticeProgress, for topic: Topic) {
            recent = progress.latest(topic.outcome)
            prior = progress.previous[topic.outcome]
        }
    }

    let topic: Topic
    private let fromComparison: Bool
    @StudioState private var focusTime: Int?
    @StudioState private var snapshot: Snapshot
    @ObservedObject var bench: SmartLockBench
    @StudioState private var previous = false
    @StudioState private var linked: PracticeProgress.ReportLink?

    @MainActor
    init(topic: Topic, bench: SmartLockBench) {
        fromComparison = false
        self.topic = topic
        self.bench = bench
        _snapshot = StudioState(wrappedValue: Snapshot(bench.progress, for: topic))
    }

    init(pair: PracticePassComparison.Pair, at time: Int, bench: SmartLockBench) {
        self.topic = Topic(outcome: pair.outcome)
        self.bench = bench
        fromComparison = true
        _snapshot = StudioState(wrappedValue: Snapshot(pair: pair))
        _focusTime = StudioState(wrappedValue: time)
    }

    private var pass: PracticeProgress.Pass? {
        previous ? snapshot.prior : snapshot.recent
    }

    @ViewBuilder
    private var source: some View {
        HStack {
            if snapshot.prior != nil {
                Picker("采样来源", selection: $previous) {
                    Text("上次通过").tag(true)
                    Text("最近通过").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            if let link = pass?.report {
                if link.available(in: bench.boots) {
                    Button("查看报告 #\(link.number)…") { linked = link }
                } else if link.session == bench.boots.session {
                    Text("报告 #\(link.number) 已移出").foregroundStyle(.secondary)
                } else {
                    Text("先前会话 · 报告 #\(link.number)").foregroundStyle(.secondary)
                }
            }
        }
    }
    @Environment(\.dismiss) private var dismiss

    private typealias Row = SmartLockPauseAlignment<Int>

    private func label(_ row: Row, labels: [String]) -> String {
        if let ms = row.before, let step = topic.moments.firstIndex(of: ms) {
            return "步骤 #\(step + 1) · " + (labels.indices.contains(step) ? labels[step] : "查看分步提示")
        }
        if row.aIndex != nil { return "扫描后观察" }
        if let i = row.bIndex, let pass, i == pass.rows.count - 1 { return "结束采样" }
        return "额外采样"
    }

    @ViewBuilder
    private func observation(_ pass: PracticeProgress.Pass, at index: Int) -> some View {
        let sample = pass.rows[index]
        Text("采样 #\(index + 1) · PC \(hex(sample.pc)) · 异常号 \(sample.exception) · RAM[0] \(hex(sample.result))")
            .font(.callout).monospacedDigit().textSelection(.enabled)
        if let reading = pass.reading(index) {
            Text(reading.summary).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func following(_ pass: PracticeProgress.Pass, step: Int, start: Int) -> some View {
        if let ms = topic.followingTime(step, in: pass) {
            if let index = pass.rows.indices.first(where: { $0 > start && pass.rows[$0].milliseconds == ms }) {
                DisclosureGroup("继续后 · \(ms) ms · 相隔 \(ms - pass.rows[start].milliseconds) ms") {
                    VStack(alignment: .leading, spacing: 5) {
                        observation(pass, at: index)
                        let before = pass.rows[start]
                        let after = pass.rows[index]
                        let changes = [
                            before.pc != after.pc ? "PC" : nil,
                            before.exception != after.exception ? "异常号" : nil,
                            before.result != after.result ? "RAM[0]" : nil,
                            pass.reading(start) != pass.reading(index) ? "模块读数" : nil
                        ].compactMap { $0 }
                        Text(changes.isEmpty ? "所列读数未变" : "变化项 · " + changes.joined(separator: "、"))
                            .font(.caption)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("未保留 \(ms) ms 对应的后续采样").foregroundStyle(.orange)
            }
        } else {
            Text("未保留后续采样").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func expectedField(_ row: Row, in pass: PracticeProgress.Pass?) -> some View {
        if let ms = row.before, let target = topic.target(at: ms) {
            HStack {
                Text("教学预期 · " + target.text)
                if let reading = pass?.reading(row.bIndex), let agrees = target.agrees(with: reading) {
                    Text(agrees ? "该项一致" : "该项不同")
                        .foregroundStyle(agrees ? Color.secondary : Color.orange)
                }
            }.font(.callout)
        }
    }

    private func coverage(_ rows: [Row]) -> some View {
        let matched = rows.filter { $0.aIndex != nil && $0.bIndex != nil }.count
        let missing = rows.filter { $0.bIndex == nil }.count
        let extra = rows.filter { $0.aIndex == nil }.count
        return Text("指引时刻 \(matched) / \(matched + missing) · 缺项 \(missing) · 其他采样 \(extra)")
            .monospacedDigit().font(.callout)
    }

    var body: some View {
        let latest = pass
        let labels = topic.instructions
        let times = topic.schedule
        let observed = latest?.rows.map(\.milliseconds) ?? []
        let rows = Row.rows(times, observed, time: \.self, byTime: true)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(topic.outcome.title).font(.title2.bold())
                Spacer()
                if fromComparison {
                    Text("对照时的记录").font(.caption).foregroundStyle(.secondary)
                } else if snapshot != Snapshot(bench.progress, for: topic) {
                    Button("载入新记录") {
                        snapshot = Snapshot(bench.progress, for: topic)
                        previous = false
                    }.help("本项有新通过记录。载入后显示最近一次。")
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(topic.focus)
            source
            Text(topic.outcome == .reader
                 ? "每轮操作后推进 5 ms 再检查结果。第 2、3 步的操作前读数也对应上一轮扫描。"
                 : "操作提示对应继续执行前的暂停点。该行读数不能用来确认之后的操作结果。")
                .font(.caption).foregroundStyle(.secondary)
            if latest != nil { coverage(rows) }
            if let focusTime {
                HStack {
                    Text("只看 \(focusTime) ms").monospacedDigit()
                    Button("显示全部时刻") { self.focusTime = nil }
                }
            }
            List(rows.filter { focusTime == nil || ($0.before ?? $0.after) == focusTime }) { row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(label(row, labels: labels)).bold()
                        Spacer()
                        if let ms = row.before ?? row.after { Text("\(ms) ms").monospacedDigit() }
                    }
                    if let ms = row.before, let check = topic.checkLabel(at: ms) {
                        Text(check).font(.callout).foregroundStyle(Color.accentColor)
                    }
                    expectedField(row, in: latest)
                    if let latest {
                        if let index = row.bIndex {
                            observation(latest, at: index)
                            if let ms = row.before, let step = topic.moments.firstIndex(of: ms) {
                                following(latest, step: step, start: index)
                            }
                        } else {
                            Text("没有同刻采样").foregroundStyle(.orange)
                        }
                    }
                }.padding(.vertical, 3)
            }
            .id(latest?.report?.id)
            Text("教学预期 · 末次 RAM[0] \(hex(topic.expected))").monospacedDigit()
            if let latest, let sample = latest.rows.last {
                Text("\(previous ? "上次通过" : "最近通过") · \(latest.preset) · \(sample.milliseconds) ms · RAM[0] \(hex(sample.result))")
                    .monospacedDigit().textSelection(.enabled)
            } else {
                Text("尚未保留本项通过时的采样。").foregroundStyle(.secondary)
            }
            Text("时间来自虚拟时钟。仅凭末次结果字无法判定通过，实际进度还取决于对应自检校验、采样和告警。此页不运行固件。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 565, height: 540)
        .sheet(item: $linked) { link in
            if link.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: link.number)
            } else {
                Button("报告已移出，返回指引") { linked = nil }.padding()
            }
        }
    }
}

extension PracticeObservationGuide.Topic {
    /// One explanatory field per pause. These notes never participate in validation.
    enum Target {
        case received(UInt32)
        case polls(UInt32)
        case keyboard(Bool)
        case tasks(UInt32)

        var text: String {
            switch self {
            case .received(let count): "接收 \(count) B"
            case .polls(let count): "轮询 \(count) 次"
            case .keyboard(let seen): seen ? "预设掩码非零" : "预设掩码为零"
            case .tasks(let count): "合成任务标记 \(count)"
            }
        }

        func agrees(with reading: PracticeProgress.Reading) -> Bool? {
            switch (self, reading) {
            case (.received(let want), .finger(let got, _)): want == got
            case (.polls(let want), .reader(let got)): want == got
            case (.keyboard(let want), .keyboard(let got, _)): want == got
            case (.tasks(let want), .voice(_, _, let got)): want == got
            default: nil
            }
        }
    }

    func target(at ms: Int) -> Target? {
        switch outcome {
        case .finger:
            let counts: [UInt32] = [0, 8, 8, 16, 16, 24]
            guard let index = moments.firstIndex(of: ms), counts.indices.contains(index) else { return nil }
            return .received(counts[index])
        case .reader:
            guard let index = scanChecks.firstIndex(of: ms) else { return nil }
            return .polls(index == 1 ? 1 : 4)
        case .keyboard:
            guard let index = moments.firstIndex(of: ms) else { return nil }
            return .keyboard(index != 0)
        case .voice, .inverted, .stuck, .silent:
            guard moments.contains(ms) else { return nil }
            return .tasks(outcome != .stuck && ms >= 125 ? 1 : 0)
        }
    }
}
