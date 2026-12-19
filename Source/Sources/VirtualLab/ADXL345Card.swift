import LabCore
import SwiftUI

struct ADXL345Fields: View {
    @Binding var config: ADXL345Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("I²C 地址")
                Picker("I²C 地址", selection: $config.address) {
                    Text("0x53 (ALT=LOW)").tag(0x53)
                    Text("0x1D (ALT=HIGH)").tag(0x1D)
                }.labelsHidden()
            }
            Text("J11   PB10 / SCL   PB11 / SDA（可与 TMP102、INA219 等共享 I²C2 总线）")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Text("量程")
                Picker("量程", selection: $config.range) {
                    ForEach(ADXL345Range.allCases) { r in
                        Text(r.title).tag(r)
                    }
                }.pickerStyle(.segmented).labelsHidden()
            }
            Toggle("全分辨率模式（FULL_RES = 1，固定 3.9 mg/LSB）", isOn: $config.fullResolution)
            HStack {
                Text("FIFO 模式")
                Picker("FIFO 模式", selection: $config.fifoMode) {
                    ForEach(ADXL345FIFOMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }.labelsHidden()
            }
            Stepper("FIFO 水位阈值（Watermark）：\(config.watermark) / 32", value: $config.watermark, in: 1...31)
            HStack {
                Text("初始 Z 轴（mg）")
                TextField("1000", value: $config.azMG, format: .number.grouping(.never)).frame(width: 72)
                Spacer()
                Button("水平 +1g") { config.axMG = 0; config.ayMG = 0; config.azMG = 1000 }.controlSize(.mini)
                Button("倒置 -1g") { config.axMG = 0; config.ayMG = 0; config.azMG = -1000 }.controlSize(.mini)
            }
            HStack {
                Text("INT1 引脚（选填）")
                TextField("PB5", text: $config.int1Pin).frame(width: 80)
            }
            Text("INT1 用于向 STM32 输出 DATA_READY / Watermark 中断，留空表示仅 I²C 轮询。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ADXL345Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: ADXL345Snapshot?
    @StudioState private var axDraft: Double
    @StudioState private var ayDraft: Double
    @StudioState private var azDraft: Double
    @StudioState private var vibAmpDraft: Double
    @StudioState private var vibFreqDraft: Int
    @StudioState private var vibAxisDraft: ADXL345VibAxis
    @StudioState private var editingAxis = false

    private var config: ADXL345Configuration {
        module.adxl345 ?? ADXL345Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.adxl345 ?? ADXL345Configuration()
        _axDraft = StudioState(initialValue: Double(c.axMG))
        _ayDraft = StudioState(initialValue: Double(c.ayMG))
        _azDraft = StudioState(initialValue: Double(c.azMG))
        _vibAmpDraft = StudioState(initialValue: Double(c.vibrationAmplitudeMG))
        _vibFreqDraft = StudioState(initialValue: c.vibrationFreqHz)
        _vibAxisDraft = StudioState(initialValue: c.vibrationAxis)
    }

    var body: some View {
        let ax = editingAxis ? Int(axDraft.rounded()) : (snapshot?.axMG ?? config.axMG)
        let ay = editingAxis ? Int(ayDraft.rounded()) : (snapshot?.ayMG ?? config.ayMG)
        let az = editingAxis ? Int(azDraft.rounded()) : (snapshot?.azMG ?? config.azMG)
        let mag = ADXL345Codec.magnitudeG(axMG: ax, ayMG: ay, azMG: az)
        let entries = snapshot?.fifoEntries ?? 0
        let wm = snapshot?.watermark ?? config.watermark

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: "X %+.2fg · Y %+.2fg · Z %+.2fg", Double(ax) / 1000.0, Double(ay) / 1000.0, Double(az) / 1000.0))
                    .font(.headline.monospacedDigit())
                Spacer()
                Button("采样 +16") { stepSamples(16) }.controlSize(.small)
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetSensor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 8) {
                Text(String(format: "|a| = %.2f g", mag))
                Text("FIFO \(entries)/32 (WM \(wm))")
                if snapshot?.watermarkReached == true {
                    Text("WM 水位")
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                if snapshot?.overrunFlag == true {
                    Text("OVR 溢出")
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.red.opacity(0.16), in: Capsule())
                        .foregroundStyle(.red)
                }
                if !config.int1Pin.isEmpty {
                    Text("INT1 \(config.int1Pin) \(snapshot?.int1High == true ? "高" : "低")")
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Text("姿态预设").font(.caption)
                Spacer()
                Button("水平") { applyPose(0, 0, 1000) }.controlSize(.mini)
                Button("侧倾 X") { applyPose(1000, 0, 0) }.controlSize(.mini)
                Button("前倾 Y") { applyPose(0, 1000, 0) }.controlSize(.mini)
                Button("自由落体") { applyPose(0, 0, 0) }.controlSize(.mini)
                Button("冲击 4g") { applyPose(0, 0, 4000) }.controlSize(.mini)
            }.disabled(!model.available || model.busy)

            VStack(alignment: .leading, spacing: 4) {
                axisSlider("X", value: $axDraft)
                axisSlider("Y", value: $ayDraft)
                axisSlider("Z", value: $azDraft)
            }.disabled(!model.available || model.busy)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("振动模拟").font(.caption.bold())
                    Spacer()
                    Picker("轴", selection: $vibAxisDraft) {
                        ForEach(ADXL345VibAxis.allCases) { a in Text(a.title).tag(a) }
                    }.labelsHidden().fixedSize()
                        .onChange(of: vibAxisDraft) { _, _ in applyVibration() }
                    Button("停止") {
                        vibAmpDraft = 0
                        applyVibration()
                    }.controlSize(.mini)
                    Button("轻振 0.5g") {
                        vibAmpDraft = 500
                        vibFreqDraft = 25
                        applyVibration()
                    }.controlSize(.mini)
                    Button("强振 2.5g") {
                        vibAmpDraft = 2500
                        vibFreqDraft = 60
                        applyVibration()
                    }.controlSize(.mini)
                }
                HStack {
                    Text(String(format: "幅值 %.2f g · %d Hz", vibAmpDraft / 1000.0, vibFreqDraft))
                        .font(.caption.monospacedDigit())
                    Slider(value: $vibAmpDraft, in: 0...4000, step: 100, onEditingChanged: { editing in
                        if !editing { applyVibration() }
                    })
                }
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                Text(String(format: "0x%02X · %@ · %@ · INT_SRC 0x%02X · 读 %d · 写 %d · 溢出 %d",
                            config.address, snap.range.title, snap.fifoMode.title,
                            snap.intSource, snap.readCount, snap.writeCount, snap.overrunCount))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                axDraft = Double(config.axMG)
                ayDraft = Double(config.ayMG)
                azDraft = Double(config.azMG)
                vibAmpDraft = Double(config.vibrationAmplitudeMG)
                vibFreqDraft = config.vibrationFreqHz
                vibAxisDraft = config.vibrationAxis
            }
        }
    }

    private func axisSlider(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption.monospaced()).frame(width: 14)
            Slider(value: value, in: -4000...4000, step: 50, onEditingChanged: { editing in
                editingAxis = editing
                if !editing {
                    applyPose(Int(axDraft.rounded()), Int(ayDraft.rounded()), Int(azDraft.rounded()))
                }
            })
            Text(String(format: "%+5d mg", Int(value.wrappedValue.rounded())))
                .font(.caption2.monospacedDigit()).frame(width: 62, alignment: .trailing)
        }
    }

    private func syncFrom(_ snap: ADXL345Snapshot) {
        snapshot = snap
        axDraft = Double(snap.axMG)
        ayDraft = Double(snap.ayMG)
        azDraft = Double(snap.azMG)
        vibAmpDraft = Double(snap.vibrationAmplitudeMG)
        vibFreqDraft = snap.vibrationFreqHz
        vibAxisDraft = snap.vibrationAxis
    }

    private func refresh() {
        model.boardAction({ try $0.adxl345Snapshot(module.id) }) { syncFrom($0) }
    }

    private func applyPose(_ ax: Int, _ ay: Int, _ az: Int) {
        axDraft = Double(ax); ayDraft = Double(ay); azDraft = Double(az)
        model.boardAction({ session in
            try session.adxl345SetAcceleration(module.id, axMG: ax, ayMG: ay, azMG: az)
            return try session.adxl345Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func applyVibration() {
        let amp = Int(vibAmpDraft.rounded()), freq = vibFreqDraft, axis = vibAxisDraft
        model.boardAction({ session in
            try session.adxl345SetVibration(module.id, amplitudeMG: amp, freqHz: freq, axis: axis)
            return try session.adxl345Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func stepSamples(_ count: Int) {
        model.boardAction({ session in
            try session.adxl345StepSamples(module.id, count: count)
            return try session.adxl345Snapshot(module.id)
        }) { syncFrom($0) }
    }

    private func resetSensor() {
        model.boardAction({ session in
            try session.adxl345Reset(module.id)
            return try session.adxl345Snapshot(module.id)
        }) { syncFrom($0) }
    }
}
