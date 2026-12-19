import LabCore
import SwiftUI

struct PulseBrowser: View {
    let frame: TraceFrame
    let sources: [TraceSource]
    let select: (TraceSource, TraceAnnotation) -> Void
    @StudioState private var channel: TraceSource?
    @StudioState private var high = true
    @StudioState private var shortest = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("脉宽列表").font(.headline)
            if frame.omitted != 0 {
                Text("采集预览省略了边沿，请缩短采集窗口后重试。").foregroundStyle(.orange)
            } else if let source = channel ?? sources.first {
                let list = pulses(for: source)
                HStack {
                    Picker("通道", selection: $channel) {
                        ForEach(sources) { item in Text(item.name).tag(Optional(item)) }
                    }.labelsHidden().onAppear { channel = source }
                    Picker("电平", selection: $high) {
                        Text("高").tag(true)
                        Text("低").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 85)
                    Toggle("短脉冲优先", isOn: $shortest).toggleStyle(.button)
                }
                Text("完整脉冲 \(list.count) 个 · 相对采集起点 · 点击定位 A/B 游标")
                    .font(.caption).foregroundStyle(.secondary)
                if list.isEmpty {
                    Text("没有两侧边沿完整的脉冲。可切换电平或增加采集时间。")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(list.indices, id: \.self) { i in
                                let pulse = list[i]
                                let width = timeLabel(pulse.width)
                                Button {
                                    let label = source.name + (pulse.high ? " 高 " : " 低 ") + width
                                    select(source, TraceAnnotation(time: pulse.start, end: pulse.end, text: label))
                                } label: {
                                    HStack {
                                        Text("+" + timeLabel(pulse.start - frame.start)).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(width)
                                        Image(systemName: "scope")
                                    }.padding(6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }.font(.caption.monospaced())
                    }.frame(height: 260)
                }
            } else {
                Text("请添加 GPIO 探针并重新采集。")
            }
        }.padding().frame(width: 410)
    }

    private func pulses(for source: TraceSource) -> [LogicPulse] {
        let list = frame.series(source).pulses().filter { $0.high == high }
        return shortest ? list.sorted { $0.width < $1.width } : list
    }
}
