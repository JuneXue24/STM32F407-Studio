import LabCore
import SwiftUI

struct PracticePassComparison: View {
    typealias Observation = PracticeProgress.Observation

    struct Pair: Identifiable {
        let id = UUID()
        let outcome: PracticeOutcome
        let before: PracticeProgress.Pass
        let after: PracticeProgress.Pass
    }

    private struct Row: Identifiable {
        let id: Int
        let before: Observation?
        let after: Observation?
    }

    let pair: Pair
    @Environment(\.dismiss) private var dismiss
    @StudioState private var changesOnly = false

    private var rows: [Row] {
        let a = pair.before.rows
        let b = pair.after.rows
        var result: [Row] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            let old = i < a.count ? a[i] : nil
            let new = j < b.count ? b[j] : nil
            let ms = min(old?.milliseconds ?? .max, new?.milliseconds ?? .max)
            let takeA = old?.milliseconds == ms
            let takeB = new?.milliseconds == ms
            result.append(Row(id: result.count, before: takeA ? old : nil, after: takeB ? new : nil))
            if takeA { i += 1 }
            if takeB { j += 1 }
        }
        return result
    }

    var body: some View {
        let all = rows
        let visible = all.filter { !changesOnly || $0.before != $0.after }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(pair.outcome.title).font(.title2.bold())
                Spacer()
                Toggle("仅差异", isOn: $changesOnly)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(description("上次", pair.before))
            Text(description("最近", pair.after))
            if let old = pair.before.report, let new = pair.after.report, old.session != new.session {
                Text("两次属于不同的固件会话，报告编号分别计数。").foregroundStyle(.orange)
            }
            if pair.before.preset != pair.after.preset {
                Text("两次分步预设不同。").foregroundStyle(.orange)
            }
            List(visible) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(row.before?.milliseconds ?? row.after?.milliseconds ?? 0) ms").bold()
                        Spacer()
                        Text(row.before == row.after ? "一致" : "有差异")
                    }
                    Text(summary("上次", row.before))
                    Text(summary("最近", row.after))
                }.monospacedDigit().textSelection(.enabled)
            }.overlay {
                if visible.isEmpty { Text("所列采样字段一致。").foregroundStyle(.secondary) }
            }
            Text("按虚拟毫秒对齐，单边缺项不补零。PC、异常号与 RAM[0] 只反映暂停点。显示差异不会改变练习通过记录。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 560, height: 445)
    }

    private func description(_ label: String, _ pass: PracticeProgress.Pass) -> String {
        let number = pass.report.map { " · 报告 #\($0.number)" } ?? ""
        return label + number + " · " + pass.preset
    }

    private func summary(_ name: String, _ point: Observation?) -> String {
        guard let point else { return name + " · 无采样" }
        return "\(name) · PC \(hex(point.pc)) · 异常号 \(point.exception) · RAM[0] \(hex(point.result))"
    }
}
