import SwiftUI
import UniformTypeIdentifiers
import LabCore

struct WaveControls: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel
    let module: ModuleSpec
    let level: Int
    var standalone = false
    @StudioState private var draft = WaveSettings()
    @StudioState private var expanded = false
    @StudioState private var phaseDegrees: Double = 0
    @StudioState private var sweepEnabled = false
    @StudioState private var sweepMode: GeneratorSweepMode = .linear
    @StudioState private var sweepStartHz: Double = 10
    @StudioState private var sweepEndHz: Double = 500
    @StudioState private var sweepDurationMS: Double = 100
    @StudioState private var sweepRepeat = true
    @StudioState private var burstEnabled = false
    @StudioState private var burstCycles = 4
    @StudioState private var csvWaveform: GeneratorCSVWaveform?
    @StudioState private var csvLoop = false
    @StudioState private var csvError: String?
    @StudioState private var importingCSV = false
    @StudioState private var activeSummary: String?

    private var active: WaveSettings? { model.waves[module.id] }

    private var usesExtendedMode: Bool {
        csvWaveform != nil || sweepEnabled || burstEnabled || abs(phaseDegrees) > 0.01
    }

    private var currentSpec: GeneratorAnalogSpec {
        var spec = GeneratorAnalogSpec(legacy: draft, phaseDegrees: phaseDegrees)
        if let csv = csvWaveform {
            spec.csv = GeneratorCSVWaveform(
                domain: .analog,
                points: csv.points,
                interpolate: csv.interpolate,
                loop: csvLoop,
                sourceName: csv.sourceName
            )
        } else {
            if sweepEnabled && draft.shape != .dc {
                spec.sweep = GeneratorSweepSpec(
                    startHz: sweepStartHz,
                    endHz: sweepEndHz,
                    durationNS: Int64(max(1, sweepDurationMS) * 1_000_000.0),
                    mode: sweepMode,
                    repeatSweep: sweepRepeat
                )
            }
            if burstEnabled && !sweepEnabled && draft.shape != .dc {
                spec.burst = GeneratorAnalogBurstSpec(
                    cycles: burstCycles,
                    idleMillivolts: draft.low,
                    repeatCount: 1,
                    interBurstGapNS: 0
                )
            }
        }
        return spec
    }

    private var specValidationError: String? {
        do {
            try currentSpec.validate(limits: .default)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let active {
                Label(activeSummary ?? active.description, systemImage: "waveform.path")
                    .foregroundStyle(Studio.accent).font(.callout.monospacedDigit())
                HStack {
                    Button("恢复传感器") { apply(nil) }
                    Button("示波器采集") { capture(active) }
                        .disabled(instrument.collecting || instrument.busy)
                        .help("将示波器设为当前单通道，自动调节时基并开始采集。已有采集请先停止。")
                }
            }
            DisclosureGroup(active == nil ? "模拟信号源" : "调整信号", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 9) {
                    if standalone && specValidationError == nil {
                        WavePreview(settings: draft, extendedSpec: usesExtendedMode ? currentSpec : nil)
                    }
                    if let csv = csvWaveform {
                        HStack {
                            Label("CSV：\(csv.sourceName)（\(csv.points.count) 点）", systemImage: "tablecells")
                                .font(.caption.monospacedDigit())
                            Spacer()
                            Toggle("循环", isOn: $csvLoop).toggleStyle(.checkbox)
                            Button("清除 CSV") { csvWaveform = nil; csvError = nil }
                        }
                    } else {
                        Picker("波形", selection: $draft.shape) {
                            ForEach(WaveSettings.Shape.allCases, id: \.self) { shape in
                                Text(shape.title).tag(shape)
                            }
                        }.pickerStyle(.segmented).labelsHidden()
                        voltage(draft.shape == .dc ? "电压" : "下限", $draft.low)
                        if draft.shape != .dc {
                            voltage("上限", $draft.high)
                            HStack {
                                Text("偏置 \((draft.low + draft.high) / 2) mV · 峰峰值 \(max(0, draft.high - draft.low)) mV")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            if draft.shape == .square {
                                HStack {
                                    Text("占空比")
                                    Slider(value: Binding(get: { Double(draft.duty) }, set: { draft.duty = Int($0) }),
                                           in: 1...99, step: 1)
                                    Stepper("\(draft.duty)%", value: $draft.duty, in: 1...99).monospacedDigit()
                                }
                            }
                            HStack {
                                Text("相位")
                                Slider(value: $phaseDegrees, in: 0...360, step: 15)
                                Text("\(Int(phaseDegrees))°").frame(width: 38, alignment: .trailing).monospacedDigit()
                            }
                            if !sweepEnabled {
                                Picker("频率", selection: $draft.hz) {
                                    ForEach(WaveSettings.rates, id: \.self) { rate in
                                        Text("\(rate) Hz").tag(rate)
                                    }
                                }.fixedSize()
                            }
                            Toggle("扫频模式", isOn: $sweepEnabled).toggleStyle(.checkbox)
                            if sweepEnabled {
                                HStack(spacing: 8) {
                                    Picker("方式", selection: $sweepMode) {
                                        ForEach(GeneratorSweepMode.allCases, id: \.self) { m in
                                            Text(m.title).tag(m)
                                        }
                                    }.fixedSize()
                                    TextField("起始", value: $sweepStartHz, format: .number).frame(width: 55)
                                    Text("→")
                                    TextField("终止", value: $sweepEndHz, format: .number).frame(width: 55)
                                    Text("Hz")
                                    TextField("时长", value: $sweepDurationMS, format: .number).frame(width: 50)
                                    Text("ms")
                                    Toggle("循环", isOn: $sweepRepeat).toggleStyle(.checkbox)
                                }
                            } else {
                                HStack {
                                    Toggle("突发序列", isOn: $burstEnabled).toggleStyle(.checkbox)
                                    if burstEnabled {
                                        Stepper("\(burstCycles) 周期", value: $burstCycles, in: 1...500).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                    HStack {
                        Button("导入 CSV 波形…") { importingCSV = true }
                        if let csvError {
                            Text(csvError).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    if let err = specValidationError {
                        Text(err).foregroundStyle(.orange).font(.caption)
                    }
                    HStack {
                        Button(active == nil ? "启用信号源" : "应用修改") { applyCurrent() }
                            .buttonStyle(.glassProminent)
                            .disabled(specValidationError != nil || (!usesExtendedMode && draft == active && activeSummary == nil))
                        Text("仅接管 AO，停止后恢复传感器原电平。").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.top, 8)
            }
        }
        .controlSize(.small)
        .disabled(!model.available || model.busy)
        .fileImporter(isPresented: $importingCSV, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    csvWaveform = try GeneratorCSVParser.parse(
                        text, domain: .analog, loop: csvLoop, sourceName: url.lastPathComponent
                    )
                    csvError = nil
                } catch {
                    csvError = error.localizedDescription
                }
            case .failure(let error):
                csvError = error.localizedDescription
            }
        }
        .onAppear { if let active { draft = active }; expanded = standalone }
        .onChange(of: active) { _, value in if let value { draft = value } }
    }

    private func voltage(_ title: String, _ binding: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Slider(value: Binding(get: { Double(min(3300, max(0, binding.wrappedValue))) },
                                  set: { binding.wrappedValue = Int($0) }), in: 0...3300, step: 1)
            TextField(title, value: binding, format: .number.grouping(.never)).frame(width: 55)
            Text("mV")
        }
    }

    private func applyCurrent() {
        if usesExtendedMode {
            let id = module.id, restore = level, spec = currentSpec, fallbackWave = draft
            model.boardAction({ try $0.configureExtendedAnalogGenerator(id, spec: spec, restoreLevel: restore) }) {
                model.waves[id] = fallbackWave
                activeSummary = spec.summaryDescription
                expanded = standalone
            }
        } else {
            apply(draft)
        }
    }

    private func apply(_ settings: WaveSettings?) {
        let id = module.id, restore = level
        model.boardAction({ try $0.configureWave(id, settings: settings, restoreLevel: restore) }) {
            model.waves[id] = settings
            activeSummary = nil
            expanded = standalone
        }
    }

    private func capture(_ wave: WaveSettings) {
        guard let pin = module.assignments.first?.pin, !instrument.busy, !instrument.collecting else { return }
        let source = TraceSource.analog(pin)
        var config = TraceConfig(sources: [source])
        config.windowNS = wave.shape == .dc ? 100_000_000 : ( [2, 20, 200].contains(wave.hz) ? 4_000_000_000 : 5_000_000_000 ) / Int64(wave.hz)
        config.bufferMiB = instrument.settings.scopeConfig.bufferMiB
        instrument.face = .scope
        instrument.config = config
        instrument.focus = source
        instrument.style.volts = 0.5
        instrument.style.shift = 0
        instrument.offset = 1
        instrument.scale = 0
        model.select(.instruments)
        instrument.arm(model)
    }
}
