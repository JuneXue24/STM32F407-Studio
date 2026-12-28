import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SmartLockTraceView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var input: SmartLockRTOSImport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FreeRTOS 教学跟踪").font(.title2.bold())
                Spacer()
                Button("导入 CSV…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.commaSeparatedText]
                    panel.allowsMultipleSelection = true
                    panel.message = "每类限一份，可同时选择任务切入、同步和栈。导入成功后替换对应类别。"
                    panel.canChooseDirectories = false
                    panel.resolvesAliases = false
                    guard panel.runModal() == .OK else { return }
                    input.load(panel.urls)
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("仅导入独立合成实验记录，每份最多 256 KiB。文件与当前冷启动无关联，来源未经验证。")
                .font(.callout).foregroundStyle(.secondary)
            if !input.notice.isEmpty {
                HStack {
                    Text(input.notice).foregroundStyle(.orange).textSelection(.enabled)
                    Button("关闭提示") { input.dismissNotice() }
                }
            }
            if let filename = input.filename {
                HStack {
                    Picker("已导入", selection: Binding(get: { input.selection }, set: { input.select($0) })) {
                        ForEach(input.kinds, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
                    }.pickerStyle(.segmented).fixedSize()
                    Text(filename).lineLimit(1).truncationMode(.middle).help(filename)
                    Spacer()
                    Button("移除当前") { input.removeCurrent() }.help("不修改源文件")
                }
            }
            Group {
                switch input.trace {
                case .schedule(let groups):
                    SmartLockScheduleView(groups: groups)
                case .sync(let points):
                    SmartLockSyncView(points: points)
                case .stack(let points):
                    SmartLockStackView(points: points)
                case nil:
                    ContentUnavailableView("暂无跟踪", systemImage: "list.number",
                        description: Text("选择独立实验导出的 schedule.csv、sync.csv 或 stack.csv。"))
                }
            }.id(input.revision)
        }.padding(18).frame(width: 640, height: 520)
    }
}

private struct SmartLockScheduleView: View {
    let groups: [SmartLockRTOSImport.Scenario]
    @StudioState private var selected = 0
    @StudioState private var index = 0

    var body: some View {
        let rows = groups[selected].rows
        Picker("场景", selection: Binding(get: { selected }, set: { index = 0; selected = $0 })) {
            ForEach(groups.indices, id: \.self) { i in
                Text(groups[i].mode).tag(i)
            }
        }.pickerStyle(.segmented)
        HStack {
            Text("共 \(rows.count) 次切入")
            Spacer()
            ForEach(["Start", "First", "Second", "IDLE"], id: \.self) { task in
                let hits = rows.indices.filter { rows[$0].task == task }
                Button("\(task) · \(hits.count)") {
                    if let next = hits.first(where: { $0 > index }) ?? hits.first { index = next }
                }.disabled(hits.isEmpty).help("定位下一次切入，末尾回到首次")
            }
        }
        Stepper("第 \(index + 1) 条 · \(rows[index].task) · \(rows[index].tick) tick · 优先级 \(rows[index].priority)",
                value: $index, in: 0...(rows.count - 1))
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(rows.indices, id: \.self) { i in
                        let row = rows[i]
                        Button {
                            index = i
                        } label: {
                            HStack {
                                Text("#\(i + 1)").frame(width: 60, alignment: .leading)
                                Text(row.task).frame(width: 90, alignment: .leading)
                                Text("优先级 \(row.priority)")
                                Spacer()
                                Text("\(row.tick) tick · \(row.tick * 200) µs")
                            }.padding(6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(index == i ? Color.accentColor.opacity(0.18) : Color.clear)
                        .id(i)
                    }
                }
            }
            .onChange(of: index) { _, i in proxy.scrollTo(i, anchor: .center) }
            .onChange(of: selected) { _, _ in proxy.scrollTo(0, anchor: .top) }
        }
        Text("5 kHz 节拍，同一节拍按原序号显示。切入次数不能换算为 CPU 使用率。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockSyncView: View {
    let points: [SmartLockRTOSImport.SyncPoint]

    var body: some View {
        let issues = points.indices.filter { !points[$0].issues.isEmpty }
        ScrollViewReader { proxy in
            HStack {
                Text("同步观察点 · \(points.count) 条 · \(issues.count) 处偏差").font(.headline)
                Spacer()
                Button("定位首个偏差") {
                    if let first = issues.first { proxy.scrollTo(first, anchor: .center) }
                }.disabled(issues.isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(points.indices, id: \.self) { i in
                        let point = points[i]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("#\(i + 1) · \(point.event)").bold()
                                Spacer()
                                Text("\(point.tick) tick · \(point.task)")
                            }
                            Text("优先级 \(point.priority) · 对端\(point.peer) · 事件值 \(point.value)")
                            if !point.issues.isEmpty {
                                Text(point.issues.joined(separator: "，")).foregroundStyle(.orange)
                            }
                            Divider()
                        }.id(i)
                    }
                }.monospacedDigit().textSelection(.enabled)
            }
        }
        Text("按 5 kHz 教学实验核对优先级继承、事件位、信号量和等待时长。对端状态不能单独证明阻塞原因。")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct SmartLockStackView: View {
    typealias Point = SmartLockRTOSImport.StackPoint
    let points: [Point]
    @StudioState private var bytes = false

    private func size(_ words: Int) -> String {
        bytes ? "\(words * 4) B" : "\(words) 字"
    }

    var body: some View {
        HStack {
            Text("Frames · 容量 " + size(Point.capacity) + " · 每层数组 " + size(Point.local))
                .font(.headline)
            Spacer()
            Picker("单位", selection: $bytes) {
                Text("32 位字").tag(false)
                Text("字节").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 16) {
                GridRow {
                    Text("序号")
                    Text("深度")
                    Text("PSP 距低地址端")
                    Text("历史最小余量")
                    Text("当前 / 容量")
                }.bold()
                ForEach(points.indices, id: \.self) { i in
                    let point = points[i]
                    GridRow {
                        Text("#\(i + 1)")
                        Text(String(point.depth))
                        Text(size(point.free))
                        Text(size(point.minimum))
                        ProgressView(value: Double(point.free), total: Double(Point.capacity))
                            .frame(width: 140)
                            .accessibilityLabel("PSP 距低地址端")
                    }
                }
            }.padding(8).monospacedDigit().textSelection(.enabled)
        }
        Text("比较首尾两次深度 0。PSP 回到原位，最小余量仍记录此前的低点。")
        Text("仅反映独立任务在七个观察点的记录，不能推断 MSP 用量或实际程序的栈安全余量。")
            .font(.caption).foregroundStyle(.secondary)
    }
}
