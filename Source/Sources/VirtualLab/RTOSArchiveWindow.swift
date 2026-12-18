import LabCore
import SwiftUI
import UniformTypeIdentifiers

/// Offline inspector. No LabModel, worker, or connection to an emulator.
struct RTOSArchiveWindow: View {
    @State private var history: RTOSHistory?
    @State private var name = ""
    @State private var loading = false
    @State private var problem: String?
    @State private var panel = DiagnosisPanel.live
    @State private var start: UInt64?
    @State private var end: UInt64?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("离线回看",systemImage: "clock.arrow.circlepath").font(.title3.bold())
                Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button("打开历史 JSON…",action: choose).buttonStyle(.borderedProminent)
                if history != nil {
                    Button("关闭记录") { history = nil; name = "" }
                }
            }.disabled(loading)
            Divider()
            if let history {
                RTOSHistoryView(history: history,panel: $panel,start: $start,end: $end)
                if panel == .live {
                    RTOSPlaybackView(history: history,selection: $end)
                }
            } else {
                ContentUnavailableView("回看 FreeRTOS 任务诊断",systemImage: "doc.text.magnifyingglass",
                    description: Text("打开从「任务诊断」导出的历史 JSON，可逐条查看等待依赖、比较快照和检查堆块。\n离线窗口不会启动仿真。"))
            }
        }.frame(maxWidth: .infinity,maxHeight: .infinity,alignment: .topLeading)
            .padding(18).background { StudioBackdrop() }
            .alert("无法导入诊断历史",isPresented: Binding(get: { problem != nil },set: { if !$0 { problem = nil } })) {
                Button("好") { problem = nil }
            } message: { Text(problem ?? "") }
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try RTOSHistory.open(url)
                }.value
                start = nil
                end = nil
                panel = .live
                name = url.lastPathComponent
                history = loaded
            } catch { problem = error.localizedDescription }
        }
    }
}

struct RTOSPlaybackView: View {
    let history: RTOSHistory
    @Binding var selection: UInt64?
    @State private var problem: String?

    var body: some View {
        let items = history.entries
        let position = items.firstIndex(where: { $0.id == selection }) ?? max(0,items.count-1)
        if !items.isEmpty {
            let point = items[position]
            VStack(alignment: .leading,spacing: 12) {
                HStack {
                    Button("上一条",systemImage: "chevron.left") {
                        if position > 0 { selection = items[position-1].id }
                    }.disabled(position == 0)
                    Picker("快照",selection: Binding(get: { point.id },set: { selection = $0 })) {
                        ForEach(items) { Text($0.label).tag($0.id) }
                    }.labelsHidden().frame(width: 210)
                    Button("下一条",systemImage: "chevron.right") {
                        if position+1 < items.count { selection = items[position+1].id }
                    }.disabled(position+1 == items.count)
                    Spacer()
                    Text("\(position+1) / \(items.count)").monospacedDigit()
                    Button("本条 CSV…") { save(point) }.disabled(point.report.rows.isEmpty)
                }
                if let x = point.report.experiment {
                    HStack {
                        Label("High 等待",systemImage: "timer").bold()
                        Text("二值信号量 " + ticks(x.binaryTicks))
                        Text("互斥锁 " + ticks(x.mutexTicks))
                        Spacer()
                        if x.mode != 0 { Text("采集时实验尚未结束，显示最近已完成的测量。").foregroundStyle(.secondary) }
                    }.font(.callout)
                }
                RTOSDiagnosisView(report: point.report,demo: false,key: { _ in },finish: {})
                    .id(point.id)
            }.alert("无法导出快照",isPresented: Binding(get: { problem != nil },set: { if !$0 { problem = nil } })) {
                Button("好") { problem = nil }
            } message: { Text(problem ?? "") }
        }
    }

    private func ticks(_ value: UInt32) -> String { value == 0 ? "—" : "\(value) Tick" }

    private func save(_ point: RTOSHistory.Entry) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "FreeRTOS-snapshot-\(point.id).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try point.report.csv().write(to: url,atomically: true,encoding: .utf8) }
        catch { problem = error.localizedDescription }
    }
}
