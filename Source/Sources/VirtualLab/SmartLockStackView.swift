import SwiftUI

struct SmartLockStackView: View {
    typealias Point = SmartLockRTOSImport.StackPoint
    let points: [Point]
    @Binding var reference: Int
    @Binding var focus: Int
    @Binding var bytes: Bool
    @Binding var compareDepth: Bool

    private func signedSize(_ words: Int) -> String {
        (words > 0 ? "+" : "") + size(words)
    }

    private func choosePoint(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(points.indices, id: \.self) { index in
                Text("#\(index + 1) · 深度 \(points[index].depth)").tag(index)
            }
        }.frame(width: 154)
    }

    @ViewBuilder
    private var positionControls: some View {
        if points.indices.contains(reference), points.indices.contains(focus) {
            let a = points[reference]
            let b = points[focus]
            HStack {
                choosePoint("A", selection: $reference)
                choosePoint("B", selection: $focus)
                Button("交换") {
                    let previous = reference
                    reference = focus
                    focus = previous
                }.disabled(reference == focus)
                Spacer()
                Menu("定位 B") {
                    if let low = points.map(\.free).min(), let i = points.firstIndex(where: { $0.free == low }) {
                        Button("PSP 距低地址端最近 · #\(i + 1)") { focus = i }
                    }
                    if let low = points.map(\.minimum).min(), let i = points.firstIndex(where: { $0.minimum == low }) {
                        Button("首次达到历史最低 · #\(i + 1)") { focus = i }
                    }
                    if let other = points.indices.first(where: { $0 != reference && points[$0].depth == a.depth }) {
                        Button("与 A 同深度 · #\(other + 1)") { focus = other }
                    }
                }.fixedSize()
            }
            Text("B−A · PSP 余量 \(signedSize(b.free - a.free)) · 历史最小余量 \(signedSize(b.minimum - a.minimum))")
                .monospacedDigit().help("差值顺序由 A、B 决定，正数表示 B 的余量更大。")
        }
    }

    private func size(_ words: Int) -> String {
        bytes ? "\(words * 4) B" : "\(words) 字"
    }

    var body: some View {
        HStack {
            Text("Frames · 容量 " + size(Point.capacity) + " · 每层数组 " + size(Point.local))
                .font(.headline)
            Spacer()
            Toggle("同深度对照", isOn: $compareDepth)
            Picker("单位", selection: $bytes) {
                Text("32 位字").tag(false)
                Text("字节").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        if !compareDepth { positionControls }
        ScrollViewReader { proxy in
            ScrollView {
                if compareDepth {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            Text("深度")
                            Text("观察点")
                            Text("PSP 距低地址端")
                            Text("历史最小余量")
                        }.bold()
                        ForEach(SmartLockRTOSImport.StackPair.pairs(points)) { pair in
                            let before = points[pair.start]
                            let after = points[pair.end]
                            GridRow {
                                Text(String(before.depth))
                                Button("#\(pair.start + 1) → #\(pair.end + 1)") {
                                    reference = pair.start
                                    focus = pair.end
                                    compareDepth = false
                                }.buttonStyle(.link)
                                Text(size(before.free) + " → " + size(after.free))
                                Text(size(before.minimum) + " → " + size(after.minimum))
                            }
                        }
                        if let index = points.firstIndex(where: { $0.depth == 3 }) {
                            let peak = points[index]
                            GridRow {
                                Text("3")
                                Button("#\(index + 1) · 最深点") {
                                    focus = index
                                    compareDepth = false
                                }.buttonStyle(.link)
                                Text(size(peak.free))
                                Text(size(peak.minimum))
                            }
                        }
                    }.padding(8).monospacedDigit().textSelection(.enabled)
                    Text("深度 3 只有一个观察点。返回同一深度时，PSP 可以恢复，历史最小余量保留曾经达到的低值。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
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
                                Button("#\(i + 1)") { focus = i }.buttonStyle(.link)
                                    .accessibilityLabel("将观察点 \(i + 1) 设为 B")
                                Text(String(point.depth))
                                Text(size(point.free))
                                Text(size(point.minimum))
                                ProgressView(value: Double(point.free), total: Double(Point.capacity))
                                    .frame(width: 140)
                                    .accessibilityLabel("PSP 距低地址端")
                            }
                            .background(i == focus ? Color.accentColor.opacity(0.17) :
                                        (i == reference ? Color.secondary.opacity(0.12) : Color.clear))
                            .id(i)
                        }
                    }.padding(8).monospacedDigit().textSelection(.enabled)
                }
            }
            .onAppear { if !compareDepth { proxy.scrollTo(focus, anchor: .center) } }
            .onChange(of: focus) { _, i in if !compareDepth { proxy.scrollTo(i, anchor: .center) } }
            .onChange(of: compareDepth) { _, paired in
                if !paired { proxy.scrollTo(focus, anchor: .center) }
            }
        }
        if let start = points.first, let end = points.last, let low = points.map(\.free).min() {
            Text("相对首点，PSP 最多下移 " + size(start.free - low) + "，返回后历史最小余量为 " + size(end.minimum))
                .monospacedDigit()
        }
        Text("仅反映独立任务在七个观察点的记录，不能推断 MSP 用量或实际程序的栈安全余量。")
            .font(.caption).foregroundStyle(.secondary)
    }
}
