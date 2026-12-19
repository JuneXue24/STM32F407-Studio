import LabCore
import SwiftUI

struct VoltageDividerFields: View {
    @Binding var config: VoltageDividerConfiguration

    var body: some View {
        let ch = Pin(config.outputPin).flatMap(LessonConfiguration.adc1Channel).map { "ADC1_IN\($0)" } ?? "无效通道"
        let maxLinear = VoltageDividerModel.maxLinearInputMV(r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm, vrefMV: config.vrefMV)
        let rth = VoltageDividerModel.theveninImpedanceOhm(r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm)
        let ratio = VoltageDividerModel.scaleFactor(r1Ohm: config.r1Ohm, r2Ohm: config.r2Ohm)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("VOUT 引脚")
                TextField("PA1", text: $config.outputPin).frame(width: 80)
                Text(ch).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text("常用预设").font(.caption).foregroundStyle(.secondary)
                Spacer()
                ForEach(VoltageDividerPreset.allCases) { preset in
                    Button(preset.rawValue) {
                        config.r1Ohm = preset.r1Ohm
                        config.r2Ohm = preset.r2Ohm
                    }.controlSize(.mini)
                }
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("上电阻 R1（Ω）").font(.caption)
                    TextField("30000", value: $config.r1Ohm, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("下电阻 R2（Ω）").font(.caption)
                    TextField("7500", value: $config.r2Ohm, format: .number.grouping(.never))
                }
            }
            Stepper(String(format: "初始输入电压：%.2f V (%d mV)", Double(config.inputVoltageMV) / 1000.0, config.inputVoltageMV),
                    value: $config.inputVoltageMV, in: 0...100_000, step: 500)
            Stepper("ADC 参考电压 V_ref：\(config.vrefMV) mV", value: $config.vrefMV, in: 1800...3300, step: 100)
            Text(String(format: "分压倍率 %.2f× · 满量程 V_in ≤ %.2f V · 等效阻抗 R_th %@",
                        ratio, Double(maxLinear) / 1000.0, VoltageDividerModel.formatResistance(rth)))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct VoltageDividerCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: VoltageDividerSnapshot?
    @StudioState private var inputDraft: Double
    @StudioState private var r1Draft: Int
    @StudioState private var r2Draft: Int
    @StudioState private var editingVoltage = false
    @StudioState private var showResistors = false

    private var config: VoltageDividerConfiguration {
        module.voltageDivider ?? VoltageDividerConfiguration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.voltageDivider ?? VoltageDividerConfiguration()
        _inputDraft = StudioState(initialValue: Double(c.inputVoltageMV))
        _r1Draft = StudioState(initialValue: c.r1Ohm)
        _r2Draft = StudioState(initialValue: c.r2Ohm)
    }

