import LabCore
import SwiftUI

struct RTOSDiagnosisView: View {
    let report: RTOSDiagnosis
    let demo: Bool
    let key: (Int) -> Void
    let finish: () -> Void
    var history: RTOSHistory? = nil

    private var involved: Set<UInt32> { Set(report.cycles.flatMap { $0.edges.map(\.id) }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if demo, let x = report.experiment { controls(x) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(report.resolvedCycles(history: history)) { cycle in
                        Label("等待环已解除 · " + cycle.path, systemImage: "checkmark.circle")
                            .foregroundStyle(.green).textSelection(.enabled)
                    }
                    ForEach(report.cycles) { cycle in
                        let evidence = report.evidence(for: cycle, history: history)
                        VStack(alignment: .leading,spacing: 5) {
                            Label(evidence.title,
                                  systemImage: "exclamationmark.triangle.fill").bold()
                            Text(cycle.path).textSelection(.enabled)
                            if demo { Text(report.experiment?.cycleState == 15 ? "再次按 K3 取消 Alpha 等待，让持有者依次释放两把锁。" : "其他任务仍可运行。重新载入实验可重置两把锁。").font(.caption) }
                        }.foregroundStyle(evidence.color)
                            .frame(maxWidth: .infinity,alignment: .leading).padding(10).studioGlass()
                    }
                    if let heap = report.heap {
                        RTOSHeapStrip(heap: heap, probes: report.experiment?.allocationProbes)
                    } else if let message = report.heapError {
                        Label(message,systemImage: "memorychip").font(.callout).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("任务与资源依赖").font(.headline)
                        Spacer()
                        if report.cycles.isEmpty && !report.rows.isEmpty {
                            Text("已识别的互斥锁中未发现环").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(report.warnings.enumerated()),id: \.offset) { _, text in
                        Label(text,systemImage: "info.circle").foregroundStyle(.secondary)
                    }
                    ForEach(report.rows.filter { !$0.resource.isEmpty }) { e in
                        dependency(e)
                    }
                    ForEach(report.rows.filter { $0.resource.isEmpty }) { e in
                        HStack {
                            taskLabel(e.task)
                            Text(e.task.state.rawValue).bold()
                            Text(e.reason).foregroundStyle(.secondary)
                            Spacer()
                            remaining(e.task)
                        }.padding(.horizontal,10).padding(.vertical,5)
                    }
                }.padding(.trailing,6).padding(.vertical,3)
            }
        }
    }

    private func controls(_ x: RTOSDiagnosis.Experiment) -> some View {
        VStack(alignment: .leading,spacing: 9) {
            HStack {
                Button("K1 二值信号量") { key(0) }.disabled(x.mode != 0)
                Button("K2 互斥锁") { key(1) }.disabled(x.mode != 0)
                Button("推进 130 ms",action: finish).buttonStyle(.borderedProminent)
                Spacer()
                Button(x.cycleState == 15 ? "K3 解除等待环" : "K3 循环等待") { key(2) }
                    .disabled(x.cycleState.map { $0 != 0 && $0 != 15 } ?? !report.cycles.isEmpty)
                Button("K4 分配 / 回收") { key(3) }
            }
            HStack {
                Label("High 等待",systemImage: "timer").bold()
                Text("二值  " + measured(x.binaryTicks,active: x.mode == 1))
                Text("互斥  " + measured(x.mutexTicks,active: x.mode == 2))
                Spacer()
                if x.mode != 0 {
                    Text("推进 130 ms 完成本轮对照").foregroundStyle(.secondary)
                } else if x.binaryTicks > x.mutexTicks && x.mutexTicks > 0 {
                    Text("互斥锁缩短 \(x.binaryTicks-x.mutexTicks) Tick").foregroundStyle(.green).bold()
                } else {
                    Text("分别运行 K1、K2 比较等待时间").foregroundStyle(.secondary)
                }
            }.font(.callout.monospacedDigit())
        }
    }

    private func measured(_ ticks: UInt32, active: Bool) -> String {
        if active { return "实验中" }
        return ticks == 0 ? "未测" : "\(ticks) Tick"
    }

