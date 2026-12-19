import LabCore
import SwiftUI

struct TMP102Fields: View {
    @Binding var config: TMP102Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("I²C 地址")
                Picker("I²C 地址", selection: $config.address) {
                    ForEach(TMP102Configuration.legalAddresses, id: \.self) { addr in
                        Text(String(format: "0x%02X", addr)).tag(addr)
                    }
                }.labelsHidden().pickerStyle(.segmented)
            }
            Text("J11   PB10 / SCL   PB11 / SDA（支持多颗不同地址 TMP102 共总线）")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Text("ALERT 引脚（可选）")
                TextField("PE1", text: $config.alertPin)
            }
            Stepper(String(format: "初始温度：%.1f °C", Double(config.temperatureDeciC) / 10.0),
                    value: $config.temperatureDeciC, in: -550...1500, step: 5)
            Stepper(String(format: "低温恢复 T_LOW：%.1f °C", Double(config.lowThresholdDeciC) / 10.0),
                    value: $config.lowThresholdDeciC, in: -550...1495, step: 5)
            Stepper(String(format: "高温告警 T_HIGH：%.1f °C", Double(config.highThresholdDeciC) / 10.0),
                    value: $config.highThresholdDeciC, in: -545...1500, step: 5)
            Toggle("13 位扩展模式（EM=1，覆盖至 150 °C）", isOn: $config.extendedMode)
            Toggle("ALERT 高电平有效（POL=1；默认低电平有效）", isOn: $config.alertActiveHigh)
        }
    }
}

struct TMP102Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: TMP102Snapshot?
    @StudioState private var tempDraft: Double
    @StudioState private var lowDraft: Double
    @StudioState private var highDraft: Double
    @StudioState private var editingTemp = false
    @StudioState private var showThresholds = false

    private var config: TMP102Configuration {
        module.tmp102 ?? TMP102Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.tmp102 ?? TMP102Configuration()
        _tempDraft = StudioState(initialValue: Double(c.temperatureDeciC) / 10.0)
        _lowDraft = StudioState(initialValue: Double(c.lowThresholdDeciC) / 10.0)
        _highDraft = StudioState(initialValue: Double(c.highThresholdDeciC) / 10.0)
    }

    var body: some View {
        let currentDeciC = editingTemp ? Int((tempDraft * 10.0).rounded()) : (snapshot?.temperatureDeciC ?? config.temperatureDeciC)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: "%.1f °C", Double(currentDeciC) / 10.0))
                    .font(.title3.bold().monospacedDigit())
                if let snap = snapshot {
                    Text(snap.alertActive ? "告警触发" : "温度正常")
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((snap.alertActive ? Color.red : Color.green).opacity(0.15), in: Capsule())
                        .foregroundStyle(snap.alertActive ? .red : .green)
                }
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetSensor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            Slider(value: $tempDraft, in: -55.0...150.0, step: 0.5, onEditingChanged: { editing in
                editingTemp = editing
                if !editing {
                    applyTemperature(Int((tempDraft * 10.0).rounded()))
                }
            }).disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                ForEach([(-100, "-10°C"), (250, "25°C"), (450, "45°C"), (850, "85°C")], id: \.0) { deciC, label in
                    Button(label) {
                        tempDraft = Double(deciC) / 10.0
                        applyTemperature(deciC)
                    }.controlSize(.mini)
                }
                Spacer()
                Text(String(format: "0x%02X", config.address)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 10) {
                    Text(snap.thresholdText)
                    Text(snap.extendedMode ? "13-bit" : "12-bit")
                    Text(snap.interruptMode ? "中断模式" : "比较器模式")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Text(String(format: "CFG 0x%04X", snap.configRegister))
                    Text("ALERT \(snap.alertPinHigh ? "高电平" : "低电平")")
                    Text("读 \(snap.readCount) · 写 \(snap.writeCount) · 翻转 \(snap.alertTransitions)")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(model.available ? "拖动滑块或点击「刷新」观测温度寄存器与 ALERT 告警状态" : "加载固件后可经 I²C2 实时读取温度与阈值告警")
                    .font(.caption).foregroundStyle(.secondary)
            }

            DisclosureGroup("在线调整阈值（T_LOW / T_HIGH）", isExpanded: $showThresholds) {
                VStack(alignment: .leading, spacing: 6) {
                    Stepper(String(format: "T_LOW：%.1f °C", lowDraft), value: $lowDraft, in: -55.0...149.5, step: 0.5)
                    Stepper(String(format: "T_HIGH：%.1f °C", highDraft), value: $highDraft, in: -54.5...150.0, step: 0.5)
                    Button("应用阈值") {
                        applyThresholds(low: Int((lowDraft * 10.0).rounded()), high: Int((highDraft * 10.0).rounded()))
                    }.controlSize(.small)
                }.padding(.top, 4)
            }.font(.caption).disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                tempDraft = Double(config.temperatureDeciC) / 10.0
                lowDraft = Double(config.lowThresholdDeciC) / 10.0
                highDraft = Double(config.highThresholdDeciC) / 10.0
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.tmp102Snapshot(module.id) }) { snap in
            snapshot = snap
            tempDraft = Double(snap.temperatureDeciC) / 10.0
            lowDraft = Double(snap.lowThresholdDeciC) / 10.0
            highDraft = Double(snap.highThresholdDeciC) / 10.0
        }
    }

    private func applyTemperature(_ deciC: Int) {
        model.boardAction({ session in
            try session.tmp102SetTemperature(module.id, deciC: deciC)
            return try session.tmp102Snapshot(module.id)
        }) { snap in
            snapshot = snap
            tempDraft = Double(snap.temperatureDeciC) / 10.0
        }
    }

    private func applyThresholds(low: Int, high: Int) {
        model.boardAction({ session in
            try session.tmp102SetThresholds(module.id, lowDeciC: low, highDeciC: high)
            return try session.tmp102Snapshot(module.id)
        }) { snap in
            snapshot = snap
            lowDraft = Double(snap.lowThresholdDeciC) / 10.0
            highDraft = Double(snap.highThresholdDeciC) / 10.0
        }
    }

    private func resetSensor() {
        model.boardAction({ session in
            try session.tmp102Reset(module.id)
            return try session.tmp102Snapshot(module.id)
        }) { snap in
            snapshot = snap
            tempDraft = Double(snap.temperatureDeciC) / 10.0
            lowDraft = Double(snap.lowThresholdDeciC) / 10.0
            highDraft = Double(snap.highThresholdDeciC) / 10.0
        }
    }
}
