import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct IdleTimelineSheet: View {
    let worker: SessionScheduler
    let uart: Int
    let frame: IdleFrame
    @Environment(\.dismiss) private var dismiss
    @StudioState private var showWrites = false
    @StudioState private var snapshot: IdleTimeline?
    @StudioState private var failure: String?
    @StudioState private var exportFailure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("USART\(uart) · IDLE #\(frame.id) · \(frame.count) B").font(.title3.bold())
                if frame.layout != nil {
                    Picker("帧明细", selection: $showWrites) {
                        Text("接收事件").tag(false)
                        Text("字节去向").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 185)
                }
                Spacer()
                if showWrites {
                    Button("导出字节 CSV…") { export(frame.writesCSV(uart: uart), name: "bytes") }
                        .help("导出本帧已记录的全部字节，按接收顺序排列。")
                } else if let snapshot {
                    Button("导出本帧事件 CSV…") { export(snapshot.csv(), name: "events") }
                }
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if showWrites, let layout = frame.layout {
                IdleWriteList(layout: layout, writes: frame.writes, count: frame.count)
            } else if let snapshot {
                IdleEventList(snapshot: snapshot)
            } else if let failure {
                ContentUnavailableView("无法定位事件", systemImage: "clock.badge.exclamationmark",
                                       description: Text(failure))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18).frame(width: 820, height: 465)
        .task {
            do {
                let flow = try await worker.run(priority: .normal) { try $0?.dmaFlow() }
                guard !Task.isCancelled else { return }
                guard let flow else { failure = "仿真会话已结束。"; return }
                snapshot = try IdleTimeline(uart: uart, frame: frame, flow: flow)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .alert("导出失败", isPresented: Binding(get: { exportFailure != nil },
            set: { if !$0 { exportFailure = nil } })) {
            Button("好") { exportFailure = nil }
        } message: { Text(exportFailure ?? "") }
    }

    private func export(_ csv: String, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "USART\(uart)-idle-\(frame.id)-\(name).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportFailure = error.localizedDescription }
    }
}

struct IdleEventList: View {
    let snapshot: IdleTimeline

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Text(snapshot.stream.name).bold()
                Text("HT \(snapshot.count("HT"))")
                Text("TC \(snapshot.count("TC"))")
                Text("缓冲切换 \(snapshot.count("SWITCH"))")
                Text("进入中断 \(snapshot.count("ENTER"))")
                Text("请求异常 \(snapshot.count("ERROR"))")
            }.monospacedDigit()
            if snapshot.partial {
                Label("区间开头已被覆盖，统计和导出仅含保留的事件。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("全局序号 #\(snapshot.range.lowerBound) 至 #\(snapshot.range.upperBound) · 采集顺序 · 仿真时间（µs）")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(snapshot.events) { event in
                        HStack {
                            Text("#\(event.id)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(minWidth: 52, alignment: .trailing)
                            DMAEventRow(event: event)
                        }
                        Divider()
                    }
                }.textSelection(.enabled)
            }.panelCard()
            Text("快照只显示首个接收请求至读到 IDLE 之间的同流 RX 和 DMA 中断。未开启中断记录时，看不到 CPU 进出中断。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
