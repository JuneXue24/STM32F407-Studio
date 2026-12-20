import LabCore
import SwiftUI
import UniformTypeIdentifiers

struct DMAFlowPanel: View {
    private enum DisplayMode: String, CaseIterable {
        case segments = "区段聚合"
        case events = "原始事件"
    }

    let flow: DMAFlow
    let correlation: DMAFlowCorrelationSnapshot?
    let toggle: () -> Void
    @StudioState private var displayMode: DisplayMode = .segments
    @StudioState private var exportFailure: String?
    @StudioState private var selected: DMAStream?
    @StudioState private var locatedBuffer: (segmentID: String, moment: DMAFlowBufferMoment, region: DMABufferRegion)?

    init(flow: DMAFlow, correlation: DMAFlowCorrelationSnapshot? = nil, toggle: @escaping () -> Void) {
        self.flow = flow
        self.correlation = correlation
        self.toggle = toggle
    }

    private var resolvedCorrelation: DMAFlowCorrelationSnapshot {
        correlation ?? DMAFlowAggregator.build(flow: flow)
    }

    private var streams: [DMAStream] {
        let segmentStreams = Set(resolvedCorrelation.segments.map(\.stream))
        return DMAStream.all.filter { stream in
            stream == selected || segmentStreams.contains(stream) || flow.events.contains { $0.stream == stream }
        }
    }

    private var visibleEvents: [DMAFlowEvent] {
        flow.events.filter { selected == nil || $0.stream == selected }
    }

    private var visibleSegments: [DMAFlowSegment] {
        resolvedCorrelation.segments.filter { selected == nil || $0.stream == selected }
    }

    var body: some View {
        let snapshot = resolvedCorrelation
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Picker("视图", selection: $displayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 150)
                Picker("数据流", selection: $selected) {
                    Text("全部数据流").tag(nil as DMAStream?)
                    ForEach(streams, id: \.self) { stream in
                        Text(stream.name).tag(Optional(stream))
                    }
                }.frame(width: 185)
                Text(displayMode == .segments
                     ? "区段 \(visibleSegments.count) · 搬运 \(snapshot.totalTransferredUnits) 单元 · 拒绝 \(snapshot.rejectedStreamCount)"
                     : "显示 \(visibleEvents.count) 条 · 已覆盖 \(flow.dropped) 条")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("导出 CSV…", action: export)
                    .disabled(displayMode == .segments ? visibleSegments.isEmpty : visibleEvents.isEmpty)
                    .help(displayMode == .segments
                          ? "导出当前区段聚合汇总（含请求源、读写地址、DMA 完成与外设线路状态）。"
                          : "保存当前筛选的事件，按采集顺序排列，时间单位为 ns。")
                Button(flow.recording ? "停止记录中断" : "开始记录中断", action: toggle)
                    .help("与寄存器调试共用中断记录。重新开始会清空中断窗口的旧记录，DMA 事件继续保留。")
            }

