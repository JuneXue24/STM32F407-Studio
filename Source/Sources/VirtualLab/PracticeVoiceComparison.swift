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
    private struct ArchiveRequest: Identifiable {
        let id = UUID()
        let a: PracticeProgress.ReportLink?
        let b: PracticeProgress.ReportLink

        func available(in history: SmartLockBootHistory) -> Bool {
            b.available(in: history) && (a?.available(in: history) ?? true)
        }
    }

    @StudioState private var report: ArchiveRequest?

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

    private struct Feedback {
        let ms: Int
        let high: Bool
        let inverted: Bool
        let tasks: UInt32

        var busy: Bool { high != inverted }
        var explanation: String {
            let rule = inverted ? "低忙" : "高忙"
            return "PC4 \(high ? 1 : 0) · \(rule) → \(busy ? "忙" : "闲")"
        }
    }

    private func feedback(_ outcome: PracticeOutcome) -> Feedback? {
        guard let pass = snapshot.passes[outcome],
              let index = sample(pass, for: outcome),
              let reading = pass.reading(index),
              case let .voice(high, inverted, tasks) = reading else { return nil }
        return Feedback(ms: pass.rows[index].milliseconds, high: high, inverted: inverted, tasks: tasks)
    }

    private var polarity: some View {
        GroupBox("正常与反相") {
            VStack(alignment: .leading, spacing: 4) {
                if let a = feedback(.voice), let b = feedback(.inverted) {
                    Text("正常 \(a.ms) ms · \(a.explanation)")
                    Text("反相 \(b.ms) ms · \(b.explanation)")
                    if a.ms == b.ms {
                        let level = a.high == b.high ? "电平相同" : "电平相反"
                        let state = a.busy == b.busy ? "忙闲一致" : "忙闲不同"
                        let tasks = a.tasks == b.tasks ? "任务标记一致" : "任务标记不同"
                        Text("\(level) · \(state) · \(tasks)").bold()
                    } else {
                        Text("结束时刻不同，仅列出各自读数。").foregroundStyle(.secondary)
                    }
                } else {
                    Text("需同时保留正常与反相模式在此处的读数，才能比较忙闲。")
                        .foregroundStyle(.secondary)
                }
            }.font(.callout).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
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
                    polarity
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
                SmartLockBootArchive(bench: bench, initialReport: link.b.number,
                                     initialReference: link.a?.number)
            } else {
                Button("原报告已不可用，返回对照") { report = nil }.padding()
            }
        }
    }

    private func archiveMenu(_ outcome: PracticeOutcome, _ link: PracticeProgress.ReportLink) -> some View {
        Menu("报告 #\(link.number)") {
            Button("查看本项报告…") { report = ArchiveRequest(a: nil, b: link) }
            Divider()
            Text("以本项为 B，选择对照 A")
            ForEach(modes.filter { $0 != outcome }, id: \.self) { other in
                if let a = snapshot.passes[other]?.report {
                    if a.available(in: bench.boots) {
                        Button("\(other.title) #\(a.number)…") {
                            report = ArchiveRequest(a: a, b: link)
                        }
                    } else {
                        let reason = a.session == link.session ? "已移出" : "其他会话"
                        Text("\(other.title) · \(reason)")
                    }
                } else {
                    Text("\(other.title) · 无报告")
                }
            }
        }.fixedSize()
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
                    archiveMenu(outcome, link)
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
