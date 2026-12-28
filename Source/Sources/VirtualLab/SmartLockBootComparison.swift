import SwiftUI

struct SmartLockBootNotice: View {
    @ObservedObject var bench: SmartLockBench

    var body: some View {
        if let reason = bench.boots.failure, !bench.busy {
            Text("最近一次冷启动失败。" + (bench.boots.latest == nil ? "" : "以下仍为上次报告。") + reason)
                .foregroundStyle(.orange).textSelection(.enabled)
        }
        if let last = bench.boots.latest {
            let changes = bench.bootPlan.changes(from: last.plan)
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

struct SmartLockBootComparison: View {
    @ObservedObject var bench: SmartLockBench
    let section: SmartLockBootHistory.Section
    @StudioState private var changesOnly = false

    var body: some View {
        if let current = bench.boots.latest {
            let reference = bench.boots.reference
            HStack {
                Text("采样报告 #\(current.number)").font(.headline)
                Spacer()
                if let pinned = bench.boots.pinned {
                    Button("解除固定 #\(pinned.number)") { bench.boots.unpin() }
                }
                Button("固定本次为基准") { bench.boots.pinLatest() }
                    .disabled(bench.boots.pinned?.number == current.number)
            }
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
            Text("所有 F401 窗口共用基准，重新载入固件后清空。对照不包括存储副本和掉电设置。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SmartLockComparisonGrid: View {
    typealias Record = SmartLockBootHistory.Record
    let reference: Record
    let current: Record
    let section: SmartLockBootHistory.Section
    let changesOnly: Bool

    var body: some View {
        let old = reference.fields[section] ?? []
        let new = current.fields[section] ?? []
        let names = old.map(\.name) + new.map(\.name).filter { name in !old.contains { $0.name == name } }
        let rows = names.filter { name in
            !changesOnly || old.first { $0.name == name }?.value != new.first { $0.name == name }?.value
        }
        if names.isEmpty {
            Text("两次均无该模块报告。")
        } else if rows.isEmpty {
            Text("本组展示字段相同。")
        } else {
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("观测项")
                        Text("#\(reference.number)")
                        Text("#\(current.number)")
                    }.bold()
                    ForEach(rows, id: \.self) { name in
                        let a = old.first { $0.name == name }?.value
                        let b = new.first { $0.name == name }?.value
                        GridRow {
                            Text(name)
                            Text(a ?? "—")
                            Text(b ?? "—").bold(a != b)
                        }
                    }
                }.fixedSize().monospacedDigit().textSelection(.enabled).padding(.bottom, 6)
            }
            Text("— 表示无记录，粗体表示字段变化。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
