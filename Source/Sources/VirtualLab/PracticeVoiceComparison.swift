import LabCore
import SwiftUI

/// Independent guided runs aligned by virtual time, never by pause ordinal.
struct PracticeVoiceComparison: View {
    struct Snapshot: Identifiable {
        let id = UUID()
        let passes: [PracticeOutcome: PracticeProgress.Pass]

        init(_ progress: PracticeProgress) {
            var captured: [PracticeOutcome: PracticeProgress.Pass] = [:]
            for item in PracticeProgress.Module.voice.categories {
                captured[item] = progress.latest(item)
            }
            passes = captured
        }
    }

    private enum Point: Hashable {
        case pause(Int)
        case end
    }

    let snapshot: Snapshot
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var point = Point.pause(75)
    @StudioState private var report: PracticeProgress.ReportLink?

    private var modes: [PracticeOutcome] { PracticeProgress.Module.voice.categories }
    private var times: [Int] {
        Set(modes.flatMap { PracticeObservationGuide.Topic(outcome: $0).moments }).sorted()
    }

    private func sample(_ pass: PracticeProgress.Pass, for outcome: PracticeOutcome) -> Int? {
        switch point {
        case .pause(let ms):
            guard PracticeObservationGuide.Topic(outcome: outcome).moments.contains(ms) else { return nil }
            return pass.firstSample(at: ms)
        case .end:
            guard let end = pass.rows.last,
                  let lastPause = PracticeObservationGuide.Topic(outcome: outcome).moments.last,
                  end.milliseconds > lastPause else { return nil }
            return pass.rows.indices.last
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("语音反馈分步对照").font(.title2.bold())
                Spacer()
                Text("已保留 \(snapshot.passes.count) / \(modes.count) 项")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("采样", selection: $point) {
                ForEach(times, id: \.self) { ms in
                    Text("\(ms) ms").tag(Point.pause(ms))
                }
                Text("各自结束").tag(Point.end)
            }.pickerStyle(.segmented)
            Text("比较打开时各模式最近一次通过的合成练习。各项来自独立启动，结束采样按各自实际时刻列出。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(modes, id: \.self) { mode in
                        entry(mode)
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("PC4 是模拟电平。反相模式按低忙高闲解释。合成任务标记不表示实际 FreeRTOS 调度。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(width: 555, height: 525)
        .sheet(item: $report) { link in
            if link.available(in: bench.boots) {
                SmartLockBootArchive(bench: bench, initialReport: link.number)
            } else {
                Button("原报告已不可用，返回对照") { report = nil }.padding()
            }
        }
    }

    @ViewBuilder
    private func entry(_ outcome: PracticeOutcome) -> some View {
        let topic = PracticeObservationGuide.Topic(outcome: outcome)
        let pass = snapshot.passes[outcome]
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(outcome.title).font(.headline)
                Spacer()
                if let link = pass?.report, link.available(in: bench.boots) {
                    Button("报告 #\(link.number)…") { report = link }
                } else if pass != nil {
                    Text("仅保留采样摘要").foregroundStyle(.secondary)
                } else {
                    Text("暂无通过记录").foregroundStyle(.secondary)
                }
            }
            if case .pause(let ms) = point, !topic.moments.contains(ms) {
                Text("该模式未安排此暂停点").foregroundStyle(.secondary)
            } else if let pass {
                if let index = sample(pass, for: outcome) {
                    let row = pass.rows[index]
                    Text("\(row.milliseconds) ms · RAM[0] \(hex(row.result)) · 异常号 \(row.exception)")
                    if let reading = pass.reading(index) {
                        Text(reading.summary)
                    } else {
                        Text("缺少模块读数").foregroundStyle(.orange)
                    }
                } else {
                    Text("记录缺少对应采样").foregroundStyle(.orange)
                }
            } else {
                Text(topic.focus).font(.callout)
            }
        }.monospacedDigit().textSelection(.enabled)
    }
}
