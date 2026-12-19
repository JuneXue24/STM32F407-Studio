import SwiftUI
import LabCore

struct SpectrumAnalyzerFields: View {
    @Binding var config: SpectrumAnalyzerConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("仪器名称", text: $config.analyzerName)
            Picker("信号源", selection: $config.source) {
                ForEach(SpectrumSignalSource.allCases) { s in Text(s.title).tag(s) }
            }
            if config.source == .audioI2S {
                Picker("关联 I²S 总线", selection: $config.i2sBus) {
                    ForEach(I2SBus.allCases) { b in Text(b.title).tag(b) }
                }
            }
            HStack {
                Picker("FFT 点数", selection: $config.fftSize) {
                    ForEach(SpectrumFFTSize.allCases) { n in Text(n.title).tag(n) }
                }
                Picker("窗函数", selection: $config.windowFunction) {
                    ForEach(SpectrumWindowFunction.allCases) { w in Text(w.shortLabel).tag(w) }
                }
            }
            HStack {
                Text("采样率 (Hz)").font(.caption)
                TextField("48000", value: $config.sampleRateHz, format: .number.grouping(.never))
                    .frame(width: 90)
                Spacer()
                Text(String(format: "分辨率 %.2f Hz/bin", config.binResolutionHz))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                VStack(alignment: .leading) {
                    Text("主频 (Hz)").font(.caption)
                    TextField("1000", value: $config.primaryFreqHz, format: .number)
                }
                VStack(alignment: .leading) {
                    Text("次频/谐波 (Hz)").font(.caption)
                    TextField("3000", value: $config.secondaryFreqHz, format: .number)
                }
                VStack(alignment: .leading) {
                    Text("次频比例 (‰)").font(.caption)
                    TextField("250", value: $config.harmonicRatioPermille, format: .number.grouping(.never))
                }
            }
            Toggle("启用峰值保持 (Peak Hold)", isOn: $config.peakHoldEnabled)
            Text("虚拟信号分析仪器，零额外 GPIO 占用；可联动 I²S 音频流或振动加速度信号开展 FFT 频谱分析。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SpectrumAnalyzerCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: SpectrumAnalyzerSnapshot?
    @StudioState private var selectedSource: SpectrumSignalSource = .audioI2S
    @StudioState private var selectedFFTSize: SpectrumFFTSize = .n512
    @StudioState private var selectedWindow: SpectrumWindowFunction = .hann
    @StudioState private var peakHold = true
    @StudioState private var showLog = false

    private var cfg: SpectrumAnalyzerConfiguration {
        module.spectrumAnalyzer ?? SpectrumAnalyzerConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            spectrumCanvas
            metricsGrid
            topPeaksRow
            controlsRow
            if showLog, let snap = snapshot {
                logSection(snap)
            }
        }
        .disabled(!model.available || model.busy)
        .onAppear { syncDraftFromConfig() }
        .onChange(of: model.available) { _, active in
            if active { refresh() } else { snapshot = nil }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            if let snap = snapshot {
                Text(snap.source.shortLabel)
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((snap.source.isVibration ? Color.orange : Color.indigo).opacity(0.18), in: Capsule())
                Text("\(snap.fftSize.rawValue)pt · \(snap.windowFunction.shortLabel)")
                    .font(.caption.monospaced())
                Text(String(format: "%.1f Hz/bin", snap.binResolutionHz))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if snap.linkedToI2S && snap.source == .audioI2S {
                    Text("已联 \(snap.i2sBus.shortLabel)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.green.opacity(0.18), in: Capsule())
                }
            } else {
                Text(model.available ? "点击采集执行 FFT 频谱分析" : "启动仿真后自动就绪")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("刷新") { refresh() }.controlSize(.small)
        }
    }

    private var spectrumCanvas: some View {
        let bars = snapshot?.spectrumBarsDb ?? Array(repeating: -120.0, count: 64)
        let holds = snapshot?.peakHoldBarsDb ?? bars
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = max(1, geo.size.height)
                let count = max(1, bars.count)
                let step = w / CGFloat(count)
                let barW = max(1.5, step - 1.0)
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.85))
                    // Reference grid lines (-30, -60, -90 dBFS)
                    ForEach([0.25, 0.5, 0.75], id: \.self) { frac in
                        Path { p in
                            let y = h * CGFloat(frac)
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: w, y: y))
                        }
                        .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    }
                    // Spectrum bars
                    ForEach(0..<count, id: \.self) { i in
                        let norm = CGFloat(max(0.0, min(1.0, (bars[i] + 120.0) / 120.0)))
                        let barH = max(1.0, norm * (h - 6))
                        let x = CGFloat(i) * step
                        Rectangle()
                            .fill(selectedSource.isVibration ? Color.orange.opacity(0.85) : Color.cyan.opacity(0.85))
                            .frame(width: barW, height: barH)
                            .offset(x: x, y: 0)
                        if i < holds.count && peakHold {
                            let hNorm = CGFloat(max(0.0, min(1.0, (holds[i] + 120.0) / 120.0)))
                            let holdY = max(2.0, hNorm * (h - 6))
                            Rectangle()
                                .fill(Color.yellow)
                                .frame(width: barW, height: 1.5)
                                .offset(x: x, y: -(holdY - 1.5))
                        }
                    }
                }
            }
            .frame(height: 92)
            HStack {
                Text("0 Hz")
                Spacer()
                let nyquist = Double(snapshot?.sampleRateHz ?? cfg.sampleRateHz) / 2.0
                Text(String(format: "%.0f Hz", nyquist / 2.0))
                Spacer()
                Text(String(format: "%.0f Hz (Fs/2)", nyquist))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var metricsGrid: some View {
        let s = snapshot
        return HStack(spacing: 12) {
            metricTile("主峰频率", s.map { String(format: "%.1f Hz", $0.dominantFreqHz) } ?? "—")
            metricTile("峰值电平", s.map { String(format: "%.1f dB", $0.peakDb) } ?? "—")
            metricTile("THD", s.map { String(format: "%.2f%%", $0.thdPercent) } ?? "—")
            metricTile("SNR", s.map { String(format: "%.1f dB", $0.snrDb) } ?? "—")
            metricTile("频谱质心", s.map { String(format: "%.0f Hz", $0.spectralCentroidHz) } ?? "—")
        }
    }

    private func metricTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.bold().monospacedDigit())
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var topPeaksRow: some View {
        if let snap = snapshot {
            HStack(spacing: 8) {
                let labels = snap.source.isVibration ? ("低频(1-30)", "中频(30-150)", "高频(150+)") : ("低音", "中音", "高音")
                Text(String(format: "%@ %.1f dB · %@ %.1f dB · %@ %.1f dB",
                            labels.0, snap.lowBandDb, labels.1, snap.midBandDb, labels.2, snap.highBandDb))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text("帧 #\(snap.analyzedFrames)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            if !snap.topPeaks.isEmpty {
                HStack(spacing: 6) {
                    Text("Top 峰值:").font(.caption2).foregroundStyle(.secondary)
                    ForEach(snap.topPeaks.prefix(3)) { pk in
                        Text(String(format: "%.1fHz (%.1fdB)", pk.freqHz, pk.magnitudeDb))
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
    }

    private var controlsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("源", selection: $selectedSource) {
                    ForEach(SpectrumSignalSource.allCases) { s in Text(s.shortLabel).tag(s) }
                }.labelsHidden().frame(width: 110)
                .onChange(of: selectedSource) { _, next in
                    let rate = next == .vibrationAccel ? 800 : 48_000
                    model.boardAction({
                        try $0.spectrumSetSource(module.id, source: next, sampleRateHz: rate)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }

                Picker("点数", selection: $selectedFFTSize) {
                    ForEach(SpectrumFFTSize.allCases) { n in Text(n.title).tag(n) }
                }.labelsHidden().frame(width: 85)
                .onChange(of: selectedFFTSize) { _, _ in applyFFTConfig() }

                Picker("窗", selection: $selectedWindow) {
                    ForEach(SpectrumWindowFunction.allCases) { w in Text(w.shortLabel).tag(w) }
                }.labelsHidden().frame(width: 95)
                .onChange(of: selectedWindow) { _, _ in applyFFTConfig() }

                Toggle("峰值保持", isOn: $peakHold).controlSize(.small)
                    .onChange(of: peakHold) { _, _ in applyFFTConfig() }
            }

            HStack(spacing: 8) {
                Button("单帧 FFT 采集") {
                    model.boardAction({
                        try $0.spectrumAnalyzeFrame(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.buttonStyle(.borderedProminent).controlSize(.small)

                Button("音频 1k+3kHz") {
                    selectedSource = .audioI2S
                    model.boardAction({
                        try $0.spectrumSetSource(module.id, source: .audioI2S, sampleRateHz: 48_000)
                        try $0.spectrumSetTestSignal(module.id, primaryFreqHz: 1000, secondaryFreqHz: 3000, harmonicRatioPermille: 250, noiseFloorDb: -80)
                        try $0.spectrumAnalyzeFrame(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.controlSize(.small)

                Button("振动 50+150Hz") {
                    selectedSource = .vibrationAccel
                    model.boardAction({
                        try $0.spectrumSetSource(module.id, source: .vibrationAccel, sampleRateHz: 800)
                        try $0.spectrumSetTestSignal(module.id, primaryFreqHz: 50, secondaryFreqHz: 150, harmonicRatioPermille: 350, noiseFloorDb: -70)
                        try $0.spectrumAnalyzeFrame(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.controlSize(.small)

                Button("清除峰值") {
                    model.boardAction({
                        try $0.spectrumClearPeakHold(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.controlSize(.small)

                Button(showLog ? "隐藏日志" : "日志") { showLog.toggle() }.controlSize(.small)
                Button("复位") {
                    model.boardAction({
                        try $0.spectrumReset(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.controlSize(.small)
            }
        }
    }

    private func logSection(_ snap: SpectrumAnalyzerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("FFT 分析日志 (\(snap.events.count))").font(.caption.bold())
                Spacer()
                Button("清空") {
                    model.boardAction({
                        try $0.spectrumClearLog(module.id)
                        return try $0.spectrumSnapshot(module.id)
                    }) { snapshot = $0 }
                }.controlSize(.mini)
            }
            ForEach(snap.events.suffix(8).reversed()) { ev in
                Text("#\(ev.sequence) [\(ev.eventType)] \(ev.detail)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }

    private func syncDraftFromConfig() {
        selectedSource = cfg.source
        selectedFFTSize = cfg.fftSize
        selectedWindow = cfg.windowFunction
        peakHold = cfg.peakHoldEnabled
    }

    private func applyFFTConfig() {
        let size = selectedFFTSize
        let win = selectedWindow
        let hold = peakHold
        model.boardAction({
            try $0.spectrumSetFFTConfig(module.id, fftSize: size, window: win, peakHold: hold)
            return try $0.spectrumSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func refresh() {
        model.boardAction({ try $0.spectrumSnapshot(module.id) }) { snap in
            snapshot = snap
            selectedSource = snap.source
            selectedFFTSize = snap.fftSize
            selectedWindow = snap.windowFunction
            peakHold = snap.peakHoldEnabled
        }
    }
}
