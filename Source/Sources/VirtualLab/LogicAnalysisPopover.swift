import LabCore
import SwiftUI

struct LogicAnalysisPopover: View {
    @ObservedObject var instrument: InstrumentModel
    let store: LogicCaptureStore
    let close: () -> Void

    @StudioState private var tab = 0 // 0: 边沿搜索, 1: 通道分组/总线, 2: 多条件触发
    @StudioState private var edgeChannelIndex = 0
    @StudioState private var edgeDirection = LogicEdgeDirection.either
    @StudioState private var busRadix = LogicBusRadix.hex
    @StudioState private var triggerRequireAll = true
    @StudioState private var triggerConditions: [Int: LogicChannelCondition] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("逻辑分析 2.0").font(.headline)
                Spacer()
                Text("\(store.channels.count) 通道 · \(store.transitions.count) 跳变 · \(store.blocks.count) 块")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            if store.hasLostData {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(store.lostRanges.prefix(4).enumerated()), id: \.offset) { _, lr in
                        Text("丢失区间 [\(timeLabel(lr.startNS)), \(timeLabel(lr.endNS))) · \(lr.reason.rawValue)")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.orange)
                    }
                }
            }
            Picker("分析页", selection: $tab) {
                Text("边沿搜索").tag(0)
                Text("总线分组").tag(1)
                Text("多条件触发").tag(2)
            }.pickerStyle(.segmented).labelsHidden()

            switch tab {
            case 0: edgeSearchView
            case 1: busGroupView
            default: multiTriggerView
            }
        }
        .padding()
        .frame(width: 460)
    }

    private var edgeSearchView: some View {
        let safeIdx = min(max(0, edgeChannelIndex), max(0, store.channels.count - 1))
        let hits = store.channels.isEmpty ? [] : store.searchEdges(channelIndex: safeIdx, direction: edgeDirection, limit: 200)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("通道", selection: $edgeChannelIndex) {
                    ForEach(store.channels.indices, id: \.self) { idx in
                        Text(store.channels[idx].name).tag(idx)
                    }
                }.labelsHidden()
                Picker("方向", selection: $edgeDirection) {
                    ForEach(LogicEdgeDirection.allCases) { dir in Text(dir.rawValue).tag(dir) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
            }
            Text("命中边沿 \(hits.count) 条（上限显示 200 条）· 点击定位")
                .font(.caption).foregroundStyle(.secondary)
            if hits.isEmpty {
                Text("当前通道无符合条件的边沿（缺口边界不计入边沿）。").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(hits.indices, id: \.self) { i in
                            let hit = hits[i]
                            Button {
                                instrument.focus = hit.source
                                instrument.jumpToTime(hit.timeNS)
                                close()
                            } label: {
                                HStack {
                                    Text(hit.rising ? "↑ 上升沿" : "↓ 下降沿")
                                        .foregroundStyle(hit.rising ? .green : .blue)
                                    Text("块 #\(hit.blockIndex)").foregroundStyle(.secondary)
                                    Spacer()
                                    Text("+" + timeLabel(hit.timeNS - store.startNS))
                                    Image(systemName: "scope")
                                }.padding(5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }.font(.caption.monospaced())
                }.frame(height: 220)
            }
        }
    }

    private var busGroupView: some View {
        let defaultGroup = LogicChannelGroup(
            name: "当前数字总线",
            sourceIDs: Array(store.channels.prefix(8).map(\.id)),
            msbFirst: false,
            radix: busRadix
        )
        let activeGroup = instrument.settings.logicGroups.first ?? defaultGroup
        var displayGroup = activeGroup
        displayGroup.radix = busRadix
        let segments = store.busSegments(for: displayGroup)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(displayGroup.name + " (\(displayGroup.sourceIDs.count)b)").font(.caption.bold())
                Spacer()
                Picker("进制", selection: $busRadix) {
                    ForEach(LogicBusRadix.allCases) { r in Text(r.rawValue).tag(r) }
                }.labelsHidden().frame(width: 130)
                if instrument.settings.logicGroups.isEmpty && defaultGroup.isValid() {
                    Button("保存分组") {
                        instrument.settings.logicGroups.append(displayGroup)
                    }.controlSize(.small)
                }
            }
            Text("总线分段 \(segments.count) 段 · 点击定位到该值区间").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(segments.prefix(120).enumerated()), id: \.offset) { _, seg in
                        Button {
                            instrument.jumpToTime(seg.startNS, spanNS: max(1_000, seg.durationNS * 2))
                            close()
                        } label: {
                            HStack {
                                Text(seg.formattedValue)
                                    .foregroundStyle(seg.value == nil ? .orange : .primary)
                                Spacer()
                                Text("+" + timeLabel(seg.startNS - store.startNS) + " · 宽 " + timeLabel(seg.durationNS))
                                    .foregroundStyle(.secondary)
                            }.padding(5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }.font(.caption.monospaced())
            }.frame(height: 220)
        }
    }

    private var multiTriggerView: some View {
        let previewChannels = Array(store.channels.prefix(4).indices)
        let condition = LogicMultiTriggerCondition(channelConditions: triggerConditions, requireAll: triggerRequireAll)
        let matches = store.evaluateTrigger(condition)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("组合", selection: $triggerRequireAll) {
                    Text("全部满足 (AND)").tag(true)
                    Text("任一满足 (OR)").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
            }
            ForEach(previewChannels, id: \.self) { idx in
                HStack {
                    Text(store.channels[idx].name).font(.caption.monospaced()).frame(width: 48, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { triggerConditions[idx] ?? .dontCare },
                        set: { triggerConditions[idx] = $0 }
                    )) {
                        ForEach(LogicChannelCondition.allCases) { cond in
                            Text(cond.rawValue).tag(cond)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            Text("多条件触发命中 \(matches.count) 次 · 点击跳转").font(.caption).foregroundStyle(.secondary)
            if matches.isEmpty {
                Text("设置至少一路通道条件以检索触发时刻。").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(matches.prefix(100).enumerated()), id: \.offset) { _, m in
                            Button {
                                instrument.jumpToTime(m.timeNS)
                                close()
                            } label: {
                                HStack {
                                    Text("+" + timeLabel(m.timeNS - store.startNS))
                                    Text("块 #\(m.blockIndex)").foregroundStyle(.secondary)
                                    Spacer()
                                    Text(String(format: "值 0x%04X", m.valueMask))
                                    Image(systemName: "scope")
                                }.padding(5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }.font(.caption.monospaced())
                }.frame(height: 140)
            }
        }
    }
}
