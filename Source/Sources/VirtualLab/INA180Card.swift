import LabCore
import SwiftUI

struct INA180Fields: View {
    @Binding var config: INA180Configuration

    var body: some View {
        let ch = Pin(config.outputPin).flatMap(LessonConfiguration.adc1Channel).map { "ADC1_IN\($0)" } ?? "无效通道"
        let maxLinear = INA180Model.maxLinearCurrentMA(shuntMilliOhm: config.shuntMilliOhm, gain: config.gain, vrefMV: config.vrefMV)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("OUT 引脚")
                TextField("PA4", text: $config.outputPin).frame(width: 80)
                Text(ch).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Picker("增益型号", selection: $config.gain) {
                ForEach(INA180Gain.allCases) { g in
                    Text(g.shortLabel).tag(g)
                }
            }.pickerStyle(.segmented)
            HStack(spacing: 6) {
                Text("采样电阻 R_shunt：\(config.shuntMilliOhm) mΩ").font(.caption.monospacedDigit())
                Spacer()
                ForEach([10, 50, 100, 200], id: \.self) { mOhm in
                    Button("\(mOhm)mΩ") { config.shuntMilliOhm = mOhm }.controlSize(.mini)
                }
            }
            Stepper("初始电流：\(config.currentMA) mA", value: $config.currentMA, in: 0...50_000, step: 50)
            Stepper("参考电压 V_ref：\(config.vrefMV) mV", value: $config.vrefMV, in: 1800...3300, step: 100)
            Text(String(format: "线性满量程 I_max ≈ %.2f A（%d mA）· 超出将钳位至 V_ref", Double(maxLinear) / 1000.0, maxLinear))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct INA180Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: INA180Snapshot?
    @StudioState private var currentDraft: Double
    @StudioState private var gainDraft: INA180Gain
    @StudioState private var shuntDraft: Int
    @StudioState private var editingCurrent = false
    @StudioState private var showParams = false

    private var config: INA180Configuration {
        module.ina180 ?? INA180Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.ina180 ?? INA180Configuration()
        _currentDraft = StudioState(initialValue: Double(c.currentMA))
        _gainDraft = StudioState(initialValue: c.gain)
        _shuntDraft = StudioState(initialValue: c.shuntMilliOhm)
    }

    var body: some View {
        let activeGain = snapshot?.gain ?? gainDraft
        let activeShunt = snapshot?.shuntMilliOhm ?? shuntDraft
        let activeVref = snapshot?.vrefMV ?? config.vrefMV
        let maxLinear = max(200, INA180Model.maxLinearCurrentMA(shuntMilliOhm: activeShunt, gain: activeGain, vrefMV: activeVref))
        let sliderMax = Double(min(50_000, Int(Double(maxLinear) * 1.25)))
        let displayCurrent = editingCurrent ? Int(currentDraft.rounded()) : (snapshot?.currentMA ?? config.currentMA)
        let outMV = editingCurrent
            ? INA180Model.outputMV(currentMA: displayCurrent, shuntMilliOhm: activeShunt, gain: activeGain, vrefMV: activeVref)
            : (snapshot?.outputMV ?? INA180Model.outputMV(currentMA: displayCurrent, shuntMilliOhm: activeShunt, gain: activeGain, vrefMV: activeVref))
        let adcRaw = editingCurrent
            ? INA180Model.adcRaw12Bit(outputMV: outMV, vrefMV: activeVref)
            : (snapshot?.adcRaw ?? INA180Model.adcRaw12Bit(outputMV: outMV, vrefMV: activeVref))
        let saturated = editingCurrent
            ? INA180Model.isSaturated(currentMA: displayCurrent, shuntMilliOhm: activeShunt, gain: activeGain, vrefMV: activeVref)
            : (snapshot?.saturated ?? INA180Model.isSaturated(currentMA: displayCurrent, shuntMilliOhm: activeShunt, gain: activeGain, vrefMV: activeVref))
        let shuntMV = Double(INA180Model.shuntMicrovolts(currentMA: displayCurrent, shuntMilliOhm: activeShunt)) / 1000.0
        let powerMW = INA180Model.shuntPowerMW(currentMA: displayCurrent, shuntMilliOhm: activeShunt)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(displayCurrent >= 1000 ? String(format: "%.3f A", Double(displayCurrent) / 1000.0) : "\(displayCurrent) mA")
                    .font(.title3.bold().monospacedDigit())
                Text(saturated ? "输出饱和" : "线性区")
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((saturated ? Color.red : Color.green).opacity(0.15), in: Capsule())
                    .foregroundStyle(saturated ? .red : .green)
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetSensor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            Slider(value: $currentDraft, in: 0...sliderMax, step: 10, onEditingChanged: { editing in
                editingCurrent = editing
                if !editing {
                    applyCurrent(Int(currentDraft.rounded()))
                }
            }).disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                ForEach([0, 250, 500, 1000, 2000], id: \.self) { mA in
                    Button(mA >= 1000 ? "\(mA / 1000)A" : "\(mA)mA") {
                        currentDraft = min(sliderMax, Double(mA))
                        applyCurrent(mA)
                    }.controlSize(.mini)
                }
                Spacer()
                Text(activeGain.modelCode).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.disabled(!model.available || model.busy)

            HStack(spacing: 10) {
                Text(String(format: "V_shunt %.2f mV", shuntMV))
                Text("V_out \(outMV) mV")
                Text("ADC1 \(adcRaw)")
            }.font(.caption.monospacedDigit())

            HStack(spacing: 10) {
                Text(String(format: "P_shunt %.1f mW", powerMW))
                Text("R \(activeShunt) mΩ · \(activeGain.rawValue) V/V")
                if let snap = snapshot {
                    Text("更新 \(snap.updates)")
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            DisclosureGroup("在线切换增益与采样电阻", isExpanded: $showParams) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("增益", selection: $gainDraft) {
                        ForEach(INA180Gain.allCases) { g in Text(g.shortLabel).tag(g) }
                    }.pickerStyle(.segmented)
                    .onChange(of: gainDraft) { _, newGain in
                        guard model.available, !model.busy else { return }
                        applyGain(newGain)
                    }
                    HStack(spacing: 6) {
                        Text("R_shunt：\(shuntDraft) mΩ").font(.caption.monospacedDigit())
                        Spacer()
                        ForEach([10, 50, 100, 200], id: \.self) { mOhm in
                            Button("\(mOhm)mΩ") {
                                shuntDraft = mOhm
                                applyShunt(mOhm)
                            }.controlSize(.mini)
                        }
                    }
                }.padding(.top, 4)
            }.font(.caption).disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                currentDraft = Double(config.currentMA)
                gainDraft = config.gain
                shuntDraft = config.shuntMilliOhm
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.ina180Snapshot(module.id) }) { snap in
            snapshot = snap
            currentDraft = Double(snap.currentMA)
            gainDraft = snap.gain
            shuntDraft = snap.shuntMilliOhm
        }
    }

    private func applyCurrent(_ mA: Int) {
        model.boardAction({ session in
            try session.ina180SetCurrent(module.id, currentMA: mA)
            return try session.ina180Snapshot(module.id)
        }) { snap in
            snapshot = snap
            currentDraft = Double(snap.currentMA)
        }
    }

    private func applyGain(_ gain: INA180Gain) {
        model.boardAction({ session in
            try session.ina180SetGain(module.id, gain: gain)
            return try session.ina180Snapshot(module.id)
        }) { snap in
            snapshot = snap
            gainDraft = snap.gain
        }
    }

    private func applyShunt(_ mOhm: Int) {
        model.boardAction({ session in
            try session.ina180SetShunt(module.id, milliOhm: mOhm)
            return try session.ina180Snapshot(module.id)
        }) { snap in
            snapshot = snap
            shuntDraft = snap.shuntMilliOhm
        }
    }

    private func resetSensor() {
        model.boardAction({ session in
            try session.ina180Reset(module.id)
            return try session.ina180Snapshot(module.id)
        }) { snap in
            snapshot = snap
            currentDraft = Double(snap.currentMA)
            gainDraft = snap.gain
            shuntDraft = snap.shuntMilliOhm
        }
    }
}
