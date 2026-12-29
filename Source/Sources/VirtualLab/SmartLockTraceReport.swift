import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SmartLockRTOSImport {
    /// Export only aggregates from the teaching vocabulary. Never include Document.name.
    var observationSummary: String {
        var lines = [
            "F401 FreeRTOS 教学观察摘要",
            "按完整记录汇总，不应用窗口筛选。节拍频率 5 kHz。",
            "载入批次只在本次会话有效，无法据此确认同一构建或启动。"
        ]
        if mixedBatches { lines.append("记录来自多个载入批次，请分别解读。") }
        for entry in entries {
            lines += ["", "\(entry.trace.kind.rawValue) · 批次 #\(entry.batch) · \(entry.source.rawValue)",
                      entry.trace.overview]
            switch entry.trace {
            case .schedule(let groups):
                for group in groups {
                    let counts = SmartLockSwitchFilter.tasks.map { task in
                        "\(task) \(group.rows.filter { $0.task == task }.count) 次"
                    }
                    lines.append(group.mode + " · " + counts.joined(separator: " · "))
                }
                if groups.count > 1 {
                    let count = SmartLockTickDifference.compare(groups).count
                    lines.append("全部场景中切入序列不一致的节拍共 \(count) 个。")
                }
                lines.append("切入次数不能推算 CPU 使用率。")
            case .sync(let points):
                for issue in SyncIssue.allCases {
                    let count = points.filter { point in point.findings.contains { $0.reason == issue } }.count
                    lines.append("\(issue.rawValue)偏差 \(count) 处")
                }
                lines.append("同一点可有多种偏差。观察点间隔不等于精确阻塞时长。")
            case .stack(let points):
                if let low = points.map(\.free).min() {
                    lines.append("采样时 PSP 距低地址端最小值 \(low) 字（\(low * 4) B）")
                }
                lines.append("仅限独立任务的采样点，无法判断 MSP 或实际程序的栈安全余量。")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

struct SmartLockTraceReport: View {
    let content: String
    @Environment(\.dismiss) private var dismiss
    @StudioState private var writing = false
    @StudioState private var notice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("摘要预览").font(.title2.bold())
            Text("仅包含以下内容，省略文件名、路径和原始行。").foregroundStyle(.secondary)
            ScrollView {
                Text(content).textSelection(.enabled).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(notice)
                Spacer()
                Button("返回来源") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("另存文本…") { save() }
            }.disabled(writing)
        }.padding(18).frame(width: 540, height: 430)
    }

    private func save() {
        guard let parent = NSApp.keyWindow, !writing else { return }
        let panel = NSSavePanel()
        panel.title = "另存教学观察摘要"
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "f401-rtos-summary.txt"
        writing = true
        notice = ""
        Task { @MainActor in
            defer { writing = false }
            guard await panel.beginSheetModal(for: parent) == .OK, let url = panel.url else { return }
            do {
                try Data(content.utf8).write(to: url, options: .atomic)
                notice = "已另存摘要。"
            } catch {
                notice = "无法保存摘要，请检查所选位置。"
            }
        }
    }
}
