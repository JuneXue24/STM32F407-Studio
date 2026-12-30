import SwiftUI

struct SmartLockSyncView: View {
    let points: [SmartLockRTOSImport.SyncPoint]
    typealias Issue = SmartLockRTOSImport.SyncIssue
    @Binding var showExpectations: Bool
    @Binding var task: String
    @Binding var reason: Issue?
    @Binding var issuesOnly: Bool
    @Binding var span: SmartLockRTOSImport.WaitSpan?
    @Binding var current: Int?

    private var filters: some View {
        HStack {
            Picker("任务", selection: $task) {
                Text("全部").tag("")
                Text("Consume").tag("Consume")
                Text("Produce").tag("Produce")
            }.frame(width: 152)
            Picker("偏差", selection: $reason) {
                Text("不限").tag(nil as Issue?)
                ForEach(Issue.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(Optional(item))
                }
            }.frame(width: 152)
            Toggle("仅偏差", isOn: Binding(get: { issuesOnly || reason != nil }, set: { issuesOnly = $0 }))
                .disabled(reason != nil)
            Spacer()
            Button("清除筛选") {
                task = ""
                reason = nil
                issuesOnly = false
            }.disabled(task.isEmpty && reason == nil && !issuesOnly)
        }
    }

    var body: some View {
        let filtered = points.indices.filter { i in
            let point = points[i]
            guard task.isEmpty || point.task == task else { return false }
            if let reason { return point.findings.contains { $0.reason == reason } }
            return !issuesOnly || !point.findings.isEmpty
        }
        let issues = filtered.filter { !points[$0].findings.isEmpty }
        let visible = span.map { window in
            points.indices.filter { $0 >= window.start && $0 <= window.end }
        } ?? filtered
        ScrollViewReader { proxy in
            if span == nil {
                filters
            }
            HStack {
                Text("显示 \(visible.count) / \(points.count) 条").font(.headline)
                if span == nil { Text("其中 \(issues.count) 条有偏差") }
                Spacer()
                Toggle("教学期望", isOn: $showExpectations)
                Button(current == nil ? "定位首个偏差" : "下一处偏差") {
                    if let next = issues.first(where: { $0 > (current ?? -1) }) ?? issues.first {
                        current = next
                        proxy.scrollTo(next, anchor: .center)
                    }
                }.disabled(issues.isEmpty || span != nil)
            }
            HStack {
                ForEach(SmartLockRTOSImport.WaitSpan.spans) { item in
                    Button("\(item.title) #\(item.start + 1)–\(item.end + 1)") {
                        span = item
                    }.disabled(span?.id == item.id)
                }
                if span != nil {
                    Button("返回列表") { span = nil }
                }
            }
            if let span, let elapsed = span.elapsed(points) {
                Text("观察点间隔 \(elapsed) tick · \(elapsed * 200) µs · 预期至少 \(span.minimumTicks) tick")
                    .foregroundStyle(elapsed < span.minimumTicks ? Color.orange : Color.primary)
                    .monospacedDigit()
            }
            if visible.isEmpty {
                Text("没有匹配的同步记录，请调整筛选。").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(visible, id: \.self) { i in
                        let point = points[i]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if span == nil {
                                    Button("#\(i + 1) · \(point.event)") {
                                        current = i
                                        proxy.scrollTo(i, anchor: .center)
                                    }.buttonStyle(.link)
                                        .help("选中此观察点，可通过书签恢复位置")
                                } else {
                                    Text("#\(i + 1) · \(point.event)").bold()
                                }
                                Spacer()
                                Text("\(point.tick) tick · \(point.task)")
                            }
                            if showExpectations {
                                SmartLockSyncFields(points: points, index: i)
                            } else {
                                Text("优先级 \(point.priority) · 对端\(point.peer) · 事件值 \(point.value)")
                                if span == nil, let bound = SmartLockRTOSImport.WaitSpan.spans.first(where: { $0.end == i }),
                                   let ticks = bound.elapsed(points) {
                                    Text("距 #\(bound.start + 1) 已过 \(ticks) tick · \(ticks * 200) µs")
                                }
                                if !point.issues.isEmpty {
                                    Text(point.issues.joined(separator: "，")).foregroundStyle(.orange)
                                }
                            }
                            Divider()
                        }.padding(3)
                            .background(current == i ? Color.accentColor.opacity(0.16) : Color.clear)
                            .id(i)
                    }
                }.monospacedDigit().textSelection(.enabled)
            }
            .onAppear {
                if let target = span?.start ?? current, visible.contains(target) {
                    proxy.scrollTo(target, anchor: span == nil ? .center : .top)
                }
            }
            .onChange(of: visible) { _, _ in
                let retained = current.flatMap { visible.contains($0) ? $0 : nil }
                if span == nil && retained == nil { current = nil }
                if let target = span?.start ?? retained ?? visible.first {
                    proxy.scrollTo(target, anchor: span == nil ? .center : .top)
                }
            }
        }
        Text("按 5 kHz 计算观察点间隔。观察点不一定在 API 调用边界，无法据此确定精确阻塞时长。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockSyncFields: View {
    let points: [SmartLockRTOSImport.SyncPoint]
    let index: Int

    var body: some View {
        let point = points[index]
        return Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
            GridRow {
                Text("字段")
                Text("记录值")
                Text("教学期望")
                Text("判定")
            }.foregroundStyle(.secondary)
            field(.priority, String(point.priority), String(point.expected.priority))
            field(.peer, point.peer, point.expected.peer)
            field(.value, String(point.value), String(point.expected.value))
            if let span = SmartLockRTOSImport.WaitSpan.spans.first(where: { $0.end == index }),
               let ticks = span.elapsed(points) {
                field(.wait, "\(ticks) tick", "至少 \(span.minimumTicks) tick")
                Text("\(span.title) · #\(span.start + 1) 到 #\(span.end + 1) · \(ticks * 200) µs")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.monospacedDigit()
    }

    private func field(_ reason: SmartLockRTOSImport.SyncIssue, _ actual: String, _ expected: String) -> some View {
        let differs = points[index].findings.contains { $0.reason == reason }
        return GridRow {
            Text(reason.rawValue)
            Text(actual)
            Text(expected)
            Text(differs ? "偏差" : "符合").foregroundStyle(differs ? Color.orange : Color.secondary)
        }
    }
}
