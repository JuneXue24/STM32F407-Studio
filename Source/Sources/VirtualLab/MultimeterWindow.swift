import SwiftUI
import LabCore

struct MultimeterWindow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var instrument: InstrumentModel

    @StudioState private var mode: DMMMeasurementMode = .dcVoltage
    @StudioState private var redNodeID: String = "3V3"
    @StudioState private var blackNodeID: String = "GND"
    @StudioState private var rangePreset: RangePreset = .auto
    @StudioState private var rmsCoupling: DMMRMSCoupling = .totalACDC
    @StudioState private var rmsSourceID: Int = TraceSource.pins.first?.id ?? 0
    @StudioState private var rmsBlackConnected: Bool = true
    @StudioState private var rmsInverted: Bool = false
    @StudioState private var passivePoweredOff: Bool = false

    private enum RangePreset: String, CaseIterable, Identifiable {
        case auto = "自动量程"
        case low = "低量程"
        case mid = "中量程"
        case high = "高量程"
        var id: String { rawValue }

        func range(for mode: DMMMeasurementMode) -> DMMRange {
            switch self {
            case .auto: return .auto
            case .low:
                switch mode {
                case .dcVoltage, .rmsVoltage: return .manual(maxMagnitude: 2.0)
                case .dcCurrent: return .manual(maxMagnitude: 0.2)
                case .resistance: return .manual(maxMagnitude: 2_000)
                }
            case .mid:
                switch mode {
                case .dcVoltage, .rmsVoltage: return .manual(maxMagnitude: 20.0)
                case .dcCurrent: return .manual(maxMagnitude: 2.0)
                case .resistance: return .manual(maxMagnitude: 20_000)
                }
            case .high:
                switch mode {
                case .dcVoltage, .rmsVoltage: return .manual(maxMagnitude: 60.0)
                case .dcCurrent: return .manual(maxMagnitude: 10.0)
                case .resistance: return .manual(maxMagnitude: 200_000)
                }
            }
        }
    }

    private var circuitContext: DMMCircuitContext {
        var ctx = DMMCircuitContext()
        ctx.addReferenceNode(id: "GND", label: "板载 GND", voltageVolts: 0.0, sourceDescription: "STM32F407 公共参考地")
        ctx.addReferenceNode(id: "3V3", label: "板载 3V3", voltageVolts: 3.3, sourceDescription: "板载 3.3 V 逻辑电源轨")
        ctx.addFloatingNode(id: "FLOAT", label: "悬空测试点 (NC)", sourceDescription: "未连接/高阻悬空节点")

        for (index, item) in model.modules.enumerated() where item.enabled {
            let tag = index == 0 ? "" : "_\(index + 1)"
            if item.kind == .dcPowerSupply, let cfg = item.dcPowerSupply {
                ctx.addDCPowerSupply(prefix: "PSU\(tag)", label: item.name, config: cfg)
            } else if item.kind == .voltageDivider, let cfg = item.voltageDivider {
                ctx.addVoltageDivider(prefix: "VDIV\(tag)", label: item.name, config: cfg, powered: !passivePoweredOff)
            } else if item.kind == .ina219, let cfg = item.ina219 {
                ctx.addINA219(prefix: "INA219\(tag)", label: item.name, config: cfg, powered: !passivePoweredOff)
            } else if item.kind == .ina180, let cfg = item.ina180 {
                let outMV = INA180Model.outputMV(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm, gain: cfg.gain, vrefMV: cfg.vrefMV)
                let snap = INA180Snapshot(
                    currentMA: cfg.currentMA,
                    gain: cfg.gain,
                    shuntMilliOhm: cfg.shuntMilliOhm,
                    vrefMV: cfg.vrefMV,
                    shuntUV: INA180Model.shuntMicrovolts(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm),
                    outputMV: outMV,
                    adcRaw: INA180Model.adcRaw12Bit(outputMV: outMV, vrefMV: cfg.vrefMV),
                    saturated: INA180Model.isSaturated(currentMA: cfg.currentMA, shuntMilliOhm: cfg.shuntMilliOhm, gain: cfg.gain, vrefMV: cfg.vrefMV),
                    updates: 0
                )
                ctx.addINA180(prefix: "INA180\(tag)", label: item.name, snapshot: snap, powered: !passivePoweredOff)
            }
        }
        return ctx
    }

    private var selectableNodes: [(id: String, label: String)] {
        var result: [(id: String, label: String)] = [("", "未连接 (悬空)")]
        var seen = Set<String>([""])
        for n in circuitContext.nodes where seen.insert(n.id).inserted {
            result.append((n.id, "\(n.label) (\(n.id))"))
        }
        for b in circuitContext.currentBranches {
            if seen.insert(b.positiveNodeID).inserted {
                result.append((b.positiveNodeID, "\(b.label) 正端 (\(b.positiveNodeID))"))
            }
            if seen.insert(b.negativeNodeID).inserted {
                result.append((b.negativeNodeID, "\(b.label) 负端 (\(b.negativeNodeID))"))
            }
        }
        return result
    }

    private var currentReading: DMMReading {
        let probes = DMMProbePair(
            redNodeID: redNodeID.isEmpty ? nil : redNodeID,
            blackNodeID: blackNodeID.isEmpty ? nil : blackNodeID
        )
        let activeRange = rangePreset.range(for: mode)
        switch mode {
        case .dcVoltage:
            return DigitalMultimeter.measureDCVoltage(in: circuitContext, probes: probes, range: activeRange)
        case .dcCurrent:
            return DigitalMultimeter.measureDCCurrent(in: circuitContext, probes: probes, range: activeRange)
        case .resistance:
            return DigitalMultimeter.measureResistance(in: circuitContext, probes: probes, range: activeRange)
        case .rmsVoltage:
            let src = instrument.shownSources.first(where: { $0.id == rmsSourceID })
                ?? instrument.shownSources.first
                ?? TraceSource.pins[0]
            return DigitalMultimeter.measureRMSVoltage(
                source: src,
                frame: instrument.analysisFrame,
                window: instrument.lockedMeasurementWindow,
                coupling: rmsCoupling,
                range: activeRange,
                probeAttenuation: instrument.probeAttenuation(for: src),
                blackReferenceConnected: rmsBlackConnected,
                invertedPolarity: rmsInverted
            )
        }
    }

    var body: some View {
        let reading = currentReading
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("虚拟数字万用表", systemImage: "gauge.with.dots.needle.33percent").font(.title2.bold())
                Spacer()
                Button("查看仪器") { model.select(.instruments) }
            }
            Text("仅测量模型提供的直流电压、明确电流支路、断电无源电阻网络与已知采样窗口 RMS；无可解电路时绝不默认显示 0 Ω 或 0 A。")
                .font(.caption).foregroundStyle(.secondary)

            // 主读数显示屏
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(reading.formattedValue)
                        .font(.system(size: 34, weight: .bold, design: .monospaced))
                        .foregroundStyle(reading.status.isValid ? Color.primary : Color.orange)
                        .textSelection(.enabled)
                    Spacer()
                    Text(reading.status.badge)
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (reading.status.isValid ? Color.green : Color.orange).opacity(0.16),
                            in: Capsule()
                        )
                }
                HStack {
                    Text("挡位：\(mode.title) · 量程：\(reading.range.label(for: mode))")
                    Spacer()
                    if !reading.sourceSummary.isEmpty {
                        Text(reading.sourceSummary)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                if !reading.status.isValid {
                    Text(reading.status.detail)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let mean = reading.signedMeanVolts, let vpp = reading.peakToPeakVolts {
                    Text(String(format: "窗口均值 %@ · 峰峰值 %.3f V",
                                DMMFormatter.formatSigned(mean, unit: "V", includePositiveSign: true),
                                vpp))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .panelCard()

            // 挡位与量程控制
            HStack {
                Picker("挡位", selection: $mode) {
                    ForEach(DMMMeasurementMode.allCases) { item in
                        Text(item.shortLabel).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Picker("量程", selection: $rangePreset) {
                    ForEach(RangePreset.allCases) { preset in
                        Text("\(preset.rawValue) (\(preset.range(for: mode).label(for: mode)))").tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 175)
            }

            // 探头配置区
            if mode == .rmsVoltage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("采样通道", selection: $rmsSourceID) {
                            ForEach(instrument.shownSources.isEmpty ? Array(TraceSource.pins.prefix(4)) : instrument.shownSources) { src in
                                Text(src.name).tag(src.id)
                            }
                        }
                        Picker("耦合", selection: $rmsCoupling) {
                            ForEach(DMMRMSCoupling.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                    }
                    HStack {
                        Toggle("黑表笔接参考地 (COM)", isOn: $rmsBlackConnected)
                        Spacer()
                        Button("交换红/黑表笔") { rmsInverted.toggle() }
                    }
                }
                .panelCard()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker("红表笔 (+)", selection: $redNodeID) {
                            ForEach(selectableNodes, id: \.id) { node in
                                Text(node.label).tag(node.id)
                            }
                        }
                    }
                    HStack {
                        Picker("黑表笔 (COM)", selection: $blackNodeID) {
                            ForEach(selectableNodes, id: \.id) { node in
                                Text(node.label).tag(node.id)
                            }
                        }
                    }
                    HStack {
                        Button("交换红/黑表笔") {
                            let tmp = redNodeID
                            redNodeID = blackNodeID
                            blackNodeID = tmp
                        }
                        if mode == .resistance {
                            Spacer()
                            Toggle("断电测量无源网络", isOn: $passivePoweredOff)
                        }
                        if mode == .dcCurrent, let firstBranch = circuitContext.currentBranches.first {
                            Spacer()
                            Button("接入 \(firstBranch.label)") {
                                redNodeID = firstBranch.positiveNodeID
                                blackNodeID = firstBranch.negativeNodeID
                            }
                        }
                    }
                }
                .panelCard()
            }

            Spacer(minLength: 0)
            Text("提示：在「我的模块」接入可调直流电源、电压分压模块、INA219 或 INA180 后，此处将自动列出对应的节点、电流支路与无源电阻网络。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 500, minHeight: 440, alignment: .topLeading)
        .background { StudioBackdrop() }
    }
}
