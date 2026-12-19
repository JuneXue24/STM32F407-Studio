import LabCore
import SwiftUI

struct DCMotorFields: View {
    @Binding var config: DCMotorConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("快捷预设").font(.caption)
                Spacer()
                ForEach(DCMotorPreset.allCases) { preset in
                    Button(preset == .ga25_370 ? "GA25-370" : preset == .n20_micro ? "N20" : "JGB37-520") {
                        config = preset.makeConfiguration(channel: config.channel)
                    }.controlSize(.mini)
                }
            }
            Picker("驱动通道", selection: $config.channel) {
                ForEach(DCMotorChannel.allCases) { ch in
                    Text(ch.title).tag(ch)
                }
            }.pickerStyle(.segmented)
            Stepper(String(format: "额定电压：%.1f V (%d mV)", Double(config.ratedVoltageMV) / 1000.0, config.ratedVoltageMV),
                    value: $config.ratedVoltageMV, in: 3_000...24_000, step: 1_000)
            Stepper("空载输出转速：\(config.noLoadRPM) RPM · 减速比 \(config.gearRatio):1",
                    value: $config.noLoadRPM, in: 20...2_000, step: 10)
            Stepper("齿轮减速比：\(config.gearRatio):1", value: $config.gearRatio, in: 1...500, step: 5)
            Stepper(String(format: "电枢内阻：%.1f Ω（堵转 %.2f A）",
                           Double(config.armatureResistanceMilliOhm) / 1000.0,
                           Double(DCMotorModel.stallCurrentMA(ratedVoltageMV: config.ratedVoltageMV, armatureResistanceMilliOhm: config.armatureResistanceMilliOhm)) / 1000.0),
                    value: $config.armatureResistanceMilliOhm, in: 500...20_000, step: 500)
            Stepper("堵转扭矩：\(config.stallTorqueMilliNm) mN·m", value: $config.stallTorqueMilliNm, in: 50...5_000, step: 50)
            Stepper("惯性时间常数 τ_m：\(config.timeConstantMS) ms", value: $config.timeConstantMS, in: 20...2_000, step: 20)
            Stepper("初始机械负载：\(config.loadTorqueMilliNm) mN·m", value: $config.loadTorqueMilliNm, in: 0...5_000, step: 25)
            Text("需先接入已启用的 TB6612FNG 电机驱动器；同一驱动器可分别在通道 A 与通道 B 各挂载 1 台电机。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DCMotorCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: DCMotorSnapshot?
    @StudioState private var loadDraft: Double
    @StudioState private var stalledDraft: Bool

    private var config: DCMotorConfiguration {
        module.dcMotor ?? DCMotorConfiguration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.dcMotor ?? DCMotorConfiguration()
        _loadDraft = StudioState(initialValue: Double(c.loadTorqueMilliNm))
        _stalledDraft = StudioState(initialValue: c.stalled)
    }

    var body: some View {
        let phase = snapshot?.phase ?? (stalledDraft ? .stalled : .idle)
        let rpmText = snapshot?.outputRPMText ?? "+0.0 RPM"
        let rotorRPM = snapshot?.rotorRPM ?? 0
        let currentText = snapshot?.currentText ?? "+0 mA"
        let peakText = snapshot?.peakInrushText ?? "0 mA"
        let appV = Double(snapshot?.appliedMV ?? 0) / 1000.0
        let emfV = Double(snapshot?.backEmfMV ?? 0) / 1000.0
        let pElec = Double(snapshot?.electricalPowerMW ?? 0) / 1000.0
        let pMech = Double(snapshot?.mechanicalPowerMW ?? 0) / 1000.0
        let phaseColor: Color = phase == .running ? .green : phase == .starting ? .blue : phase == .braking ? .orange : phase == .stalled ? .red : .secondary

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(rpmText).font(.title3.bold().monospacedDigit())
                Text(phase.title)
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(phaseColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(phaseColor)
                Spacer()
                Button("+100ms") { stepMotor(100) }.controlSize(.small)
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetMotor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 10) {
                Text("转子 \(rotorRPM) RPM")
                Text("电流 \(currentText)")
                Text("启动峰值 \(peakText)")
                Spacer()
                Text(snapshot?.revolutionsText ?? "+0.00 圈").foregroundStyle(.secondary)
            }.font(.caption.monospacedDigit())

            HStack(spacing: 10) {
                Text(String(format: "端压 %+.2f V", appV))
                Text(String(format: "反电动势 %+.2f V", emfV))
                Text(String(format: "电功 %.2f W / 机械 %.2f W", pElec, pMech))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("外部负载扭矩：\(Int(loadDraft.rounded())) mN·m").font(.caption.monospacedDigit())
                    Spacer()
                    ForEach([0, 50, 200, config.stallTorqueMilliNm], id: \.self) { val in
                        Button(val == 0 ? "空载" : val == config.stallTorqueMilliNm ? "满载" : "\(val)") {
                            loadDraft = Double(val)
                            applyLoad(val)
                        }.controlSize(.mini)
                    }
                }
                Slider(value: $loadDraft, in: 0...Double(max(500, config.stallTorqueMilliNm)), step: 10) { editing in
                    if !editing { applyLoad(Int(loadDraft.rounded())) }
                }
            }.disabled(!model.available || model.busy)

            HStack {
                Toggle("机械卡死 / 堵转故障", isOn: Binding(
                    get: { stalledDraft },
                    set: { newVal in
                        stalledDraft = newVal
                        applyStalled(newVal)
                    }
                )).font(.caption)
                Spacer()
                if let snap = snapshot {
                    Text("驱动 \(snap.driverMode.shortLabel) · 更新 \(snap.updates)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }.disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                loadDraft = Double(config.loadTorqueMilliNm)
                stalledDraft = config.stalled
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.dcMotorSnapshot(module.id) }) { snap in
            snapshot = snap
            loadDraft = Double(snap.loadTorqueMilliNm)
            stalledDraft = snap.stalled
        }
    }

    private func applyLoad(_ load: Int) {
        model.boardAction({ session in
            try session.dcMotorSetLoad(module.id, loadTorqueMilliNm: load)
            return try session.dcMotorSnapshot(module.id)
        }) { snap in
            snapshot = snap
            loadDraft = Double(snap.loadTorqueMilliNm)
        }
    }

    private func applyStalled(_ value: Bool) {
        model.boardAction({ session in
            try session.dcMotorSetStalled(module.id, stalled: value)
            return try session.dcMotorSnapshot(module.id)
        }) { snap in
            snapshot = snap
            stalledDraft = snap.stalled
        }
    }

    private func stepMotor(_ ms: Int) {
        model.boardAction({ session in
            try session.dcMotorStep(module.id, milliseconds: ms)
            return try session.dcMotorSnapshot(module.id)
        }) { snap in
            snapshot = snap
        }
    }

    private func resetMotor() {
        model.boardAction({ session in
            try session.dcMotorReset(module.id)
            return try session.dcMotorSnapshot(module.id)
        }) { snap in
            snapshot = snap
            loadDraft = Double(snap.loadTorqueMilliNm)
            stalledDraft = snap.stalled
        }
    }
}
