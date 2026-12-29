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

    let topic: Topic
    let latest: PracticeProgress.Pass?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let labels = topic.instructions
        let times = topic.moments
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(topic.outcome.title).font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("独立合成练习 · 虚拟暂停时刻").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(times.indices, id: \.self) { i in
                    GridRow {
                        Text("#\(i + 1)")
                        Text("\(times[i]) ms")
                        Text(labels.indices.contains(i) ? labels[i] : "查看分步提示")
                    }
                }
            }.monospacedDigit()
            Text(topic.focus)
            Divider()
            Text("教学预期 · 末次 RAM[0] \(hex(topic.expected))").monospacedDigit()
            if let latest, let sample = latest.rows.last {
                Text("最近通过 · \(latest.preset) · \(sample.milliseconds) ms · RAM[0] \(hex(sample.result))")
                    .monospacedDigit().textSelection(.enabled)
            } else {
                Text("尚未保留本项通过时的采样。").foregroundStyle(.secondary)
            }
            Text("时间来自虚拟时钟。仅凭末次结果字无法判定通过，实际进度还取决于对应自检校验、采样和告警。此页不运行固件。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 490)
    }
}
