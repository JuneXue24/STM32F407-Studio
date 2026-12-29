import SwiftUI

struct SmartLockBootNotice: View {
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        if let reason = bench.boots.failure, !bench.busy {
            Text("最近一次冷启动失败。" + (bench.boots.latest == nil ? "" : "以下仍为上次报告。") + reason)
                .foregroundStyle(.orange).textSelection(.enabled)
        }
        if let last = bench.boots.latest {
            let changes = bench.bootPlan.pendingChanges(from: last.plan)
            if !changes.isEmpty {
                Text("相对报告 #\(last.number) 已改动 " + changes.joined(separator: "、") + "。下次冷启动才生效。")
                    .font(.callout).foregroundStyle(.orange)
            }
            if last.hasIssue {
                Text("报告 #\(last.number) 有异常或告警 · " + last.status)
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
        }
    }
}

struct SmartLockReportHeader: View {
    @ObservedObject var bench: SmartLockBench
    let number: Int

    var body: some View {
        HStack {
            Text("采样报告 #\(number)").font(.headline)
            Spacer()
            if let pinned = bench.boots.pinned {
                Button("解除固定 #\(pinned.number)") { bench.boots.unpin() }
            }
            Button("固定本次为基准") { bench.boots.pinLatest() }
                .disabled(bench.boots.pinned?.number == number)
        }
    }
}

struct SmartLockBootComparison: View {
    @ObservedObject var bench: SmartLockBench
    let section: SmartLockBootHistory.Section
    @StudioState private var changesOnly = false

    var body: some View {
        if let current = bench.boots.latest {
            let reference = bench.boots.reference
            SmartLockReportHeader(bench: bench, number: current.number)
            if let reference, reference.number != current.number {
                let changes = current.plan.changes(from: reference.plan)
                DisclosureGroup("与 #\(reference.number) 对照 · " + section.rawValue) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !changes.isEmpty {
                            Text("两次启动的参数差异 · " + changes.joined(separator: "、"))
                        }
                        if reference.hasIssue {
                            Text("基准有异常或告警 · " + reference.status).foregroundStyle(.orange)
                        }
                        Toggle("仅显示变化", isOn: $changesOnly)
                        SmartLockComparisonGrid(reference: reference, current: current,
                                                section: section, changesOnly: changesOnly)
                    }.padding(.top, 6)
                }
            } else {
                Text("再冷启动一次可对照报告。")
            }
            Text("所有 F401 窗口共用基准，重新载入固件后清空。仅比较参数与观测摘要，不保存镜像字节。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SmartLockComparisonGrid: View {
    typealias Record = SmartLockBootHistory.Record
    let reference: Record?
    let current: Record
    let section: SmartLockBootHistory.Section
    let changesOnly: Bool
    var highlighted: SmartLockBootHistory.Difference.Key? = nil
    var openHistory: ((SmartLockBootHistory.Difference.Key) -> Void)? = nil

    var body: some View {
        let all = SmartLockBootHistory.differences(section, from: reference, to: current)
        let showDelta = reference != nil && all.contains { $0.delta != nil }
        let rows = all.filter { !changesOnly || $0.changed }
        if let highlighted, !all.contains(where: { $0.id == highlighted }) {
            Text("所选字段在当前对照中均无记录。").foregroundStyle(.secondary)
        }
        if all.isEmpty {
            Text("无该组观测记录。")
        } else if rows.isEmpty {
            Text("本组展示字段相同。")
        } else {
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("观测项")
                        if let reference { Text("#\(reference.number)") }
                        Text("#\(current.number)")
                        if showDelta { Text("后列 − 前列") }
                    }.bold()
                    ForEach(rows) { row in
                        GridRow {
                            if let openHistory {
                                Button(row.label) { openHistory(row.id) }
                                    .buttonStyle(.link)
                                    .help("查看此字段的多次启动记录")
                            } else {
                                Text(row.label)
                            }
                            if reference != nil { Text(row.before ?? "—") }
                            Text(row.after ?? "—").bold(reference != nil && row.changed)
                            if showDelta { Text(row.delta ?? "不适用") }
                        }
                        .background(row.id == highlighted ? Color.accentColor.opacity(0.15) : Color.clear)
                        .id(row.id)
                    }
                }.fixedSize().monospacedDigit().textSelection(.enabled).padding(.bottom, 6)
            }
            if reference != nil {
                Text("— 表示无记录，粗体表示字段变化。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
