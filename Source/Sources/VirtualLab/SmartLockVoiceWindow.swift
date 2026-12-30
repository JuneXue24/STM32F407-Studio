import LabCore
import SwiftUI

/// The same bench feeds both windows. No audio output or access to physical pins.
struct SmartLockVoiceWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var bench: SmartLockBench

    @StudioState private var showEntries = false
    @StudioState private var showReview = false

    private var canConfigure: Bool {
        bench.image != nil && (bench.probe == nil || bench.probe == .voice)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("NV400F 观察", systemImage: "waveform").font(.title2.bold())
                Spacer()
                Button("入口表…") { showEntries = true }
                Button("载入语音自检") { bench.open(.voice) }
                if let install = model.install {
                    Button("冷启动") { bench.run(install) }.disabled(!canConfigure)
                } else {
                    Button("选择 Renode") { model.chooseEngine() }
                }
            }
            Text(bench.image?.name ?? "请先载入合成语音自检，或从 F401 固件菜单打开教学固件。")
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            PracticeModuleMenu(bench: bench, module: .voice)
            Picker("下次冷启动", selection: $bench.voice) {
                ForEach(NV400Mode.allCases.filter { $0 != .off || bench.probe != .voice }, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.disabled(!canConfigure)
            if bench.probe == .voice, let install = model.install {
                HStack {
                    Button("分步观察 BUSY") { bench.startVoiceSteps(install) }
                    Text("按当前反馈模式暂停采样，继续后沿用同一次启动。").font(.caption)
                }
            }
            Text("PC5 解码表示命令已发送。PC4 反馈来自教学模型。模拟播放为 80 ms，无音频。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            if let run = bench.result {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        SmartLockBootNotice(bench: bench)
                        Button("按命令对照事件与本地候选…") { showReview = true }
                        SmartLockVoiceReadout(run: run, probe: bench.probe == .voice)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView("暂无启动记录", systemImage: "waveform.path.ecg",
                                       description: Text("选择反馈方式并冷启动，查看命令与忙闲变化。"))
            }
            Divider()
            HStack {
                if bench.busy { ProgressView().controlSize(.small) }
                Text(bench.message).lineLimit(3).help(bench.message).textSelection(.enabled)
                Spacer()
                Button("导出波形…") { bench.save() }.disabled(bench.result == nil)
                    .help("导出 PB8、PB9 和 PC5 波形，不包含模型反馈。")
            }
        }
        .padding(18)
        .disabled(bench.busy)
        .overlay {
            if bench.probe == .voice, let session = bench.lesson {
                VStack(spacing: 12) {
                    if let point = bench.voicePoint, let step = bench.inputStep {
                        let count = VoiceCheckpoint.times(point.feedback.mode).count
                        Text("暂停观察 · \(step + 1) / \(count)").font(.headline)
                        Text(point.summary).monospacedDigit()
                        Text(point.result)
                        ForEach(point.feedback.events.indices, id: \.self) { i in
                            Text(point.feedback.events[i].summary).font(.callout)
                        }
                        Button(step + 1 == count ? "完成采样" : "继续观察") {
                            bench.confirmInput(step, session: session)
                        }.buttonStyle(.borderedProminent)
                        Text("每步等待 45 秒，超时后保留上次报告。").font(.caption)
                        Button("取消观察") { session.cancel() }
                    } else {
                        ProgressView("正在推进虚拟 CPU…")
                    }
                }.padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onDisappear { if bench.probe == .voice { bench.lesson?.cancel() } }
        .sheet(isPresented: $showReview) { SmartLockVoiceReviewView(bench: bench) }
        .sheet(isPresented: $showEntries) { SmartLockStartupView(input: $bench.startupImport) }
    }
}

struct SmartLockVoiceReadout: View {
    let run: SmartLockRun
    let probe: Bool

    private var complete: Bool { run.trace.overwritten == 0 && run.trace.omitted == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("上次冷启动").font(.headline)
            if let voice = run.voice {
                Text(voice.summary).monospacedDigit()
                if !run.voiceSteps.isEmpty {
                    section("分步观察 · 虚拟时间", run.voiceSteps.map { $0.summary + " · " + $0.result })
                }
                section("BUSY 与首次入口 · 含起点，不含终点", SmartLockBusyReview(voice, entries: run.taskObservations).lines)
            } else {
                Text(run.pc4Injected ? "手动注入 PC4 高电平，未接入反馈模型。" : "未接入 NV400F 反馈模型。")
            }
            if let row = run.samples.last {
                Text("末次采样 · \(row.milliseconds) ms · PC4 \(row.pc4 ? 1 : 0)")
                if probe {
                    Text(String(format: "合成自检 · 0x%04X · 任务标记 %u", row.ram0, row.ram18))
                    Text("标记来自独立教学程序，不能证明 FreeRTOS 已调度。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !run.warnings.isEmpty || run.samples.contains(where: { (3...6).contains($0.exception) }) {
                Text("存在仿真告警或处理器故障，请检查启动详情。").foregroundStyle(.orange)
            }
            if !complete {
                Text("波形存在覆盖或缺失，跳过 PC5 解码。").foregroundStyle(.orange)
            }
            let commands = run.voiceCommands
            section("PC5 命令起点", commands.map(\.summary))
            section("PC4 模型事件", run.voice?.events.map(\.summary) ?? [])
            if !run.taskObservations.isEmpty {
                section("函数首次入口", run.taskObservations.map(\.summary))
                Text("只记录首次到达入口的时刻，不能推断任务切换或返回。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 8)
        .textSelection(.enabled)
    }

    private func section(_ title: String, _ rows: [String]) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(title + " · \(rows.count)").font(.headline)
                if rows.isEmpty { Text("本次无记录").foregroundStyle(.secondary) }
                ForEach(rows.prefix(32).indices, id: \.self) { index in
                    Text(rows[index]).font(.system(.callout, design: .monospaced))
                }
                if rows.count > 32 { Text("仅显示最早 32 条。").foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
        }
    }
}
