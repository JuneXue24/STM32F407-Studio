import LabCore
import SwiftUI

struct CANFields: View {
    @Binding var config: CANConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("CAN 控制器", selection: Binding(
                get: { config.controller },
                set: { next in
                    config.controller = next
                    if let pair = CANConfiguration.legalPinPairs(for: next).first {
                        config.txPin = pair.tx
                        config.rxPin = pair.rx
                    }
                }
            )) {
                Text("CAN1 (0x40006400)").tag(1)
                Text("CAN2 (0x40006800)").tag(2)
            }.pickerStyle(.segmented)

            Picker("收发器芯片", selection: $config.chip) {
                ForEach(CANTransceiverChip.allCases) { chip in
                    Text(chip.title).tag(chip)
                }
            }.pickerStyle(.segmented)

            let pairs = CANConfiguration.legalPinPairs(for: config.controller)
            Picker("AF9 复用引脚 (TX/RX)", selection: Binding(
                get: { "\(config.txPin)/\(config.rxPin)" },
                set: { selected in
                    let parts = selected.split(separator: "/")
                    if parts.count == 2 {
                        config.txPin = String(parts[0])
                        config.rxPin = String(parts[1])
                    }
                }
            )) {
                ForEach(pairs, id: \.tx) { pair in
                    Text("\(pair.tx) / \(pair.rx)").tag("\(pair.tx)/\(pair.rx)")
                }
            }

            HStack {
                Text("虚拟总线")
                TextField("CAN-Bus-1", text: $config.busName)
            }

            Picker("标称波特率", selection: $config.bitrateKbps) {
                ForEach(CANConfiguration.standardBitrates, id: \.self) { rate in
                    Text("\(rate) kbps").tag(rate)
                }
            }

            Picker("收发器模式", selection: $config.mode) {
                ForEach(CANTransceiverMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }.pickerStyle(.segmented)

            Toggle("接入 120 Ω 总线终端电阻", isOn: $config.terminationEnabled)
            Text("同名的虚拟 CAN 总线可同时连接 CAN1 与 CAN2，实现双路互通或外部注入测试。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct CANCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: CANControllerSnapshot?
    @StudioState private var mode: CANTransceiverMode
    @StudioState private var idHex = "123"
    @StudioState private var isExtended = false
    @StudioState private var isRemote = false
    @StudioState private var dataHex = "11 22 33 44"
    @StudioState private var showFrames = false

    init(model: LabModel, module: ModuleSpec) {
        self.model = model
        self.module = module
        _mode = StudioState(initialValue: (module.can ?? CANConfiguration()).mode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(snapshot?.stateTitle ?? "未加载固件").font(.subheadline.bold())
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetCAN() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 12) {
                    Text("TX \(snap.txCount)")
                    Text("RX \(snap.rxCount)")
                    Text("过滤 \(snap.filteredOut)").foregroundStyle(.secondary)
                    Text("FIFO0 \(snap.fifo0Count)/3")
                    Text("FIFO1 \(snap.fifo1Count)/3")
                }.font(.caption.monospacedDigit())

                if snap.droppedTx > 0 || snap.droppedRx > 0 || snap.overruns > 0 {
                    HStack(spacing: 10) {
                        if snap.droppedTx > 0 { Text("发送屏蔽 \(snap.droppedTx)").foregroundStyle(.orange) }
                        if snap.droppedRx > 0 { Text("接收屏蔽 \(snap.droppedRx)").foregroundStyle(.orange) }
                        if snap.overruns > 0 { Text("FIFO 溢出 \(snap.overruns)").foregroundStyle(.red) }
                    }.font(.caption.monospacedDigit())
                }
            } else {
                Text(model.available ? "点击「刷新」查看 bxCAN 控制器状态与报文" : "加载固件后可观测 CAN1/CAN2 收发与总线报文")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Picker("收发器模式", selection: $mode) {
                    ForEach(CANTransceiverMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }.labelsHidden()
                Button("切换模式") { applyMode() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            Divider()

            HStack(spacing: 6) {
                Text("ID 0x").font(.caption.monospaced())
                TextField("123", text: $idHex).frame(width: 72)
                Toggle("扩展", isOn: $isExtended).toggleStyle(.checkbox)
                Toggle("RTR", isOn: $isRemote).toggleStyle(.checkbox)
            }.disabled(!model.available || model.busy)

            HStack {
                TextField("数据 HEX（最多 8 字节）", text: $dataHex).disabled(isRemote)
                Button("总线注入") { injectFrame() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot, !snap.frames.isEmpty {
                DisclosureGroup("最近 CAN 报文（\(snap.frames.count)）", isExpanded: $showFrames) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(snap.frames.suffix(12).reversed()) { frame in
                            HStack {
                                Text(String(format: "%.2f ms", Double(frame.timeNS) / 1_000_000.0))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                Text(frame.direction).font(.caption2.bold())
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

    private func refresh() {
        model.boardAction({ try $0.canSnapshot(module.id) }) { snap in
            snapshot = snap
            mode = snap.transceiverMode
        }
    }

    private func applyMode() {
        model.boardAction({ session in
            try session.canSetMode(module.id, mode: mode)
            return try session.canSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func injectFrame() {
        do {
            guard let idVal = UInt32(idHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw LabFailure("请输入合法的十六进制 CAN ID。")
            }
            let payload = isRemote ? Data() : try LineEnding.none.decodeHex(dataHex, maximum: 8)
            model.boardAction({ session in
                try session.canInjectFrame(module.id, identifier: idVal, extended: isExtended, remote: isRemote, data: payload)
                try session.advance(milliseconds: 5)
                return try session.canSnapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func resetCAN() {
        model.boardAction({ session in
            try session.canReset(module.id)
            return try session.canSnapshot(module.id)
        }) { snapshot = $0 }
    }
}
