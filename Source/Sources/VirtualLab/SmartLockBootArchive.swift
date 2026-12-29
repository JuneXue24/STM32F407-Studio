import SwiftUI

/// Local pair selection does not redirect any window's live sample or shared baseline.
struct SmartLockBootArchive: View {
    typealias Record = SmartLockBootHistory.Record
    typealias Section = SmartLockBootHistory.Section
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var left: Int
    @StudioState private var right: Int
    @StudioState private var section = Section.parameters
    @StudioState private var changesOnly = false

    init(bench: SmartLockBench) {
        self.bench = bench
        let history = bench.boots
        let current = history.latest?.number ?? 0
        let reference = history.reference?.number
        _left = StudioState(wrappedValue: reference == current ? history.previous?.number ?? current : reference ?? current)
        _right = StudioState(wrappedValue: current)
    }

    var body: some View {
        let records = bench.boots.available
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("启动历史").font(.title2.bold())
                Text("最近 \(bench.boots.recent.count) / \(SmartLockBootHistory.capacity) 份")
                Spacer()
                Button("最近两次") {
                    if let current = records.first {
                        right = current.number
                        left = bench.boots.previous?.number ?? current.number
                    }
                }.disabled(records.isEmpty)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if bench.boots.failure != nil {
                Text("最近一次启动未产生新报告，以下保留已有摘要。").foregroundStyle(.orange)
            }
            HStack {
                picker("A", selection: $left, records: records)
                Button("交换") {
                    let old = left
                    left = right
                    right = old
                }.disabled(left == right)
                picker("B", selection: $right, records: records)
            }
            if let a = records.first(where: { $0.number == left }),
               let b = records.first(where: { $0.number == right }) {
                comparison(a, b)
            } else {
                ContentUnavailableView("所选报告已移出历史", systemImage: "clock",
                                       description: Text("请选择其他报告或返回最近两次。"))
            }
            Text("仅保留采样摘要。A、B 的选择不改变当前启动或其他窗口。固定 A 会更新所有 F401 窗口的基准。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 620, height: 490)
        .onChange(of: bench.boots.session) { _, _ in dismiss() }
    }

    private func picker(_ label: String, selection: Binding<Int>, records: [Record]) -> some View {
        Picker(label, selection: selection) {
            if !records.contains(where: { $0.number == selection.wrappedValue }) {
                Text("已移出").tag(selection.wrappedValue)
            }
            ForEach(records, id: \.number) { record in
                let pinned = record.number == bench.boots.pinned?.number ? " · 固定" : ""
                let warning = record.hasIssue ? " · 有告警" : ""
                Text("#\(record.number)\(pinned)\(warning)").tag(record.number)
            }
        }
    }

    @ViewBuilder
    private func comparison(_ a: Record, _ b: Record) -> some View {
        let same = a.number == b.number
        HStack {
            Picker("观测组", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.frame(width: 208)
            Toggle("仅变化", isOn: $changesOnly).disabled(same)
            Spacer()
            Button("固定 A 为共享基准") { bench.boots.pin(number: a.number) }
                .disabled(bench.boots.pinned?.number == a.number)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                status(a)
                if !same {
                    status(b)
                    let changes = b.plan.changes(from: a.plan)
                    Text(changes.isEmpty ? "提交参数一致" : "参数变化 · " + changes.joined(separator: "、"))
                } else {
                    Text("两端为同一报告，仅显示一列。").foregroundStyle(.secondary)
                }
                SmartLockComparisonGrid(reference: same ? nil : a, current: b, section: section,
                                        changesOnly: changesOnly && !same)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func status(_ record: Record) -> some View {
        Text("#\(record.number) · \(record.status)")
            .foregroundStyle(record.hasIssue ? Color.orange : Color.primary)
            .textSelection(.enabled)
    }
}
