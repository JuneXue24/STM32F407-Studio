import LabCore
import SwiftUI

struct ModbusSlaveFields: View {
    @Binding var config: ModbusSlaveConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("所属 RS485 通道", selection: $config.uart) {
                Text("USART1 RS485 总线").tag(1)
                Text("USART2 RS485 总线").tag(2)
            }
            Stepper("从站地址 \(config.slaveAddress) (0x\(String(format: "%02X", config.slaveAddress)))",
                    value: $config.slaveAddress, in: 1...247)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: "初始温度 %.1f °C", Double(config.temperatureDeciC) / 10.0)).font(.caption)
                    Slider(value: Binding(
                        get: { Double(config.temperatureDeciC) },
                        set: { config.temperatureDeciC = Int($0.rounded()) }
                    ), in: -400...1250, step: 5)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: "初始湿度 %.1f %%RH", Double(config.humidityDeciRH) / 10.0)).font(.caption)
                    Slider(value: Binding(
                        get: { Double(config.humidityDeciRH) },
                        set: { config.humidityDeciRH = Int($0.rounded()) }
                    ), in: 0...1000, step: 5)
                }
            }
            Stepper("从站应答延迟 \(config.responseDelayUS) µs", value: $config.responseDelayUS, in: 100...50000, step: 100)
            Text("寄存器映射：0x0000 湿度(0.1%RH) · 0x0001 温度(0.1°C 补码) · 0x0002 地址 · 0x0003 波特率 · 0x0004/05 校准 · 0x0006–0F 用户区")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct ModbusSlaveCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: ModbusSlaveSnapshot?
    @StudioState private var tempDraft: Double
    @StudioState private var humDraft: Double
    @StudioState private var regAddress = "0006"
    @StudioState private var regValue = "0000"

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let cfg = module.modbusSlave ?? ModbusSlaveConfiguration()
        _tempDraft = StudioState(initialValue: Double(cfg.temperatureDeciC))
        _humDraft = StudioState(initialValue: Double(cfg.humidityDeciRH))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: "温度 %.1f °C", tempDraft / 10.0))
                    .font(.subheadline.bold().monospacedDigit())
                Text(String(format: "湿度 %.1f %%RH", humDraft / 10.0))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(.blue)
                Spacer()
                Button("刷新", action: refresh)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }
            Slider(value: $tempDraft, in: -400...1250, step: 5, onEditingChanged: { editing in
                if !editing { applyEnvironment() }
            }).disabled(!model.available || model.busy)
            Slider(value: $humDraft, in: 0...1000, step: 5, onEditingChanged: { editing in
                if !editing { applyEnvironment() }
            }).disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 10) {
                    Text(String(format: "地址 0x%02X", snap.slaveAddress))
                    Text("请求 \(snap.requests)")
                    Text("响应 \(snap.responses)")
                    if snap.crcErrors > 0 { Text("CRC 错 \(snap.crcErrors)").foregroundStyle(.red) }
                    if snap.exceptions > 0 { Text("异常 \(snap.exceptions)").foregroundStyle(.orange) }
                }.font(.caption.monospacedDigit())

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    ForEach(0..<min(8, snap.registers.count), id: \.self) { idx in
                        HStack {
                            Text(String(format: "0x%04X", idx)).foregroundStyle(.secondary)
                            Text(ModbusSlaveSnapshot.registerLabel(idx)).lineLimit(1)
                            Spacer()
                            Text(String(format: "0x%04X", snap.registers[idx])).bold()
                        }
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Studio.paper, in: RoundedRectangle(cornerRadius: 4))
                    }
                }

                if !snap.events.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(snap.events.suffix(4).reversed()) { ev in
                            HStack {
                                Text(String(format: "%.3f ms", Double(ev.timeNS) / 1_000_000.0))
                                    .foregroundStyle(.secondary)
                                Text(ev.summary)
                            }.font(.caption2.monospaced())
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Studio.paper, in: RoundedRectangle(cornerRadius: 6))
                }
            }

            HStack {
                Text("写寄存器").font(.caption)
                TextField("0006", text: $regAddress).frame(width: 56)
                TextField("HEX 值", text: $regValue).frame(width: 68)
                Button("写入", action: writeRegister)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }.textFieldStyle(.roundedBorder)
        }
        .onChange(of: model.available) { _, active in
            if active { refresh() } else { snapshot = nil }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.modbusSlaveSnapshot(module.id) }) { snap in
            snapshot = snap
            tempDraft = Double(snap.temperatureDeciC)
            humDraft = Double(snap.humidityDeciRH)
        }
    }

    private func applyEnvironment() {
        let t = Int(tempDraft.rounded()), h = Int(humDraft.rounded())
        model.boardAction({
            try $0.setModbusEnvironment(module.id, temperatureDeciC: t, humidityDeciRH: h)
            return try $0.modbusSlaveSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func writeRegister() {
        guard let addr = Int(regAddress.trimmingCharacters(in: .whitespaces), radix: 16),
              let val = UInt16(regValue.trimmingCharacters(in: .whitespaces), radix: 16) else {
            model.report(LabFailure("请输入十六进制寄存器地址（0000–000F）与 16 位数值。"))
            return
        }
        model.boardAction({
            try $0.setModbusRegister(module.id, address: addr, value: val)
            return try $0.modbusSlaveSnapshot(module.id)
        }) { snapshot = $0 }
    }
}
