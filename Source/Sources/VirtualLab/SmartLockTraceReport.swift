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
    let snapshot: SmartLockRTOSImport.SummarySnapshot
    @StudioState private var marked = false
    private var content: String { marked ? (snapshot.marked ?? snapshot.complete) : snapshot.complete }
    @Environment(\.dismiss) private var dismiss
    @StudioState private var writing = false
    @StudioState private var notice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("摘要预览").font(.title2.bold())
            if snapshot.marked != nil {
                Picker("摘要范围", selection: $marked) {
                    Text("完整记录").tag(false)
                    Text("A/B 对照").tag(true)
                }.pickerStyle(.segmented).disabled(writing)
                    .onChange(of: marked) { _, _ in notice = "" }
            } else {
                Text("设置切入或同步 A/B，或选择两个不同栈点后，可另存对照摘要。").font(.caption)
            }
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
        panel.nameFieldStringValue = marked ? "f401-rtos-ab.txt" : "f401-rtos-summary.txt"
        let text = content
        writing = true
        notice = ""
        Task { @MainActor in
            defer { writing = false }
            guard await panel.beginSheetModal(for: parent) == .OK, let url = panel.url else { return }
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
                notice = "已另存摘要。"
            } catch {
                notice = "无法保存摘要，请检查所选位置。"
            }
        }
    }
}

extension SmartLockRTOSImport {
    struct SummarySnapshot: Identifiable {
        let id = UUID()
        let complete: String
        let marked: String?
    }

    var summarySnapshot: SummarySnapshot {
        var blocks: [String] = []
        for entry in entries {
            let lines: [String]
            switch entry.trace {
            case .schedule(let groups): lines = markedSwitches(groups)
            case .sync(let points): lines = markedSync(points)
            case .stack(let points): lines = markedStack(points)
            }
            if !lines.isEmpty {
                let title = "\(entry.trace.kind.rawValue) · 批次 #\(entry.batch) · \(entry.source.rawValue)"
                blocks.append(([title] + lines).joined(separator: "\n"))
            }
        }
        let heading = """
        F401 FreeRTOS 教学观察 · A/B 对照
        仅列已有成对标记的类别。区间统计含两端，忽略窗口筛选，差量按 B 减 A。
        批次仅指会话内载入操作，各类别独立解读。节拍按 5 kHz 换算。
        """
        let marked = blocks.isEmpty ? nil : ([heading] + blocks).joined(separator: "\n\n") + "\n"
        return SummarySnapshot(complete: observationSummary, marked: marked)
    }

    private func markedSwitches(_ groups: [Scenario]) -> [String] {
        guard let a = scheduleCursor.a, let b = scheduleCursor.b,
              groups.indices.contains(a.group), groups.indices.contains(b.group),
              groups[a.group].rows.indices.contains(a.row), groups[b.group].rows.indices.contains(b.row)
        else { return [] }
        let x = groups[a.group].rows[a.row], y = groups[b.group].rows[b.row]
        var lines = [
            "A \(groups[a.group].mode) #\(a.row + 1) · B \(groups[b.group].mode) #\(b.row + 1)",
            Delta("相对节拍差", y.tick - x.tick, .tick).label
        ]
        guard a.group == b.group else {
            lines.append("跨场景标记，不合并区间。")
            return lines
        }
        let rows = groups[a.group].rows[min(a.row, b.row)...max(a.row, b.row)]
        lines.append(SmartLockSwitchFilter.tasks.map { task in
            "\(task) \(rows.filter { $0.task == task }.count) 次"
        }.joined(separator: " · "))
        lines.append("只统计切入记录，不能推算 CPU 使用率。")
        return lines
    }

    private func markedSync(_ points: [SyncPoint]) -> [String] {
        guard let a = syncCursor.marks.a, let b = syncCursor.marks.b,
              points.indices.contains(a), points.indices.contains(b) else { return [] }
        let range = points[min(a, b)...max(a, b)]
        var lines = [syncCursor.marks.label, Delta("节拍差", points[b].tick - points[a].tick, .tick).label]
        for task in ["Consume", "Produce"] {
            let rows = range.filter { $0.task == task }
            let affected = rows.filter { !$0.findings.isEmpty }.count
            let total = rows.reduce(0) { $0 + $1.findings.count }
            lines.append("\(task) · \(rows.count) 个观察点 · \(affected) 个点有偏差 · 共 \(total) 项")
        }
        lines.append("观察点间隔不能确定实际阻塞时长。")
        return lines
    }

    private func markedStack(_ points: [StackPoint]) -> [String] {
        let a = stackCursor.reference, b = stackCursor.focus
        guard a != b, points.indices.contains(a), points.indices.contains(b) else { return [] }
        return [
            "A #\(a + 1) · B #\(b + 1) · 仅比较两端",
            Delta("PSP 余量变化", points[b].free - points[a].free, .words).label,
            Delta("历史最小余量变化", points[b].minimum - points[a].minimum, .words).label
        ]
    }
}
