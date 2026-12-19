import LabCore
import SwiftUI

struct W5500Fields: View {
    @Binding var config: W5500Configuration

    var body: some View {
        Section("W5500 SPI2 与网络参数") {
            Text("挂载于扩展 SPI2（PB13/SCK、PC2/MISO、PC3/MOSI），内置 8 路硬件 TCP/UDP Socket 与 32 KiB 独立收发缓存。")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("片选引脚 SCSn（默认 PB12）", text: $config.csPin)
            TextField("中断引脚 INTn（可选，如 PD6）", text: $config.intPin)
            TextField("复位引脚 RSTn（可选，如 PD3）", text: $config.rstPin)
            TextField("本机 IP (SIPR)", text: $config.ipAddress)
            TextField("子网掩码 (SUBR)", text: $config.subnetMask)
            TextField("默认网关 (GAR)", text: $config.gateway)
            TextField("硬件 MAC (SHAR)", text: $config.macAddress)
            Toggle("上电默认网线已连通 (PHY Link Up)", isOn: $config.linkUp)
            Toggle("启用硬件回环应答 (TX 自动回送到 RX)", isOn: $config.loopbackEcho)
        }
    }
}

struct W5500Card: View {
    let model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: W5500Snapshot?
    @StudioState private var selectedSocket = 0
    @StudioState private var peerIP = "192.168.1.10"
    @StudioState private var peerPortText = "5000"
    @StudioState private var rxPayload = "48 45 4C 4C 4F"
    @StudioState private var statusNote = ""

    private var config: W5500Configuration {
        module.w5500 ?? W5500Configuration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                let linkUp = snapshot?.linkUp ?? config.linkUp
                Label(linkUp ? "LINK UP · 100M 全双工" : "LINK DOWN · 网线断开",
                      systemImage: linkUp ? "network" : "network.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(linkUp ? .green : .red)

                if let snap = snapshot {
                    Text(String(format: "VER 0x%02X · PHY 0x%02X", snap.version, snap.phycfgr))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if snap.intAsserted {
                        Text("INTn 触发")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button("刷新") { refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }

            if let snap = snapshot {
                VStack(alignment: .leading, spacing: 3) {
                    Text("IP \(snap.ipAddress) · 掩码 \(snap.subnetMask) · 网关 \(snap.gateway)")
                        .font(.caption2.monospaced())
                    Text("MAC \(snap.macAddress) · 活动 Socket \(snap.activeSocketCount)/8 · SPI 帧 \(snap.spiFrames) · TX \(snap.txPackets)(\(snap.txBytes)B) · RX \(snap.rxPackets)(\(snap.rxBytes)B)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(snap.sockets.prefix(4)) { sock in
                        HStack(spacing: 6) {
                            Text("S\(sock.index)")
                                .font(.caption2.monospaced().weight(.semibold))
                            Text(sock.proto.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(sock.state.title)
                                .font(.caption2.monospaced())
                                .foregroundStyle(sock.state.isActive ? .blue : .secondary)
                            if sock.localPort > 0 {
                                Text(":\(sock.localPort)")
                                    .font(.caption2.monospacedDigit())
                            }
                            Spacer()
                            Text("RX \(sock.rxReceivedSize)B · TX空 \(sock.txFreeSize)B")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            } else {
                Text("IP \(config.ipAddress) · MAC \(config.macAddress)（启动仿真后实时监视 8 路 Socket）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Button((snapshot?.linkUp ?? config.linkUp) ? "拔出网线" : "接入网线") {
                    let next = !(snapshot?.linkUp ?? config.linkUp)
                    model.boardAction({ session -> W5500Snapshot in
                        try session.w5500SetLink(module.id, up: next)
                        return try session.w5500Snapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = next ? "PHY 链路已连通（100M 全双工）。" : "PHY 链路已断开。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button((snapshot?.loopbackEcho ?? config.loopbackEcho) ? "关闭回环" : "开启回环") {
                    let next = !(snapshot?.loopbackEcho ?? config.loopbackEcho)
                    model.boardAction({ session -> W5500Snapshot in
                        try session.w5500SetLoopback(module.id, enabled: next)
                        return try session.w5500Snapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = next ? "已开启硬件回环应答。" : "已关闭硬件回环应答。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("复位") {
                    model.boardAction({ session -> W5500Snapshot in
                        try session.w5500Reset(module.id)
                        return try session.w5500Snapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "W5500 寄存器与 8 路 Socket 已复位。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 6) {
                Picker("Socket", selection: $selectedSocket) {
                    ForEach(0..<8, id: \.self) { idx in
                        Text("S\(idx)").tag(idx)
                    }
                }
                .labelsHidden()
                .frame(width: 58)
                .controlSize(.small)

                TextField("对端 IP", text: $peerIP)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 104)

                TextField("端口", text: $peerPortText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 54)

                Button("模拟连入") {
                    let port = Int(peerPortText) ?? 5000
                    model.boardAction({ session -> W5500Snapshot in
                        try session.w5500SimulatePeerConnect(module.id, socket: selectedSocket, peerIP: peerIP, peerPort: port)
                        return try session.w5500Snapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "Socket \(selectedSocket) 已接受 \(peerIP):\(port) 连入。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 6) {
                TextField("注入 RX 载荷 (HEX)", text: $rxPayload)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Button("注入接收") {
                    let port = Int(peerPortText) ?? 5000
                    model.boardAction({ session -> W5500Snapshot in
                        let data = try LineEnding.none.encode(rxPayload, hexMode: true)
                        try session.w5500InjectReceive(module.id, socket: selectedSocket, payload: data, peerIP: peerIP, peerPort: port)
                        return try session.w5500Snapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已向 Socket \(selectedSocket) 注入接收数据并置位 RECV 中断。"
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            if !statusNote.isEmpty {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if model.available { refresh() }
        }
    }

    private func refresh() {
        model.boardAction({ try $0.w5500Snapshot(module.id) }) { snap in
            snapshot = snap
        }
    }
}
