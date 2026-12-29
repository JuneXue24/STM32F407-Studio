import LabCore
import SwiftUI

/// Operate exclusively on samples already held by the bench. No extra memory or device reads.
struct SmartLockSampleBrowser: View {
    enum Scope: String, CaseIterable {
        case all = "全部"
        case fault = "处理器故障"
        case exception = "异常号变化"
        case pins = "PA0 或 PC4 变化"
        case leds = "PB8 或 PB9 变化"
        case clock = "HCLK 或 LOAD 变化"
        case lcd = "LCD 计数变化"
        case display = "LCD 状态变化"

        func matches(_ sample: SmartLockSample, previous: SmartLockSample?) -> Bool {
            if self == .all { return true }
            if self == .fault { return (3...6).contains(sample.exception) }
            guard let old = previous else { return false }
            switch self {
            case .all, .fault: return false
            case .exception: return old.exception != sample.exception
            case .pins: return old.pa0 != sample.pa0 || old.pc4 != sample.pc4
            case .leds: return old.red != sample.red || old.green != sample.green
            case .clock: return old.hclk != sample.hclk || old.reload != sample.reload
            case .lcd:
                return old.lcd.commands != sample.lcd.commands || old.lcd.writes != sample.lcd.writes ||
                    old.lcd.ignored != sample.lcd.ignored
            case .display: return old.lcd.awake != sample.lcd.awake || old.lcd.enabled != sample.lcd.enabled
            }
        }
    }

    private struct Pair: Identifiable {
        let id = UUID()
        let first: Int
        let last: Int
        let session: UUID
        let number: Int
    }
    @StudioState private var pair: Pair?
    @StudioState private var marked: Int?
    @ObservedObject var bench: SmartLockBench
    @Environment(\.dismiss) private var dismiss
    @StudioState private var scope = Scope.all
    @StudioState private var minimum = ""
    @StudioState private var maximum = ""

    private var range: ClosedRange<Int>? {
        func parse(_ value: String, fallback: Int) -> Int? {
            if value.isEmpty { return fallback }
            guard let n = Int(value), n >= 0, String(n) == value else { return nil }
            return n
        }
        guard let low = parse(minimum, fallback: 0), let high = parse(maximum, fallback: .max),
              low <= high else { return nil }
        return low...high
    }

    var body: some View {
        let samples = bench.result?.samples ?? []
        let interval = range
        let indices = samples.indices.filter { i in
            interval?.contains(samples[i].milliseconds) == true &&
            scope.matches(samples[i], previous: i == 0 ? nil : samples[i - 1])
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("报告 #\(bench.boots.latest?.number ?? 0) · 采样查找").font(.title2.bold())
                Spacer()
                Text("\(indices.count) / \(samples.count) 点")
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if bench.boots.failure != nil {
                Text("上次启动失败，仍显示此前保留的采样。").foregroundStyle(.orange)
            }
            HStack {
                Picker("条件", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 214)
                TextField("起始", text: $minimum).frame(width: 70)
                Text("至")
                TextField("结束", text: $maximum).frame(width: 70)
                Text("ms")
                Spacer()
                Button("清除筛选") { scope = .all; minimum = ""; maximum = "" }
            }
            if let marked, samples.indices.contains(marked) {
                HStack {
                    Text("已标记 #\(marked + 1) · \(samples[marked].milliseconds) ms")
                    if !indices.contains(marked) { Text("筛选外").foregroundStyle(.secondary) }
                    Spacer()
                    Button("清除标记") { self.marked = nil }
                }
            }
            if interval == nil {
                Text("请输入非负整数毫秒，起点不能晚于终点。").foregroundStyle(.orange)
            }
            List(indices, id: \.self) { i in
                let sample = samples[i]
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("#\(i + 1) · \(sample.milliseconds) ms").bold()
                        if Scope.fault.matches(sample, previous: nil) {
                            Text("处理器故障").foregroundStyle(.orange)
                        }
                        Spacer()
                        Button(marked == i ? "已标记" : "标记") { marked = i }
                            .disabled(marked == i).buttonStyle(.bordered)
                        if let number = bench.boots.latest?.number {
                            if i > 0 {
                                Button("对照前点") {
                                    pair = Pair(first: i - 1, last: i, session: bench.boots.session, number: number)
                                }.buttonStyle(.bordered)
                            }
                            if let marked, marked != i && marked != i - 1 {
                                Button("对照 #\(marked + 1)") {
                                    pair = Pair(first: min(i, marked), last: max(i, marked),
                                                session: bench.boots.session, number: number)
                                }.buttonStyle(.bordered)
                            }
                        }
                        Button("定位到工作台") {
                            guard !bench.busy, bench.result?.samples.indices.contains(i) == true else { return }
                            bench.index = i
                            dismiss()
                        }.buttonStyle(.bordered)
                    }
                    Text(sample.summary).monospacedDigit()
                    Text("LCD 指令 \(sample.lcd.commands) · 像素写入 \(sample.lcd.writes)")
                        .foregroundStyle(.secondary)
                }.padding(.vertical, 3)
            }.overlay {
                if indices.isEmpty && interval != nil { Text("没有匹配的采样点").foregroundStyle(.secondary) }
            }
            Text("变化与前一个原始采样点比较，范围含两端。暂停点之间的变化未知，查找不会推进虚拟 CPU。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 610, height: 480)
        .sheet(item: $pair) { item in
            if samples.indices.contains(item.first), samples.indices.contains(item.last), item.first < item.last,
               item.session == bench.boots.session, item.number == bench.boots.latest?.number {
                SmartLockSamplePair(samples: samples, first: item.first, last: item.last) { target in
                    guard !bench.busy, item.session == bench.boots.session,
                          item.number == bench.boots.latest?.number,
                          bench.result?.samples.indices.contains(target) == true else { return }
                    bench.index = target
                    pair = nil
                    dismiss()
                }
            } else {
                Button("报告已更新，返回") { pair = nil }.padding()
            }
        }
        .onChange(of: bench.boots.session) { _, _ in dismiss() }
        .onChange(of: bench.busy) { _, busy in if busy { dismiss() } }
        .onChange(of: bench.boots.latest?.number) { _, _ in dismiss() }
    }
}

