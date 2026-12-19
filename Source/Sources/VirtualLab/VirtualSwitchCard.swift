import LabCore
import SwiftUI

struct VirtualSwitchFields: View {
    @Binding var config: VirtualSwitchConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("交换机名称（如 LAN-SW0）", text: $config.switchName)
            Stepper("MAC 表老化时间：\(config.agingSeconds) s", value: $config.agingSeconds, in: 10...3600, step: 30)
            Toggle("启用数据包监控抓包", isOn: $config.captureEnabled)
            Stepper("模拟转发延迟：\(config.latencyUS) µs", value: $config.latencyUS, in: 0...500_000, step: 1000)
            Stepper("模拟丢包率：\(config.lossPercent)%", value: $config.lossPercent, in: 0...100, step: 5)

            Divider()
            HStack {
                Text("虚拟节点（Port 1–7，Port 0 固定连接 STM32）")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("添加节点") {
                    let used = Set(config.nodes.map(\.portIndex))
                    guard let nextPort = (1..<8).first(where: { !used.contains($0) }) else { return }
                    let suffix = 10 + nextPort * 10
                    let macByte = String(format: "%02X", suffix)
                    config.nodes.append(
                        VirtualSwitchNodeConfig(
                            portIndex: nextPort,
                            name: "Node-\(nextPort)",
                            macAddress: "02:00:5E:00:00:\(macByte)",
                            ipAddress: "192.168.1.\(suffix)",
                            linkUp: true,
                            autoReply: true
                        )
                    )
                }
                .controlSize(.small)
                .disabled(config.nodes.count >= 7)
            }

