import LabCore
import SwiftUI
import UniformTypeIdentifiers

enum DiagnosisPanel: String, CaseIterable {
    case live = "等待依赖", compare = "历史对照", heap = "堆块明细"
}

struct RTOSHistoryView: View {
    let history: RTOSHistory
    @Binding var panel: DiagnosisPanel
    @Binding var start: UInt64?
    @Binding var end: UInt64?
    @StudioState private var exportError: String?

    private var last: RTOSHistory.Entry? { history.entries.last }
    private var selected: RTOSHistory.Entry? {
        history.entries.first { $0.id == end } ?? last
    }
    private var baseline: RTOSHistory.Entry? {
        guard let selected else { return nil }
        return history.entries.first { $0.id == start && $0.id < selected.id }
            ?? history.entries.last { $0.id < selected.id }
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 10) {
            HStack {
                Picker("诊断视图",selection: $panel) {
                    ForEach(DiagnosisPanel.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 310)
                Spacer()
                Text("已记录 \(history.entries.count) / \(RTOSHistory.limit)").font(.caption)
                if history.discarded > 0 {
                    Text("已覆盖 \(history.discarded)").font(.caption).foregroundStyle(.secondary)
                }
                Button("导出历史 JSON…",action: export).disabled(history.entries.isEmpty)
            }
            if panel != .live {
                if let target = selected {
                    choices(target)
                    if panel == .heap {
                        if let heap = target.report.heap {
                            RTOSBlocksView(heap: heap)
                        } else {
                            ContentUnavailableView("未读取到堆",systemImage: "memorychip",
                                description: Text(target.report.heapError ?? "请保留 heap_4 调试信息。"))
                        }
                    } else if let origin = baseline {
                        RTOSComparisonView(history: history, origin: origin, target: target)
                    } else {
                        ContentUnavailableView("需要两次不同的快照",systemImage: "clock.arrow.2.circlepath",
                            description: Text("推进仿真后再暂停，或选择较晚的记录作为终点。"))
                    }
                } else {
                    Text("尚无可用的诊断快照。请推进 25 ms 后查看。")
                }
            }
        }.alert("导出失败",isPresented: Binding(get: { exportError != nil },set: { if !$0 { exportError = nil } })) {
            Button("好") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private func choices(_ target: RTOSHistory.Entry) -> some View {
        HStack {
            if panel == .compare, let base = baseline {
                Picker("起点",selection: Binding(get: { base.id },set: { start = $0 })) {
                    ForEach(history.entries.filter { $0.id < target.id }) { Text($0.label).tag($0.id) }
                }.frame(maxWidth: 235)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
            }
            Picker(panel == .compare ? "终点" : "快照",selection: Binding(get: { target.id },set: { end = $0 })) {
                ForEach(history.entries) { Text($0.label).tag($0.id) }
            }.frame(maxWidth: 235)
            Spacer()
            Button("跟随最新") { start = nil; end = nil }
                .disabled(start == nil && end == nil)
        }
    }

    private func export() {
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.json]
        dialog.nameFieldStringValue = "FreeRTOS-history-\(last?.report.tick ?? 0).json"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try history.json().write(to: url,options: .atomic) }
        catch { exportError = error.localizedDescription }
    }
}

private struct RTOSComparisonView: View {
    let history: RTOSHistory
    let origin: RTOSHistory.Entry
    let target: RTOSHistory.Entry

    private func delta(_ value: Int?) -> String {
        guard let value else { return "—" }
        return value > 0 ? "+\(value)" : String(value)
    }

