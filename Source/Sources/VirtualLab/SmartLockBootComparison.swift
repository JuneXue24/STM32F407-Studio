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
                SmartLockPinButton(bench: bench, target: nil, title: "解除固定 #\(pinned.number)")
            }
            SmartLockPinButton(bench: bench, target: number, title: "固定本次为基准")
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

/// Replacing the only reference to an older report needs an explicit decision.
struct SmartLockPinButton: View {
    @ObservedObject var bench: SmartLockBench
    let target: Int?
    let title: String
    @StudioState private var pending: Change?

    private struct Change: Identifiable {
        let id = UUID()
        let session: UUID
        let old: Int
        let target: Int?
    }

    var body: some View {
        Button(title) {
            if let fixed = bench.boots.pinned, !bench.boots.recent.contains(where: { $0.number == fixed.number }) {
                pending = Change(session: bench.boots.session, old: fixed.number, target: target)
            } else {
                apply(target)
            }
        }
        .disabled(bench.busy || bench.boots.pinned?.number == target)
        .alert(item: $pending) { change in
            let action = change.target.map { "改为固定 #\($0)" } ?? "解除固定"
            return Alert(
                title: Text("旧基准 #\(change.old) 将移出历史"),
                message: Text("该报告已不在最近 12 份中。\(action)后，它的摘要将无法从当前会话找回。"),
                primaryButton: .destructive(Text(action)) {
                    guard !bench.busy, bench.boots.session == change.session,
                          bench.boots.pinned?.number == change.old, target == change.target else { return }
                    apply(change.target)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func apply(_ number: Int?) {
        if let number { bench.boots.pin(number: number) }
        else { bench.boots.unpin() }
    }
}
