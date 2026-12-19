import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct DMAFlowPanel: View {
    let flow: DMAFlow
    let toggle: () -> Void
    @StudioState private var exportFailure: String?
    @StudioState private var selected: DMAStream?

    private var streams: [DMAStream] {
        DMAStream.all.filter { stream in stream == selected || flow.events.contains { $0.stream == stream } }
    }
    private var visible: [DMAFlowEvent] {
        flow.events.filter { selected == nil || $0.stream == selected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("数据流", selection: $selected) {
                    Text("全部数据流").tag(nil as DMAStream?)
                    ForEach(streams, id: \.self) { stream in
                        Text(stream.name).tag(Optional(stream))
                    }
                }.frame(width: 215)
                Text("显示 \(visible.count) 条 · 已覆盖 \(flow.dropped) 条")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("导出 CSV…", action: export).disabled(visible.isEmpty)
                    .help("保存当前筛选的事件，按采集顺序排列，时间单位为 ns。")
                Button(flow.recording ? "停止记录中断" : "开始记录中断", action: toggle)
                    .help("与寄存器调试共用中断记录。重新开始会清空中断窗口的旧记录，DMA 事件继续保留。")
            }
            Text("仿真时间（µs） · 最新在上 · 地址为当前传输单元或切换后的起点")
                .font(.caption).foregroundStyle(.secondary)
            if visible.isEmpty {
                ContentUnavailableView("等待 DMA 事件", systemImage: "timeline.selection",
                    description: Text("推进固件观察发送与复制，或向接收串口发送数据。"))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible.reversed()) { event in
                            DMAEventRow(event: event)
                            Divider()
                        }
                    }
                }.textSelection(.enabled)
            }
            Text("最近 256 条事件。串口发送按 8N1 估算，SRAM 复制按每单元 2 µs 演示。HT 和 TC 是传输标志，进入中断才表示 CPU 已响应。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12).panelCard()
        .alert("时间轴导出失败", isPresented: Binding(get: { exportFailure != nil }, set: { if !$0 { exportFailure = nil } })) {
            Button("好") { exportFailure = nil }
        } message: { Text(exportFailure ?? "") }
    }

    private func export() {
        let snapshot = flow.csv(stream: selected)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = (selected?.name ?? "DMA") + "-timeline.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try snapshot.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportFailure = error.localizedDescription }
    }

}

struct DMAEventRow: View {
    let event: DMAFlowEvent

    var body: some View {
        let names = ["IDLE":"读到 IDLE", "ARM":"已使能", "REQUEST":"首次搬运", "HT":"半传输 HT", "TC":"完成 TC",
                     "SWITCH":"切到 M\(event.bank)", "ERROR":"请求异常", "ENTER":"进入中断", "EXIT":"退出中断"]
        let modes = ["RX":"接收", "TX":"发送", "COPY":"复制", "IRQ":"IRQ"]
        return HStack(spacing: 10) {
            Text(String(format: "%.3f", Double(event.time)/1000)).frame(width: 110, alignment: .trailing)
            Text(event.stream.name).frame(width: 110, alignment: .leading)
            Text(modes[event.mode] ?? event.mode).frame(width: 38)
            Text(names[event.action] ?? event.action).bold().frame(width: 95, alignment: .leading)
                .foregroundStyle(event.action == "ERROR" ? Color.orange : Studio.accent)
            if event.mode == "IRQ" {
                Text("IRQ \(event.stream.irq)").foregroundStyle(.secondary)
            } else {
                Text("NDTR \(event.remaining)").frame(width: 87, alignment: .leading)
                if event.action == "IDLE" {
                    Text("固件读取 USART_SR").foregroundStyle(.secondary)
                } else {
                    Text(String(format: "%08X → %08X", event.source, event.target))
                }
                if event.mode == "RX" { Text("M\(event.bank)").foregroundStyle(.secondary) }
            }
        }.font(.callout.monospaced()).padding(.vertical, 7)
    }
}
