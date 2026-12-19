import Foundation
import LabCore

func checkW5500(install: RenodeInstallation, firmware: Firmware) throws {
    let w5500Id = UUID()
    var options = BoardOptions()
    options.w5500Modules = [
        W5500Attachment(
            id: w5500Id,
            config: W5500Configuration(
                spiBus: 2,
                csPin: "PB12",
                intPin: "PD6",
                rstPin: "PD3",
                ipAddress: "192.168.1.100",
                subnetMask: "255.255.255.0",
                gateway: "192.168.1.1",
                macAddress: "00:08:DC:12:34:56",
                linkUp: true,
                loopbackEcho: true
            )
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.w5500Snapshot(w5500Id)
    try check(initSnap.linkUp && initSnap.version == 0x04 && initSnap.ipAddress == "192.168.1.100" && initSnap.sockets.count == 8,
              "W5500 挂载 SPI2 且 VERSIONR=0x04、PHY Link Up、默认 IP 就绪")

    // Read VERSIONR (0x0039) over raw W5500 SPI frame
    let verResp = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildReadFrame(address: 0x0039, bsb: W5500SPICodec.commonBSB, length: 1))
    try check(verResp.count == 4 && verResp[3] == 0x04, "W5500 SPI 3 字节帧头读回 VERSIONR = 0x04")

    // Open Socket 0 in TCP mode (Sn_MR=0x01, Sn_PORT=8080, Sn_CR=OPEN -> SOCK_INIT, Sn_CR=LISTEN -> SOCK_LISTEN)
    let s0Reg = W5500SPICodec.socketRegisterBSB(0)
    _ = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildWriteFrame(address: 0x0000, bsb: s0Reg, data: Data([0x01])))
    _ = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildWriteFrame(address: 0x0004, bsb: s0Reg, data: Data([0x1F, 0x90])))
    _ = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildWriteFrame(address: 0x0001, bsb: s0Reg, data: Data([0x01])))
    _ = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildWriteFrame(address: 0x0001, bsb: s0Reg, data: Data([0x02])))
    let listenSnap = try lab.w5500Snapshot(w5500Id)
    try check(listenSnap.sockets[0].state == .listen && listenSnap.sockets[0].localPort == 8080,
              "W5500 Socket 0 通过 SPI 寄存器进入 TCP LISTEN (:8080)")

    // Peer connects and injects TCP payload
    try lab.w5500SimulatePeerConnect(w5500Id, socket: 0, peerIP: "192.168.1.10", peerPort: 5000)
    let payload = Data("PING".utf8)
    try lab.w5500InjectReceive(w5500Id, socket: 0, payload: payload, peerIP: "192.168.1.10", peerPort: 5000)
    let rxSnap = try lab.w5500Snapshot(w5500Id)
    try check(rxSnap.sockets[0].state == .established && rxSnap.sockets[0].rxReceivedSize == 4 && rxSnap.rxBytes == 4,
              "W5500 模拟对端 TCP 连入并注入 4 B 载荷至 Socket 0 RX 环形缓冲")

    // Read RX buffer via SPI Socket 0 RX BSB
    let rxDataResp = try lab.w5500ExecuteSPI(w5500Id, frame: W5500SPICodec.buildReadFrame(address: 0x0000, bsb: W5500SPICodec.socketRxBSB(0), length: 4))
    try check(Data(rxDataResp.suffix(4)) == payload, "通过 SPI Socket 0 RX 块成功读回接收载荷 PING")
}

