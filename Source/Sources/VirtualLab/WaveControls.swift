import SwiftUI
import LabCore

struct WaveControls: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel
    let module: ModuleSpec
    let level: Int
    var standalone = false
    @StudioState private var draft = WaveSettings()
    @StudioState private var expanded = false

    private var active: WaveSettings? { model.waves[module.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let active {
                Label(active.description, systemImage: "waveform.path")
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
                    if standalone && draft.valid { WavePreview(settings: draft) }
                    Picker("波形", selection: $draft.shape) {
                        ForEach(WaveSettings.Shape.allCases, id: \.self) { shape in
                            Text(shape.title).tag(shape)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    voltage(draft.shape == .dc ? "电压" : "下限", $draft.low)
                    if draft.shape != .dc {
                        voltage("上限", $draft.high)
                        if draft.shape == .square {
                            HStack {
                                Text("占空比")
                                Slider(value: Binding(get: { Double(draft.duty) }, set: { draft.duty = Int($0) }),
                                       in: 1...99, step: 1)
                                Stepper("\(draft.duty)%", value: $draft.duty, in: 1...99).monospacedDigit()
                            }
                        }
                        Picker("频率", selection: $draft.hz) {
                            ForEach(WaveSettings.rates, id: \.self) { rate in
                                Text("\(rate) Hz").tag(rate)
                            }
                        }.fixedSize()
                    }
                    if !draft.valid {
                        Text("电压应为 0–3300 mV，上限须高于下限。").foregroundStyle(.orange)
                    }
                    HStack {
                        Button(active == nil ? "启用信号源" : "应用修改") { apply(draft) }
                            .buttonStyle(.glassProminent).disabled(!draft.valid || draft == active)
                        Text("仅接管 AO，DO 保持传感器状态。").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.top, 8)
            }
        }
        .controlSize(.small)
        .disabled(!model.available || model.busy)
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

    private func apply(_ settings: WaveSettings?) {
        let id = module.id, restore = level
        model.boardAction({ try $0.configureWave(id, settings: settings, restoreLevel: restore) }) {
            model.waves[id] = settings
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
