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
            case .lcd: return old.lcd.commands != sample.lcd.commands || old.lcd.writes != sample.lcd.writes
            }
        }
    }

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
        .onChange(of: bench.boots.session) { _, _ in dismiss() }
        .onChange(of: bench.busy) { _, busy in if busy { dismiss() } }
        .onChange(of: bench.boots.latest?.number) { _, _ in dismiss() }
    }
}
