import LabCore
import SwiftUI

struct VirtualCANNodeFields: View {
    @Binding var config: VirtualCANNodeConfiguration
    @StudioState private var txIdText: String
    @StudioState private var respondToText: String
    @StudioState private var responseIdText: String

    init(config: Binding<VirtualCANNodeConfiguration>) {
        _config = config
        let c = config.wrappedValue
        _txIdText = StudioState(initialValue: String(format: "%X", c.txId))
        _respondToText = StudioState(initialValue: String(format: "%X", c.respondToId))
        _responseIdText = StudioState(initialValue: String(format: "%X", c.responseId))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("虚拟总线")
                TextField("CAN-Bus-1", text: $config.busName)
                Text("节点名")
                TextField("Node-A", text: $config.nodeName)
            }
            HStack {
                Text("发送 ID 0x").font(.caption.monospaced())
                TextField("181", text: $txIdText).frame(width: 78)
                    .onChange(of: txIdText) { _, v in
                        if let parsed = UInt32(v.trimmingCharacters(in: .whitespaces), radix: 16) { config.txId = parsed }
                    }
                Toggle("扩展帧 (29位)", isOn: $config.extended).toggleStyle(.checkbox)
            }
            HStack {
                Text("默认载荷")
                TextField("01 02 03 04", text: $config.payloadHex)
            }
            Stepper("周期广播：\(config.periodMS == 0 ? "关闭（仅手动/应答）" : "\(config.periodMS) ms")",
                    value: $config.periodMS, in: 0...5000, step: 50)
            Toggle("启用自动应答（监听匹配 ID 后回帧）", isOn: $config.autoRespond)
            if config.autoRespond {
                HStack(spacing: 6) {
                    Text("监听 0x").font(.caption.monospaced())
                    TextField("123", text: $respondToText).frame(width: 68)
                        .onChange(of: respondToText) { _, v in
                            if let parsed = UInt32(v.trimmingCharacters(in: .whitespaces), radix: 16) { config.respondToId = parsed }
                        }
                    Text("回复 0x").font(.caption.monospaced())
                    TextField("581", text: $responseIdText).frame(width: 68)
                        .onChange(of: responseIdText) { _, v in
                            if let parsed = UInt32(v.trimmingCharacters(in: .whitespaces), radix: 16) { config.responseId = parsed }
                        }
                }
                HStack {
                    Text("应答载荷")
                    TextField("AA 55 00 01", text: $config.responseHex)
                }
            }
            Text("同一虚拟 CAN 总线可接入多个不同名称的虚拟节点，支持多节点互通、ID 仲裁竞争与错误帧 / Bus-Off 诊断。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct VirtualCANNodeCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: VirtualCANNodeSnapshot?
    @StudioState private var online = true
    @StudioState private var peerIdHex = "100"
    @StudioState private var errorType: CANErrorType = .ack
    @StudioState private var errorRepeat = 1
    @StudioState private var showEvents = false

    private var config: VirtualCANNodeConfiguration {
        module.canNode ?? VirtualCANNodeConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(statusTitle).font(.subheadline.bold())
                    .foregroundStyle(statusColor)
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("复位") { resetNode() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot {
                HStack(spacing: 11) {
                    Text("TEC \(snap.tec)")
                    Text("REC \(snap.rec)")
                    Text("TX \(snap.txCount)")
                    Text("RX \(snap.rxCount)")
                    Text("应答 \(snap.autoReplyCount)")
                }.font(.caption.monospacedDigit())

                HStack(spacing: 11) {
                    Text("仲裁胜 \(snap.arbitrationWon)").foregroundStyle(.green)
                    Text("仲裁败 \(snap.arbitrationLost)").foregroundStyle(snap.arbitrationLost > 0 ? .orange : .secondary)
                    Text("错误 \(snap.errorCount)").foregroundStyle(snap.errorCount > 0 ? .red : .secondary)
                    if snap.lastError != .none {
                        Text("末次：\(snap.lastError.title)").foregroundStyle(.secondary)
                    }
                }.font(.caption.monospacedDigit())
            } else {
                Text(model.available ? "点击「刷新」观测虚拟节点状态、仲裁结果与错误计数器" : "加载固件后可与 STM32 开展多节点通信、仲裁与错误诊断")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Toggle("节点在线", isOn: $online)
                    .onChange(of: online) { _, value in
                        guard model.available, !model.busy else { return }
                        setOnline(value)
                    }
                Spacer()
                Button("发送默认帧") { sendDefaultFrame() }.controlSize(.small)
                if snapshot?.errorState == .busOff {
                    Button("Bus-Off 恢复") { recoverBusOff() }.controlSize(.small)
                }
            }.font(.caption).disabled(!model.available || model.busy)

            Divider()

            // 仲裁竞争测试区
            HStack(spacing: 6) {
                Text("仲裁对端 0x").font(.caption.monospaced())
                TextField("100", text: $peerIdHex).frame(width: 72)
                Button("同步抢总线") { triggerContention() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            // 错误注入与诊断区
            HStack(spacing: 6) {
                Picker("错误类型", selection: $errorType) {
                    ForEach(CANErrorType.allCases.filter { $0 != .none }) { err in
                        Text(err.title).tag(err)
                    }
                }.labelsHidden()
                Stepper("×\(errorRepeat)", value: $errorRepeat, in: 1...32).font(.caption).fixedSize()
                Button("注入错误") { injectError() }.controlSize(.small)
            }.disabled(!model.available || model.busy)

            if let snap = snapshot, !snap.events.isEmpty {
                DisclosureGroup("节点事件日志（\(snap.events.count)）", isExpanded: $showEvents) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(snap.events.suffix(12).reversed()) { ev in
                            HStack(spacing: 6) {
                                Text(String(format: "%.2fms", Double(ev.timeNS) / 1_000_000.0))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                Text(ev.kind).font(.caption2.bold())
                                Text(ev.idHex).font(.caption2.monospaced())
                                Text(ev.detail).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.top, 4)
                }.font(.caption)
            }
        }
        .onChange(of: model.available) { _, on in if !on { snapshot = nil } }
    }

    private var statusTitle: String {
        guard let snap = snapshot else { return model.available ? "就绪 · 点击刷新" : "未加载固件" }
        if !snap.online { return "\(snap.nodeName) · 离线" }
        return "\(snap.nodeName) · \(snap.errorState.title)"
    }

    private var statusColor: Color {
        guard let snap = snapshot else { return .primary }
        if !snap.online { return .secondary }
        switch snap.errorState {
        case .errorActive: return .primary
        case .errorPassive: return .orange
        case .busOff: return .red
        }
    }

    private func refresh() {
        model.boardAction({ try $0.virtualCANNodeSnapshot(module.id) }) { snap in
            snapshot = snap
            online = snap.online
        }
    }

    private func setOnline(_ value: Bool) {
        model.boardAction({ session in
            try session.virtualCANNodeSetOnline(module.id, online: value)
            return try session.virtualCANNodeSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func sendDefaultFrame() {
        do {
            let payload = try LineEnding.none.decodeHex(config.payloadHex, maximum: 8)
            model.boardAction({ session in
                try session.virtualCANNodeSend(module.id, identifier: config.txId, extended: config.extended, remote: false, data: payload)
                try session.advance(milliseconds: 5)
                return try session.virtualCANNodeSnapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func triggerContention() {
        do {
            guard let peerId = UInt32(peerIdHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw LabFailure("请输入合法的十六进制竞争对端 CAN ID。")
            }
            model.boardAction({ session in
                try session.virtualCANNodeContend(module.id, peerId: peerId, peerData: Data([0xDE, 0xAD]))
                try session.advance(milliseconds: 5)
                return try session.virtualCANNodeSnapshot(module.id)
            }) { snapshot = $0 }
        } catch { model.report(error) }
    }

    private func injectError() {
        model.boardAction({ session in
            try session.virtualCANNodeInjectError(module.id, errorType: errorType, repeatCount: errorRepeat)
            try session.advance(milliseconds: 5)
            return try session.virtualCANNodeSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func recoverBusOff() {
        model.boardAction({ session in
            try session.virtualCANNodeRecoverBusOff(module.id)
            return try session.virtualCANNodeSnapshot(module.id)
        }) { snapshot = $0 }
    }

    private func resetNode() {
        model.boardAction({ session in
            try session.virtualCANNodeReset(module.id)
            return try session.virtualCANNodeSnapshot(module.id)
        }) { snapshot = $0 }
    }
}
