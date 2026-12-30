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

    private typealias Row = SmartLockPauseAlignment<Observation>
    private enum Filter: String, CaseIterable {
        case all = "全部"
        case changes = "所有差异"
        case missing = "单侧缺项"
        case pc = "PC"
        case exception = "异常号"
        case result = "RAM[0]"
        case module = "模块读数"
        case target = "未符合教学预期"
        case unresolved = "教学项缺读数"

        func matches(_ row: Row, pair: Pair) -> Bool {
            if self == .all { return true }
            if self == .target || self == .unresolved {
                guard let evaluation = Check(row, pair) else { return false }
                if self == .target { return evaluation.a == false || evaluation.b == false }
                return evaluation.a == nil || evaluation.b == nil
            }
            let moduleChanged = pair.before.reading(row.aIndex) != pair.after.reading(row.bIndex)
            if self == .changes { return row.before != row.after || moduleChanged }
            guard let a = row.before, let b = row.after else { return self == .missing }
            switch self {
            case .module: return moduleChanged
            case .pc: return a.pc != b.pc
            case .exception: return a.exception != b.exception
            case .result: return a.result != b.result
            default: return false
            }
        }
    }

    private struct Check {
        let target: PracticeObservationGuide.Topic.Target
        let a: Bool?
        let b: Bool?

        init?(_ row: Row, _ pair: Pair) {
            let topic = PracticeObservationGuide.Topic(outcome: pair.outcome)
            guard let ms = row.before?.milliseconds ?? row.after?.milliseconds,
                  let field = topic.target(at: ms) else { return nil }
            target = field
            a = pair.before.reading(row.aIndex).flatMap { field.agrees(with: $0) }
            b = pair.after.reading(row.bIndex).flatMap { field.agrees(with: $0) }
        }

        func verdict(_ value: Bool?) -> String {
            guard let value else { return "缺读数" }
            return value ? "相符" : "不同"
        }

        var summary: String {
            "教学预期 · \(target.text) · 上次\(verdict(a)) → 最近\(verdict(b))"
        }
    }

    let pair: Pair
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var filter = Filter.all
    @StudioState private var selection: Int?
    @StudioState private var history = false

    private var linked: Bool {
        pair.before.report?.available(in: bench.boots) == true &&
        pair.after.report?.available(in: bench.boots) == true
    }

    var body: some View {
        let all = Row.rows(pair.before.rows, pair.after.rows, time: \.milliseconds, byTime: true)
        let visible = all.filter { filter.matches($0, pair: pair) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(pair.outcome.title).font(.title2.bold())
                Spacer()
                Button("报告对照…") { history = true }.disabled(!linked)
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
            HStack {
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 192)
                Spacer()
                Text("\(visible.count) / \(all.count) 行")
            }
            samples(visible)
            Text("按虚拟毫秒对齐，单边缺项不补零。教学项仅核对有采样的时刻，双方均缺的时刻请查看观察指引。显示差异不会改变练习通过记录。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 575, height: 540)
        .sheet(isPresented: $history) {
            if linked, let a = pair.before.report, let b = pair.after.report {
                SmartLockBootArchive(bench: bench, initialReport: b.number, initialReference: a.number)
            } else {
                Button("原报告已移出，返回练习对照") { history = false }.padding()
            }
        }
    }

    private func samples(_ visible: [Row]) -> some View {
        let differences = visible.filter { Filter.changes.matches($0, pair: pair) }
        let previous = differences.last { $0.id < (selection ?? Int.max) }
        let next = differences.first { $0.id > (selection ?? -1) }
        return ScrollViewReader { proxy in
            HStack {
                Text("筛选内差异 \(differences.count) 行").monospacedDigit()
                Spacer()
                Button("上一处差异") {
                    if let previous {
                        selection = previous.id
                        proxy.scrollTo(previous.id, anchor: .center)
                    }
                }.disabled(previous == nil)
                Button("下一处差异") {
                    if let next {
                        selection = next.id
                        proxy.scrollTo(next.id, anchor: .center)
                    }
                }.disabled(next == nil)
            }
            List(visible, selection: $selection) { row in
                sample(row).tag(row.id).id(row.id)
            }.overlay {
                if visible.isEmpty { Text("没有符合条件的采样。").foregroundStyle(.secondary) }
            }
            .onChange(of: filter) { _, _ in selection = nil }
        }
    }

    private func sample(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(row.before?.milliseconds ?? row.after?.milliseconds ?? 0) ms").bold()
                Spacer()
                Text(Filter.changes.matches(row, pair: pair) ? "有差异" : "一致")
            }
            if let check = Check(row, pair) {
                Label(check.summary, systemImage: check.a == false || check.b == false
                      ? "exclamationmark.circle" : "scope")
                    .font(.callout)
            }
            Text(summary("上次", row.before, row.aIndex))
            if let reading = pair.before.reading(row.aIndex) {
                Text(reading.summary).font(.callout).foregroundStyle(.secondary)
            }
            Text(summary("最近", row.after, row.bIndex))
            if let reading = pair.after.reading(row.bIndex) {
                Text(reading.summary).font(.callout).foregroundStyle(.secondary)
            }
        }.monospacedDigit().textSelection(.enabled)
    }

    private func description(_ label: String, _ pass: PracticeProgress.Pass) -> String {
        let number = pass.report.map { " · 报告 #\($0.number)" } ?? ""
        return label + number + " · " + pass.preset
    }

    private func summary(_ name: String, _ point: Observation?, _ index: Int?) -> String {
        guard let point, let index else { return name + " · 无采样" }
        return "\(name) #\(index + 1) · PC \(hex(point.pc)) · 异常号 \(point.exception) · RAM[0] \(hex(point.result))"
    }
}
