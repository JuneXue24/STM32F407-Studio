import LabCore
import SwiftUI

struct RTOSScanView: View {
    @Binding var rule: RTOSScanRule
    @Binding var threshold: String
    let result: RTOSScanResult?
    let run: () -> Void

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            HStack(spacing: 10) {
                Picker("暂停条件",selection: $rule) {
                    ForEach(RTOSScanRule.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 280)
                if rule.requiresHeap {
                    TextField("字节数",text: $threshold)
                        .textFieldStyle(.roundedBorder).frame(width: 82)
                    Text("B")
                }
                Spacer()
                Text("每 5 ms · 最多推进 120 ms").font(.caption).foregroundStyle(.secondary)
                Button("运行至条件",action: run)
                    .disabled(rule.requiresHeap && !(1...131072).contains(Int(threshold) ?? 0))
            }
            if let result {
                let limit = result.rule.requiresHeap ? " \(result.threshold) B" : ""
                let tick = result.tick.map { String($0) } ?? "—"
                HStack {
                    Image(systemName: result.matched ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(result.matched ? Color.green : Color.secondary)
                    Text("上次检查 · \(result.rule.rawValue)\(limit) · \(result.status)")
                    Spacer()
                    Text("推进 \(result.elapsedMS) ms · Tick \(tick) · 跳过 \(result.skipped) 点")
                }.font(.caption).textSelection(.enabled)
            }
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }.padding(10).studioGlass()
    }

    private var hint: String {
        switch rule {
        case .resolved: return "先制造锁争用，再运行至可见互斥锁都没有等待者。短于采集间隔的变化可能漏检。"
        case .split: return "空闲总量达到阈值且最大连续块小于阈值时暂停。块大小含管理开销。"
        case .lowFree: return "检查当前空闲总量，阈值范围为 1 至 131072 B。"
        default: return "先检查当前位置，再分步推进。采集间隔内短暂出现的条件可能漏检。"
        }
    }
}
