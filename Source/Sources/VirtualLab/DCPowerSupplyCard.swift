import LabCore
import SwiftUI

struct DCPowerSupplyFields: View {
    @Binding var config: DCPowerSupplyConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("快捷电源预设").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(DCPowerSupplyPreset.allCases) { preset in
                    Button(preset.rawValue) {
                        config.setVoltageMV = preset.voltageMV
                        config.currentLimitMA = preset.currentLimitMA
                    }
                    .controlSize(.small)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设定电压 (mV)").font(.caption)
                    TextField("12000", value: $config.setVoltageMV, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("限流阈值 (mA)").font(.caption)
                    TextField("2000", value: $config.currentLimitMA, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("台面负载 (mA)").font(.caption)
                    TextField("0", value: $config.benchLoadMA, format: .number.grouping(.never))
                }
            }
            Toggle("上电默认开启输出", isOn: $config.outputEnabled)
            Toggle("过流保护锁存 (OCP，关闭时为恒流限流 CC)", isOn: $config.ocpEnabled)
            Text("零额外 GPIO 占用：自动向已接入的 TB6612FNG 供电并汇总直流减速电机电流与功耗。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct DCPowerSupplyCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: DCPowerSupplySnapshot?
    @StudioState private var voltageDraft: Double = 12_000
    @StudioState private var limitDraft: Double = 2_000
    @StudioState private var benchLoadDraft: Double = 0
    @StudioState private var initialized = false

    private var config: DCPowerSupplyConfiguration {
        module.dcPowerSupply ?? DCPowerSupplyConfiguration()
    }

    private func badgeColor(_ mode: DCPowerSupplyMode) -> Color {
        switch mode {
        case .cv: return .green
        case .cc: return .orange
        case .ocp: return .red
        case .off: return .secondary
        }
    }

    var body: some View {
        let mode = snapshot?.mode ?? (config.outputEnabled ? .cv : .off)
        let vAct = snapshot?.actualVoltageText ?? String(format: "%.2f V", Double(config.setVoltageMV) / 1000.0)
        let iAct = snapshot?.actualCurrentText ?? "0.000 A"
        let pText = snapshot?.powerText ?? "0.00 W"
        let eText = snapshot?.energyText ?? "0.0 mWh"
        let outOn = snapshot?.outputEnabled ?? config.outputEnabled
        let ocpOn = snapshot?.ocpEnabled ?? config.ocpEnabled

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(mode.shortBadge)
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(badgeColor(mode).opacity(0.16), in: Capsule())
                    .foregroundStyle(badgeColor(mode))
                Text(vAct).font(.headline.monospacedDigit())
                Text(iAct).font(.headline.monospacedDigit()).foregroundStyle(mode == .cc || mode == .ocp ? .orange : .primary)
                Text(pText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(outOn ? "关闭输出" : "开启输出") {
                    model.boardAction({ try $0.dcPowerSupplySetOutput(module.id, enabled: !outOn) }) { refresh() }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            if mode == .ocp {
                HStack {
                    Text("已触发过流保护锁存 (OCP)，输出已切断。")
                        .font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("解除 OCP") {
                        model.boardAction({ try $0.dcPowerSupplyClearOCP(module.id) }) { refresh() }
                    }
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("设定电压").font(.caption)
                    Spacer()
                    Text(String(format: "%.2f V", voltageDraft / 1000.0)).font(.caption.monospacedDigit())
                }
                Slider(value: $voltageDraft, in: 0...30_000, step: 100, onEditingChanged: { editing in
                    if !editing {
                        let mv = Int(voltageDraft.rounded())
                        model.boardAction({ try $0.dcPowerSupplySetVoltage(module.id, millivolts: mv) }) { refresh() }
                    }
                })
                .disabled(!model.available || model.busy)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("限流阈值").font(.caption)
                    Spacer()
                    Text(String(format: "%.2f A", limitDraft / 1000.0)).font(.caption.monospacedDigit())
                }
                Slider(value: $limitDraft, in: 100...5_000, step: 50, onEditingChanged: { editing in
                    if !editing {
                        let ma = Int(limitDraft.rounded())
                        model.boardAction({ try $0.dcPowerSupplySetCurrentLimit(module.id, milliamps: ma) }) { refresh() }
                    }
                })
                .disabled(!model.available || model.busy)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("附加虚拟负载").font(.caption)
                    Spacer()
                    Text("\(Int(benchLoadDraft.rounded())) mA").font(.caption.monospacedDigit())
                }
                Slider(value: $benchLoadDraft, in: 0...4_000, step: 50, onEditingChanged: { editing in
                    if !editing {
                        let ma = Int(benchLoadDraft.rounded())
                        model.boardAction({ try $0.dcPowerSupplySetBenchLoad(module.id, milliamps: ma) }) { refresh() }
                    }
                })
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 12) {
                Text("电机电流 \(snapshot?.motorCurrentMA ?? 0) mA")
                Text("峰值 \(snapshot?.peakCurrentMA ?? 0) mA / \(String(format: "%.2f W", Double(snapshot?.peakPowerMW ?? 0) / 1000.0))")
                Spacer()
                Text("累计 \(eText)")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Toggle("OCP 保护", isOn: Binding(
                    get: { ocpOn },
                    set: { val in model.boardAction({ try $0.dcPowerSupplySetOCP(module.id, enabled: val) }) { refresh() } }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!model.available || model.busy)
                Spacer()
                Button("+500ms") {
                    model.boardAction({ try $0.dcPowerSupplyStep(module.id, milliseconds: 500) }) { refresh() }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
                Button("刷新") { refresh() }
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                Button("复位") {
                    model.boardAction({ try $0.dcPowerSupplyReset(module.id) }) { refresh() }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }
        }
        .onAppear {
            if !initialized {
                voltageDraft = Double(config.setVoltageMV)
                limitDraft = Double(config.currentLimitMA)
                benchLoadDraft = Double(config.benchLoadMA)
                initialized = true
            }
            if model.available { refresh() }
        }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.dcPowerSupplySnapshot(module.id) }) { snap in
            snapshot = snap
            voltageDraft = Double(snap.setVoltageMV)
            limitDraft = Double(snap.currentLimitMA)
            benchLoadDraft = Double(snap.benchLoadMA)
        }
    }
}
