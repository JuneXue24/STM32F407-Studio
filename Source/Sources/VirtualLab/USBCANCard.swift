import LabCore
import SwiftUI

struct USBCANFields: View {
    @Binding var config: USBCANConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("挂载总线")
                TextField("CAN-Bus-1", text: $config.busName)
            }

            Picker("监控波特率", selection: $config.bitrateKbps) {
                ForEach(CANConfiguration.standardBitrates, id: \.self) { rate in
                    Text("\(rate) kbps").tag(rate)
                }
            }

            Toggle("初始只听模式（禁止上位机发帧）", isOn: $config.listenOnly)
            Toggle("初始启用验收过滤器", isOn: $config.filterEnabled)

            Text("USB-CAN 需挂载到与 CAN1/CAN2 同名的虚拟总线，启动后可在卡片内实时收发报文、编辑多条 ID/掩码过滤规则并监控总线负载。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct USBCANCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: USBCANSnapshot?
    @StudioState private var listenOnly: Bool
    @StudioState private var filterEnabled: Bool
    @StudioState private var filterRules: [USBCANFilterRule]

    // 报文发送区
    @StudioState private var txIdHex = "201"
    @StudioState private var txExtended = false
    @StudioState private var txRemote = false
    @StudioState private var txDataHex = "11 22 33 44"
    @StudioState private var burstCount = 1
    @StudioState private var burstStep = 1

    // 新增过滤规则表单
    @StudioState private var newFilterIdHex = "120"
    @StudioState private var newFilterMaskHex = "7F0"
    @StudioState private var newFilterType: USBCANFilterIdType = .standard
    @StudioState private var showFilters = false
    @StudioState private var showMonitor = true
    @StudioState private var monitorQuery = ""

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        let cfg = module.usbCAN ?? USBCANConfiguration()
        _listenOnly = StudioState(initialValue: cfg.listenOnly)
        _filterEnabled = StudioState(initialValue: cfg.filterEnabled)
        _filterRules = StudioState(initialValue: cfg.filters)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(modeBadge).font(.subheadline.bold())
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("清空统计") { resetMonitor() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 11) {
                    Text("TX \(snap.txCount)")
                    Text("RX \(snap.rxCount)")
                    Text("过滤 \(snap.filteredOut)").foregroundStyle(.secondary)
                    Text("总帧 \(snap.busTotalFrames)")
                    Text("负载 \(snap.busLoadText)").foregroundStyle(snap.busLoadDeciPercent > 700 ? .orange : .primary)
                }.font(.caption.monospacedDigit())

                if snap.blockedTx > 0 {
                    Text("只听模式已屏蔽上位机发送 \(snap.blockedTx) 帧").font(.caption2).foregroundStyle(.orange)
                }

                if !snap.idStats.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(snap.idStats) { stat in
                                Text("\(stat.idHex) ×\(stat.count)")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Studio.accent.opacity(0.1), in: Capsule())
                            }
                        }
                    }
                }
            } else {
                Text(model.available ? "点击「刷新」查看 USB-CAN 总线负载、ID 统计与实时报文" : "加载固件后可作为上位机收发 CAN 报文并监控总线")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Toggle("只听监控（禁止发帧）", isOn: $listenOnly)
                    .onChange(of: listenOnly) { _, value in
                        guard model.available, !model.busy else { return }
                        applyListenOnly(value)
                    }
            }.font(.caption).disabled(!model.available || model.busy)

            Divider()

            // 上位机报文发送区
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("ID 0x").font(.caption.monospaced())
                    TextField("201", text: $txIdHex).frame(width: 78)
                    Toggle("扩展", isOn: $txExtended).toggleStyle(.checkbox)
                    Toggle("RTR", isOn: $txRemote).toggleStyle(.checkbox)
                }
                HStack {
                    TextField("数据 HEX（0–8 字节）", text: $txDataHex).disabled(txRemote)
                    Button("发送") { sendFrames(count: 1) }.controlSize(.small)
                }
                HStack(spacing: 8) {
                    Stepper("批量 \(burstCount) 帧", value: $burstCount, in: 1...16).font(.caption)
                    Stepper("ID 步进 +\(burstStep)", value: $burstStep, in: 0...16).font(.caption)
                    Button("批量发送") { sendFrames(count: burstCount) }.controlSize(.small)
                }
            }.disabled(!model.available || model.busy)

            // 验收过滤器配置区
            DisclosureGroup("验收过滤器（\(filterEnabled ? "已启用 · \(filterRules.filter(\.enabled).count) 条" : "全通")）", isExpanded: $showFilters) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("启用验收过滤（仅接收匹配规则的帧）", isOn: $filterEnabled).font(.caption)
                    ForEach(filterRules) { rule in
                        HStack {
                            Text(rule.summary).font(.caption2.monospaced())
                            Spacer()
                            Button("删除", role: .destructive) {
                                filterRules.removeAll { $0.id == rule.id }
                            }.controlSize(.mini)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("ID", text: $newFilterIdHex).frame(width: 68)
                        TextField("掩码", text: $newFilterMaskHex).frame(width: 68)
                        Picker("格式", selection: $newFilterType) {
                            ForEach(USBCANFilterIdType.allCases) { t in Text(t.title).tag(t) }
                        }.labelsHidden()
                        Button("添加") { addFilterRule() }.controlSize(.small).disabled(filterRules.count >= 8)
                    }
                    HStack {
                        Button("应用过滤规则") { applyFilters() }.controlSize(.small)
                        Button("清空规则") {
                            filterRules.removeAll()
                            filterEnabled = false
                            applyFilters()
                        }.controlSize(.small)
                    }
                }.padding(.top, 4)
            }.font(.caption).disabled(!model.available || model.busy)

            // 实时总线监控列表
            if let snap = snapshot, !snap.frames.isEmpty {
                DisclosureGroup("总线监控报文（\(snap.frames.count)）", isExpanded: $showMonitor) {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("按 ID / 来源筛选显示（如 123 或 CAN1）", text: $monitorQuery)
                            .font(.caption)
                        let visible = snap.frames.reversed().filter { frame in
                            monitorQuery.isEmpty
                                || frame.idText.localizedCaseInsensitiveContains(monitorQuery)
                                || frame.source.localizedCaseInsensitiveContains(monitorQuery)
                                || frame.direction.localizedCaseInsensitiveContains(monitorQuery)
                        }
                        ForEach(visible.prefix(16)) { frame in
                            HStack(spacing: 6) {
                                Text(String(format: "%.2fms", Double(frame.timeNS) / 1_000_000.0))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                Text(frame.direction).font(.caption2.bold())
                                Text(frame.source).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                Text(frame.idText).font(.caption2.monospaced())
                                Text("[\(frame.dlc)]").font(.caption2.monospacedDigit())
                                Text(frame.hexData).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.top, 4)
                }.font(.caption)
            }
        }
        .onChange(of: model.available) { _, on in if !on { snapshot = nil } }
    }

    private var modeBadge: String {
        guard let snap = snapshot else { return model.available ? "就绪 · 点击刷新" : "未加载固件" }
        let mode = snap.listenOnly ? "只听监控" : "正常收发"
        let filt = snap.filterEnabled ? "过滤中(\(snap.activeRuleCount))" : "全通"
        return "\(mode) · \(snap.bitrateKbps) kbps · \(filt)"
    }

    private func refresh() {
        model.boardAction({ try $0.usbCANSnapshot(module.id) }) { snap in
            snapshot = snap
            listenOnly = snap.listenOnly
            filterEnabled = snap.filterEnabled
        }
    }

    private func applyListenOnly(_ value: Bool) {
        model.boardAction({ session in
            try session.usbCANSetListenOnly(module.id, listenOnly: value)
            return try session.usbCANSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func sendFrames(count: Int) {
        do {
            guard let idVal = UInt32(txIdHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw LabFailure("请输入合法的十六进制 CAN ID。")
            }
            let payload = txRemote ? Data() : try LineEnding.none.decodeHex(txDataHex, maximum: 8)
            let step = count > 1 ? UInt32(burstStep) : 0
            model.boardAction({ session in
                try session.usbCANSendBurst(module.id, identifier: idVal, extended: txExtended, remote: txRemote, data: payload, count: count, idStep: step)
                try session.advance(milliseconds: 5)
                return try session.usbCANSnapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func addFilterRule() {
        do {
            guard let idVal = UInt32(newFilterIdHex.trimmingCharacters(in: .whitespaces), radix: 16),
                  let maskVal = UInt32(newFilterMaskHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw LabFailure("请输入合法的十六进制过滤 ID 和掩码。")
            }
            let rule = try USBCANFilterRule(enabled: true, filterId: idVal, mask: maskVal, idType: newFilterType).checked()
            filterRules.append(rule)
        } catch { model.report(error) }
    }

    private func applyFilters() {
        model.boardAction({ session in
            try session.usbCANApplyFilters(module.id, enabled: filterEnabled, rules: filterRules)
            return try session.usbCANSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func resetMonitor() {
        model.boardAction({ session in
            try session.usbCANReset(module.id)
            return try session.usbCANSnapshot(module.id)
        }) { snapshot = $0 }
    }
}
