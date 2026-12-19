import LabCore
import SwiftUI

struct I2SFields: View {
    @Binding var config: I2SConfiguration
    @StudioState private var addrText: String

    init(config: Binding<I2SConfiguration>) {
        _config = config
        _addrText = StudioState(initialValue: String(format: "%08X", config.wrappedValue.dmaBufferAddress))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("控制器名称").font(.caption)
                    TextField("I2S3-Audio", text: $config.controllerName)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("外设通道").font(.caption)
                    Picker("外设通道", selection: $config.bus) {
                        ForEach(I2SBus.allCases) { b in Text(b.title).tag(b) }
                    }.labelsHidden()
                        .onChange(of: config.bus) { _, next in
                            let def = next.defaultPins
                            config.wsPin = def.ws
                            config.ckPin = def.ck
                            config.sdPin = def.sd
                            config.mckPin = def.mck
                        }
                }
            }
            HStack {
                Picker("工作模式", selection: $config.mode) {
                    ForEach(I2SMode.allCases) { m in Text(m.title).tag(m) }
                }
                Picker("协议标准", selection: $config.standard) {
                    ForEach(I2SStandard.allCases) { s in Text(s.title).tag(s) }
                }
            }
            HStack {
                Picker("数据位宽", selection: $config.dataFormat) {
                    ForEach(I2SDataFormat.allCases) { f in Text(f.title).tag(f) }
                }
                Picker("采样率", selection: $config.sampleRate) {
                    ForEach(I2SSampleRate.allCases) { r in Text(r.title).tag(r) }
                }
            }
            HStack {
                Text("WS"); TextField("PA15", text: $config.wsPin)
                Text("CK"); TextField("PC10", text: $config.ckPin)
                Text("SD"); TextField("PC12", text: $config.sdPin)
            }
            HStack {
                Toggle("输出主时钟 MCK", isOn: $config.mckEnabled)
                if config.mckEnabled {
                    TextField("PC7", text: $config.mckPin).frame(width: 72)
                }
            }
            Divider()
            HStack {
                Toggle("启用 DMA 音频流", isOn: $config.dmaEnabled)
                if config.dmaEnabled {
                    Picker("DMA 模式", selection: $config.dmaMode) {
                        ForEach(I2SDMAMode.allCases) { m in Text(m.title).tag(m) }
                    }.labelsHidden()
                }
            }
            if config.dmaEnabled {
                HStack {
                    Stepper("缓冲 \(config.dmaBufferFrames) 帧", value: $config.dmaBufferFrames, in: 16...4096, step: 32)
                    Text("SRAM 0x")
                    TextField("20004000", text: $addrText)
                        .frame(width: 88)
                        .onChange(of: addrText) { _, val in
                            if let parsed = UInt32(val.trimmingCharacters(in: .whitespaces), radix: 16) {
                                config.dmaBufferAddress = parsed
                            }
                        }
                }
            }
            Toggle("仿真启动时自动开启音频流", isOn: $config.autoStart)
            let clk = I2SClockModel.computePrescaler(
                sampleRateHz: config.sampleRate.rawValue,
                channelBits: config.dataFormat.channelBits,
                mckEnabled: config.mckEnabled
            )
            Text(String(format: "%@ · BCLK %d Hz · I2SDIV=%d ODD=%d (误差 %.2f%%)",
                        config.bus.dmaTxStream, clk.bclkHz, clk.i2sdiv, clk.odd ? 1 : 0, clk.errorPercent))
                .font(.caption.monospaced()).foregroundStyle(.secondary)
        }
    }
}

