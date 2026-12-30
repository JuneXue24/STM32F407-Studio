import LabCore
import SwiftUI

extension PracticeOutcome {
    var practiceMode: NV400Mode? {
        switch self {
        case .voice: .normal
        case .inverted: .inverted
        case .stuck: .stuck
        case .silent: .silent
        case .reader, .keyboard, .finger: nil
        }
    }
}

/// Navigation is read-only. Applying a voice preset requires a separate explicit action.
struct PracticeModuleMenu: View {
    @ObservedObject var bench: SmartLockBench
    let module: PracticeProgress.Module
    @Environment(\.openWindow) private var openWindow
    @StudioState private var voiceSnapshot: PracticeVoiceComparison.Snapshot?
    @StudioState private var topic: PracticeObservationGuide.Topic?
    @StudioState private var comparison: PracticePassComparison.Pair?

    private func label(_ item: PracticeOutcome) -> String {
        let status = bench.progress.completed.contains(item) ? "已通过" : "待练习"
        return "\(item.title) · \(status)"
    }

    @ViewBuilder
    private func actions(_ item: PracticeOutcome) -> some View {
        Button("观察指引…") { topic = .init(outcome: item) }
        if let prior = bench.progress.previous[item], let latest = bench.progress.latest(item) {
            Button("对照最近两次通过…") {
                comparison = .init(outcome: item, before: prior, after: latest)
            }
        }
        if let mode = item.practiceMode, bench.probe == .voice {
            if bench.voice == mode {
                Text("已选此模式")
            } else {
                Button("下次使用“\(mode.title)”") {
                    guard !bench.busy, bench.probe == .voice else { return }
                    bench.voice = mode
                }
            }
        }
    }

    var body: some View {
        HStack {
            Menu("分步练习") {
                ForEach(module.categories, id: \.self) { item in
                    if module.categories.count == 1 {
                        Text(label(item))
                        actions(item)
                    } else {
                        Menu(label(item)) { actions(item) }
                    }
                }
                if module == .voice {
                    Button("四种语音反馈对照…") { voiceSnapshot = .init(bench.progress) }
                }
                Divider()
                Button("全部练习进度") { openWindow(id: "smartlock-progress") }
            }.fixedSize()
            Text("本次已通过 \(bench.progress.count(module)) / \(module.categories.count)")
                .font(.callout).foregroundStyle(.secondary)
        }
        .sheet(item: $voiceSnapshot) { snapshot in
            PracticeVoiceComparison(snapshot: snapshot, bench: bench)
        }
        .sheet(item: $topic) { selection in
            PracticeObservationGuide(topic: selection, bench: bench)
        }
        .sheet(item: $comparison) { pair in
            PracticePassComparison(pair: pair, bench: bench)
        }
    }
}
