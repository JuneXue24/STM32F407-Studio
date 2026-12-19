import LabCore
import SwiftUI

struct MotorBenchFields: View {
    @Binding var config: MotorBenchConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("关联电机通道", selection: $config.channel) {
                ForEach(DCMotorChannel.allCases) { ch in
                    Text(ch.title).tag(ch)
                }
            }
            .pickerStyle(.segmented)

            Toggle("启用实验台内置 PID 闭环调速", isOn: $config.pidEnabled)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("目标转速 (RPM)").font(.caption)
                    TextField("200", value: $config.targetRPM, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kp (‰)").font(.caption)
                    TextField("4000", value: $config.kpMilli, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ki (‰)").font(.caption)
                    TextField("8000", value: $config.kiMilli, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kd (‰)").font(.caption)
                    TextField("50", value: $config.kdMilli, format: .number.grouping(.never))
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("过流阈值 (mA)").font(.caption)
                    TextField("1800", value: $config.overcurrentThresholdMA, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("过温阈值 (0.1°C)").font(.caption)
                    TextField("750", value: $config.overtempThresholdDeciC, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("振动阈值 (mg)").font(.caption)
                    TextField("800", value: $config.vibrationThresholdMG, format: .number.grouping(.never))
                }
            }
            Toggle("触发过流/过温故障时自动切断并制动保护", isOn: $config.autoCutoffOnFault)
            Text("自动联动已接入的 TMP102（温升）、INA180/INA219（电流功率）与 ADXL345（转速与偏心振动）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct MotorBenchCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: MotorBenchSnapshot?
    @StudioState private var lastTransfer: String?
    @StudioState private var targetDraft: Double = 200
    @StudioState private var imbalanceFault = false
    @StudioState private var initialized = false

    private var config: MotorBenchConfiguration {
        module.motorBench ?? MotorBenchConfiguration()
    }

    var body: some View {
        let pidOn = snapshot?.pidEnabled ?? config.pidEnabled
        let fault = snapshot?.faultLatched ?? false
        let speedText = snapshot?.speedText ?? "0.0 / \(config.targetRPM).0 RPM"
        let tempText = snapshot?.temperatureText ?? String(format: "%.1f °C", Double(config.ambientDeciC) / 10.0)
        let vibText = "\(snapshot?.vibrationAmpMG ?? 0) mg @ \(snapshot?.vibrationFreqHz ?? 0) Hz"
        let curText = "\(snapshot?.currentMA ?? 0) mA"
        let pwmText = String(format: "%+.1f%%", Double(snapshot?.pidOutputPermille ?? 0) / 10.0)

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(fault ? "联锁保护: \(snapshot?.faultReason.title ?? "")" : (pidOn ? "PID 闭环" : "观测联动"))
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((fault ? Color.red : (pidOn ? Color.blue : Color.secondary)).opacity(0.16), in: Capsule())
                    .foregroundStyle(fault ? .red : (pidOn ? .blue : .secondary))
                Text(speedText).font(.headline.monospacedDigit())
                Spacer()
                Text("PWM \(pwmText)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text("电流 \(curText)")
                    .foregroundStyle((snapshot?.overcurrentActive ?? false) ? .red : .primary)
                Text("壳温 \(tempText)")
                    .foregroundStyle((snapshot?.overtempActive ?? false) ? .orange : .primary)
                Text("振动 \(vibText)")
                    .foregroundStyle((snapshot?.highVibrationActive ?? false) ? .purple : .primary)
                Spacer()
            }
            .font(.caption.monospacedDigit())

            if fault {
                HStack {
                    Text("已触发 \(snapshot?.faultReason.title ?? "故障") 保护锁存，电机已切入短接制动。")
                        .font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("解除保护") {
                        model.boardAction({ try $0.motorBenchClearFault(module.id) }) { refresh() }
                    }
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("PID 目标转速").font(.caption)
                    Spacer()
                    Text("\(Int(targetDraft.rounded())) RPM").font(.caption.monospacedDigit())
                }
                Slider(value: $targetDraft, in: -300...300, step: 10, onEditingChanged: { editing in
                    if !editing {
                        let rpm = Int(targetDraft.rounded())
                        model.boardAction({ try $0.motorBenchSetTargetRPM(module.id, rpm: rpm) }) { refresh() }
                    }
                })
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 8) {
                Toggle("PID 闭环", isOn: Binding(
                    get: { pidOn },
                    set: { val in model.boardAction({ try $0.motorBenchSetPIDEnabled(module.id, enabled: val) }) { refresh() } }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!model.available || model.busy)

                Toggle("机械偏心振动", isOn: Binding(
                    get: { imbalanceFault },
                    set: { val in
                        imbalanceFault = val
                        model.boardAction({ try $0.motorBenchSetImbalance(module.id, enabled: val) }) { refresh() }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(!model.available || model.busy)

                Spacer()
                Button("+500ms") {
                    model.boardAction({ try $0.motorBenchStep(module.id, milliseconds: 500) }) { refresh() }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
                Button("刷新") { refresh() }
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                Button("复位") {
                    imbalanceFault = false
                    model.boardAction({ try $0.motorBenchReset(module.id) }) { refresh() }
                }
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }
            if model.modules.contains(where: { $0.enabled && $0.kind == .canTransceiver && $0.can?.controller == 1 }),
               [ModuleKind.mqttLab, .modbusTCP].allSatisfy({ kind in
                model.modules.contains { $0.enabled && $0.kind == kind }
            }) {
                Button("同步到 CAN1、Modbus TCP 和 MQTT") {
                    lastTransfer = nil
                    model.boardAction({ try $0.publishMotorTelemetry(module.id) }) { sample in
                        snapshot = sample
                        lastTransfer = "上次同步  " + sample.speedText + " · " + sample.faultReason.title
                    }
                }
                .disabled(!model.available || model.busy)
                Text("发送到虚拟 CAN1 总线 0x321，覆盖 HR16–19，发布 stm32/telemetry/motor。")
                    .font(.caption).foregroundStyle(.secondary)
                if let lastTransfer { Text(lastTransfer).font(.caption.monospacedDigit()) }
            }
        }
        .onAppear {
            if !initialized {
                targetDraft = Double(config.targetRPM)
                initialized = true
            }
            if model.available { refresh() }
        }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil; lastTransfer = nil }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.motorBenchSnapshot(module.id) }) { snap in
            snapshot = snap
            targetDraft = snap.targetRPM
        }
    }
}
