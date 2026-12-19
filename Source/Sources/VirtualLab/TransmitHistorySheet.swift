import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct TransmitHistorySheet: View {
    let worker: SessionScheduler
    let uart: Int
    @Environment(\.dismiss) private var dismiss
    @StudioState private var history: TransmitHistory?
    @StudioState private var failure: String?
    @StudioState private var exportError: String?
    @StudioState private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("USART\(uart) · 发送历史").font(.title3.bold())
                if let history {
                    Text("保留 \(history.attempts.count) 次 · 已覆盖 \(history.dropped) 次")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新快照") { history = nil; failure = nil; revision += 1 }
                Button("导出 CSV…") { if let history { save(history) } }
                    .disabled(history?.attempts.isEmpty != false)
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if let history {
                if history.attempts.isEmpty {
                    ContentUnavailableView("还没有启动发送", systemImage: "tray",
                        description: Text("请让固件开启对应的串口 DMA 发送流。"))
                } else {
                    TransmitAttemptList(history: history)
                }
            } else if let failure {
                ContentUnavailableView("读取失败", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text("快照最新在上。首字节等待从开启 DMA 到第一次写 DR，包含等待请求的时间。导出按启动顺序排列，每次最多保留前 256 B。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 760, height: 475)
        .task(id: revision) {
            do {
                let next = try await worker.run(priority: .normal) { try $0?.transmitHistory(uart) }
                guard !Task.isCancelled else { return }
                if let next { history = next } else { failure = "仿真会话已结束。" }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .alert("发送历史导出失败", isPresented: Binding(get: { exportError != nil },
            set: { if !$0 { exportError = nil } })) {
            Button("好") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func save(_ history: TransmitHistory) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "USART\(uart)-dma-tx.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try history.csv().write(to: url, atomically: true, encoding: .utf8) }
        catch { exportError = error.localizedDescription }
    }
}

struct TransmitAttemptList: View {
    let history: TransmitHistory

    private func label(_ item: TransmitAttempt) -> String {
        switch item.phase {
        case .active: return item.moved == 0 ? "等待首字节" : "搬运中"
        case .stopped: return "已中止"
        case .done: return "完成"
        case .error: return "错误"
        case .none: return "无记录"
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(history.attempts.reversed()) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 14) {
                            Text("#\(item.id)  " + label(item)).bold()
                                .foregroundStyle(item.phase == .error ? Color.orange : Studio.accent)
                            Text("CH\(item.channel) · MINC \(item.increment ? 1 : 0)")
                            Text(hex(item.origin)).font(.body.monospaced())
                            Text("\(item.moved) / \(item.total) B")
                            Spacer()
                            Text(String(format: "启动 %.3f µs", Double(item.start) / 1000))
                        }.monospacedDigit()
                        if let wait = item.waitNS {
                            Text(String(format: "首字节等待 %.3f µs", Double(wait) / 1000))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.bytes.isEmpty {
                            Text(SerialBytes.hex(item.bytes)).font(.callout.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.panelCard()
                }
            }.textSelection(.enabled)
        }
    }
}