func checkEthernetPHY(install: RenodeInstallation, firmware: Firmware) throws {
    let phyId = UUID()
    var options = BoardOptions()
    options.ethernetPHYs = [
        EthernetPHYAttachment(
            id: phyId,
            name: "LAN8720A PHY",
            config: EthernetPHYConfiguration(
                chip: .lan8720a,
                phyAddress: 0,
                macAddress: "02:00:40:7E:01:01",
                ipAddress: "192.168.1.101",
                speed: .mbps100,
                fullDuplex: true,
                autoNegotiation: true,
                linkUp: true,
                loopbackEcho: true,
                resetPin: ""
            )
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.ethernetPHYSnapshot(phyId)
    try check(initSnap.chip == .lan8720a && initSnap.linkUp && initSnap.speedMbps == 100 && initSnap.fullDuplex,
              "原生 ETH MAC (0x40028000) + LAN8720A RMII PHY 挂载成功且 100M 全双工连通")

    let id1 = try lab.ethernetPHYMdioRead(phyId, phyAddress: 0, register: 2)
    let id2 = try lab.ethernetPHYMdioRead(phyId, phyAddress: 0, register: 3)
    let scsr = try lab.ethernetPHYMdioRead(phyId, phyAddress: 0, register: 0x1F)
    let miss = try lab.ethernetPHYMdioRead(phyId, phyAddress: 5, register: 2)
    try check(id1 == 0x0007 && id2 == 0xC0F1 && scsr == 0x1058 && miss == 0xFFFF,
              "SMI/MDIO 正确读回 LAN8720A PHYIDR1/2、SCSR (0x1F) 及未挂载地址 0xFFFF")

    try lab.ethernetPHYInjectARP(phyId, senderIP: "192.168.1.10", targetIP: "192.168.1.101")
    try lab.ethernetPHYInjectPing(phyId, srcIP: "192.168.1.10", dstIP: "192.168.1.101", sequence: 1)
    let rxSnap = try lab.ethernetPHYSnapshot(phyId)
    try check(rxSnap.rxFrames == 2 && rxSnap.rxQueueCount == 2 && rxSnap.frames.count == 2,
              "ARP 请求与 ICMP Ping 以太网 II 帧成功注入原生 ETH RX 队列并记录日志")

    try lab.ethernetPHYSetLink(phyId, up: false, speed: .mbps10, fullDuplex: false)
    let downSnap = try lab.ethernetPHYSnapshot(phyId)
    try check(!downSnap.linkUp && (downSnap.bmsr & 0x0004) == 0,
              "断开网线后 BMSR Link 位同步拉低")
}

func checkVirtualSwitch(install: RenodeInstallation, firmware: Firmware) throws {
    let phyId = UUID()
    let swId = UUID()
    var options = BoardOptions()
    options.ethernetPHYs = [
        EthernetPHYAttachment(
            id: phyId,
            name: "LAN8720A PHY",
            config: EthernetPHYConfiguration(
                chip: .lan8720a,
                phyAddress: 0,
                macAddress: "02:00:40:7E:01:01",
                ipAddress: "192.168.1.101",
                speed: .mbps100,
                fullDuplex: true,
                autoNegotiation: true,
                linkUp: true,
                loopbackEcho: false,
                resetPin: ""
            )
        )
    ]
    options.virtualSwitches = [
        VirtualSwitchAttachment(
            id: swId,
            name: "LAN-SW0",
            config: VirtualSwitchConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.virtualSwitchSnapshot(swId)
    try check(initSnap.switchName == "LAN-SW0" && initSnap.portCount == 4
              && initSnap.ports.contains(where: { $0.index == 0 && $0.kind == .ethMAC }),
              "虚拟交换机挂载成功并自动桥接 STM32 原生 ETH (Port 0) 与 3 个虚拟节点")

    // Gateway (Port 1) ARPs for PLC-Node (Port 2) -> auto ARP reply & MAC learning
    try lab.virtualSwitchSendARP(swId, ingressPort: 1, targetIP: "192.168.1.20")
    let arpSnap = try lab.virtualSwitchSnapshot(swId)
    try check(arpSnap.broadcastFrames >= 1 && arpSnap.unicastFrames >= 1 && arpSnap.macTable.count >= 2 && arpSnap.packets.count >= 2,
              "Port 1→Port 2 ARP 广播泛洪触发 PLC-Node 自动应答并完成双向 MAC 自学习")

    // Gateway (Port 1) Pings PLC-Node (Port 2) -> direct unicast forward + ICMP Echo Reply
    try lab.virtualSwitchSendPing(swId, ingressPort: 1, dstIP: "192.168.1.20", sequence: 1)
    let pingSnap = try lab.virtualSwitchSnapshot(swId)
    let icmpPackets = VirtualSwitchEngine.filterPackets(pingSnap.packets, protocolFilter: "ICMP")
    try check(icmpPackets.count >= 2 && pingSnap.unicastFrames >= 3,
              "已学习 MAC 后 ICMP Ping 走单播直转并收到 PLC-Node 自动回显")

    // Link down on Port 2 prunes learned MAC entry
    try lab.virtualSwitchSetPortLink(swId, port: 2, up: false)
    let downSnap = try lab.virtualSwitchSnapshot(swId)
    try check(downSnap.ports.first(where: { $0.index == 2 })?.linkUp == false
              && !downSnap.macTable.contains(where: { $0.portIndex == 2 }),
              "断开 Port 2 链路后自动清除该端口 MAC 学习表项")
}
