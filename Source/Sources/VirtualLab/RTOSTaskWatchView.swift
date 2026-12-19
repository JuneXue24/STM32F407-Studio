import SwiftUI
import LabCore

struct RTOSTaskWatchView: View {
    let watch: RTOSTaskWatch?
    let tasks: [RTOSTask]
    let active: Bool
    let begin: () -> Void
    @StudioState private var selection: Int?

    private func label(_ address: UInt32) -> String {
        tasks.first { $0.id == address }?.name ?? hex(address)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(active ? "正在追踪 PendSV" : "PendSV 任务切换", systemImage: "arrow.left.arrow.right")
                    .font(.headline)
                if let watch {
                    Text("保留 \(watch.changes.count) 条 · 已覆盖 \(watch.lost) 条 · 同址写入 \(watch.unchanged) 次")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !active {
                    Button(watch == nil ? "开始追踪" : "清空并重新追踪", action: begin)
                        .buttonStyle(.borderedProminent)
                }
            }
            if let watch, !watch.changes.isEmpty {
                if watch.ignored > 0 {
                    Label("已跳过 \(watch.ignored) 次非 PendSV 或地址异常的写入，记录可能不连续。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                timeline(watch)
                if let event = watch.changes.first(where: { $0.id == selection }) ?? watch.changes.last {
                    HStack {
                        Text("#\(event.id)   \(hex(event.from)) → \(hex(event.to))")
                        Spacer()
                        if event.inSwitchRoutine { Text("vTaskSwitchContext") }
                        Text("PC \(hex(event.pc))")
                    }.font(.callout.monospaced()).textSelection(.enabled)
                }
                List(watch.changes.reversed(), selection: $selection) { event in
                    HStack(spacing: 12) {
                        Text("#\(event.id)").frame(width: 66,alignment: .leading)
                        Text(String(format: "%.3f µs", Double(event.time - watch.start) / 1000))
                            .frame(width: 142,alignment: .trailing)
                        Text("Tick " + (event.tick.map { String($0) } ?? "—"))
                            .frame(width: 128,alignment: .leading)
                        Text(label(event.from)).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(label(event.to)).bold()
                    }.monospacedDigit().lineLimit(1).tag(event.id)
                }.listStyle(.inset).scrollContentBackground(.hidden)
                Text("按写入顺序，最新在上。名称取自暂停时的任务表，地址可能复用。时间为指针写入相对追踪起点的偏移。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView(active ? "等待任务地址变化" : "追踪普通固件的任务切换",
                    systemImage: "waveform.path.ecg",
                    description: Text(active
                        ? "点击「推进 25 ms」或运行后暂停。只记录 PendSV 中当前任务指针的变化。"
                        : "开始后推进 25 ms，观察 pxCurrentTCB 的变化。追踪会降低仿真速度，停止追踪可保留记录。"))
            }
        }
    }

    private func timeline(_ report: RTOSTaskWatch) -> some View {
        let events = report.changes
        let origin = report.lost > 0 ? (events.first?.time ?? report.start) : report.start
        let span = max(Int64(1), report.end - origin)
        let selected = events.first(where: { $0.id == selection })?.id ?? events.last?.id
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                let width = max(0, proxy.size.width - 4)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.10))
                    ForEach(events) { event in
                        let position = CGFloat(event.time - origin) / CGFloat(span)
                        Capsule().fill(event.id == selected ? Color.orange : Color.accentColor)
                            .frame(width: event.id == selected ? 4 : 2, height: event.id == selected ? 30 : 18)
                            .onTapGesture { selection = event.id }
                            .help("#\(event.id) · \(label(event.from)) → \(label(event.to))")
                            .offset(x: width * position)
                            .zIndex(event.id == selected ? 1 : 0)
                    }
                }
            }.frame(height: 32)
            HStack {
                Text(String(format: "%.3f ms", Double(origin - report.start) / 1e6))
                Spacer()
                Text("每条竖线代表一次地址变化 · 密集处可在下方逐条选择")
                Spacer()
                Text(String(format: "%.3f ms", Double(report.end - report.start) / 1e6))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
