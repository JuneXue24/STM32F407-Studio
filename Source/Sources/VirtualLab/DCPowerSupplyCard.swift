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
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("斜坡速率 (mV/ms，0=立即)").font(.caption)
                    TextField("0", value: $config.rampRateMVPerMS, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("欠压阈值 (mV)").font(.caption)
                    TextField("9000", value: $config.underVoltageThresholdMV, format: .number.grouping(.never))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("绑定供电域网络").font(.caption)
                    TextField("VM_RAIL", text: $config.boundNetName)
                }
            }
            Picker("恢复上电策略", selection: $config.recoveryPolicy) {
                ForEach(PowerSupplyRecoveryPolicy.allCases) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            .pickerStyle(.segmented)
            Toggle("上电默认开启输出", isOn: $config.outputEnabled)
            Toggle("过流保护锁存 (OCP，关闭时为恒流限流 CC)", isOn: $config.ocpEnabled)
            Text("按网络绑定供电域（默认 VM_RAIL），明确标记受掉电影响外设；未接入供电模型的 MCU 不自动声称发生欠压复位。")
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
    @StudioState private var rampDraft: Double = 0
    @StudioState private var showDomainDetails = false
    @StudioState private var domainEngine: VirtualPowerSupplyEngine?
    @StudioState private var domainState: VirtualPowerSupplyState?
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

    private func ensureDomainEngine() -> VirtualPowerSupplyEngine {
        if let existing = domainEngine { return existing }
        let engine = VirtualPowerSupplyEngine(config: config)
        let net = config.boundNetName
        for item in model.project.modules where item.enabled {
            if item.kind == .dcGearedMotor, let motor = item.dcMotor {
                engine.attachBranch(PowerDomainBranch(
                    id: "motor-\(item.id.uuidString.prefix(8))",
                    name: item.name,
                    netName: net,
                    kind: .motorDriver,
                    connected: true,
                    affectedByPowerLoss: true,
                    motorConfig: motor,
                    volatileState: ["driver": "active"]
                ))
            } else if item.kind == .ina219 || item.kind == .ina180 || item.kind == .voltageDivider {
                engine.attachBranch(PowerDomainBranch(
                    id: "sensor-\(item.id.uuidString.prefix(8))",
                    name: item.name,
                    netName: net,
                    kind: .analogSensor,
                    connected: true,
                    affectedByPowerLoss: true,
                    staticLoadMA: 15,
                    persistentState: ["cal": "saved"],
                    volatileState: ["sample": "live"]
                ))
            }
        }
        engine.attachBranch(PowerDomainBranch(
            id: "mcu-main",
            name: "STM32F407 MCU",
            netName: net,
            kind: .mcuCore,
            connected: true,
            affectedByPowerLoss: false,
            powerModelAttached: false
        ))
        domainEngine = engine
        domainState = engine.state()
        return engine
    }

    var body: some View {
        let mode = snapshot?.mode ?? domainState?.mode ?? (config.outputEnabled ? .cv : .off)
        let vAct = snapshot?.actualVoltageText ?? String(format: "%.2f V", Double(domainState?.actualVoltageMV ?? config.setVoltageMV) / 1000.0)
        let iAct = snapshot?.actualCurrentText ?? String(format: "%.3f A", Double(domainState?.actualCurrentMA ?? 0) / 1000.0)
        let pText = snapshot?.powerText ?? String(format: "%.2f W", Double(domainState?.powerMW ?? 0) / 1000.0)
        let eText = snapshot?.energyText ?? String(format: "%.1f mWh", Double(domainState?.energyDeciMWh ?? 0) / 10.0)
        let outOn = snapshot?.outputEnabled ?? domainState?.outputEnabled ?? config.outputEnabled
        let ocpOn = snapshot?.ocpEnabled ?? domainState?.ocpEnabled ?? config.ocpEnabled
        let uvActive = domainState?.underVoltageActive ?? false
        let isRamping = domainState?.isRamping ?? false

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(mode.shortBadge)
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(badgeColor(mode).opacity(0.16), in: Capsule())
                    .foregroundStyle(badgeColor(mode))
                Text(config.boundNetName)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.blue.opacity(0.12), in: Capsule())
                    .foregroundStyle(.blue)
                if uvActive {
                    Text("UVLO")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.yellow.opacity(0.22), in: Capsule())
                        .foregroundStyle(.orange)
                }
                if isRamping {
                    Text("RAMP")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.purple.opacity(0.16), in: Capsule())
                        .foregroundStyle(.purple)
                }
                Text(vAct).font(.headline.monospacedDigit())
                Text(iAct).font(.headline.monospacedDigit()).foregroundStyle(mode == .cc || mode == .ocp ? .orange : .primary)
                Text(pText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(outOn ? "关闭输出" : "开启输出") {
                    let eng = ensureDomainEngine()
                    eng.setOutputEnabled(!outOn)
                    domainState = eng.state()
                    if model.available {
                        model.boardAction({ try $0.dcPowerSupplySetOutput(module.id, enabled: !outOn) }) { refresh() }
                    }
                }
                .controlSize(.small)
                .disabled(model.busy)
            }

            if mode == .ocp {
                HStack {
                    Text("已触发过流保护锁存 (OCP)，输出已切断（恢复策略：\(config.recoveryPolicy.title)）。")
                        .font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("解除 OCP") {
                        let eng = ensureDomainEngine()
                        eng.clearOCPAndRecover()
                        domainState = eng.state()
                        if model.available {
                            model.boardAction({ try $0.dcPowerSupplyClearOCP(module.id) }) { refresh() }
                        }
                    }
                    .controlSize(.small)
                    .disabled(model.busy)
                }
            }

            if domainState?.pendingManualRecovery == true {
                HStack {
                    Text("按「需手动确认后上电」策略保持关闭，请确认负载安全后再恢复输出。")
                        .font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("确认上电") {
                        let eng = ensureDomainEngine()
                        eng.confirmManualPowerOn()
                        domainState = eng.state()
                    }
                    .controlSize(.small)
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
                        let eng = ensureDomainEngine()
                        try? eng.setVoltage(millivolts: mv, rampRateMVPerMS: Int(rampDraft.rounded()))
                        domainState = eng.state()
                        if model.available {
                            model.boardAction({ try $0.dcPowerSupplySetVoltage(module.id, millivolts: mv) }) { refresh() }
                        }
                    }
                })
                .disabled(model.busy)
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
                        let eng = ensureDomainEngine()
                        try? eng.setCurrentLimit(milliamps: ma)
                        domainState = eng.state()
                        if model.available {
                            model.boardAction({ try $0.dcPowerSupplySetCurrentLimit(module.id, milliamps: ma) }) { refresh() }
                        }
                    }
                })
                .disabled(model.busy)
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
                        let eng = ensureDomainEngine()
                        try? eng.setBenchLoad(milliamps: ma)
                        domainState = eng.state()
                        if model.available {
                            model.boardAction({ try $0.dcPowerSupplySetBenchLoad(module.id, milliamps: ma) }) { refresh() }
                        }
                    }
                })
                .disabled(model.busy)
            }

            HStack(spacing: 12) {
                Text("电机电流 \(snapshot?.motorCurrentMA ?? domainState?.motorCurrentMA ?? 0) mA")
                Text("峰值 \(snapshot?.peakCurrentMA ?? domainState?.peakCurrentMA ?? 0) mA / \(String(format: "%.2f W", Double(snapshot?.peakPowerMW ?? domainState?.peakPowerMW ?? 0) / 1000.0))")
                Spacer()
                Text("累计 \(eText)")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Toggle("OCP 保护", isOn: Binding(
                    get: { ocpOn },
                    set: { val in
                        let eng = ensureDomainEngine()
                        eng.setOCPEnabled(val)
                        domainState = eng.state()
                        if model.available {
                            model.boardAction({ try $0.dcPowerSupplySetOCP(module.id, enabled: val) }) { refresh() }
                        }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .disabled(model.busy)
                Spacer()
                Button(showDomainDetails ? "收起供电域" : "供电域与日志") {
                    _ = ensureDomainEngine()
                    showDomainDetails.toggle()
                }
                .controlSize(.small)
                Button("+500ms") {
                    let eng = ensureDomainEngine()
                    eng.advance(byMS: 500)
                    domainState = eng.state()
                    if model.available {
                        model.boardAction({ try $0.dcPowerSupplyStep(module.id, milliseconds: 500) }) { refresh() }
                    }
                }
                .controlSize(.small)
                .disabled(model.busy)
                Button("刷新") { refresh() }
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                Button("复位") {
                    domainEngine = nil
                    _ = ensureDomainEngine()
                    if model.available {
                        model.boardAction({ try $0.dcPowerSupplyReset(module.id) }) { refresh() }
                    }
                }
                .controlSize(.small)
                .disabled(model.busy)
            }

            if showDomainDetails, let state = domainState {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("供电域「\(state.boundNetName)」支路（恢复策略：\(state.recoveryPolicy.title) · 欠压阈值 \(state.underVoltageThresholdMV) mV）")
                        .font(.caption.bold())
                    ForEach(state.branches) { branch in
                        HStack(spacing: 6) {
                            Text(branch.name).font(.caption)
                            Text(branch.affectedByPowerLoss ? "受掉电影响" : "不受掉电影响")
                                .font(.caption2)
                                .foregroundStyle(branch.affectedByPowerLoss ? .orange : .secondary)
                            if branch.kind == .mcuCore {
                                Text(branch.mcuResetClaim.title)
                                    .font(.caption2)
                                    .foregroundStyle(branch.powerModelAttached ? .red : .secondary)
                            } else if let rpm = branch.motorRPM {
                                Text(String(format: "%.0f RPM · %d mA", rpm, branch.currentMA))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(branch.connected ? "断开支路" : "接通支路") {
                                let eng = ensureDomainEngine()
                                eng.setBranchConnected(id: branch.id, connected: !branch.connected)
                                domainState = eng.state()
                            }
                            .controlSize(.mini)
                        }
                    }

                    if !state.recentLogs.isEmpty {
                        Text("最近斜坡 / 欠压 / 过流与开关记录").font(.caption.bold()).padding(.top, 2)
                        ForEach(state.recentLogs.suffix(5).reversed()) { entry in
                            HStack(spacing: 6) {
                                Text(entry.kind.badge)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                Text(entry.summary).font(.caption2).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            if !initialized {
                voltageDraft = Double(config.setVoltageMV)
                limitDraft = Double(config.currentLimitMA)
                benchLoadDraft = Double(config.benchLoadMA)
                rampDraft = Double(config.rampRateMVPerMS)
                _ = ensureDomainEngine()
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
