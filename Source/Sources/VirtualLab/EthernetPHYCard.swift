import LabCore
import SwiftUI

struct EthernetPHYFields: View {
    @Binding var config: EthernetPHYConfiguration

    var body: some View {
        Section("STM32F407 原生 ETH 与 RMII PHY") {
            Picker("PHY 芯片型号", selection: $config.chip) {
                ForEach(EthernetPHYChip.allCases) { chip in
                    Text(chip.title).tag(chip)
                }
            }
            .onChange(of: config.chip) { _, newChip in
                config.phyAddress = newChip.defaultPhyAddress
            }
            Stepper("SMI / MDIO 地址：\(config.phyAddress)", value: $config.phyAddress, in: 0...31)
            Picker("链路速率", selection: $config.speed) {
                ForEach(EthernetLinkSpeed.allCases) { spd in
                    Text(spd.label).tag(spd)
                }
            }
            Toggle("全双工模式（Full Duplex）", isOn: $config.fullDuplex)
            Toggle("启用自动协商（Auto-Negotiation）", isOn: $config.autoNegotiation)
            Toggle("上电默认链路连通（Link Up）", isOn: $config.linkUp)
            Toggle("启用 MAC/PHY 环回回显", isOn: $config.loopbackEcho)
            TextField("本机 MAC 地址", text: $config.macAddress)
            TextField("本机 IPv4 地址", text: $config.ipAddress)
            TextField("可选 PHY 复位引脚 nRST（留空为硬件复位）", text: $config.resetPin)
            Text("RMII 接口固定使用 STM32F407 原生 ETH MAC（0x40028000，IRQ #61）：REF_CLK(PA1)、MDIO(PA2)、CRS_DV(PA7)、MDC(PC1)、RXD0(PC4)、RXD1(PC5)、TX_EN(PB11)、TXD0(PB12)、TXD1(PB13)。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct EthernetPHYCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: EthernetPHYSnapshot?
    @StudioState private var statusNote = ""
    @StudioState private var pingSeq = 1
    @StudioState private var peerIP = "192.168.1.10"

    private var config: EthernetPHYConfiguration {
        module.ethernetPHY ?? EthernetPHYConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                let isUp = snapshot?.linkUp ?? config.linkUp
                Label(
                    snapshot?.linkSummary ?? (isUp ? "\(config.speed.label) \(config.fullDuplex ? "全双工" : "半双工")" : "链路断开"),
                    systemImage: isUp ? "network" : "network.slash"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(isUp ? .green : .secondary)

                Spacer()

                Text("\(config.chip.rawValue) · PHY#\(snapshot?.phyAddress ?? config.phyAddress)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Button("刷新") { refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }

            HStack(spacing: 12) {
                metric("MAC", snapshot?.macAddress ?? config.macAddress)
                metric("IP", snapshot?.ipAddress ?? config.ipAddress)
                metric("MAC TX/RX", "\(snapshot?.macTxEnabled == true ? "开" : "关") / \(snapshot?.macRxEnabled == true ? "开" : "关")")
                metric("DMA ST/SR", "\(snapshot?.dmaTxRunning == true ? "运行" : "停") / \(snapshot?.dmaRxRunning == true ? "运行" : "停")")
            }

            if let snap = snapshot {
                HStack(spacing: 12) {
                    metric("BMCR", String(format: "0x%04X", snap.bmcr))
                    metric("BMSR", String(format: "0x%04X", snap.bmsr))
                    metric(snap.chip.vendorStatusRegisterName, String(format: "0x%04X", snap.vendorStatus))
                    metric("MDIO R/W", "\(snap.mdioReads) / \(snap.mdioWrites)")
                }
                HStack(spacing: 12) {
                    metric("TX 帧/字节", "\(snap.txFrames) / \(snap.txBytes) B")
                    metric("RX 帧/字节", "\(snap.rxFrames) / \(snap.rxBytes) B")
                    metric("RX 队列", "\(snap.rxQueueCount)")
                    metric("IRQ", "\(snap.irqCount)")
                }
            }

            HStack(spacing: 8) {
                Button((snapshot?.linkUp ?? config.linkUp) ? "断开网线" : "插上网线") {
                    let nextUp = !(snapshot?.linkUp ?? config.linkUp)
                    let spd: EthernetLinkSpeed = (snapshot?.speedMbps ?? config.speed.rawValue) == 10 ? .mbps10 : .mbps100
                    let duplex = snapshot?.fullDuplex ?? config.fullDuplex
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYSetLink(module.id, up: nextUp, speed: spd, fullDuplex: duplex)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = nextUp ? "PHY 链路已连通（\(snap.linkSummary)）。" : "PHY 链路已断开。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button((snapshot?.speedMbps ?? config.speed.rawValue) == 100 ? "切 10M" : "切 100M") {
                    let nextSpd: EthernetLinkSpeed = (snapshot?.speedMbps ?? config.speed.rawValue) == 100 ? .mbps10 : .mbps100
                    let up = snapshot?.linkUp ?? config.linkUp
                    let duplex = snapshot?.fullDuplex ?? config.fullDuplex
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYSetLink(module.id, up: up, speed: nextSpd, fullDuplex: duplex)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已切换为 \(snap.linkSummary)。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button((snapshot?.loopbackEcho ?? config.loopbackEcho) ? "关闭环回" : "开启环回") {
                    let next = !(snapshot?.loopbackEcho ?? config.loopbackEcho)
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYSetLoopback(module.id, enabled: next)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = next ? "已开启环回回显。" : "已关闭环回回显。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("复位") {
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYReset(module.id)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "原生 ETH MAC 与 PHY 寄存器已复位。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            HStack(spacing: 8) {
                TextField("对端 IP", text: $peerIP)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 130)

                Button("注入 ARP 请求") {
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYInjectARP(module.id, senderIP: peerIP)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已向 RX 队列注入 ARP 请求帧（来源 \(peerIP)）。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)

                Button("注入 ICMP Ping") {
                    let seq = pingSeq
                    pingSeq += 1
                    model.boardAction({ session -> EthernetPHYSnapshot in
                        try session.ethernetPHYInjectPing(module.id, srcIP: peerIP, sequence: seq)
                        return try session.ethernetPHYSnapshot(module.id)
                    }) { snap in
                        snapshot = snap
                        statusNote = "已注入 ICMP Echo Request #\(seq)（来源 \(peerIP)）。"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.available || model.busy)
            }

            if let frames = snapshot?.frames, !frames.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("最近以太网帧（\(frames.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(frames.suffix(6).reversed()) { f in
                        Text("\(f.direction) · \(f.protocolName) · \(f.length)B · \(f.srcMAC) → \(f.dstMAC)")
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
            Text(value).font(.caption.monospaced())
        }
    }

    private func refresh() {
        model.boardAction({ try $0.ethernetPHYSnapshot(module.id) }) { snap in
            snapshot = snap
        }
    }
}
