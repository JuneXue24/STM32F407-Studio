import SwiftUI
import LabCore

struct DiagnosticsPane: View {
    @ObservedObject var model: LabModel
    let interrupts: Bool
    @StudioState private var selection: DMAStream?
    @StudioState private var completed: UInt32?
    @StudioState private var adc: ADCSnapshot?
    @StudioState private var adcCircular: ADCCircularSnapshot?
    @StudioState private var nvic: NVICContextSnapshot?
    @StudioState private var history = [[UInt32]]()
    @StudioState private var error: String?
    @StudioState private var frozen = false
    @StudioState private var updated: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(interrupts ? "NVIC 中断状态" : "DMA 监控").font(.headline)
                    Spacer()
                    if let updated { Text(updated, style: .time).font(.caption.monospacedDigit()) }
                    Button(frozen ? "继续刷新" : "冻结显示") { frozen.toggle() }
                        .controlSize(.small).disabled(!model.available)
                }
                if interrupts && model.available { IRQTimelineView(model: model, frozen: $frozen) }
                if !interrupts && model.available {
                    Picker("数据流", selection: $selection) {
                        Text("自动 · ADC1").tag(nil as DMAStream?)
                        ForEach(DMAStream.all, id: \.self) { item in
                            Text(item.name).tag(Optional(item))
                        }
                    }
                }
                if let completed {
                    LabeledContent("示例固件 · ADC1 传输完成中断次数", value: String(completed))
                        .monospacedDigit().foregroundStyle(Studio.accent)
                }
                if !model.available {
                    Text("运行固件后显示寄存器快照。").foregroundStyle(.secondary)
                    if interrupts { Button("打开嵌套中断示例") { model.example(.irq) }.disabled(model.busy) }
                    if !interrupts {
                        Button("双通道采集 · Stream4") { model.example(.dma4) }.disabled(model.busy)
                        Button("双通道采集 · Stream0") { model.example(.dma) }.disabled(model.busy)
                    }
                } else if let error {
                    Text(error).foregroundStyle(.orange)
                } else if interrupts, let nvic {
                    interruptRows(nvic)
                } else if !interrupts, let adc {
                    adcRows(adc)
                } else {
                    ProgressView("读取中…")
                }
            }.padding(14)
        }
        .task(id: "\(model.available)-\(selection?.name ?? "auto")-\(interrupts)") {
            completed = nil; adc = nil; adcCircular = nil; nvic = nil; history = []; error = nil; updated = nil; frozen = false
            guard model.available else { return }
            let selected = selection
            let countIRQ = ["dma-demo", "dma4-demo"].contains { name in
                guard let url = Bundle.main.url(forResource: name, withExtension: "elf"),
                      let image = try? Firmware(url: url) else { return false }
                return image.sha256 == model.firmware?.sha256
            }
            while !Task.isCancelled {
                if !frozen && !model.busy {
                    do {
                        let readIRQ = interrupts
                        let result = try await model.worker.run(priority: .low) { session -> (ADCSnapshot?, ADCCircularSnapshot?, NVICContextSnapshot?, UInt32?) in
                            guard let session else { return (nil, nil, nil, nil) }
                            let count = countIRQ ? try session.readRAMWord(0x20000008) : nil
                            if readIRQ { return (nil, nil, try session.nvicContext(), count) }
                            let snap = try session.adcDiagnostics(stream: selected)
                            let circ = snap.isADC ? (try? session.adcCircularSnapshot()) : nil
                            return (snap, circ, nil, count)
                        }
                        guard !Task.isCancelled, model.available else { return }
                        if !frozen && !model.busy {
                            if let next = result.0 {
                                if adc?.stream != next.stream || adc?.peripheral != next.peripheral || adc?.sequence != next.sequence || adc?.memory != next.memory ||
                                    adc?.memoryBits != next.memoryBits || next.samples.isEmpty { history = [] }
                                if !next.samples.isEmpty && history.first != next.samples {
                                    history = Array(([next.samples] + history).prefix(6))
                                }
                            }
                            completed = result.3; adc = result.0; adcCircular = result.1; nvic = result.2; updated = Date(); error = nil
                        }
                    } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                    }
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    @ViewBuilder private func interruptRows(_ context: NVICContextSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(context.grouping.label).font(.caption.monospacedDigit()).fontWeight(.medium)
            Text("当前活动：\(IRQEvent.vectorName(context.activeVector)) · 最高挂起：\(IRQEvent.vectorName(context.pendingVector))")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }.panelCard()
        Text("显示已启用、挂起或正在执行的外部 IRQ。约每 0.5 秒读取一次，短中断可能在两次读取之间完成。")
            .font(.caption).foregroundStyle(.secondary)
        if context.irqs.isEmpty { Text("本次快照没有已启用或活动的外部中断。") }
        ForEach(context.irqs) { row in
            let pair = row.priorityPair(using: context.grouping)
            HStack {
                VStack(alignment: .leading) {
                    Text(row.name).font(.headline)
                    Text("IRQ \(row.id) · 抢占 \(pair.preempt) / 子级 \(pair.sub) · " + String(format: "0x%02X", row.priority))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                if row.pending { Text("挂起").foregroundStyle(.orange) }
                if row.active { Text("执行中").foregroundStyle(.green) }
                Text(row.enabled ? "已使能" : "已屏蔽")
            }.panelCard()
        }
    }

    @ViewBuilder private func adcRows(_ value: ADCSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(value.stream.name, value: value.enabled ? "已使能" : "未使能").font(.headline)
            Text("\(value.direction) · IRQ\(value.stream.irq) · TCIF\(value.stream.index) \((value.flags >> 5) & 1)")
                .font(.callout.monospacedDigit())
            if value.isADC {
                Text("ADC1 · " + value.sequence.map { "IN\($0)" }.joined(separator: " → "))
                Text("SCAN \(value.scan ? 1 : 0)    DMA \(value.dma ? 1 : 0)    DDS \(value.dds ? 1 : 0)")
                    .font(.caption.monospaced())
            } else if selection == nil {
                Text("未找到 ADC1 数据流，暂显示 Stream0。").foregroundStyle(.secondary)
            }
            Divider()
            LabeledContent("剩余传输数 NDTR", value: String(value.remaining))
            LabeledContent("外设 PAR", value: hex(value.peripheral))
            LabeledContent("内存 M0AR", value: hex(value.memory))
            Text("PAR \(value.peripheralBits) 位 · 内存 \(value.memoryBits) 位 · MINC \((value.control >> 10) & 1)")
                .font(.caption.monospaced())
            Text("ADC1 接入 DMA2 Stream0 / 4。仅从转存记录与 SRAM 观察，不读取 ADC1_DR。")
                .font(.caption).foregroundStyle(.secondary)
        }.panelCard()
        if value.isADC, let circ = adcCircular {
            VStack(alignment: .leading, spacing: 6) {
                Text("ADC1 循环转存状态").font(.headline)
                Text("\(circ.resolution.rawValue) 位 · 触发 \(circ.trigger.label) · 采样 \(circ.sampleCycles.map { "\($0)" }.joined(separator: "/")) 周期")
                    .font(.caption.monospacedDigit())
                Text("总传输 \(circ.totalTransfers) · HT \(circ.halfTransferCount) · TC \(circ.fullTransferCount) · 环绕 \(circ.wrapCount) · 未消费半区 \(circ.unconsumedHalves)")
                    .font(.caption.monospacedDigit())
                if circ.hasOverrun {
                    Text("慢消费覆盖/溢出告警：overrun=\(circ.overrunCount)\(circ.adcOverrunFlag ? " · ADC_SR.OVR=1" : "")")
                        .font(.caption.monospacedDigit()).foregroundStyle(.orange)
                }
                if circ.dmaBlockedCount > 0 {
                    Text("关闭 DMA 请求后已拦截 \(circ.dmaBlockedCount) 次转换（SRAM 保持静止）")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text("面板 DR 读取次数：\(circ.drReadsByInspector)（禁止读取 ADC1_DR）")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                if !circ.recentTransfers.isEmpty {
                    Divider()
                    ForEach(Array(circ.recentTransfers.suffix(8).enumerated()), id: \.offset) { _, rec in
                        Text("#\(rec.sequence)  IN\(rec.channel)  slot[\(rec.slot)]  H\(rec.half)  R\(rec.wrap)  = \(rec.value)")
                            .font(.caption.monospaced())
                    }
                }
            }.panelCard()
        }
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("SRAM 缓冲区").font(.headline)
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(history.indices, id: \.self) { i in
                            HStack {
                                Text(i == 0 ? "当前" : "−\(i)").frame(width: 40)
                                ForEach(Array(history[i].enumerated()), id: \.offset) { index, sample in
                                    let changed = i == 0 && history.count > 1 && history[1].indices.contains(index) && history[1][index] != sample
                                    Text("\(changed ? "◆ " : "")[\(index)] \(sample)")
                                        .foregroundStyle(changed ? Studio.accent : Color.primary)
                                        .help(hex(value.memory + UInt32(index * value.memoryBits / 8)))
                                }
                            }.font(.callout.monospaced())
                        }
                    }
                }
                Text("◆ 表示相比上一组发生变化。M0AR 起最多预览一个 ADC 序列或 8 个内存单元，不代表已传输数量。保留最近 6 组不同读数。运行中各项分批读取，暂停后可查看稳定值。")
                    .font(.caption).foregroundStyle(.secondary)
            }.panelCard()
        } else {
            Text("仅预览外设到内存的单缓冲 SRAM。请检查 M0AR、对齐与传输方向。")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(model.modules.filter { (value.isADC || selection == nil) && $0.enabled && $0.kind.lesson?.isAnalog == true }) { module in
            if let config = module.lesson {
                AnalogInputCard(model: model, module: module, config: config).panelCard()
            }
        }
    }
}
