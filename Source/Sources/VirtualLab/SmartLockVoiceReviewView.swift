import AppKit
import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct SmartLockVoiceReviewView: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var command: UInt8?
    @StudioState private var includeEntries = true

    private func code(_ byte: UInt8) -> String { String(format: "0x%02X", byte) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("语音事件对照").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let run = bench.result, let record = bench.boots.latest {
                let timeline = SmartLockVoiceTimeline(decoded: run.voiceCommands,
                    events: run.voice?.events ?? [], entries: run.taskObservations)
                Text("报告 #\(record.number) · " + (run.voice?.mode.title ?? "未接入反馈模型"))
                if bench.busy || bench.boots.failure != nil || record.hasIssue {
                    Text("显示最近已有采样，请在语音窗口核对运行状态。").foregroundStyle(.orange)
                }
                if run.trace.overwritten != 0 || run.trace.omitted != 0 {
                    Text("波形不全，跳过 PC5 解码。模型记录仍单独显示。").foregroundStyle(.orange)
                }
                review(timeline)
            } else {
                ContentUnavailableView("尚无冷启动报告", systemImage: "waveform")
            }
        }
        .padding(18).frame(width: 630, height: 540)
    }

    @ViewBuilder
    private func review(_ timeline: SmartLockVoiceTimeline) -> some View {
        let selected = command.flatMap { timeline.commands.contains($0) ? $0 : nil }
        let visible = timeline.filtered(command: selected, includeEntries: includeEntries)
        HStack {
            Picker("命令", selection: Binding(get: { selected }, set: { command = $0 })) {
                Text("全部").tag(UInt8?.none)
                ForEach(timeline.commands, id: \.self) { byte in
                    Text(code(byte)).tag(Optional(byte))
                }
            }.frame(width: 180)
            Toggle("附列所有首次入口", isOn: $includeEntries)
            Spacer()
            Text("\(visible.count) 条")
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(visible.indices, id: \.self) { i in
                    let row = visible[i]
                    HStack {
                        Text("\(row.ns) ns").frame(width: 126, alignment: .trailing)
                        Text(row.source).frame(width: 85, alignment: .leading)
                        Text(row.command.map(code) ?? "—").frame(width: 50)
                        Text(row.detail)
                    }
                }
                if visible.isEmpty { Text("没有符合筛选的事件。") }
            }.monospacedDigit().textSelection(.enabled)
        }
        Text("同刻跨来源不推断先后。同一命令值仅用于筛选，不能证明接收或播放。")
            .font(.caption).foregroundStyle(.secondary)
        GroupBox("本地教学语音候选 · 仅作备注") {
            VStack(alignment: .leading, spacing: 6) {
                if let selected {
                    candidate(selected)
                } else {
                    Text("先选本次记录中的命令值，再选择自备的合成教学资源。")
                }
                if !bench.voiceDraft.notice.isEmpty {
                    Text(bench.voiceDraft.notice).foregroundStyle(.orange)
                }
                if !bench.voiceDraft.notes.isEmpty {
                    Button("清空全部候选（\(bench.voiceDraft.notes.count)）") { bench.voiceDraft = SmartLockVoiceDraft() }
                }
                Text("仅记文件名与大小，不验证音频、播放或修改文件。尚无真实命令映射。重载固件清空。")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }.disabled(bench.busy)
    }

    private func candidate(_ byte: UInt8) -> some View {
        HStack {
            Button("为 " + code(byte) + " 选择文件…") {
                let panel = NSOpenPanel()
                panel.title = "选择合成教学语音候选"
                panel.allowedContentTypes = ["wav", "aiff", "aif"].compactMap { UTType(filenameExtension: $0) }
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                panel.resolvesAliases = false
                guard panel.runModal() == .OK, let url = panel.url else { return }
                bench.voiceDraft.choose(url, for: byte)
            }
            if let note = bench.voiceDraft.notes[byte] {
                Text(note.name).lineLimit(1).truncationMode(.middle).help(note.name)
                Text("\(note.bytes) B")
                Button("移除") { bench.voiceDraft.remove(byte) }
            }
        }
    }
}