    private func taskLabel(_ t: RTOSTask) -> some View {
        HStack(spacing: 6) {
            Circle().fill(t.state == .running ? Color.green : Color.secondary).frame(width: 7,height: 7)
            Text(t.name).bold().lineLimit(1)
            Text("P\(t.priority)").foregroundStyle(.secondary).font(.caption.monospacedDigit())
        }.frame(width: 133,alignment: .leading).help(t.name + " · " + hex(t.id))
    }

    @ViewBuilder private func remaining(_ t: RTOSTask) -> some View {
        if let left = t.remaining { Text("剩 \(left) Tick").font(.caption.monospacedDigit()) }
        else if t.state == .blocked && t.wake == nil { Text("无限期").font(.caption) }
    }

    private func dependency(_ edge: RTOSDiagnosis.Edge) -> some View {
        HStack(spacing: 8) {
            taskLabel(edge.task)
            Image(systemName: "arrow.right")
            Text(edge.reason).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            Text(edge.resource).bold().lineLimit(1).help(edge.address.map(hex) ?? edge.resource)
                .padding(.horizontal,9).padding(.vertical,4)
                .background(Color.accentColor.opacity(0.12),in: RoundedRectangle(cornerRadius: 6))
            if let owner = edge.owner {
                Image(systemName: "arrow.right")
                Text("持有者").foregroundStyle(.secondary)
                taskLabel(owner)
            }
            Spacer(minLength: 0)
            remaining(edge.task)
        }.padding(9).studioGlass()
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(involved.contains(edge.id) ? Color.orange : Color.clear))
    }
}

struct RTOSHeapStrip: View {
    let heap: RTOSHeap
    var probes: UInt32? = nil
    @StudioState private var request = "7168"

    private func probe(_ bytes: Int, result: UInt32, mask: UInt32) -> some View {
        HStack {
            Text("\(bytes) B · pvPortMalloc " + (result & mask == 0 ? "成功后已释放" : "返回 NULL"))
            Spacer()
            Text("当前堆 · " + (heap.allocation(for: bytes)?.rawValue ?? "未知"))
        }
    }
    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            HStack {
                Label("heap_4",systemImage: "memorychip").bold()
                Spacer()
                Text("已用 \(heap.used) B").foregroundStyle(.blue)
                Text("空闲 \(heap.free) B").foregroundStyle(.green)
                Text("历史最少空闲 \(heap.minimumFree) B")
            }
            Canvas { context, size in
                var start = CGFloat.zero
                for block in heap.blocks {
                    let width = CGFloat(block.size) / CGFloat(heap.capacity) * size.width
                    let rect = CGRect(x:start,y:0,width:width,height:size.height)
                    context.fill(Path(rect),with: .color(block.free ? .green : .blue))
                    if width > 3 { context.stroke(Path(rect),with: .color(.white.opacity(0.6)),lineWidth: 1) }
                    start += width
                }
            }.frame(height: 17).clipShape(RoundedRectangle(cornerRadius: 5))
            HStack {
                Text("可管理 \(heap.capacity) B · 含块头")
                Spacer()
                Text("\(heap.freeCount) 个空闲块 · 最大连续块 \(heap.largest) B")
            }.foregroundStyle(.secondary).font(.caption)
            HStack {
                Text("试算申请")
                TextField("字节", text: $request).textFieldStyle(.roundedBorder).frame(width: 78)
                if let n = Int(request), let required = RTOSHeap.requiredBytes(for: n),
                   let result = heap.allocation(for: n) {
                    Text("B · 含块头与对齐需 \(required) B")
                    Text(result.rawValue).foregroundStyle(result == .fits ? Color.green : Color.orange)
                } else {
                    Text("请输入有效的正整数").foregroundStyle(.secondary)
                }
                Spacer()
                Text("最大净载荷 \(heap.maximumPayload) B")
            }
            if let probes, probes & 4 != 0 {
                Divider()
                Text("K4 固件实测 · 最近一轮").bold()
                probe(7168, result: probes, mask: 1)
                probe(8192, result: probes, mask: 2)
            }
        }.font(.callout.monospacedDigit()).padding(12).studioGlass()
    }
}

private extension RTOSDiagnosis.Evidence {
    var color: Color {
        if case .persistent = self { return .red }
        return .orange
    }
}
