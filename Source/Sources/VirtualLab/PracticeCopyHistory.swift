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

/// The view only accepts the fixed two-byte teaching format, never a project medium.
struct PracticeCopyLayout: View {
    struct Snapshot: Identifiable {
        let id = UUID()
        let proposed: PracticeEEPROM?
        let history: PracticeCopyHistory
    }

    private enum Source: String, CaseIterable {
        case proposed = "待写入"
        case latest = "最近成功"
        case previous = "上次成功"
    }

    let snapshot: Snapshot
    @Environment(\.dismiss) private var dismiss
    @StudioState private var source: Source
    @StudioState private var onlyRecord = true

    init(snapshot: Snapshot) {
        self.snapshot = snapshot
        _source = StudioState(wrappedValue: snapshot.proposed == nil ? .latest : .proposed)
    }

    private func value(_ source: Source) -> PracticeEEPROM? {
        switch source {
        case .proposed: snapshot.proposed
        case .latest: snapshot.history.latest?.copy
        case .previous: snapshot.history.previous?.copy
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("独立副本布局").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("来源", selection: $source) {
                ForEach(Source.allCases.filter { value($0) != nil }, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }.pickerStyle(.segmented)
            if let copy = value(source) {
                Text("\(copy.chip) · \(copy.bytes.count) B · \(copy.outcome.title)").bold()
                if source == .proposed {
                    Text("按打开时选项生成，仅供预览，尚未执行本次写入。")
                        .foregroundStyle(.secondary)
                } else if let result = (source == .latest ? snapshot.history.latest : snapshot.history.previous) {
                    Text("核对 #\(result.number) · " + result.source).foregroundStyle(.secondary)
                }
                Text(String(format: "0x%03X 标记 D1 · 0x%03X 类别 %02X", copy.address,
                            copy.address + 1, copy.outcome.rawValue)).monospacedDigit()
                Toggle("仅显示记录所在行", isOn: $onlyRecord)
                grid(copy).id(source)
            }
            Text("每行 16 字节，行首为十六进制地址。除标记和类别外，所有字节均为 FF。此页不访问工程存储。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 545, height: 400)
    }

    private func grid(_ copy: PracticeEEPROM) -> some View {
        let bytes = copy.bytes
        let offsets = stride(from: 0, to: bytes.count, by: 16).filter {
            !onlyRecord || ($0..<($0 + 16)).contains(copy.address)
        }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(offsets, id: \.self) { base in
                        HStack(spacing: 8) {
                            Text(String(format: "%03X", base)).foregroundStyle(.secondary)
                            ForEach(base..<(base + 16), id: \.self) { offset in
                                let marked = offset == copy.address || offset == copy.address + 1
                                Text(String(format: "%02X", bytes[offset]))
                                    .bold(marked)
                                    .background(marked ? Color.accentColor.opacity(0.22) : Color.clear)
                                    .help(String(format: "0x%03X", offset))
                            }
                        }.id(base)
                    }
                }.font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
            .onAppear { proxy.scrollTo(copy.address / 16 * 16, anchor: .center) }
            .onChange(of: onlyRecord) { _, _ in proxy.scrollTo(copy.address / 16 * 16, anchor: .center) }
        }
    }
}

/// The two-byte record has no session or report identifier. Only the category can be matched.
struct PracticeCopyProgressLink: View {
    @ObservedObject var bench: SmartLockBench
    @Environment(\.openWindow) private var openWindow
    @StudioState private var topic: PracticeObservationGuide.Topic?
    @StudioState private var comparison: PracticePassComparison.Pair?

    private func status(_ outcome: PracticeOutcome) -> String {
        if bench.lastExercise == outcome { return "与本次最近通过的类别一致" }
        if bench.progress.completed.contains(outcome) {
            return "本次已通过此类别，最近通过的是其他项目"
        }
        if outcome.practiceMode != nil, bench.progress.count(.voice) > 0 {
            return "本次只通过了其他语音模式，此模式尚未通过"
        }
        return "本次尚未通过此类别"
    }

    var body: some View {
        if let result = bench.copyHistory.latest {
            let item = result.copy.outcome
            VStack(alignment: .leading, spacing: 6) {
                Text("已核对副本 #\(result.number) · " + item.title).font(.headline)
                Text(status(item))
                HStack {
                    Button("同类指引…") { topic = .init(outcome: item) }
                    if let before = bench.progress.previous[item], let after = bench.progress.latest(item) {
                        Button("本次两份采样…") {
                            comparison = .init(outcome: item, before: before, after: after)
                        }
                    }
                    if let module = PracticeProgress.Module.allCases.first(where: { $0.categories.contains(item) }) {
                        Button("打开模块") { openWindow(id: module.window) }
                    }
                }
                Text("副本仅含类别。指引中的采样来自本次练习，无法确定副本对应哪次通过。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .sheet(item: $topic) { item in
                PracticeObservationGuide(topic: item, bench: bench)
            }
            .sheet(item: $comparison) { pair in
                PracticePassComparison(pair: pair, bench: bench)
            }
        }
    }
}