            if let located = locatedBuffer {
                HStack(spacing: 8) {
                    Image(systemName: "scope").foregroundStyle(Studio.accent)
                    Text("已定位 \(located.moment.label)：\(located.region.label)")
                        .font(.caption.bold())
                    Text(located.region.formattedRange)
                        .font(.caption.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("清除定位") { locatedBuffer = nil }.controlSize(.mini)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Studio.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if displayMode == .segments {
                Text(snapshot.observabilityNote)
                    .font(.caption).foregroundStyle(.secondary)
                if visibleSegments.isEmpty {
                    ContentUnavailableView("等待 DMA 数据流区段", systemImage: "arrow.triangle.branch",
                        description: Text("推进固件观察 UART TX、ADC 环形采集或错误通道配置。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(visibleSegments) { segment in
                                DMAFlowSegmentCard(
                                    segment: segment,
                                    onLocate: { moment, region in
                                        locatedBuffer = (segment.id, moment, region)
                                    }
                                )
                            }
                        }
                    }.textSelection(.enabled)
                }
            } else {
                Text("仿真时间（µs） · 最新在上 · 地址为当前传输单元或切换后的起点")
                    .font(.caption).foregroundStyle(.secondary)
                if visibleEvents.isEmpty {
                    ContentUnavailableView("等待 DMA 事件", systemImage: "timeline.selection",
                        description: Text("推进固件观察发送与复制，或向接收串口发送数据。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(visibleEvents.reversed()) { event in
                                DMAEventRow(event: event)
                                Divider()
                            }
                        }
                    }.textSelection(.enabled)
                }
                Text("最近 256 条事件。串口发送按 8N1 估算，SRAM 复制按每单元 2 µs 演示。HT 和 TC 是传输标志，进入中断才表示 CPU 已响应。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).panelCard()
        .alert("时间轴导出失败", isPresented: Binding(get: { exportFailure != nil }, set: { if !$0 { exportFailure = nil } })) {
            Button("好") { exportFailure = nil }
        } message: { Text(exportFailure ?? "") }
    }

    private func export() {
        let content: String
        let defaultName: String
        if displayMode == .segments {
            content = resolvedCorrelation.exportCSV()
            defaultName = (selected?.name ?? "DMA") + "-segments.csv"
        } else {
            content = flow.csv(stream: selected)
            defaultName = (selected?.name ?? "DMA") + "-timeline.csv"
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try content.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportFailure = error.localizedDescription }
    }
}

private struct DMAFlowSegmentCard: View {
    let segment: DMAFlowSegment
    let onLocate: (DMAFlowBufferMoment, DMABufferRegion) -> Void
    @StudioState private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(segment.stream.name).font(.headline.monospaced())
                Text(segment.requestSource).font(.subheadline.bold())
                    .foregroundStyle(segment.isErrorRejected ? Color.orange : Studio.accent)
                if let ch = segment.channel {
                    Text("CH\(ch)").font(.caption.monospaced())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                }
                if let mode = segment.workMode {
                    Text(mode.label).font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                }
                Spacer()
                Text("IRQ \(segment.irqNumber) · 进 \(segment.irqEnterCount) / 出 \(segment.irqExitCount)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Label(segment.dmaCompletionBadge,
                      systemImage: segment.isErrorRejected ? "xmark.octagon.fill" : "arrow.left.arrow.right.circle")
                    .font(.caption.bold())
                    .foregroundStyle(segment.isErrorRejected ? Color.orange : Studio.accent)
                Text("·").foregroundStyle(.secondary)
                Label(segment.peripheralLineBadge,
                      systemImage: (segment.peripheralLineCompleted || segment.peripheralLineIdle)
                      ? "checkmark.circle" : "clock")
                    .font(.caption)
                    .foregroundStyle((segment.peripheralLineCompleted || segment.peripheralLineIdle) ? .primary : .secondary)
            }

            HStack(spacing: 12) {
                if segment.isErrorRejected {
                    Text("未发生实际读写搬运（已拦截：\(segment.error.rawValue)）")
                        .font(.caption.monospaced()).foregroundStyle(.orange)
                } else {
                    Text(String(format: "读 0x%08X → 写 0x%08X", segment.readAddress, segment.writeAddress))
                        .font(.caption.monospaced())
                }
                Text("NDTR \(segment.initialNDTR) → \(segment.finalNDTR)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text("搬运 \(segment.transferredUnits) 单元 (\(segment.elementBytes * 8)-bit)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            if !segment.isErrorRejected && (segment.htBuffer != nil || segment.tcBuffer != nil) {
                HStack(spacing: 8) {
                    if let ht = segment.htBuffer {
                        Button("定位 HT 缓冲区") { onLocate(.halfTransfer, ht) }
                            .controlSize(.small)
                            .help("定位半传输 HT 时刻对应的缓冲区区间：\(ht.formattedRange)")
                    }
                    if let tc = segment.tcBuffer {
                        Button("定位 TC 缓冲区") { onLocate(.transferComplete, tc) }
                            .controlSize(.small)
                            .help("定位传输完成 TC 时刻对应的缓冲区区间：\(tc.formattedRange)")
                    }
                }
            }

            if segment.isErrorRejected {
                Text("错误通道未发生数据搬运，无采样片段。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !segment.sampleSlices.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(segment.sampleSlices) { slice in
                            HStack(spacing: 8) {
                                Text(slice.label).frame(width: 120, alignment: .leading)
                                Text(slice.address == 0 ? "-" : String(format: "0x%08X", slice.address))
                                    .frame(width: 88, alignment: .leading)
                                    .foregroundStyle(.secondary)
                                Text(slice.rawHex).bold().frame(width: 72, alignment: .leading)
                                Text(slice.detail).foregroundStyle(.secondary)
                            }.font(.caption.monospaced())
                        }
                        if segment.truncatedSampleCount > 0 {
                            Text("大块传输已按区段聚合，中间省略 \(segment.truncatedSampleCount) 条记录。")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }.padding(.top, 4)
                } label: {
                    Text("展开采样片段（显示 \(segment.sampleSlices.count) 条\(segment.truncatedSampleCount > 0 ? "，省略 \(segment.truncatedSampleCount) 条" : "")）")
                        .font(.caption)
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct DMAEventRow: View {
    let event: DMAFlowEvent

    var body: some View {
        let names = ["IDLE":"读到 IDLE", "ARM":"已使能", "REQUEST":"首次搬运", "HT":"半传输 HT", "TC":"完成 TC",
                     "SWITCH":"切到 M\(event.bank)", "ERROR":"请求异常", "ENTER":"进入中断", "EXIT":"退出中断"]
        let modes = ["RX":"接收", "TX":"发送", "COPY":"复制", "IRQ":"IRQ"]
        return HStack(spacing: 10) {
            Text(String(format: "%.3f", Double(event.time)/1000)).frame(width: 110, alignment: .trailing)
            Text(event.stream.name).frame(width: 110, alignment: .leading)
            Text(modes[event.mode] ?? event.mode).frame(width: 38)
            Text(names[event.action] ?? event.action).bold().frame(width: 95, alignment: .leading)
                .foregroundStyle(event.action == "ERROR" ? Color.orange : Studio.accent)
            if event.mode == "IRQ" {
                Text("IRQ \(event.stream.irq)").foregroundStyle(.secondary)
            } else {
                Text("NDTR \(event.remaining)").frame(width: 87, alignment: .leading)
                if event.action == "IDLE" {
                    Text("固件读取 USART_SR").foregroundStyle(.secondary)
                } else {
                    Text(String(format: "%08X → %08X", event.source, event.target))
                }
                if event.mode == "RX" { Text("M\(event.bank)").foregroundStyle(.secondary) }
            }
        }.font(.callout.monospaced()).padding(.vertical, 7)
    }
}
