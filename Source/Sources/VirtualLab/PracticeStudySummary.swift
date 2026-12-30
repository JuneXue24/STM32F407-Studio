import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

/// Freeze only aggregate text at presentation. No imported data or source file metadata.
struct PracticeStudySummary: Identifiable {
    let id = UUID()
    let text: String

    init(_ progress: PracticeProgress) {
        let outcomes = PracticeProgress.Module.allCases.flatMap(\.categories)
        var lines = [
            "SmartLock · F401 合成分步练习",
            "本次应用运行 · 已通过 \(progress.completed.count) / \(outcomes.count) 项",
            "仅统计通过时的采样，每项最多列出两次。未通过的尝试不计入记录。",
            "覆盖按指引时刻去重。教学预期只核对指定字段，缺项含无采样或无对应读数。",
            "仅供复习，不能恢复进度或用作实板验收。"
        ]
        for outcome in outcomes {
            let done = progress.completed.contains(outcome)
            lines.append("")
            lines.append(outcome.title + (done ? " · 已通过" : " · 待练习"))
            guard done else { continue }
            guard let latest = progress.latest(outcome) else {
                lines.append("未保留采样")
                continue
            }
            let topic = PracticeObservationGuide.Topic(outcome: outcome)
            lines.append("最近 · " + Self.statistics(latest, topic: topic))
            if let previous = progress.previous[outcome] {
                lines.append("上次 · " + Self.statistics(previous, topic: topic))
                let common = Set(latest.rows.map(\.milliseconds))
                    .intersection(previous.rows.map(\.milliseconds))
                let count = topic.schedule.filter { common.contains($0) }.count
                lines.append("两次均有采样的指引时刻 \(count) / \(topic.schedule.count)")
            } else {
                lines.append("尚缺第二份采样记录")
            }
        }
        if let next = progress.suggestion {
            lines.append("")
            lines.append(next.goal.rawValue + " · " + next.outcome.title)
        }
        text = lines.joined(separator: "\n") + "\n"
    }

    private static func statistics(_ pass: PracticeProgress.Pass,
                                   topic: PracticeObservationGuide.Topic) -> String {
        var covered = 0, matched = 0, different = 0, missing = 0
        for time in topic.schedule {
            let first = pass.rows.firstIndex { $0.milliseconds == time }
            if first != nil { covered += 1 }
            guard let target = topic.target(at: time) else { continue }
            guard let reading = pass.reading(first), let agrees = target.agrees(with: reading) else {
                missing += 1
                continue
            }
            if agrees { matched += 1 } else { different += 1 }
        }
        return "覆盖 \(covered) / \(topic.schedule.count) · 教学预期相符 \(matched) · 不同 \(different) · 缺项 \(missing)"
    }
}

struct PracticeSummaryPreview: View {
    let summary: PracticeStudySummary
    @Environment(\.dismiss) private var dismiss
    @StudioState private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("复习摘要").font(.title2.bold())
                Spacer()
                Button("另存文本…") { save() }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("按打开时的全部练习生成。若有新记录，请关闭并重新打开摘要。")
                .foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim: summary.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .monospacedDigit().textSelection(.enabled)
            }
            if saved { Label("已保存这份摘要", systemImage: "checkmark.circle") }
        }.padding(18).frame(width: 560, height: 510)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SmartLock-Study.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(summary.text.utf8).write(to: url, options: .atomic)
            saved = true
        } catch {
            saved = false
            NSAlert(error: error).runModal()
        }
    }
}
