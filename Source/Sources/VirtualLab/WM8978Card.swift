import LabCore
import SwiftUI

struct WM8978Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: WM8978Snapshot?
    @StudioState private var hpVol: Double = 45
    @StudioState private var spkVol: Double = 40
    @StudioState private var micGain: Double = 35
    @StudioState private var threeDDepth: Double = 0
    @StudioState private var toneFreqText = "1000"
    @StudioState private var regAddrText = "52"
    @StudioState private var regValText = "139"
    @StudioState private var regReadResult = ""
    @StudioState private var showRegisters = false
    @StudioState private var showLog = false

    private var config: WM8978Configuration { module.wm8978 ?? WM8978Configuration() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(config.codecName, systemImage: "hifispeaker.2.fill")
                    .font(.subheadline.weight(.semibold))
                Text("I²C2 0x1A · \(config.bus.shortLabel)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if let snap = snapshot {
                    Text(snap.linkedToI2S ? "已联 I²S" : "未联 I²S")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((snap.linkedToI2S ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                        .foregroundStyle(snap.linkedToI2S ? .green : .orange)
                    if snap.muted {
                        Text("静音")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.red.opacity(0.18), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
            }

            if model.available {
                if let snap = snapshot {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("耳机 / 扬声器").font(.caption2).foregroundStyle(.secondary)
                            Text("\(snap.headphoneDbText) / \(snap.speakerDbText)").font(.caption.monospaced())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("MIC 增益").font(.caption2).foregroundStyle(.secondary)
                            Text(snap.micGainDbText).font(.caption.monospaced())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("播放 / 录音帧").font(.caption2).foregroundStyle(.secondary)
                            Text("\(snap.playedFrames) / \(snap.recordedFrames)").font(.caption.monospaced())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("I²C 写次数").font(.caption2).foregroundStyle(.secondary)
                            Text("\(snap.i2cWrites)").font(.caption.monospaced())
                        }
                    }

                    HStack(spacing: 12) {
                        Text("DAC 峰值 L:\(snap.dacPeakLeft) R:\(snap.dacPeakRight)")
                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        Text("ADC 峰值 L:\(snap.adcPeakLeft) R:\(snap.adcPeakRight)")
                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("耳机音量 \(Int(hpVol)) (\(WM8978RegisterCodec.outputVolumeDb(step: Int(hpVol))) dB)")
                            .font(.caption2.monospaced())
                        Spacer()
                        Text("扬声器 \(Int(spkVol)) (\(WM8978RegisterCodec.outputVolumeDb(step: Int(spkVol))) dB)")
                            .font(.caption2.monospaced())
                    }
                    HStack(spacing: 8) {
                        Slider(value: $hpVol, in: 0...63, step: 1) { editing in
                            if !editing { applyVolumes(muted: snapshot?.muted ?? config.muted) }
                        }
                        Slider(value: $spkVol, in: 0...63, step: 1) { editing in
                            if !editing { applyVolumes(muted: snapshot?.muted ?? config.muted) }
                        }
                    }
                    HStack {
                        Text(String(format: "MIC PGA %d (%+.2f dB)", Int(micGain), WM8978RegisterCodec.micGainDb(step: Int(micGain))))
                            .font(.caption2.monospaced())
                        Spacer()
                        Text("3D 环绕 \(Int(threeDDepth))/15").font(.caption2.monospaced())
                    }
                    HStack(spacing: 8) {
                        Slider(value: $micGain, in: 0...63, step: 1) { editing in
                            if !editing { applyVolumes(muted: snapshot?.muted ?? config.muted) }
                        }
                        Slider(value: $threeDDepth, in: 0...15, step: 1) { editing in
                            if !editing { applyEffects() }
                        }
                    }
                }
                .disabled(model.busy)

                HStack(spacing: 6) {
                    TextField("Hz", text: $toneFreqText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                        .font(.caption.monospaced())
                    Button("DAC 播放 +256") {
                        let f = Int(toneFreqText) ?? 1000
                        runAction { try $0.wm8978ProcessPlayback(module.id, frames: 256, fallbackFreqHz: f) }
                    }
                    Button("ADC 录音 +256") {
                        let f = Int(toneFreqText) ?? 1000
                        runAction { try $0.wm8978CaptureAdc(module.id, frames: 256, freqHz: f) }
                    }
                    Button((snapshot?.muted ?? config.muted) ? "取消静音" : "静音") {
                        applyVolumes(muted: !(snapshot?.muted ?? config.muted))
                    }
                    Button((snapshot?.loopbackEnabled ?? config.loopbackEnabled) ? "关环回" : "开环回") {
                        let nextLoop = !(snapshot?.loopbackEnabled ?? config.loopbackEnabled)
                        let s = snapshot
                        runAction {
                            try $0.wm8978SetPaths(
                                module.id,
                                dacEnabled: s?.dacEnabled ?? config.dacEnabled,
                                adcEnabled: s?.adcEnabled ?? config.adcEnabled,
                                headphoneEnabled: s?.headphoneEnabled ?? config.headphoneEnabled,
                                speakerEnabled: s?.speakerEnabled ?? config.speakerEnabled,
                                inputSource: s?.inputSource ?? config.inputSource,
                                loopback: nextLoop
                            )
                        }
                    }
                    Spacer()
                    Button("刷新") { refresh() }
                    Button("复位") { runAction { try $0.wm8978Reset(module.id) } }
                }
                .controlSize(.small)
                .disabled(model.busy)

                DisclosureGroup("I²C 9 位寄存器 (R0–R57)", isExpanded: $showRegisters) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("R").font(.caption.monospaced())
                            TextField("0-57", text: $regAddrText).textFieldStyle(.roundedBorder).frame(width: 48)
                            Text("0x").font(.caption.monospaced())
                            TextField("HEX", text: $regValText).textFieldStyle(.roundedBorder).frame(width: 60)
                            Button("写入") {
                                if let r = Int(regAddrText), let v = UInt16(regValText, radix: 16) {
                                    runAction { try $0.wm8978WriteRegister(module.id, register: r, value: v) }
                                }
                            }
                            Button("读取") {
                                if let r = Int(regAddrText) {
                                    model.boardAction({ try $0.wm8978ReadRegister(module.id, register: r) }) { val in
                                        regReadResult = String(format: "R%d = 0x%03X", r, val)
                                    }
                                }
                            }
                            if !regReadResult.isEmpty {
                                Text(regReadResult).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                        .controlSize(.small)
                        .disabled(model.busy)

                        if let regs = snapshot?.keyRegisters, !regs.isEmpty {
                            let sorted = regs.sorted(by: { $0.key < $1.key })
                            Text(sorted.map { String(format: "R%d:%03X", $0.key, $0.value) }.joined(separator: "  "))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.caption)

                DisclosureGroup("事件日志 (\(snapshot?.events.count ?? 0))", isExpanded: $showLog) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let events = snapshot?.events, !events.isEmpty {
                            ForEach(events.suffix(8).reversed()) { ev in
                                Text("#\(ev.sequence) [\(ev.eventType)] \(ev.detail)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("暂无事件").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
            } else {
                Text("启动仿真后可实时调节耳机/扬声器音量、MIC PGA 增益、3D 环绕、DAC/ADC 录放与 9 位 I²C 寄存器。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            hpVol = Double(config.headphoneVolume)
            spkVol = Double(config.speakerVolume)
            micGain = Double(config.micGain)
            threeDDepth = Double(config.threeDDepth)
            if model.available { refresh() }
        }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil }
        }
    }

    private func applyVolumes(muted: Bool) {
        let hp = Int(hpVol), spk = Int(spkVol), mg = Int(micGain)
        runAction {
            try $0.wm8978SetVolumes(
                module.id,
                headphoneVolume: hp,
                speakerVolume: spk,
                micGain: mg,
                muted: muted
            )
        }
    }

    private func applyEffects() {
        let eq = snapshot?.eqBandDb ?? config.eqBandDb
        let depth = Int(threeDDepth)
        runAction {
            try $0.wm8978SetEffects(module.id, eqBandDb: eq, threeDDepth: depth)
        }
    }

    private func refresh() {
        model.boardAction({ try $0.wm8978Snapshot(module.id) }) { s in
            snapshot = s
            hpVol = Double(s.headphoneVolume)
            spkVol = Double(s.speakerVolume)
            micGain = Double(s.micGain)
            threeDDepth = Double(s.threeDDepth)
        }
    }

    private func runAction(_ op: @escaping (LabSession) throws -> Void) {
        model.boardAction({ session -> WM8978Snapshot in
            try op(session)
            return try session.wm8978Snapshot(module.id)
        }) { s in
            snapshot = s
            hpVol = Double(s.headphoneVolume)
            spkVol = Double(s.speakerVolume)
            micGain = Double(s.micGain)
            threeDDepth = Double(s.threeDDepth)
        }
    }
}

struct WM8978Fields: View {
    @Binding var config: WM8978Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("编解码器名称", text: $config.codecName)
            Picker("挂载 I²S 总线", selection: $config.bus) {
                ForEach(I2SBus.allCases) { bus in
                    Text(bus.title).tag(bus)
                }
            }
            HStack {
                Text("I²C2 地址")
                Spacer()
                Text("0x1A (固定，PB10/SCL · PB11/SDA)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Picker("音频帧格式", selection: $config.audioFormat) {
                ForEach(WM8978AudioFormat.allCases) { fmt in
                    Text(fmt.title).tag(fmt)
                }
            }
            Picker("采样位宽", selection: $config.wordLength) {
                ForEach(WM8978WordLength.allCases) { wl in
                    Text(wl.title).tag(wl)
                }
            }
            Picker("录音输入源", selection: $config.inputSource) {
                ForEach(WM8978InputSource.allCases) { src in
                    Text(src.title).tag(src)
                }
            }
            Toggle("启用 DAC 播放通道", isOn: $config.dacEnabled)
            Toggle("启用 ADC 录音通道", isOn: $config.adcEnabled)
            Toggle("启用耳机输出 (LOUT1/ROUT1)", isOn: $config.headphoneEnabled)
            Toggle("启用扬声器输出 (LOUT2/ROUT2)", isOn: $config.speakerEnabled)
            Toggle("启用 DAC → ADC 内部环回", isOn: $config.loopbackEnabled)
            Stepper("耳机音量：\(config.headphoneVolume) (\(WM8978RegisterCodec.outputVolumeDb(step: config.headphoneVolume)) dB)", value: $config.headphoneVolume, in: 0...63)
            Stepper("扬声器音量：\(config.speakerVolume) (\(WM8978RegisterCodec.outputVolumeDb(step: config.speakerVolume)) dB)", value: $config.speakerVolume, in: 0...63)
            Stepper(String(format: "MIC PGA 增益：%d (%+.2f dB)", config.micGain, WM8978RegisterCodec.micGainDb(step: config.micGain)), value: $config.micGain, in: 0...63)
            Stepper("3D 环绕深度：\(config.threeDDepth)/15", value: $config.threeDDepth, in: 0...15)
        }
    }
}
