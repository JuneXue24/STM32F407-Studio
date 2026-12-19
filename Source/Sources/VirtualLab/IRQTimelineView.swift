import SwiftUI
import LabCore

struct IRQTimelineView: View {
    @ObservedObject var model: LabModel
    @Binding var frozen: Bool
    @StudioState private var data: IRQTimeline?
    @StudioState private var changing = false
    @StudioState private var error: String?
    @StudioState private var generation = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("中断时间轴", systemImage: "timeline.selection").font(.headline)
                Spacer()
                Button(data?.recording == true ? "停止记录" : "开始新记录") {
                    let start = data?.recording != true
                    changing = true
                    generation += 1
                    Task {
                        defer { changing = false }
                        do {
                            data = try await model.worker.run { session in
                                guard let session else { throw LabFailure("请先加载固件") }
                                try session.recordIRQ(start)
                                return try session.irqTimeline()
                            }
                            frozen = false
                            error = nil
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(model.busy || changing || data == nil)
            }
            if let error { Text(error).foregroundStyle(.orange) }
            if let data {
                Text("\(data.recording ? "记录中" : "未记录新事件") · \(data.events.count) / 256 条 · 已覆盖 \(data.dropped) 条")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if data.events.isEmpty {
                    Text(data.recording ? "运行固件并触发中断，事件会出现在这里。" : "开始后记录处理函数进入与返回。新记录会清空上一段。")
                        .font(.callout)
                } else {
                    Text("虚拟时间 µs · 最新在上 · 退出耗时含嵌套中断")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(data.events.reversed()) { event in
                                row(event)
                            }
                        }
                    }.frame(height: 185)
                }
            }
        }.panelCard()
        .task {
            while !Task.isCancelled {
                let current = generation
                if !model.busy && !changing && (!frozen || data == nil) {
                    do {
                        let snapshot = try await model.worker.run(priority: .low) { try $0?.irqTimeline() }
                        if !Task.isCancelled && current == generation && (!frozen || data == nil) {
                            data = snapshot
                            error = nil
                        }
                    } catch { self.error = error.localizedDescription }
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    private func row(_ event: IRQEvent) -> some View {
        HStack(spacing: 7) {
            Text(String(format: "%.3f", Double(event.time) / 1000)).foregroundStyle(.secondary)
            Text(event.duration == nil ? "↳ 进入" : "↰ 退出")
                .foregroundStyle(event.duration == nil ? Color.accentColor : Color.secondary)
                .padding(.leading, CGFloat(min(4, event.depth - 1)) * 10)
            Text(event.name).fontWeight(.medium)
            Spacer(minLength: 0)
            if let duration = event.duration {
                Text(String(format: "%.3f µs", Double(duration) / 1000))
            }
            Text("L\(event.depth)").foregroundStyle(.secondary)
        }.font(.caption.monospacedDigit()).textSelection(.enabled)
    }
}