    var body: some View {
        let activeR1 = snapshot?.r1Ohm ?? r1Draft
        let activeR2 = snapshot?.r2Ohm ?? r2Draft
        let activeVref = snapshot?.vrefMV ?? config.vrefMV
        let maxLinear = max(3300, VoltageDividerModel.maxLinearInputMV(r1Ohm: activeR1, r2Ohm: activeR2, vrefMV: activeVref))
        let sliderMax = Double(min(100_000, Int(Double(maxLinear) * 1.25)))
        let displayInMV = editingVoltage ? Int(inputDraft.rounded()) : (snapshot?.inputVoltageMV ?? config.inputVoltageMV)
        let outMV = editingVoltage
            ? VoltageDividerModel.outputMV(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2, vrefMV: activeVref)
            : (snapshot?.outputMV ?? VoltageDividerModel.outputMV(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2, vrefMV: activeVref))
        let adcRaw = editingVoltage
            ? VoltageDividerModel.adcRaw12Bit(outputMV: outMV, vrefMV: activeVref)
            : (snapshot?.adcRaw ?? VoltageDividerModel.adcRaw12Bit(outputMV: outMV, vrefMV: activeVref))
        let overVoltage = editingVoltage
            ? VoltageDividerModel.isOverVoltage(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2, vrefMV: activeVref)
            : (snapshot?.overVoltage ?? VoltageDividerModel.isOverVoltage(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2, vrefMV: activeVref))
        let curUA = editingVoltage
            ? VoltageDividerModel.dividerCurrentUA(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2)
            : (snapshot?.dividerCurrentUA ?? VoltageDividerModel.dividerCurrentUA(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2))
        let rth = snapshot?.theveninOhm ?? VoltageDividerModel.theveninImpedanceOhm(r1Ohm: activeR1, r2Ohm: activeR2)
        let powerMW = VoltageDividerModel.totalPowerMW(inputVoltageMV: displayInMV, r1Ohm: activeR1, r2Ohm: activeR2)
        let scale = VoltageDividerModel.scaleFactor(r1Ohm: activeR1, r2Ohm: activeR2)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: "V_in %.2f V", Double(displayInMV) / 1000.0))
                    .font(.title3.bold().monospacedDigit())
                Text(overVoltage ? "过压钳位" : "线性区")
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((overVoltage ? Color.red : Color.green).opacity(0.15), in: Capsule())
                    .foregroundStyle(overVoltage ? .red : .green)
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetDivider() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            Slider(value: $inputDraft, in: 0...sliderMax, step: 100, onEditingChanged: { editing in
                editingVoltage = editing
                if !editing {
                    applyVoltage(Int(inputDraft.rounded()))
                }
            }).disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                ForEach([0, 3300, 5000, 12000, 24000], id: \.self) { mv in
                    Button(mv == 0 ? "0V" : mv == 3300 ? "3.3V" : "\(mv / 1000)V") {
                        inputDraft = min(sliderMax, Double(mv))
                        applyVoltage(mv)
                    }.controlSize(.mini)
                }
                Spacer()
                Text(String(format: "%.2f×", scale)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 10) {
                Text("V_out \(outMV) mV")
                Text("ADC1 \(adcRaw)")
                Text("I_div \(curUA) µA")
            }.font(.caption.monospacedDigit())

            HStack(spacing: 10) {
                Text("R1 \(VoltageDividerModel.formatResistance(activeR1)) / R2 \(VoltageDividerModel.formatResistance(activeR2))")
                Text("R_th \(VoltageDividerModel.formatResistance(rth))")
                Text(String(format: "P %.2f mW", powerMW))
                if let snap = snapshot {
                    Text("更新 \(snap.updates)")
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            DisclosureGroup("在线调整分压电阻参数", isExpanded: $showResistors) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("预设比值").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(VoltageDividerPreset.allCases) { preset in
                            Button(preset.rawValue) {
                                r1Draft = preset.r1Ohm
                                r2Draft = preset.r2Ohm
                                applyResistors(r1: preset.r1Ohm, r2: preset.r2Ohm)
                            }.controlSize(.mini)
                        }
                    }
                    HStack(spacing: 8) {
                        Text("R1").font(.caption)
                        TextField("30000", value: $r1Draft, format: .number.grouping(.never)).frame(width: 82)
                        Text("R2").font(.caption)
                        TextField("7500", value: $r2Draft, format: .number.grouping(.never)).frame(width: 82)
                        Spacer()
                        Button("应用电阻") {
                            applyResistors(r1: r1Draft, r2: r2Draft)
                        }.controlSize(.small)
                    }.textFieldStyle(.roundedBorder)
                }.padding(.top, 4)
            }.font(.caption).disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                inputDraft = Double(config.inputVoltageMV)
                r1Draft = config.r1Ohm
                r2Draft = config.r2Ohm
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.voltageDividerSnapshot(module.id) }) { snap in
            snapshot = snap
            inputDraft = Double(snap.inputVoltageMV)
            r1Draft = snap.r1Ohm
            r2Draft = snap.r2Ohm
        }
    }

    private func applyVoltage(_ mv: Int) {
        model.boardAction({ session in
            try session.voltageDividerSetInputVoltage(module.id, millivolts: mv)
            return try session.voltageDividerSnapshot(module.id)
        }) { snap in
            snapshot = snap
            inputDraft = Double(snap.inputVoltageMV)
        }
    }

    private func applyResistors(r1: Int, r2: Int) {
        model.boardAction({ session in
            try session.voltageDividerSetResistors(module.id, r1Ohm: r1, r2Ohm: r2)
            return try session.voltageDividerSnapshot(module.id)
        }) { snap in
            snapshot = snap
            r1Draft = snap.r1Ohm
            r2Draft = snap.r2Ohm
        }
    }

    private func resetDivider() {
        model.boardAction({ session in
            try session.voltageDividerReset(module.id)
            return try session.voltageDividerSnapshot(module.id)
        }) { snap in
            snapshot = snap
            inputDraft = Double(snap.inputVoltageMV)
            r1Draft = snap.r1Ohm
            r2Draft = snap.r2Ohm
        }
    }
}
