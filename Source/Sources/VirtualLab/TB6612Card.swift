import LabCore
import SwiftUI

struct TB6612Fields: View {
    @Binding var config: TB6612Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Stepper(String(format: "电机供电电压 VM：%.1f V (%d mV)", Double(config.supplyMV) / 1000.0, config.supplyMV),
                    value: $config.supplyMV, in: 2_500...15_000, step: 500)
            HStack(spacing: 6) {
                Text("通道 A").font(.caption.bold())
                TextField("PWMA", text: $config.pwmaPin).frame(width: 64)
                TextField("AIN1", text: $config.ain1Pin).frame(width: 64)
                TextField("AIN2", text: $config.ain2Pin).frame(width: 64)
            }
            HStack(spacing: 6) {
                Text("通道 B").font(.caption.bold())
                TextField("PWMB", text: $config.pwmbPin).frame(width: 64)
                TextField("BIN1", text: $config.bin1Pin).frame(width: 64)
                TextField("BIN2", text: $config.bin2Pin).frame(width: 64)
            }
            HStack {
                Text("STBY 引脚（留空常使能）").font(.caption)
                TextField("PA8", text: $config.stbyPin).frame(width: 72)
                Spacer()
                Text("限流 \(config.currentLimitMA) mA").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Stepper("单路额定电流限值：\(config.currentLimitMA) mA", value: $config.currentLimitMA, in: 500...3_200, step: 100)
            Text("默认 PWMA/PWMB 接 PD12/PD13（TIM4_CH1/CH2），支持硬件定时器 PWM 与 GPIO 控制。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TB6612Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: TB6612Snapshot?
    @StudioState private var supplyDraft: Double
    @StudioState private var dutyADraft: Double = 500
    @StudioState private var dutyBDraft: Double = 500
    @StudioState private var showManual = false

    private var config: TB6612Configuration {
        module.tb6612 ?? TB6612Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.tb6612 ?? TB6612Configuration()
        _supplyDraft = StudioState(initialValue: Double(c.supplyMV))
    }

    var body: some View {
        let vmMV = snapshot?.supplyMV ?? Int(supplyDraft.rounded())
        let stbyOn = snapshot?.standbyActive ?? true
        let chA = snapshot?.channelA ?? TB6612ChannelSnapshot(mode: .stop, dutyPermille: 0, pwmFreqHz: 0, effectiveMV: 0, overridden: false)
        let chB = snapshot?.channelB ?? TB6612ChannelSnapshot(mode: .stop, dutyPermille: 0, pwmFreqHz: 0, effectiveMV: 0, overridden: false)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: "VM %.1f V", Double(vmMV) / 1000.0))
                    .font(.title3.bold().monospacedDigit())
                Text(stbyOn ? "STBY 使能" : "STBY 待机")
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((stbyOn ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                    .foregroundStyle(stbyOn ? .green : .orange)
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetDriver() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            channelRow(label: "通道 A", snap: chA)
            channelRow(label: "通道 B", snap: chB)

            HStack(spacing: 6) {
                Text("VM 快捷").font(.caption).foregroundStyle(.secondary)
                ForEach([5000, 7400, 12000, 15000], id: \.self) { mv in
                    Button(mv == 7400 ? "7.4V" : "\(mv / 1000)V") {
                        supplyDraft = Double(mv)
                        applySupply(mv)
                    }.controlSize(.mini)
                }
                Spacer()
                if let snap = snapshot {
                    Text("更新 \(snap.updates)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }.disabled(!model.available || model.busy)

            DisclosureGroup("手动测试控制（覆盖 MCU 信号）", isExpanded: $showManual) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("STBY").font(.caption.bold())
                        Button("跟随 MCU") { applyStandby(-1) }.controlSize(.mini)
                        Button("强制使能") { applyStandby(1) }.controlSize(.mini)
                        Button("强制待机") { applyStandby(0) }.controlSize(.mini)
                    }
                    manualChannelControls(label: "通道 A", channel: 0, duty: $dutyADraft)
                    manualChannelControls(label: "通道 B", channel: 1, duty: $dutyBDraft)
                }.padding(.top, 4)
            }.font(.caption).disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                supplyDraft = Double(config.supplyMV)
            }
        }
    }

    private func channelRow(label: String, snap: TB6612ChannelSnapshot) -> some View {
        let color: Color = snap.mode == .cw ? .green : snap.mode == .ccw ? .blue : snap.mode == .brake ? .red : .secondary
        return HStack(spacing: 8) {
            Text(label).font(.caption.bold())
            Text(snap.mode.shortLabel)
                .font(.caption2.bold())
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(color.opacity(0.15), in: Capsule())
                .foregroundStyle(color)
            Text("PWM \(snap.dutyPercentText)")
            Text(snap.effectiveVoltageText)
            if snap.pwmFreqHz > 0 {
                Text("\(snap.pwmFreqHz) Hz").foregroundStyle(.secondary)
            }
            Spacer()
            Text(snap.overridden ? "手动" : "MCU").font(.caption2).foregroundStyle(.secondary)
        }.font(.caption.monospacedDigit())
    }

    private func manualChannelControls(label: String, channel: Int, duty: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("\(label) \(Int((duty.wrappedValue / 10.0).rounded()))%").font(.caption.monospacedDigit())
                Spacer()
                Button("正转") { applyOverride(channel: channel, mode: "cw", duty: Int(duty.wrappedValue)) }.controlSize(.mini)
                Button("反转") { applyOverride(channel: channel, mode: "ccw", duty: Int(duty.wrappedValue)) }.controlSize(.mini)
                Button("制动") { applyOverride(channel: channel, mode: "brake", duty: 0) }.controlSize(.mini)
                Button("停止") { applyOverride(channel: channel, mode: "stop", duty: 0) }.controlSize(.mini)
                Button("自动") { applyOverride(channel: channel, mode: "auto", duty: 0) }.controlSize(.mini)
            }
            Slider(value: duty, in: 0...1000, step: 50)
        }
    }

    private func refresh() {
        model.boardAction({ try $0.tb6612Snapshot(module.id) }) { snap in
            snapshot = snap
            supplyDraft = Double(snap.supplyMV)
        }
    }

    private func applySupply(_ mv: Int) {
        model.boardAction({ session in
            try session.tb6612SetSupply(module.id, millivolts: mv)
            return try session.tb6612Snapshot(module.id)
        }) { snap in
            snapshot = snap
            supplyDraft = Double(snap.supplyMV)
        }
    }

    private func applyStandby(_ state: Int) {
        model.boardAction({ session in
            try session.tb6612SetStandbyOverride(module.id, state: state)
            return try session.tb6612Snapshot(module.id)
        }) { snap in
            snapshot = snap
        }
    }

    private func applyOverride(channel: Int, mode: String, duty: Int) {
        model.boardAction({ session in
            try session.tb6612SetChannelOverride(module.id, channel: channel, mode: mode, dutyPermille: duty)
            return try session.tb6612Snapshot(module.id)
        }) { snap in
            snapshot = snap
        }
    }

    private func resetDriver() {
        model.boardAction({ session in
            try session.tb6612Reset(module.id)
            return try session.tb6612Snapshot(module.id)
        }) { snap in
            snapshot = snap
            supplyDraft = Double(snap.supplyMV)
        }
    }
}
