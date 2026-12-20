import AppKit
import LabCore
import SwiftUI

struct RTOSScheduleView: View {
    let schedule: RTOSSchedule
    @StudioState private var query = ""
    @StudioState private var source: [String] = []
    @StudioState private var selected: RTOSSchedule.Event?
    @StudioState private var problem = ""

    private var rows: [RTOSSchedule.Event] {
        schedule.rows.reversed().filter {
            query.isEmpty || hex($0.task).localizedCaseInsensitiveContains(query) ||
                $0.context.localizedCaseInsensitiveContains(query) || $0.action.label.contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("筛选 TCB、操作或触发上下文", text: $query)
                Button("复制完整 CSV") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(schedule.csv(), forType: .string)
                }
                Button("选择 tasks.c…") { chooseSource() }
            }
            Text("最新在前 · 覆盖 \(schedule.overwritten) 条 · 嵌套跳过 \(schedule.skipped) 条。就绪时的上下文只表示执行入队操作的一方。")
                .font(.caption).foregroundStyle(.secondary)
            List(rows) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("#\(row.id) · Tick \(row.tick) · \(row.action.label)").bold()
                        Text(hex(row.task) + (row.generation.map { " · 代次 \($0)" } ?? "") + " · 上下文 " + row.context)
                            .font(.callout.monospaced()).textSelection(.enabled)
                    }
                    Spacer()
                    Button("tasks.c  \(row.line)") {
                        selected = row
                        if source.isEmpty { chooseSource() }
                    }
                }
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
            if let selected, !source.isEmpty {
                if selected.line <= source.count {
                    let first = max(1, selected.line - 2)
                    let last = min(source.count, selected.line + 2)
                    Text("本地 tasks.c · 请核对是否与固件使用同一版本").font(.caption)
                    ForEach(first...last, id: \.self) { line in
                        Text("\(line)  " + String(source[line-1].prefix(180)))
                            .font(.caption.monospaced()).lineLimit(1).textSelection(.enabled)
                            .foregroundStyle(line == selected.line ? Color.accentColor : Color.secondary)
                    }
                } else {
                    Text("本地源码没有该行，请选择编译固件时使用的 tasks.c。").foregroundStyle(.orange)
                }
            }
        }
    }

    /// 只打开用户明确选中的本地源码，不按固件提供的路径访问文件。
    private func chooseSource() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        source = []
        guard url.lastPathComponent == "tasks.c",
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 4_194_304,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            problem = "请选择 UTF-8 编码、大小不超过 4 MiB 的 tasks.c。"
            return
        }
        source = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        problem = ""
    }
}
