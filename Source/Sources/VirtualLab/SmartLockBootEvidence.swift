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
