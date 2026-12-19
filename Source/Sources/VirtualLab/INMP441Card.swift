import LabCore
import SwiftUI

struct INMP441Card: View {
    @ObservedObject var lab: LabModel
    let module: ModuleSpec

    @State private var snapshot: INMP441Snapshot?
    @State private var source: INMP441SignalSource = .sine
    @State private var splDb: Double = 94.0
    @State private var frequencyHz: Int = 1000
    @State private var secondaryFrequencyHz: Int = 2500
    @State private var digitalGainDb: Double = 0.0
    @State private var muted: Bool = false
    @State private var statusMessage: String?

    private var config: INMP441Configuration { module.inmp441 ?? INMP441Configuration() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("\(config.micName) · \(config.bus.shortLabel) [\(config.channel.shortLabel)]", systemImage: "mic.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let snap = snapshot {
                    Text(snap.muted ? "已静音" : (snap.isOverloaded ? "AOP 削波" : String(format: "%.1f dBFS", snap.dbfs)))
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((snap.muted ? Color.secondary : (snap.isOverloaded ? Color.red : Color.green)).opacity(0.18), in: Capsule())
                        .foregroundStyle(snap.muted ? .secondary : (snap.isOverloaded ? .red : .green))
                }
            }

            if let snap = snapshot {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text("采样率 \(snap.sampleRateHz) Hz")
                        Text("已采集 \(snap.capturedFrames) 帧")
                        Text(String(format: "估算 %.1f dB SPL", snap.estimatedSplDb))
                        Text("24-bit 槽字 0x\(snap.lastWordHex)")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    ProgressView(value: max(0.0, min(1.0, (snap.dbfs + 96.0) / 96.0)))
                        .tint(snap.isOverloaded ? .red : .blue)
                }
            } else {
                Text("挂载至 \(config.bus.shortLabel)（\(config.channel.title)），运行会话后可实时采集数字音频至 I²S RX。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Picker("声源", selection: $source) {
                    ForEach(INMP441SignalSource.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .onChange(of: source) { _, newValue in
                    runAction { try $0.inmp441SetSource(module.id, source: newValue) }
                }

                Button("采集 256 帧") {
                    runAction { try $0.inmp441CaptureFrames(module.id, frames: 256) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("敲击脉冲") {
                    runAction { try $0.inmp441InjectClap(module.id, frames: 128) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Toggle("静音", isOn: $muted)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: muted) { _, val in
                        runAction { try $0.inmp441SetMuted(module.id, muted: val) }
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(String(format: "声压级 %.1f dB SPL", splDb))
                        .font(.caption.monospacedDigit())
                    Spacer()
                    Text("\(frequencyHz) Hz · 增益 \(String(format: "%+.1f", digitalGainDb)) dB")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $splDb, in: 30...125, step: 1) { editing in
                    if !editing { applyAcousticParams() }
                }
                HStack(spacing: 6) {
                    ForEach([60.0, 94.0, 110.0, 122.0], id: \.self) { preset in
                        Button("\(Int(preset)) dB") {
                            splDb = preset
                            applyAcousticParams()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Spacer()
                    Button("刷新") { refresh() }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                }
            }

            if let snap = snapshot, !snap.events.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(snap.events.suffix(4)) { ev in
                        Text("#\(ev.sequence) [\(ev.eventType)] \(ev.frames > 0 ? "\(ev.frames)帧 " : "")\(ev.detail)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let msg = statusMessage {
                Text(msg).font(.caption2).foregroundStyle(.orange)
            }
        }
        .onAppear {
            source = config.source
            splDb = config.splDb
            frequencyHz = config.frequencyHz
            secondaryFrequencyHz = config.secondaryFrequencyHz
            digitalGainDb = config.digitalGainDb
            muted = config.muted
            refresh()
        }
    }

    private func applyAcousticParams() {
        runAction {
            try $0.inmp441SetAcousticParams(
                module.id,
                splDb: splDb,
                frequencyHz: frequencyHz,
                secondaryFrequencyHz: secondaryFrequencyHz,
                digitalGainDb: digitalGainDb
            )
        }
    }

    private func runAction(_ block: @escaping (LabSession) throws -> Void) {
        Task {
            do {
                if let snap = try await lab.runSession({ session in
                    try block(session)
                    return try session.inmp441Snapshot(module.id)
                }) {
                    snapshot = snap
                    statusMessage = nil
                }
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func refresh() {
        Task {
            if let snap = try? await lab.runSession({ try $0.inmp441Snapshot(module.id) }) {
                snapshot = snap
            }
        }
    }
}

struct INMP441Fields: View {
    @Binding var module: ModuleSpec

    private var binding: Binding<INMP441Configuration> {
        Binding(
            get: { module.inmp441 ?? INMP441Configuration() },
            set: { module.inmp441 = $0 }
        )
    }

    var body: some View {
        TextField("麦克风名称", text: binding.micName)
        Picker("挂载总线", selection: binding.bus) {
            ForEach(I2SBus.allCases) { b in Text(b.title).tag(b) }
        }
        Picker("声道选择 (L/R)", selection: binding.channel) {
            ForEach(INMP441Channel.allCases) { c in Text(c.title).tag(c) }
        }
        Picker("测试声源", selection: binding.source) {
            ForEach(INMP441SignalSource.allCases) { s in Text(s.title).tag(s) }
        }
        Stepper(value: binding.splDb, in: 30...125, step: 2) {
            Text(String(format: "输入声压级：%.1f dB SPL", binding.wrappedValue.splDb))
        }
        Stepper(value: binding.frequencyHz, in: 60...15000, step: 100) {
            Text("主频率：\(binding.wrappedValue.frequencyHz) Hz")
        }
        Stepper(value: binding.digitalGainDb, in: -12...24, step: 3) {
            Text(String(format: "数字增益：%+.1f dB", binding.wrappedValue.digitalGainDb))
        }
        Toggle("模拟 MEMS 本底噪声 (-87 dBFS)", isOn: binding.noiseFloorEnabled)
        Toggle("启用高通去直流滤波 (HPF)", isOn: binding.highPassEnabled)
        Toggle("初始静音", isOn: binding.muted)
    }
}
