import LabCore
import SwiftUI

/// Keep run configuration markers separate from values sampled at virtual CPU pauses.
struct SmartLockBootEvidence {
    struct Pin: Identifiable {
        let id: String
        let requested: Bool
        let marked: Bool
        let high: Int
        let total: Int
        let last: Bool?
    }

    struct Pause {
        let ms: Int
        let pa0: Bool
        let pc4: Bool
        let exception: UInt32
    }
    let pauses: [Pause]
    let pins: [Pin]
    let faults: Int
    let total: Int
    let lastMS: Int?
    let observedEntries: Int
    let reachedEntries: Int
    let io: Bool
    let cut: String?

    init(plan: SmartLockBootPlan, run: SmartLockRun) {
        func pin(_ name: String, requested: Bool, marked: Bool,
                 read: (SmartLockSample) -> Bool) -> Pin {
            Pin(id: name, requested: requested, marked: marked,
                high: run.samples.filter(read).count, total: run.samples.count, last: run.samples.last.map(read))
        }
        pauses = run.samples.map {
            Pause(ms: $0.milliseconds, pa0: $0.pa0, pc4: $0.pc4, exception: $0.exception)
        }
        pins = [
            pin("PA0 脉冲", requested: plan.pulse, marked: run.pa0Injected) { $0.pa0 },
            pin("读卡按键 · PA0", requested: plan.key1, marked: run.key1Injected) { $0.pa0 },
            pin("手动 PC4", requested: plan.manualPC4, marked: run.pc4Injected) { $0.pc4 }
        ]
        total = run.samples.count
        faults = run.samples.filter { (3...6).contains($0.exception) }.count
        lastMS = run.samples.last?.milliseconds
        observedEntries = run.taskObservations.count
        reachedEntries = run.taskObservations.filter { $0.timeNS != nil }.count
        io = run.internalIO != nil
        cut = run.eepromCut?.summary
    }
}

struct SmartLockBootEvidenceSheet: View {
    let record: SmartLockBootHistory.Record
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("报告 #\(record.number) · 请求与采样").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(record.status).foregroundStyle(record.hasIssue ? Color.orange : Color.primary)
            Text("提交 · \(record.plan.input.title) · 初始 \(record.plan.milliseconds) ms")
            if let evidence = record.evidence {
                let end = evidence.lastMS.map { "\($0) ms" } ?? "无记录"
                Text("暂停采样 \(evidence.total) 点 · 末次 \(end) · 故障采样 \(evidence.faults) 点")
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        Text("输入")
                        Text("提交")
                        Text("运行标记")
                        Text("高电平点数")
                        Text("末态")
                    }.bold()
                    ForEach(evidence.pins) { pin in
                        GridRow {
                            Text(pin.id)
                            Text(pin.requested ? "请求" : "未请求")
                            Text(pin.marked ? "有" : "无")
                            Text("\(pin.high) / \(pin.total)")
                            Text(pin.last.map { $0 ? "高" : "低" } ?? "未知")
                        }
                    }
                }.monospacedDigit()
                Text("两种 PA0 请求共用同一组电平采样。运行标记来自模拟器输入配置，电平不能证明由某项请求引起。短脉冲可能落在暂停点之间。")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Text("内部通道 · \(record.plan.io ? "已请求" : "未请求") · \(evidence.io ? "有观测记录" : "无观测记录")")
                Text("函数入口 · \(record.plan.tasks ? "已请求" : "未请求") · 已命中 \(evidence.reachedEntries) / \(evidence.observedEntries)")
                Text("EEPROM 掉电 · \(record.plan.cutEEPROMPower ? "已请求" : "未请求") · \(evidence.cut ?? "无掉电记录")")
                Text("仅显示本次虚拟启动的摘要。未命中限于该观察窗口。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("该报告缺少运行标记与电平统计。").foregroundStyle(.secondary)
            }
        }.textSelection(.enabled).padding(18).frame(width: 560)
    }
}

struct SmartLockBootCoverage: View {
    typealias Pause = SmartLockBootEvidence.Pause
    let a: SmartLockBootEvidence
    let b: SmartLockBootEvidence
    let left: Int
    let right: Int
    let samePlan: Bool
    @Environment(\.dismiss) private var dismiss
    @StudioState private var differencesOnly = false

    private struct Row: Identifiable {
        let id: Int
        let before: Pause?
        let after: Pause?
        var aligned: Bool { before?.ms == after?.ms }
        var differs: Bool {
            !aligned || before?.pa0 != after?.pa0 || before?.pc4 != after?.pc4 ||
                before?.exception != after?.exception
        }
    }

    var body: some View {
        let rows = (0..<max(a.pauses.count, b.pauses.count)).map { i in
            Row(id: i, before: a.pauses.indices.contains(i) ? a.pauses[i] : nil,
                after: b.pauses.indices.contains(i) ? b.pauses[i] : nil)
        }
        let visible = rows.filter { !differencesOnly || $0.differs }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("采样时刻 · #\(left) → #\(right)").font(.title2.bold())
                Spacer()
                Toggle("仅差异", isOn: $differencesOnly)
                Button("返回") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(samePlan ? "两份提交参数一致" : "两份提交参数不同")
            if let first = rows.first(where: { !$0.aligned }) {
                Text("第 \(first.id + 1) 点起出现时刻差异或缺项。总计数不宜直接比较。")
                    .foregroundStyle(.orange)
            } else if !rows.isEmpty {
                Text("记录的 \(rows.count) 个采样时刻逐点一致。")
            }
            List(visible) { row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("采样 #\(row.id + 1)").bold()
                        Spacer()
                        if !row.aligned { Text("时刻不同或缺项").foregroundStyle(.orange) }
                        else { Text(row.differs ? "读数不同" : "读数相同") }
                    }
                    Text(line("A", row.before))
                    Text(line("B", row.after))
                }.monospacedDigit().textSelection(.enabled)
            }.overlay { if visible.isEmpty { Text("无符合条件的记录").foregroundStyle(.secondary) } }
            Text("按采样序号排列。只列 PA0、PC4 与异常号。相同时刻不保证两次启动执行到同一条指令。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 540, height: 425)
    }

    private func line(_ prefix: String, _ sample: Pause?) -> String {
        guard let sample else { return prefix + " · 缺项" }
        return "\(prefix) · \(sample.ms) ms · PA0 \(sample.pa0 ? 1 : 0) · PC4 \(sample.pc4 ? 1 : 0) · 异常号 \(sample.exception)"
    }
}
