import LabCore
import SwiftUI

struct RTOSStackView: View {
    let report: RTOSStackReport
    let demo: Bool
    @Binding var threshold: Int
    @Binding var selected: UInt32?

    private var focused: RTOSStack? {
        report.rows.first { $0.id == selected }
            ?? report.rows.first { demo && $0.task.name == "Beacon" } ?? report.rows.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                let warnings = report.rows.filter { $0.warning(threshold: threshold) != nil }.count
                Text("已测 \(report.rows.count) 个任务").font(.headline)
                if warnings > 0 {
                    Label("\(warnings) 项提醒", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if report.missing > 0 { Text("\(report.missing) 项缺少分配长度").foregroundStyle(.secondary) }
                Spacer()
                Picker("余量提醒", selection: $threshold) {
                    ForEach([10, 20, 25, 30, 35], id: \.self) { n in Text("≤ \(n)%").tag(n) }
                }.fixedSize().help("按历史最小余量或当前可用 SP 距栈底的比例提醒")
            }
            if demo {
                let depth = report.depth ?? 0
                Label("Beacon · \(depth == 0 ? "尚未递归" : "最近 \(depth) 层")　按 K1 后观察局部数组，每轮结束再按，依次为 1、3、5、7 层。", systemImage: "lightbulb")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(report.rows) { row in
                        Button { selected = row.id } label: { summary(row) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if let row = focused {
                details(row)
            }
        }
    }

    private func summary(_ row: RTOSStack) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.task.name).bold().lineLimit(1)
                Text(row.task.state.rawValue).font(.caption).foregroundStyle(.secondary)
            }.frame(width: 108, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(row.estimatedPeak == nil ? row.scan.rawValue : String(format: "峰值估算 %.1f%%", row.peakPercent))
                    Spacer()
                    Text(row.estimatedPeak.map { "\($0) / \(row.capacity) B" } ?? "分配 \(row.capacity) B")
                }.font(.caption.monospacedDigit())
                if row.estimatedPeak != nil {
                    ProgressView(value: row.peakPercent, total: 100)
                        .tint(row.warning(threshold: threshold) == nil ? Color.blue : .orange)
                }
            }
            VStack(alignment: .trailing, spacing: 3) {
                Text((row.estimatedPeak == nil ? "连续填充 " : "最少剩余 ") + "\(row.freeBytes) B").monospacedDigit()
                Text("\(row.freeWords) 字").font(.caption).foregroundStyle(.secondary)
            }.frame(width: 143, alignment: .trailing)
            Group {
                if let warning = row.warning(threshold: threshold) {
                    Text(warning).foregroundStyle(.orange)
                } else {
                    Text(row.estimatedPeak == nil ? "峰值未知" : "余量高于阈值").foregroundStyle(.secondary)
                }
            }.font(.caption).frame(width: 111, alignment: .trailing)
        }.padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.accentColor.opacity(focused?.id == row.id ? 0.13 : 0.035),
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
    }

    private func details(_ row: RTOSStack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(row.task.name).bold().lineLimit(1)
                Text("TCB \(hex(row.id))").foregroundStyle(.secondary)
                Spacer()
                Text("分配 \(row.capacity / 4) 字 · \(row.capacity) B")
                Text("初始栈顶 \(hex(row.initialTop))")
            }.monospacedDigit().textSelection(.enabled)
            HStack {
                Text("低地址 \(hex(row.start))")
                Spacer()
                Text("← 向低地址增长")
                Spacer()
                Text("高地址 \(hex(row.lastByte))")
            }.font(.caption.monospaced()).foregroundStyle(.secondary)
            GeometryReader { proxy in
                let unit = proxy.size.width / CGFloat(row.capacity)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.blue.opacity(0.65))
                    Rectangle().fill(Color.teal).frame(width: CGFloat(row.freeBytes) * unit)
                    if let sp = row.pointer, row.pointerUsed != nil {
                        let x = CGFloat(sp - row.start) * unit
                        Rectangle().fill(Color.primary).frame(width: 3)
                            .offset(x: min(x, max(0, proxy.size.width - 3)))
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 5))
            }.frame(height: 18)
            HStack(spacing: 14) {
                Label("连续填充 \(row.freeBytes) B", systemImage: "square.fill").foregroundStyle(.teal)
                Label(row.estimatedPeak.map { "峰值估算 \($0) B" } ?? row.scan.rawValue, systemImage: "square.fill").foregroundStyle(.blue)
                Spacer()
                if let sp = row.pointer, let delta = row.pointerUsed {
                    Text("\(row.pointerLabel) \(hex(sp)) · 下移 \(delta) B").monospacedDigit()
                } else if let sp = row.pointer {
                    Text("保存的 SP \(hex(sp)) 越界或未对齐").foregroundStyle(.orange)
                } else {
                    Text("CPU SP 暂不能归属到此任务")
                }
            }.font(.callout)
            Text("每个栈元素为 4 B。仅在任务运行中或内核已记录运行时间时估算峰值。初始上下文也会写栈，未写入的局部变量可能使估算偏低。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12).studioGlass()
    }
}
