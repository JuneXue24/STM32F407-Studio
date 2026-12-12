import SwiftUI
import LabCore

struct DiagnosticsPane: View {
    @ObservedObject var model: LabModel
    let interrupts: Bool
    @State private var completed: UInt32?
    @State private var adc: ADCSnapshot?
    @State private var irq: [IRQState]?
    @State private var history = [[UInt32]]()
    @State private var error: String?
    @State private var frozen = false
    @State private var updated: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(interrupts ? "NVIC 中断状态" : "ADC1 → DMA2 → SRAM").font(.headline)
                    Spacer()
                    if let updated { Text(updated, style: .time).font(.caption.monospacedDigit()) }
                    Button(frozen ? "继续刷新" : "冻结显示") { frozen.toggle() }
                        .controlSize(.small).disabled(!model.available)
                }
                if interrupts && model.available { IRQTimelineView(model: model, frozen: $frozen) }
                if let completed {
                    LabeledContent("示例固件 · DMA2 完成中断次数", value: String(completed))
                        .monospacedDigit().foregroundStyle(Studio.accent)
                }
                if !model.available {
                    Text("运行固件后显示寄存器快照。").foregroundStyle(.secondary)
                    if interrupts { Button("打开嵌套中断示例") { model.example(.irq) }.disabled(model.busy) }
                    if !interrupts {
                        Button("打开双通道 DMA 示例") { model.example(.dma) }.disabled(model.busy)
                    }
                } else if let error {
                    Text(error).foregroundStyle(.orange)
                } else if interrupts, let irq {
                    interruptRows(irq)
                } else if !interrupts, let adc {
                    adcRows(adc)
                } else {
                    ProgressView("读取中…")
                }
            }.padding(14)
        }
        .task(id: model.available) {
            completed = nil; adc = nil; irq = nil; history = []; error = nil; updated = nil; frozen = false
            guard model.available else { return }
            let demo = Bundle.main.url(forResource: "dma-demo", withExtension: "elf")
            let knownImage = demo.flatMap { try? Firmware(url: $0) }
            let countIRQ = knownImage != nil && knownImage?.sha256 == model.firmware?.sha256
            while !Task.isCancelled {
                if !frozen && !model.busy {
                    do {
                        let readIRQ = interrupts
                        let result = try await model.worker.run(priority: .low) { session -> (ADCSnapshot?, [IRQState]?, UInt32?) in
                            guard let session else { return (nil, nil, nil) }
                            let count = countIRQ ? try session.readRAMWord(0x20000008) : nil
                            if readIRQ { return (nil, try session.irqDiagnostics(), count) }
                            return (try session.adcDiagnostics(), nil, count)
                        }
                        guard !Task.isCancelled, model.available else { return }
                        if !frozen && !model.busy {
                            if let next = result.0 {
                                if adc?.sequence != next.sequence || adc?.memory != next.memory ||
                                    adc?.memoryBits != next.memoryBits || next.samples.isEmpty { history = [] }
                                if !next.samples.isEmpty && history.first != next.samples {
                                    history = Array(([next.samples] + history).prefix(6))
                                }
                            }
                            completed = result.2; adc = result.0; irq = result.1; updated = Date(); error = nil
                        }
                    } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                    }
                }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    @ViewBuilder private func interruptRows(_ rows: [IRQState]) -> some View {
        Text("显示已启用、挂起或正在执行的外部 IRQ。约每 0.5 秒读取一次，短中断可能在两次读取之间完成。")
            .font(.caption).foregroundStyle(.secondary)
        if rows.isEmpty { Text("本次快照没有已启用或活动的外部中断。") }
        ForEach(rows) { row in
            HStack {
                VStack(alignment: .leading) {
                    Text(row.name).font(.headline)
                    Text("IRQ \(row.id) · 优先级字节 " + String(format: "0x%02X", row.priority))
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
            Text("ADC1 常规序列").font(.headline)
            Text(value.sequence.map { "IN\($0)" }.joined(separator: " → ")).monospaced()
            Text("SCAN \(value.scan ? 1 : 0)    DMA \(value.dma ? 1 : 0)    DDS \(value.dds ? 1 : 0)")
                .font(.caption.monospaced())
            Divider()
            LabeledContent("DMA2 Stream0 · CH\(value.channel)", value: value.enabled ? "已使能" : "未使能")
            LabeledContent("剩余传输数 NDTR", value: String(value.remaining))
            LabeledContent("外设 PAR", value: hex(value.peripheral))
            LabeledContent("内存 M0AR", value: hex(value.memory))
            Text("\(value.peripheralBits) → \(value.memoryBits) 位   ·   TCIF0 \((value.flags >> 5) & 1)   ·   CIRC \(value.circular ? 1 : 0)")
                .font(.caption.monospaced())
            Text("本模型接入 Stream0。示例由传输完成中断重装 NDTR，未模拟硬件循环重装。")
                .font(.caption).foregroundStyle(.secondary)
        }.panelCard()
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("SRAM 缓冲区").font(.headline)
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(history.indices, id: \.self) { i in
                            HStack {
                                Text(i == 0 ? "当前" : "−\(i)").frame(width: 40)
                                ForEach(Array(history[i].enumerated()), id: \.offset) { index, sample in
                                    Text("[\(index)] \(sample)").foregroundStyle(i == 0 ? Studio.accent : Color.secondary)
                                }
                            }.font(.callout.monospaced())
                        }
                    }
                }
                Text("从 M0AR 起按内存位宽预览，最多一个扫描序列。保留最近 6 组不同读数。运行中各项分批读取，暂停后可查看稳定值。")
                    .font(.caption).foregroundStyle(.secondary)
            }.panelCard()
        } else {
            Text("暂无可预览的 ADC1 缓冲区。请检查 Stream0 的 PAR、M0AR 和传输方向。")
                .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(model.modules.filter { $0.enabled && $0.kind.lesson?.isAnalog == true }) { module in
            if let config = module.lesson {
                AnalogInputCard(model: model, module: module, config: config).panelCard()
            }
        }
    }
}