struct I2SCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: I2SSnapshot?
    @StudioState private var tone: I2STestTone = .sine
    @StudioState private var freqHz = 1000
    @StudioState private var amplitudePermille = 800
    @StudioState private var searchQuery = ""

    private var config: I2SConfiguration {
        module.i2sController ?? I2SConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            controlBar
            if let snap = snapshot {
                metricsSection(snap)
                dmaAndToneSection(snap)
                logSection(snap)
            }
        }
        .onAppear { if model.available { refresh() } }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil }
        }
    }

    private var headerBar: some View {
        HStack {
            if let snap = snapshot {
                Text(snap.streaming ? "传输中 · \(snap.sampleRate / 1000)k" : "已停止")
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((snap.streaming ? Color.green : Color.secondary).opacity(0.18), in: Capsule())
                    .foregroundStyle(snap.streaming ? .green : .secondary)
                Text(String(format: "I2SCFGR 0x%04X · I2SPR 0x%04X", snap.i2scfgr, snap.i2spr))
                    .font(.caption2.monospaced())
                Spacer()
                Text("TX \(snap.txFrames) · RX \(snap.rxFrames)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("\(config.bus.shortLabel) · \(config.sampleRate.title) · \(config.dataFormat.title)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
            }
            Button("刷新") { refresh() }
                .controlSize(.small).disabled(!model.available || model.busy)
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            if snapshot?.streaming == true {
                Button("停止音频流") { runAction { try $0.i2sStop(module.id) } }.controlSize(.small)
            } else {
                Button("启动音频流") { runAction { try $0.i2sStart(module.id) } }.controlSize(.small)
            }
            Picker("采样率", selection: Binding(
                get: { I2SSampleRate(rawValue: snapshot?.sampleRate ?? config.sampleRate.rawValue) ?? config.sampleRate },
                set: { rate in runAction { try $0.i2sSetSampleRate(module.id, sampleRate: rate) } }
            )) {
                ForEach(I2SSampleRate.allCases) { r in Text(r.title).tag(r) }
            }.labelsHidden().controlSize(.small).frame(maxWidth: 110)
            Spacer()
            Button("重置") { runAction { try $0.i2sReset(module.id) } }.controlSize(.small)
        }.disabled(!model.available || model.busy)
    }

    private func metricsSection(_ snap: I2SSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(String(format: "DMA 0x%08X · %@ · HT %d / TC %d",
                            snap.dmaBufferAddress, snap.dmaHalfLabel, snap.dmaHalfCount, snap.dmaCompleteCount))
                    .font(.caption2.monospaced())
                Spacer()
                if snap.underrunCount > 0 || snap.overrunCount > 0 {
                    Text("UDR \(snap.underrunCount) · OVR \(snap.overrunCount)")
                        .font(.caption2.bold()).foregroundStyle(.red)
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "L %.1f dBFS (Peak %d)", snap.dbfsLeft, snap.peakLeft))
                        .font(.caption2.monospacedDigit())
                    ProgressView(value: Double(snap.peakLeft) / 32767.0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "R %.1f dBFS (Peak %d)", snap.dbfsRight, snap.peakRight))
                        .font(.caption2.monospacedDigit())
                    ProgressView(value: Double(snap.peakRight) / 32767.0)
                }
            }
        }
    }

    private func dmaAndToneSection(_ snap: I2SSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("测试音", selection: $tone) {
                    ForEach(I2STestTone.allCases) { t in Text(t.title).tag(t) }
                }.labelsHidden().controlSize(.small).frame(maxWidth: 96)
                Stepper("\(freqHz) Hz", value: $freqHz, in: 100...8000, step: 100).controlSize(.small)
                Stepper("\(amplitudePermille / 10)%", value: $amplitudePermille, in: 100...1000, step: 100).controlSize(.small)
            }
            HStack(spacing: 6) {
                Button("DMA TX 半缓冲") {
                    runAction { try $0.i2sTransferDMAHalf(module.id, isRx: false, tone: tone, freqHz: freqHz, amplitudePermille: amplitudePermille) }
                }
                Button("DMA RX 写入 SRAM") {
                    runAction { try $0.i2sTransferDMAHalf(module.id, isRx: true, tone: tone, freqHz: freqHz, amplitudePermille: amplitudePermille) }
                }
                Button("推入 TX 帧") {
                    runAction { try $0.i2sPushTone(module.id, tone: tone, freqHz: freqHz, frames: 128, amplitudePermille: amplitudePermille) }
                }
                Button("注入 UDR") {
                    runAction { try $0.i2sInjectFault(module.id, fault: .underrun) }
                }
            }.controlSize(.small)
        }.disabled(!model.available || model.busy)
    }

    private func logSection(_ snap: I2SSnapshot) -> some View {
        let filtered = I2SAudioCodec.filterEvents(snap.events, query: searchQuery)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("I²S / DMA 事件日志 (\(filtered.count))").font(.caption.bold())
                TextField("过滤 DMA_HT / UDR", text: $searchQuery).textFieldStyle(.roundedBorder).frame(maxWidth: 150)
                Spacer()
                Button("清空") { runAction { try $0.i2sClearLog(module.id) } }
                    .controlSize(.mini).disabled(!model.available || model.busy)
            }
            ForEach(filtered.suffix(6).reversed()) { rec in
                HStack(spacing: 6) {
                    Text("#\(rec.sequence)").font(.caption2.monospaced())
                    Text(rec.eventType).font(.caption2.bold())
                        .foregroundStyle((rec.eventType == "UDR" || rec.eventType == "OVR") ? .red : .primary)
                    if rec.frames > 0 {
                        Text("\(rec.frames) 帧").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(rec.detail).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.i2sSnapshot(module.id) }) { snapshot = $0 }
    }

    private func runAction(_ op: @escaping (LabSession) throws -> Void) {
        model.boardAction({ session -> I2SSnapshot in
            try op(session)
            return try session.i2sSnapshot(module.id)
        }) { snapshot = $0 }
    }
}