private struct SmartLockSamplePair: View {
    let samples: [SmartLockSample]
    let first: Int
    let last: Int
    let locate: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StudioState private var showLCD = false
    @StudioState private var selectedField: Field?
    @StudioState private var onlyChanges = true

    private struct Field: Identifiable {
        let id: String
        let before: String
        let after: String
        let transitions: [Transition]
    }

    private struct Transition: Identifiable {
        let id: Int
        let old: String
        let new: String
    }

    private var fields: [Field] {
        let a = samples[first]
        let b = samples[last]
        func field(_ name: String, _ value: (SmartLockSample) -> String) -> Field {
            var changes: [Transition] = []
            var prior = value(a)
            for index in (first + 1)...last {
                let next = value(samples[index])
                if prior != next { changes.append(Transition(id: index, old: prior, new: next)) }
                prior = next
            }
            return Field(id: name, before: value(a), after: value(b), transitions: changes)
        }
        func led(_ value: Bool?) -> String { value.map { $0 ? "亮" : "灭" } ?? "非输出" }
        return [
            field("异常号") { String($0.exception) },
            field("PA0") { $0.pa0 ? "1" : "0" },
            field("PC4") { $0.pc4 ? "1" : "0" },
            field("PB8 红") { led($0.red) },
            field("PB9 绿") { led($0.green) },
            field("HCLK (Hz)") { $0.hclk.map { String($0) } ?? "待核" },
            field("SysTick LOAD") { String($0.reload) },
            field("LCD 指令") { String($0.lcd.commands) },
            field("LCD 像素写入") { String($0.lcd.writes) },
            field("LCD 未处理") { String($0.lcd.ignored) },
            field("LCD 唤醒") { $0.lcd.awake ? "是" : "否" },
            field("LCD 显示使能") { $0.lcd.enabled ? "是" : "否" },
            field("PC") { hex($0.pc) }
        ]
    }

    private func transitions(_ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(field.id) · \(field.transitions.count) 次采样变化").font(.headline)
                Spacer()
                Button("返回对照") { selectedField = nil }.keyboardShortcut(.cancelAction)
            }
            List(field.transitions) { change in
                let i = change.id
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(change.old) → \(change.new)").bold().monospacedDigit()
                    HStack {
                        Button("#\(i) · \(samples[i - 1].milliseconds) ms") { locate(i - 1) }
                        Text("→")
                        Button("#\(i + 1) · \(samples[i].milliseconds) ms") { locate(i) }
                    }.buttonStyle(.bordered)
                }
            }
            Text("只计相邻暂停点读数不同的次数。两次读数之间可能发生其他变化。点序号可定位到工作台。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 460, height: 360)
    }

    var body: some View {
        let a = samples[first]
        let b = samples[last]
        let rows = fields.filter { !onlyChanges || !$0.transitions.isEmpty }
        let faults = (first...last).filter { (3...6).contains(samples[$0].exception) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("采样对照 · #\(first + 1) → #\(last + 1)").font(.title2.bold())
                Spacer()
                Toggle("仅变化", isOn: $onlyChanges)
            }
            Text("\(a.milliseconds) ms → \(b.milliseconds) ms · 间隔 \(b.milliseconds - a.milliseconds) ms")
            HStack {
                Text("区间共 \(last - first + 1) 点 · 故障采样 \(faults.count) 点")
                if !faults.isEmpty {
                    Menu("定位故障") {
                        ForEach(faults, id: \.self) { i in
                            Button("#\(i + 1) · 异常号 \(samples[i].exception)") { locate(i) }
                        }
                    }.fixedSize()
                }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
                    GridRow {
                        Text("采样项")
                        Text("#\(first + 1)")
                        Text("#\(last + 1)")
                        Text("区间变化")
                    }.bold()
                    ForEach(rows) { row in
                        GridRow {
                            Text(row.id)
                            Text(row.before)
                            Text(row.after).bold(row.before != row.after)
                            if row.transitions.isEmpty {
                                Text("0")
                            } else {
                                Button("\(row.transitions.count) 次" + (row.before == row.after ? " · 已恢复" : "")) {
                                    selectedField = row
                                }.buttonStyle(.link)
                            }
                        }
                    }
                }.monospacedDigit().textSelection(.enabled)
                if rows.isEmpty { Text("展示字段均相同。").foregroundStyle(.secondary) }
            }
            Text("两列都取自当前启动的暂停点。PC 表示暂停位置，LCD 计数不能证明外部屏幕状态。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("返回查找") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("LCD 对照…") { showLCD = true }
                    .disabled(a.lcd.commands == 0 && b.lcd.commands == 0)
                Button("定位 #\(first + 1)") { locate(first) }
                Button("定位 #\(last + 1)") { locate(last) }
            }
        }.padding(18).frame(width: 550, height: 475)
        .sheet(item: $selectedField) { field in
            transitions(field)
        }
        .sheet(isPresented: $showLCD) {
            SmartLockLCDComparison(a: a.lcd, b: b.lcd, first: first, last: last)
        }
    }
}
