import LabCore
import SwiftUI

struct INA219Fields: View {
    @Binding var config: INA219Configuration

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("I²C 地址")
                Picker("I²C 地址", selection: $config.address) {
                    ForEach(INA219Configuration.legalAddresses, id: \.self) { addr in
                        Text(String(format: "0x%02X", addr)).tag(addr)
                    }
                }.labelsHidden()
            }
            Text("J11   PB10 / SCL   PB11 / SDA（可与 TMP102 等不同地址器件共享 I²C2 总线）")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
            Stepper(String(format: "初始总线电压：%.2f V（%d mV）", Double(config.busVoltageMV) / 1000.0, config.busVoltageMV),
                    value: $config.busVoltageMV, in: 0...32_000, step: 500)
            Stepper("初始双向电流：\(config.currentMA) mA", value: $config.currentMA, in: -32_000...32_000, step: 100)
            HStack(spacing: 6) {
                Text("采样电阻：\(config.shuntMilliOhm) mΩ").font(.caption.monospacedDigit())
                Spacer()
                ForEach([10, 50, 100, 200], id: \.self) { mOhm in
                    Button("\(mOhm)mΩ") { config.shuntMilliOhm = mOhm }.controlSize(.mini)
                }
            }
            Stepper(String(format: "默认校准寄存器 CAL：0x%04X（%d）", config.calibration & 0xFFFE, config.calibration & 0xFFFE),
                    value: $config.calibration, in: 0...0xFFFE, step: 256)
            Text("固件也可通过 I²C 写入 0x05 校准寄存器；默认 4096 对应 0.1 Ω 下 100 µA/LSB、2 mW/LSB。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct INA219Card: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: INA219Snapshot?
    @StudioState private var busDraftV: Double
    @StudioState private var currentDraftMA: Double
    @StudioState private var editingBus = false
    @StudioState private var editingCurrent = false
    @StudioState private var showRegisters = false

    private var config: INA219Configuration {
        module.ina219 ?? INA219Configuration()
    }

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let c = module.ina219 ?? INA219Configuration()
        _busDraftV = StudioState(initialValue: Double(c.busVoltageMV) / 1000.0)
        _currentDraftMA = StudioState(initialValue: Double(c.currentMA))
    }

    var body: some View {
        let busMV = editingBus ? Int((busDraftV * 1000.0).rounded()) : (snapshot?.busVoltageMV ?? config.busVoltageMV)
        let curMA = editingCurrent ? Int(currentDraftMA.rounded()) : (snapshot?.currentMA ?? config.currentMA)
        let shunt = snapshot?.shuntMilliOhm ?? config.shuntMilliOhm
        let powerMW = INA219Model.busPowerMW(busVoltageMV: busMV, currentMA: curMA)
        let shuntMV = INA219Model.shuntVoltageMV(currentMA: curMA, shuntMilliOhm: shunt)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(String(format: "%.2f V · %@ · %@",
                            Double(busMV) / 1000.0,
                            abs(curMA) >= 1000 ? String(format: "%.2f A", Double(curMA) / 1000.0) : "\(curMA) mA",
                            powerMW >= 1000 ? String(format: "%.2f W", powerMW / 1000.0) : String(format: "%.0f mW", powerMW)))
                    .font(.headline.monospacedDigit())
                if snapshot?.mathOverflow == true {
                    Text("OVF 溢出")
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.red.opacity(0.15), in: Capsule())
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetSensor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("总线电压 V_bus").font(.caption)
                    Spacer()
                    ForEach([(3300, "3.3V"), (5000, "5V"), (12000, "12V"), (24000, "24V")], id: \.0) { mv, label in
                        Button(label) {
                            busDraftV = Double(mv) / 1000.0
                            applyBusVoltage(mv)
                        }.controlSize(.mini)
                    }
                }
                Slider(value: $busDraftV, in: 0.0...32.0, step: 0.1, onEditingChanged: { editing in
                    editingBus = editing
                    if !editing {
                        applyBusVoltage(Int((busDraftV * 1000.0).rounded()))
                    }
                })
            }.disabled(!model.available || model.busy)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("双向负载电流 I_load").font(.caption)
                    Spacer()
                    ForEach([(-500, "-0.5A"), (0, "0"), (500, "0.5A"), (1000, "1A"), (2000, "2A")], id: \.0) { mA, label in
                        Button(label) {
                            currentDraftMA = Double(mA)
                            applyCurrent(mA)
                        }.controlSize(.mini)
                    }
                }
                Slider(value: $currentDraftMA, in: -3200.0...3200.0, step: 50.0, onEditingChanged: { editing in
                    editingCurrent = editing
                    if !editing {
                        applyCurrent(Int(currentDraftMA.rounded()))
                    }
                })
            }.disabled(!model.available || model.busy)

            HStack(spacing: 10) {
                Text(String(format: "V_shunt %.2f mV", shuntMV))
                Text("R \(shunt) mΩ")
                Text(String(format: "0x%02X", config.address))
                if let snap = snapshot {
                    Text("读 \(snap.readCount) · 写 \(snap.writeCount)")
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            if let snap = snapshot {
                DisclosureGroup("INA219 内部寄存器（0x00–0x05）", isExpanded: $showRegisters) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(String(format: "CFG 0x%04X", snap.configRegister))
                            Text(String(format: "CAL 0x%04X", snap.calibrationRegister))
                            Text(String(format: "BUS 0x%04X", snap.busRegister))
                        }
                        HStack(spacing: 10) {
                            Text("SHUNT \(snap.shuntRegister)")
                            Text("CUR \(snap.currentRegister)")
                            Text("PWR \(snap.powerRegister)")
                        }
                    }.font(.caption2.monospacedDigit()).padding(.top, 4)
                }.font(.caption)
            }
        }
        .onChange(of: model.available) { _, on in
            if !on {
                snapshot = nil
                busDraftV = Double(config.busVoltageMV) / 1000.0
                currentDraftMA = Double(config.currentMA)
            }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.ina219Snapshot(module.id) }) { snap in
            snapshot = snap
            busDraftV = Double(snap.busVoltageMV) / 1000.0
            currentDraftMA = Double(snap.currentMA)
        }
    }

    private func applyBusVoltage(_ mv: Int) {
        model.boardAction({ session in
            try session.ina219SetBusVoltage(module.id, millivolts: mv)
            return try session.ina219Snapshot(module.id)
        }) { snap in
            snapshot = snap
            busDraftV = Double(snap.busVoltageMV) / 1000.0
        }
    }

    private func applyCurrent(_ mA: Int) {
        model.boardAction({ session in
            try session.ina219SetCurrent(module.id, currentMA: mA)
            return try session.ina219Snapshot(module.id)
        }) { snap in
            snapshot = snap
            currentDraftMA = Double(snap.currentMA)
        }
    }

    private func resetSensor() {
        model.boardAction({ session in
            try session.ina219Reset(module.id)
            return try session.ina219Snapshot(module.id)
        }) { snap in
            snapshot = snap
            busDraftV = Double(snap.busVoltageMV) / 1000.0
            currentDraftMA = Double(snap.currentMA)
        }
    }
}