            ForEach($config.nodes) { $node in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("P\(node.portIndex)")
                            .font(.caption.monospaced().bold())
                            .frame(width: 24, alignment: .leading)
                        TextField("节点名", text: $node.name)
                            .frame(maxWidth: 110)
                        Toggle("ARP/Ping 自动应答", isOn: $node.autoReply)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Spacer()
                        Button(role: .destructive) {
                            config.nodes.removeAll { $0.portIndex == node.portIndex }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(config.nodes.count <= 1)
                    }
                    HStack {
                        TextField("MAC", text: $node.macAddress)
                            .font(.caption.monospaced())
                        TextField("IPv4", text: $node.ipAddress)
                            .font(.caption.monospaced())
                        Toggle("连通", isOn: $node.linkUp)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                    }
                }
                .padding(6)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            }

            Text("若工作台同时接入了「LAN8720 以太网 PHY」，交换机 Port 0 将自动桥接至 STM32F407 原生 ETH MAC，实现多节点局域网转发、MAC 自学习与实时数据包监控。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct VirtualSwitchCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: VirtualSwitchSnapshot?
    @StudioState private var statusNote = ""
    @StudioState private var sourcePort = 1
    @StudioState private var targetIP = "192.168.1.20"
    @StudioState private var pingSeq = 1
    @StudioState private var protocolFilter = "ALL"
    @StudioState private var searchQuery = ""

    private var config: VirtualSwitchConfiguration {
        module.virtualSwitch ?? VirtualSwitchConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                let activePorts = snapshot?.ports.filter(\.linkUp).count ?? (config.nodes.filter(\.linkUp).count + 1)
                Label(
                    "\(snapshot?.switchName ?? config.switchName) · \(activePorts) 端口在线",
                    systemImage: "point.3.connected.trianglepath.dotted"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)

                Spacer()

                if snapshot?.ports.contains(where: { $0.kind == .ethMAC }) == true {
                    Text("MCU ETH 已桥接")
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.green.opacity(0.15), in: Capsule())
                }

                Button("刷新") { refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }

            if let snap = snapshot {
                HStack(spacing: 12) {
                    metric("总帧数", "\(snap.totalFrames)")
                    metric("单播转发", "\(snap.unicastFrames)")
                    metric("泛洪", "\(snap.floodedFrames)")
                    metric("丢弃", "\(snap.droppedFrames)")
                    metric("MAC 表", "\(snap.macEntryCount)")
                }

                if !snap.ports.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("端口状态（点击切换链路通断）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(snap.ports) { p in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(p.linkUp ? Color.green : Color.gray)
                                    .frame(width: 7, height: 7)
                                Text("P\(p.index) \(p.name)")
                                    .font(.caption.monospaced())
                                    .frame(width: 112, alignment: .leading)
                                Text(p.ipAddress)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("RX \(p.rxFrames) / TX \(p.txFrames)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Button(p.linkUp ? "断开" : "连通") {
                                    let nextUp = !p.linkUp
                                    model.boardAction({ session -> VirtualSwitchSnapshot in
                                        try session.virtualSwitchSetPortLink(module.id, port: p.index, up: nextUp)
                                        return try session.virtualSwitchSnapshot(module.id)
                                    }) { updated in
                                        snapshot = updated
                                        statusNote = "端口 P\(p.index)（\(p.name)）已\(nextUp ? "连通" : "断开")。"
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(!model.available || model.busy)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Picker("源端口", selection: $sourcePort) {
                    Text("P0 (MCU)").tag(0)
                    ForEach(config.nodes) { n in
                        Text("P\(n.portIndex) (\(n.name))").tag(n.portIndex)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 120)

                TextField("目标 IP", text: $targetIP)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 120)

                Button("发 ARP") {
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchSendARP(module.id, ingressPort: sourcePort, targetIP: targetIP)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已从 P\(sourcePort) 发送 ARP 请求查询 \(targetIP)。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("发 Ping") {
                    let seq = pingSeq
                    pingSeq += 1
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchSendPing(module.id, ingressPort: sourcePort, dstIP: targetIP, sequence: seq)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已从 P\(sourcePort) 发送 ICMP Ping #\(seq) → \(targetIP)。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 8) {
                Button((snapshot?.captureEnabled ?? config.captureEnabled) ? "暂停抓包" : "继续抓包") {
                    let next = !(snapshot?.captureEnabled ?? config.captureEnabled)
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchSetCapture(module.id, enabled: next)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = next ? "已开启数据包监控抓包。" : "已暂停数据包监控抓包。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("清 MAC 表") {
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchClearMacTable(module.id)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "交换机 MAC 地址学习表已清空。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("清抓包") {
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchClearCapture(module.id)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "数据包监控缓存已清空。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("复位") {
                    model.boardAction({ session -> VirtualSwitchSnapshot in
                        try session.virtualSwitchReset(module.id)
                        return try session.virtualSwitchSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "虚拟交换机统计与 MAC 表已复位。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            if let macs = snapshot?.macTable, !macs.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("MAC 地址学习表（\(macs.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(macs.prefix(6)) { entry in
                        Text("P\(entry.portIndex) · \(entry.macAddress) · 命中 \(entry.hits) 次")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let packets = snapshot?.packets, !packets.isEmpty {
                let filtered = VirtualSwitchEngine.filterPackets(
                    packets,
                    protocolFilter: protocolFilter,
                    portFilter: nil,
                    query: searchQuery
                )
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("数据包监控（\(filtered.count)/\(packets.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("协议", selection: $protocolFilter) {
                            Text("全部").tag("ALL")
                            Text("ARP").tag("ARP")
                            Text("ICMP").tag("ICMP")
                            Text("TCP").tag("TCP")
                            Text("UDP").tag("UDP")
                        }
                        .labelsHidden()
                        .frame(width: 72)
                        TextField("过滤 MAC/IP", text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                    }
                    ForEach(filtered.suffix(8).reversed()) { pkt in
                        Text("#\(pkt.sequence) P\(pkt.ingressPort)→\(pkt.egressDescription) [\(pkt.action.rawValue)] \(pkt.protocolName) \(pkt.length)B · \(pkt.summary)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            if !statusNote.isEmpty {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if model.available && snapshot == nil { refresh() }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
    }

    private func refresh() {
        model.boardAction({ try $0.virtualSwitchSnapshot(module.id) }) { snap in
            snapshot = snap
        }
    }
}