    var body: some View {
        let d = RTOSHistory.compare(origin.report,target.report)
        ScrollView {
            VStack(alignment: .leading,spacing: 12) {
                HStack {
                    Text(d.elapsed.map { "间隔 \($0) Tick" } ?? "未记录 Tick")
                    Spacer()
                    Text("等待环 \(delta(d.cycleDelta))")
                    Spacer()
                    Text("空闲 \(delta(d.freeDelta)) B")
                    Spacer()
                    Text("最大块 \(delta(d.largestDelta)) B")
                }.font(.callout.monospacedDigit()).padding(11).studioGlass()
                if history.entries.contains(where: { $0.report.heap != nil }) {
                    trend
                }
                if origin.report.rows.isEmpty || target.report.rows.isEmpty ||
                    !origin.report.warnings.isEmpty || !target.report.warnings.isEmpty {
                    Label("部分对象不可读，未见的任务或依赖可能只是缺少数据。",systemImage: "info.circle")
                        .foregroundStyle(.orange)
                }
                Text("任务变化 · \(d.changes.count)").font(.headline)
                ForEach(d.changes) { change in
                    HStack(alignment: .top,spacing: 14) {
                        VStack(alignment: .leading) {
                            Text(change.name).bold()
                            Text(hex(change.id)).font(.caption.monospaced())
                        }.frame(width: 120,alignment: .leading)
                        Text(change.before).frame(maxWidth: .infinity,alignment: .leading)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(change.after).frame(maxWidth: .infinity,alignment: .leading)
                    }.padding(10).studioGlass().textSelection(.enabled)
                }
                if d.changes.isEmpty { Text("两个采集点的可见任务状态和依赖相同。") }
                Text("按 TCB 地址匹配，地址和名称同时复用时可能无法区分任务。两次暂停之间的切换未记录。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.trailing,5).padding(.vertical,2)
        }
    }

    private var trend: some View {
        VStack(alignment: .leading,spacing: 5) {
            HStack {
                Text("堆空闲量 · 按采集顺序").bold()
                Spacer()
                Text("总空闲").foregroundStyle(.green)
                Text("最大连续块").foregroundStyle(.blue)
            }.font(.caption)
            HStack(alignment: .bottom,spacing: 3) {
                ForEach(history.entries) { point in
                    let active = point.id == origin.id || point.id == target.id
                    VStack(spacing: 2) {
                        if let h = point.report.heap {
                            ZStack(alignment: .bottom) {
                                Rectangle().fill(Color.green.opacity(0.45)).frame(height: height(h.free,h.capacity))
                                Rectangle().fill(Color.blue.opacity(0.75)).frame(height: height(h.largest,h.capacity))
                            }.frame(maxWidth: 48).help("\(point.label) · 空闲 \(h.free) B · 最大 \(h.largest) B")
                        } else { Text("—").foregroundStyle(.secondary) }
                        Rectangle().fill(active ? Color.orange : Color.secondary.opacity(0.2)).frame(height: 3)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: 76,alignment: .bottom)
            Text("橙色标记为选中的两次快照，柱高按可管理容量计算。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func height(_ bytes: Int, _ capacity: Int) -> CGFloat { 70 * CGFloat(bytes) / CGFloat(capacity) }
}

struct RTOSBlocksView: View {
    let heap: RTOSHeap
    @StudioState private var filter = 0
    @StudioState private var largestFirst = false

    private var blocks: [RTOSHeap.Block] {
        let list = heap.blocks.filter { filter == 0 || ($0.free ? filter == 1 : filter == 2) }
        if !largestFirst { return list }
        return list.sorted { $0.size == $1.size ? $0.id < $1.id : $0.size > $1.size }
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 9) {
            RTOSHeapStrip(heap: heap)
            HStack {
                Picker("显示",selection: $filter) {
                    Text("全部 \(heap.blocks.count)").tag(0)
                    Text("空闲 \(heap.freeCount)").tag(1)
                    Text("已分配 \(heap.blocks.count-heap.freeCount)").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 320)
                Spacer()
                Toggle("大块优先",isOn: $largestFirst).toggleStyle(.checkbox)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(blocks) { b in
                        HStack {
                            Text(b.free ? "空闲" : "已分配").foregroundStyle(b.free ? Color.green : Color.blue)
                                .frame(width: 68,alignment: .leading)
                            Text("\(hex(b.id)) – \(hex(b.id + UInt32(b.size-1)))").font(.body.monospaced())
                            Spacer()
                            Text("含块头 \(b.size) B")
                            Text("块内空间 \(b.size-8) B").frame(width: 155,alignment: .trailing)
                        }.monospacedDigit().padding(8).studioGlass().textSelection(.enabled)
                    }
                    if blocks.isEmpty { Text("当前筛选条件下没有堆块。") }
                }.padding(.trailing,6)
            }
            Text("地址区间包含首尾。块内空间已扣除 8 B 块头，仍可能含对齐填充。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
