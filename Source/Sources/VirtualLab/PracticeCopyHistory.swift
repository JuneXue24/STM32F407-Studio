import LabCore
import SwiftUI

/// Store only the last two validated teaching values, never imported paths or arbitrary bytes.
struct PracticeCopyHistory {
    struct Result {
        let number: Int
        let copy: PracticeEEPROM
        let written: Bool

        var source: String { written ? "独立写入后冷启动核对" : "文件冷启动只读回读" }
        var label: String { "#\(number) · \(copy.chip) · \(copy.outcome.title)" }
    }

    private(set) var latest: Result?
    private(set) var previous: Result?

    mutating func accept(_ value: PracticeEEPROM, written: Bool) {
        previous = latest
        latest = Result(number: (previous?.number ?? 0) + 1, copy: value, written: written)
    }

    var changes: [String] {
        guard let a = previous, let b = latest else { return [] }
        var names: [String] = []
        if a.written != b.written { names.append("核对方式") }
        if a.copy.large != b.copy.large { names.append("容量与地址") }
        if a.copy.outcome != b.copy.outcome { names.append("练习类别") }
        return names
    }
}

struct PracticeCopyHistoryView: View {
    let history: PracticeCopyHistory

    var body: some View {
        if let latest = history.latest {
            Text("最近成功 " + latest.label).bold()
            Text(latest.source).font(.callout).foregroundStyle(.secondary)
            if let previous = history.previous {
                DisclosureGroup("对照最近两次成功核对") {
                    VStack(alignment: .leading, spacing: 6) {
                        entry("上次", previous)
                        entry("最近", latest)
                        Text(history.changes.isEmpty ? "方式、容量与类别一致" :
                                "变化项 · " + history.changes.joined(separator: "、"))
                        Text("只比较两次核对的合成副本。已取消或失败的操作不计入。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
            }
        }
    }

    private func entry(_ name: String, _ result: PracticeCopyHistory.Result) -> some View {
        let copy = result.copy
        return VStack(alignment: .leading, spacing: 3) {
            Text(name + " " + result.label)
            Text(result.source + String(format: " · %d B · 0x%03X", copy.bytes.count, copy.address))
                .font(.callout).monospacedDigit()
        }
    }
}
