import LabCore
import SwiftUI

struct PulseBrowser: View {
    let frame: TraceFrame
    let sources: [TraceSource]
    let select: (TraceSource, TraceAnnotation) -> Void
    @StudioState private var channel: TraceSource?
    @StudioState private var polarity = 1 // 1 = 高, 0 = 低, 2 = 全部
    @StudioState private var shortest = true
    @StudioState private var minWidthUS = ""
    @StudioState private var maxWidthUS = ""

    private var store: LogicCaptureStore {
        LogicCaptureStore(frame: frame, sources: sources)
    }

    var body: some View {
        let currentStore = store
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("脉宽筛选").font(.headline)
                Spacer()
                Text("时间块 \(currentStore.blocks.count) 段")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            if frame.omitted != 0 {
                Text("采集预览省略了 \(frame.omitted) 条边沿，等待完整原始记录或缩短采集窗口后重试。").foregroundStyle(.orange)
            } else if let source = channel ?? sources.first {
                if currentStore.hasLostData {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(currentStore.lostRanges.prefix(3).enumerated()), id: \.offset) { _, lr in
                            Text("丢失区间 [\(timeLabel(lr.startNS)), \(timeLabel(lr.endNS))) · \(lr.reason.rawValue)（不跨缺口合成脉冲）")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.orange)
                        }
                    }
                }
                let list = filteredPulses(in: currentStore, for: source)
                HStack {
                    Picker("通道", selection: $channel) {
                        ForEach(sources) { item in Text(item.name).tag(Optional(item)) }
                    }.labelsHidden().onAppear { channel = source }
                    Picker("电平", selection: $polarity) {
                        Text("高").tag(1)
                        Text("低").tag(0)
                        Text("全部").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 120)
                    Toggle("短脉冲优先", isOn: $shortest).toggleStyle(.button)
                }
                HStack(spacing: 8) {
                    TextField("最小脉宽 (µs)", text: $minWidthUS).textFieldStyle(.roundedBorder)
                    TextField("最大脉宽 (µs)", text: $maxWidthUS).textFieldStyle(.roundedBorder)
                }.font(.caption)
                Text("匹配完整脉冲 \(list.count) 个 · 相对采集起点 · 点击定位 A/B 游标")
                    .font(.caption).foregroundStyle(.secondary)
                if list.isEmpty {
                    Text("没有满足条件的完整脉冲。可放宽脉宽范围、切换电平或增加采集时间。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(list.indices, id: \.self) { i in
                                let pulse = list[i]
                                let width = timeLabel(pulse.widthNS)
                                Button {
                                    let label = source.name + (pulse.high ? " 高 " : " 低 ") + width
                                    select(source, TraceAnnotation(time: pulse.startNS, end: pulse.endNS, text: label))
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("+" + timeLabel(pulse.startNS - frame.start)).foregroundStyle(.secondary)
                                        Text(pulse.high ? "高" : "低")
                                            .foregroundStyle(pulse.high ? .green : .blue)
                                        if pulse.crossesBlockBoundary {
                                            Text("跨块").font(.caption2)
                                                .padding(.horizontal, 4).padding(.vertical, 1)
                                                .background(.quaternary, in: Capsule())
                                        }
                                        Spacer()
                                        Text(width)
                                        Image(systemName: "scope")
                                    }.padding(6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }.font(.caption.monospaced())
                    }.frame(height: 240)
                }
            } else {
                Text("请添加 GPIO 探针并重新采集。")
            }
        }.padding().frame(width: 440)
    }

    private func filteredPulses(in store: LogicCaptureStore, for source: TraceSource) -> [LogicFilteredPulse] {
        guard let chIdx = store.channelIndex(for: source) else { return [] }
        let highOpt: Bool? = polarity == 2 ? nil : (polarity == 1)
        let minNS = Double(minWidthUS.trimmingCharacters(in: .whitespaces)).map { Int64(($0 * 1_000.0).rounded()) }
        let maxNS = Double(maxWidthUS.trimmingCharacters(in: .whitespaces)).map { Int64(($0 * 1_000.0).rounded()) }
        let filter = LogicPulseFilter(high: highOpt, minWidthNS: minNS, maxWidthNS: maxNS)
        let list = store.filterPulses(channelIndex: chIdx, filter: filter)
        return shortest ? list.sorted { $0.widthNS < $1.widthNS } : list
    }
}
