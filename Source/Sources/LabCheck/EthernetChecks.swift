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

func checkEthernetMACDMA(install: RenodeInstallation, firmware: Firmware) throws {
    let backend = EthernetMACBackendComparison.active
    try checkCase("eth.mac.backend_selection", source: .model,
                  backend.selected == .xydSTM32EthMAC && backend.selected.supportsIsolatedVirtualSwitch && !backend.selected.usesHostPhysicalNetwork,
                  "已选定 XYDSTM32EthMAC 为唯一数据搬运主体并与宿主物理网络隔离")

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

    let sramBase: UInt32 = 0x2000_0000
    let txRingBase: UInt32 = 0x2000_0400
    let rxRingBase: UInt32 = 0x2000_0440
    func readTelemetry(_ offset: UInt32) throws -> UInt32 {
        try lab.readRAMWord(sramBase + offset)
    }
    func runCommand(_ cmd: UInt32, expectedSeq: UInt32) throws {
        try lab.writeRAMWord(sramBase + 0x08, value: cmd)
        for _ in 0..<20 {
            try lab.advance(milliseconds: 5)
            if try readTelemetry(0x0C) >= expectedSeq { return }
        }
        throw LabFailure("eth-mac-dma 固件命令 \(cmd) 超时未完成 (done_seq=\(try readTelemetry(0x0C)))")
    }

    // 1. 启动与 MDIO / 描述符基址 / IRQ 61 初始化验证
    for _ in 0..<20 {
        try lab.advance(milliseconds: 5)
        if try readTelemetry(0x00) == 0x4554_4835 && (try readTelemetry(0x04)) >= 1 { break }
    }
    let magic = try readTelemetry(0x00)
    let phyId1 = try readTelemetry(0x10)
    let phyId2 = try readTelemetry(0x14)
    let bmsrBoot = try readTelemetry(0x18)
    let scsrBoot = try readTelemetry(0x1C)
    let missId = try readTelemetry(0x20)
    let bootDiag = try lab.ethernetPHYDescriptorStatus(phyId)
    try checkCase("eth.mac.boot_mdio", source: .firmware,
                  magic == 0x4554_4835
                  && phyId1 == 0x0007 && phyId2 == 0xC0F1
                  && (bmsrBoot & 0x0024) == 0x0024
                  && scsrBoot == 0x1058 && missId == 0xFFFF
                  && bootDiag.dmatdlar == txRingBase && bootDiag.dmardlar == rxRingBase,
                  "最小固件核实板级 ETH 映射、MDIO (PHYIDR1/2/BMSR/SCSR/缺失PA=5) 与收发描述符基址")

    // 2. 单帧收发：固件发 ARP Request -> VirtualSwitch 转发 -> PLC-Node 自动 ARP Reply -> DMA RX + IRQ 61
    try runCommand(1, expectedSeq: 1)
    let tx0Word = EthernetDescriptorWord.decodeTX(try lab.readRAMWord(txRingBase))
    let arpReplies = try readTelemetry(0x3C)
    let txSent1 = try readTelemetry(0x34)
    let rxConsumed1 = try readTelemetry(0x38)
    let irqTotal1 = try readTelemetry(0x24)
    let irqTx1 = try readTelemetry(0x28)
    let irqRx1 = try readTelemetry(0x2C)
    let lastRxType1 = try readTelemetry(0x48)
    let lastRxLen1 = try readTelemetry(0x44)
    let swArp = try lab.virtualSwitchSnapshot(swId)
    let swArpPackets = VirtualSwitchEngine.filterPackets(swArp.packets, protocolFilter: "ARP")
    try checkCase("eth.mac.single_frame", source: .mixed,
                  txSent1 == 1 && rxConsumed1 == 1 && arpReplies == 1
                  && lastRxType1 == 0x0806 && lastRxLen1 == 42
                  && !tx0Word.ownedByDMA && !tx0Word.errorSummary && !tx0Word.noCarrier
                  && irqTotal1 >= 1 && irqTx1 >= 1 && irqRx1 >= 1
                  && swArpPackets.count >= 2
                  && swArp.macTable.contains(where: { $0.portIndex == 0 && $0.macAddress == "02:00:40:7E:01:01" }),
                  "单帧 ARP 收发闭环：SRAM 遥测、TDES0 所有权归还、IRQ 61 计数与虚拟交换机抓包/Port 0 MAC 学习一致")

    // 3. 环回绕：6 帧 ICMP Echo 突发穿越 4 槽 TX/RX 描述符环 (TER/RER)
    try runCommand(2, expectedSeq: 2)
    let txSent2 = try readTelemetry(0x34)
    let rxConsumed2 = try readTelemetry(0x38)
    let icmpReplies2 = try readTelemetry(0x40)
    let lastSeq2 = try readTelemetry(0x4C)
    let txIdx2 = try readTelemetry(0x64)
    let rxIdx2 = try readTelemetry(0x68)
    let wrapDiag = try lab.ethernetPHYDescriptorStatus(phyId)
    let swWrap = try lab.virtualSwitchSnapshot(swId)
    let swIcmpPackets = VirtualSwitchEngine.filterPackets(swWrap.packets, protocolFilter: "ICMP")
    try checkCase("eth.mac.ring_wrap", source: .mixed,
                  txSent2 == 7 && rxConsumed2 == 7 && icmpReplies2 == 6 && lastSeq2 == 6
                  && txIdx2 == 3 && rxIdx2 == 3
                  && wrapDiag.txRingWraps >= 1 && wrapDiag.rxRingWraps >= 1
                  && swIcmpPackets.count >= 12,
                  "4 槽 TX/RX 描述符环回绕 (TER/RER)：6 帧 ICMP 往返无错位且交换机捕获完整双向报文")

    // 4. 描述符不足 (RBUS) 与重装恢复 (DMARPDR)
    try runCommand(3, expectedSeq: 3)
    try lab.virtualSwitchSendPing(swId, ingressPort: 1, dstIP: "192.168.1.101", sequence: 55)
    try lab.virtualSwitchSendPing(swId, ingressPort: 1, dstIP: "192.168.1.101", sequence: 56)
    try lab.advance(milliseconds: 10)
    let rbuDiag = try lab.ethernetPHYDescriptorStatus(phyId)
    let rbuPhy = try lab.ethernetPHYSnapshot(phyId)
    let irqRbu = try readTelemetry(0x30)
    let rxHeldCount = try readTelemetry(0x38)
    try checkCase("eth.mac.rx_exhaustion", source: .mixed,
                  rbuDiag.rbuEvents >= 1 && irqRbu >= 1
                  && rbuPhy.rxQueueCount >= 2 && rxHeldCount == 7,
                  "RX 描述符全部 OWN=0 时触发 RBUS 中断并安全暂存队列不丢失帧")

    try runCommand(4, expectedSeq: 4)
    let recPhy = try lab.ethernetPHYSnapshot(phyId)
    let rxAfterRec = try readTelemetry(0x38)
    try checkCase("eth.mac.rx_recovery", source: .mixed,
                  recPhy.rxQueueCount == 0 && rxAfterRec >= 9,
                  "固件重装 RX 描述符并写 DMARPDR 后排空暂存队列并恢复接收")

    // 5. 链路断开：PHY 同步交换机 Port 0 断链清表，固件发送返回 TDES0 ES|NC 且交换机不收帧
    try lab.ethernetPHYSetLink(phyId, up: false, speed: .mbps10, fullDuplex: false)
    let swBeforeDownTx = try lab.virtualSwitchSnapshot(swId)
    let port0RxBefore = swBeforeDownTx.ports.first(where: { $0.index == 0 })?.rxFrames ?? 0
    try runCommand(5, expectedSeq: 5)
    let downBmsr = try readTelemetry(0x50)
    let downTdes0 = EthernetDescriptorWord.decodeTX(try readTelemetry(0x54))
    let downDiag = try lab.ethernetPHYDescriptorStatus(phyId)
    let swAfterDownTx = try lab.virtualSwitchSnapshot(swId)
    let port0Down = swAfterDownTx.ports.first(where: { $0.index == 0 })
    try checkCase("eth.mac.link_down", source: .mixed,
                  (downBmsr & 0x0004) == 0
                  && !downTdes0.ownedByDMA && downTdes0.errorSummary && downTdes0.noCarrier
                  && downDiag.txLinkDrops >= 1
                  && port0Down?.linkUp == false
                  && (port0Down?.rxFrames ?? -1) == port0RxBefore
                  && !swAfterDownTx.macTable.contains(where: { $0.portIndex == 0 }),
                  "链路断开后 BMSR=0、TDES0 置位 ES|NC、交换机 Port 0 清表且不转发断链发送帧")

    // 6. 链路重连：2 次 BMSR 核实锁存低位 -> 实时连通，重发 ICMP seq=99 恢复收发与 MAC 学习
    try lab.ethernetPHYSetLink(phyId, up: true, speed: .mbps100, fullDuplex: true)
    try runCommand(6, expectedSeq: 6)
    let reconnBmsr1 = try readTelemetry(0x58)
    let reconnBmsr2 = try readTelemetry(0x5C)
    let reconnTdes0 = EthernetDescriptorWord.decodeTX(try readTelemetry(0x60))
    let icmpRepliesFinal = try readTelemetry(0x40)
    let lastSeqFinal = try readTelemetry(0x4C)
    let swReconn = try lab.virtualSwitchSnapshot(swId)
    try checkCase("eth.mac.link_reconnect", source: .mixed,
                  (reconnBmsr1 & 0x0004) == 0 && (reconnBmsr2 & 0x0004) != 0
                  && !reconnTdes0.ownedByDMA && !reconnTdes0.errorSummary && !reconnTdes0.noCarrier
                  && icmpRepliesFinal == 7 && lastSeqFinal == 99
                  && swReconn.ports.first(where: { $0.index == 0 })?.linkUp == true
                  && swReconn.macTable.contains(where: { $0.portIndex == 0 && $0.macAddress == "02:00:40:7E:01:01" }),
                  "链路重连后 BMSR 锁存低位->实时连通、ICMP seq=99 恢复收发且交换机重新学习 Port 0 MAC")
}

func checkLwIPStack(install: RenodeInstallation, firmware: Firmware) throws {
    let netifCfg = try LwIPNetifConfig.defaultIsolated.checked()
    try checkCase("lwip.config.isolated", source: .model,
                  !netifCfg.usesHostPhysicalNetwork && netifCfg.ipAddress == "192.168.1.101" && netifCfg.mtu == 1500,
                  "LwIP 静态 IPv4 netif 配置校验通过且与宿主物理网络严格隔离")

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
                macAddress: netifCfg.macAddress,
                ipAddress: netifCfg.ipAddress,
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

    let sramBase: UInt32 = 0x2000_0000
    func readTelemetry() throws -> LwIPStackTelemetry {
        var words: [UInt32] = []
        words.reserveCapacity(LwIPStackTelemetry.wordCount)
        for i in 0..<LwIPStackTelemetry.wordCount {
            words.append(try lab.readRAMWord(sramBase + UInt32(i * 4)))
        }
        return try LwIPStackTelemetry.decode(words: words)
    }
    func runCommand(_ cmd: UInt32, expectedSeq: UInt32, maxSteps: Int = 35, stepMS: Int = 5) throws -> LwIPStackTelemetry {
        try lab.writeRAMWord(sramBase + 0x08, value: cmd)
        for _ in 0..<maxSteps {
            try lab.advance(milliseconds: stepMS)
            let snap = try readTelemetry()
            if snap.doneSeq >= expectedSeq { return snap }
        }
        let last = try readTelemetry()
        throw LabFailure("lwip-stack 固件命令 \(cmd) 超时未完成 (stage=\(last.stage), done_seq=\(last.doneSeq), tick=\(last.sysTickMs)ms)")
    }

    // 1. 静态 IP netif、虚拟时间 SysTick、FreeRTOS tcpip_thread 消息队列与链路回调初始化
    var boot = try readTelemetry()
    for _ in 0..<25 {
        try lab.advance(milliseconds: 5)
        boot = try readTelemetry()
        if boot.magic == LwIPStackTelemetry.expectedMagic && boot.stage >= 1 && boot.sysTickMs >= 5 { break }
    }
    try checkCase("lwip.boot.netif_rtos", source: .firmware,
                  boot.magic == LwIPStackTelemetry.expectedMagic && boot.stage >= 1
                  && boot.netifLinkUp && boot.linkCallbackCount >= 1
                  && boot.sysTickMs >= 5 && boot.tcpipThreadLoops >= 1
                  && boot.timerTickCount >= 1 && boot.pbufInUse == 0,
                  "LwIP 最小工程完成静态 IP netif 初始化、虚拟时间 SysTick、tcpip_thread 轮询与链路回调")

    // 2. ARP 地址解析 (192.168.1.101 -> 192.168.1.20)
    let tArp = try runCommand(1, expectedSeq: 1)
    let swArp = try lab.virtualSwitchSnapshot(swId)
    let arpPkts = VirtualSwitchEngine.filterPackets(swArp.packets, protocolFilter: "ARP")
    try checkCase("lwip.arp.resolve", source: .mixed,
                  tArp.stage >= 2 && tArp.arpTxCount == 1 && tArp.arpRxCount == 1
                  && tArp.formattedResolvedIP == "192.168.1.20"
                  && tArp.mboxPostCount >= 1 && tArp.mboxFetchCount >= 1
                  && tArp.isPbufBalanced && arpPkts.count >= 2,
                  "隔离虚拟网络完成 ARP 地址解析 (192.168.1.20)、邮箱投递与 pbuf 零泄漏回收")

    // 3. ICMP Ping (seq=101)
    let tIcmp = try runCommand(2, expectedSeq: 2)
    let swIcmp = try lab.virtualSwitchSnapshot(swId)
    let icmpPkts = VirtualSwitchEngine.filterPackets(swIcmp.packets, protocolFilter: "ICMP")
    try checkCase("lwip.icmp.ping", source: .mixed,
                  tIcmp.stage >= 3 && tIcmp.icmpTxCount == 1 && tIcmp.icmpRxCount == 1
                  && tIcmp.icmpLastSeq == 101 && tIcmp.isPbufBalanced && icmpPkts.count >= 2,
                  "LwIP ICMP Echo Ping (seq=101) 往返校验通过且交换机抓包一致")

    // 4. UDP 回显 ("LWIP-UDP1", 5001 -> 7000)
    let tUdp = try runCommand(3, expectedSeq: 3)
    let swUdp = try lab.virtualSwitchSnapshot(swId)
    let udpPkts = VirtualSwitchEngine.filterPackets(swUdp.packets, protocolFilter: "UDP")
    try checkCase("lwip.udp.echo", source: .mixed,
                  tUdp.stage >= 4 && tUdp.udpTxCount == 1 && tUdp.udpRxCount == 1
                  && tUdp.udpEchoMatched == 1 && tUdp.isPbufBalanced && udpPkts.count >= 2,
                  "LwIP UDP 回显 (5001->7000) 载荷逐字节匹配且 pbuf 全额释放")

    // 5. TCP 建连、载荷回显与 FIN 正常关闭 (49152 -> 7000)
    let tTcp = try runCommand(4, expectedSeq: 4)
    let swTcp = try lab.virtualSwitchSnapshot(swId)
    let tcpPkts = VirtualSwitchEngine.filterPackets(swTcp.packets, protocolFilter: "TCP")
    try checkCase("lwip.tcp.session", source: .mixed,
                  tTcp.stage >= 5 && tTcp.tcpState == .closed
                  && tTcp.tcpEchoMatched == 1 && tTcp.tcpClosedClean == 1
                  && tTcp.tcpTxCount >= 3 && tTcp.tcpRxCount >= 3
                  && tTcp.isPbufBalanced && tcpPkts.count >= 6,
                  "LwIP TCP 三次握手建连、PSH/ACK 载荷回显与 FIN/ACK 正常关闭闭环")

    // 6. 注入单次丢包：交换机丢弃 Port 0 首个 SYN，验证虚拟时间 RTO 触发重传并完成回显
    try lab.virtualSwitchDropNextIngress(swId, port: 0, count: 1)
    let tRtx = try runCommand(5, expectedSeq: 5, maxSteps: 50, stepMS: 5)
    let swRtx = try lab.virtualSwitchSnapshot(swId)
    let dropCount = swRtx.packets.filter { $0.action == .drop }.count
    try checkCase("lwip.fault.packet_loss_rtx", source: .mixed,
                  tRtx.stage >= 6 && tRtx.tcpRetransmitCount >= 1
                  && tRtx.tcpEchoMatched == 2 && tRtx.tcpClosedClean == 2
                  && tRtx.isPbufBalanced && dropCount >= 1,
                  "注入丢包后 LwIP 虚拟时间定时器触发 TCP SYN 重传并完成回显与关闭")

    // 7. 注入断链：PHY 断链触发 netif 链路回调、TCP 建连超时中止且 pbuf 完全回收
    try lab.ethernetPHYSetLink(phyId, up: false, speed: .mbps10, fullDuplex: false)
    let tDown = try runCommand(6, expectedSeq: 6, maxSteps: 60, stepMS: 5)
    try checkCase("lwip.fault.link_down_timeout", source: .mixed,
                  tDown.stage >= 7 && !tDown.netifLinkUp
                  && tDown.linkCallbackCount >= 2
                  && tDown.tcpTimeoutCount >= 1 && tDown.tcpState == .timedOut
                  && tDown.isPbufBalanced,
                  "注入断链后触发 netif 链路回调、TCP 超时中止且 pbuf 缓存无泄漏")

    // 8. 恢复链路：ICMP seq=202 + UDP 恢复收发，并用数据包序列与固件计数交叉核对同一会话
    try lab.ethernetPHYSetLink(phyId, up: true, speed: .mbps100, fullDuplex: true)
    let tRec = try runCommand(7, expectedSeq: 7, maxSteps: 40, stepMS: 5)
    let swFinal = try lab.virtualSwitchSnapshot(swId)
    let audit = LwIPSessionAudit.verify(telemetry: tRec, switchSnapshot: swFinal, mcuMAC: netifCfg.macAddress)
    try checkCase("lwip.recovery.session_audit", source: .mixed,
                  tRec.stage >= 8 && tRec.netifLinkUp && tRec.linkCallbackCount >= 3
                  && tRec.icmpTxCount == 2 && tRec.icmpRxCount == 2 && tRec.icmpLastSeq == 202
                  && tRec.udpTxCount == 2 && tRec.udpRxCount == 2 && tRec.udpEchoMatched == 2
                  && tRec.isPbufBalanced
                  && audit.mcuSourceMACMatched && audit.countsConsistent && audit.droppedPackets >= 1,
                  "恢复链路后完成 ICMP/UDP 恢复，且交换机数据包序列与固件端计数核实为同一隔离会话")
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

func checkNetworkAssistant(install: RenodeInstallation, firmware: Firmware) throws {
    let naId = UUID()
    var options = BoardOptions()
    options.networkAssistants = [
        NetworkAssistantAttachment(
            id: naId,
            name: "TCP/UDP 网络调试助手",
            config: NetworkAssistantConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.networkAssistantSnapshot(naId)
    try check(initSnap.assistantName == "NetDebug-0" && initSnap.sessionCount == 3 && initSnap.activeSessionCount == 3
              && initSnap.sessions[0].state == .listen
              && initSnap.sessions[1].state == .established
              && initSnap.sessions[2].state == .bound,
              "网络调试助手挂载成功且默认 TCP Server(listen) / TCP Client(established) / UDP(bound) 就绪")

    // TCP Server: simulate peer connect, send payload with auto-echo, then disconnect
    try lab.networkAssistantSimulatePeerConnect(naId, sessionId: 0, peerIP: "192.168.1.100", peerPort: 41234)
    try lab.networkAssistantSend(naId, sessionId: 0, payload: Data("PING-TCP".utf8))
    let tcpSnap = try lab.networkAssistantSnapshot(naId)
    try check(tcpSnap.sessions[0].state == .established && tcpSnap.sessions[0].txFrames == 1 && tcpSnap.sessions[0].rxFrames == 1,
              "TCP Server 会话模拟客户端连入并完成收发回显闭环")

    // UDP: send and inject receive
    try lab.networkAssistantSend(naId, sessionId: 2, payload: Data([0xAA, 0x55, 0x01, 0x02]), dstIP: "192.168.1.100", dstPort: 9000)
    try lab.networkAssistantInjectReceive(naId, sessionId: 2, payload: Data("UDP-OK".utf8), srcIP: "192.168.1.100", srcPort: 9000)
    let udpSnap = try lab.networkAssistantSnapshot(naId)
    try check(udpSnap.sessions[2].txFrames == 1 && udpSnap.sessions[2].rxFrames == 2 && udpSnap.logs.count >= 5,
              "UDP 会话完成 HEX 发送、自动回显与对端接收注入并写入通信日志")

    // Disconnect TCP Server peer -> returns to listen
    try lab.networkAssistantSimulatePeerDisconnect(naId, sessionId: 0)
    let discSnap = try lab.networkAssistantSnapshot(naId)
    try check(discSnap.sessions[0].state == .listen && discSnap.sessions[0].connectedPeerPort == 0,
              "TCP Server 断开对端连接后平滑回到 LISTEN 状态")
}

func checkMQTT(install: RenodeInstallation, firmware: Firmware) throws {
    let mqttId = UUID()
    var options = BoardOptions()
    options.mqttLabs = [
        MQTTAttachment(
            id: mqttId,
            name: "MQTT 3.1.1 实验环境",
            config: MQTTConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.mqttSnapshot(mqttId)
    try check(initSnap.brokerName == "MQTT-Lab-0" && initSnap.state == .connected && initSnap.subscriptions.count == 2,
              "MQTT 实验环境挂载成功且自动连入 Broker 并加载 2 条默认通配符订阅")

    // Publish matching wildcard topic + retain flag
    try lab.mqttPublish(mqttId, topic: "stm32/cmd/led", payload: Data("LED1_ON".utf8), qos: .qos1, retain: true, fromBroker: false)
    let pubSnap = try lab.mqttSnapshot(mqttId)
    try check(pubSnap.pubTxCount == 1 && pubSnap.pubRxCount == 1 && pubSnap.retainedMessages.count == 1,
              "MQTT 发布匹配 stm32/cmd/# 通配符并缓存 Retained 保留消息")

    // Unexpected disconnect triggers LWT & enters reconnecting state
    try lab.mqttDisconnect(mqttId, unexpected: true)
    let dropSnap = try lab.mqttSnapshot(mqttId)
    try check(dropSnap.state == .reconnecting && dropSnap.disconnectCount == 1
              && dropSnap.events.contains(where: { $0.eventType == .lwt && $0.topic == "stm32/status" }),
              "异常断线自动触发遗嘱消息 LWT (stm32/status) 并进入断线重连状态")

    // Trigger reconnect restores persistent session subscriptions & delivers retained messages
    try lab.mqttTriggerReconnect(mqttId)
    try lab.mqttPing(mqttId)
    let reconnSnap = try lab.mqttSnapshot(mqttId)
    try check(reconnSnap.state == .connected && reconnSnap.reconnectAttempts == 1
              && reconnSnap.subscriptions.count == 2 && reconnSnap.pingCount == 1,
              "断线重连恢复持久会话订阅列表并完成 KeepAlive PINGRESP 心跳验证")
}

func checkModbusTCP(install: RenodeInstallation, firmware: Firmware) throws {
    let mbId = UUID()
    var options = BoardOptions()
    options.modbusTCPServers = [
        ModbusTCPAttachment(
            id: mbId,
            name: "Modbus TCP 工业联调",
            config: ModbusTCPConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)
    let initSnap = try lab.modbusTCPSnapshot(mbId)
    try check(initSnap.serverName == "PLC-ModbusTCP-0" && initSnap.running && initSnap.listenPort == 502 && initSnap.unitId == 1,
              "Modbus TCP 工业服务器挂载成功并在 :502 (Unit 1) 自动监听就绪")

    // FC 0x03 Read Holding Registers [0..2]
    let req03 = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 1, unitId: 1, start: 0, count: 3)
    let resp03 = try lab.modbusTCPExecuteFrame(mbId, request: req03)
    let parsed03 = try ModbusTCPCodec.parseMBAPFrame(resp03)
    let regs03 = try ModbusTCPCodec.parseRegisterResponse(parsed03)
    try check(parsed03.transactionId == 1 && !parsed03.isException && regs03 == [5000, 250, 1000],
              "FC 0x03 读取 3 个工业保持寄存器返回预设值 [5000, 250, 1000]")

    // FC 0x06 Write Single Register HR[2] = 1500 & FC 0x05 Write Single Coil Coil[1] = ON
    let req06 = ModbusTCPCodec.buildWriteSingleRegister(transactionId: 2, unitId: 1, address: 2, value: 1500)
    let resp06 = try lab.modbusTCPExecuteFrame(mbId, request: req06)
    let parsed06 = try ModbusTCPCodec.parseMBAPFrame(resp06)
    let req05 = ModbusTCPCodec.buildWriteSingleCoil(transactionId: 3, unitId: 1, address: 1, value: true)
    _ = try lab.modbusTCPExecuteFrame(mbId, request: req05)
    let writeSnap = try lab.modbusTCPSnapshot(mbId)
    try check(!parsed06.isException && writeSnap.holdingRegisters[2] == 1500 && writeSnap.coils[1],
              "FC 0x06 写入保持寄存器 HR[2]=1500 且 FC 0x05 置位线圈 Coil[1]=ON")

    // Out-of-range address -> Exception 0x02 (Illegal Data Address)
    let reqErr = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 4, unitId: 1, start: 30, count: 8)
    let respErr = try lab.modbusTCPExecuteFrame(mbId, request: reqErr)
    let parsedErr = try ModbusTCPCodec.parseMBAPFrame(respErr)
    try check(parsedErr.isException && parsedErr.exceptionCode == 0x02,
              "越界寄存器访问返回标准 Modbus 异常码 0x02 (Illegal Data Address)")

    // Fault mode busy -> Exception 0x06
    try lab.modbusTCPSetFaultMode(mbId, mode: .busy)
    let respBusy = try lab.modbusTCPExecuteFrame(mbId, request: req03)
    let parsedBusy = try ModbusTCPCodec.parseMBAPFrame(respBusy)
    try check(parsedBusy.isException && parsedBusy.exceptionCode == 0x06,
              "故障注入模式 busy 返回标准 Modbus 异常码 0x06 (Server Device Busy)")
}

func checkMQTTModbusTCP(install: RenodeInstallation, firmware: Firmware) throws {
    let phyId = UUID()
    let swId = UUID()
    let mqttId = UUID()
    let mbId = UUID()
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
    options.mqttLabs = [
        MQTTAttachment(
            id: mqttId,
            name: "MQTT Broker",
            config: MQTTConfiguration(
                brokerName: "MQTT-Lab-0",
                brokerIP: "192.168.1.50",
                brokerPort: 1883,
                clientId: "stm32f407-node-01",
                cleanSession: false,
                keepAliveSeconds: 60,
                autoReconnect: false,
                reconnectIntervalMS: 3000,
                autoConnect: false,
                lwtTopic: "stm32/status",
                lwtPayload: "offline",
                lwtQos: .qos1,
                lwtRetain: true,
                subscriptions: []
            )
        )
    ]
    options.modbusTCPServers = [
        ModbusTCPAttachment(
            id: mbId,
            name: "PLC-ModbusTCP-0",
            config: ModbusTCPConfiguration()
        )
    ]
    let lab = try LabSession(install: install, firmware: firmware, options: options)

    let telemBase = MQTTModbusClientTelemetry.baseAddress
    let cmdBase: UInt32 = 0x2000_0080
    func readTelemetry() throws -> MQTTModbusClientTelemetry {
        var words: [UInt32] = []
        words.reserveCapacity(MQTTModbusClientTelemetry.wordCount)
        for i in 0..<MQTTModbusClientTelemetry.wordCount {
            words.append(try lab.readRAMWord(telemBase + UInt32(i * 4)))
        }
        return try MQTTModbusClientTelemetry.decode(words: words)
    }
    func runCommand(_ cmd: UInt32, seq: UInt32, maxSteps: Int = 45, stepMS: Int = 5) throws -> MQTTModbusClientTelemetry {
        try lab.writeRAMWord(cmdBase, value: cmd)
        try lab.writeRAMWord(cmdBase + 4, value: seq)
        for _ in 0..<maxSteps {
            try lab.advance(milliseconds: stepMS)
            let snap = try readTelemetry()
            if snap.cmdDone >= seq { return snap }
        }
        let last = try readTelemetry()
        throw LabFailure("mqtt-modbus 固件命令 \(cmd) (seq=\(seq)) 超时未完成 (phase=\(last.phase), done=\(last.cmdDone), err=0x\(String(last.lastError, radix: 16)))")
    }

    // 0. 等待固件启动并完成 ETH/ARP 初始化
    var boot = try readTelemetry()
    for _ in 0..<25 {
        try lab.advance(milliseconds: 5)
        boot = try readTelemetry()
        if boot.isValid && boot.phase >= 1 { break }
    }
    try checkCase("mqtt_modbus.boot", source: .firmware,
                  boot.isValid && boot.phase >= 1 && boot.netTaskEnabled == 1,
                  "真实客户端固件完成原生 ETH 初始化并进入命令待命状态")

    // 1. MQTT 订阅发布、QoS 0/1 确认、拆包重组与粘包连续解码
    let t1 = try runCommand(1, seq: 1)
    let mqtt1 = try lab.mqttSnapshot(mqttId)
    let mqttStream1 = try lab.mqttStreamDiagnostics(mqttId)
    try checkCase("mqtt.stream.sub_pub_split_coalesced", source: .mixed,
                  t1.arpResolvedMask == 3
                  && t1.mqttConnected == 1 && t1.mqttSubAckCount >= 1
                  && t1.mqttQos0TxCount >= 1 && t1.mqttQos1TxCount >= 1 && t1.mqttQos1AckCount >= 1
                  && t1.mqttRxSubMatchCount >= 1
                  && t1.mqttSplitTxCount >= 1 && mqttStream1.splitPacketReassemblies >= 1
                  && t1.mqttCoalescedTxCount >= 1 && mqttStream1.coalescedPacketBatches >= 1
                  && !mqtt1.subscriptions.isEmpty,
                  "固件经真实 TCP 字节流完成 MQTT CONNECT/SUBSCRIBE/PUBLISH(QoS0/1)、拆包重组与粘包解码")

    // 2. MQTT QoS 1 确认丢失 (PUBACK drop) -> 固件超时 DUP=1 重传 -> 恢复确认
    try lab.mqttSetDropNextPubAck(mqttId, count: 1)
    let t2 = try runCommand(2, seq: 2, maxSteps: 60, stepMS: 5)
    let mqttStream2 = try lab.mqttStreamDiagnostics(mqttId)
    try checkCase("mqtt.stream.puback_loss_dup_retransmit", source: .mixed,
                  t2.mqttQos1RetxCount >= 1 && t2.mqttQos1AckCount >= 2
                  && mqttStream2.pubAckDroppedCount >= 1 && mqttStream2.qos1DupCount >= 1,
                  "注入 PUBACK 丢弃后固件触发 DUP=1 重传并由 Broker 去重确认")

    // 3. MQTT 异常断线 (TCP RST) -> LWT 触发 -> 持久化会话重连与 PINGREQ/PINGRESP 保活
    let t3 = try runCommand(3, seq: 3, maxSteps: 60, stepMS: 5)
    let mqtt3 = try lab.mqttSnapshot(mqttId)
    try checkCase("mqtt.stream.disconnect_lwt_reconnect_keepalive", source: .mixed,
                  t3.mqttReconnectCount >= 1 && t3.mqttPingRespCount >= 1
                  && mqtt3.reconnectAttempts >= 1 && mqtt3.pingCount >= 1
                  && mqtt3.events.contains(where: { $0.eventType == .lwt }),
                  "异常 RST 断线触发 LWT 遗嘱消息，固件持久会话重连并完成 KeepAlive PINGRESP")

    // 4. Modbus TCP FC 0x03 读保持寄存器、FC 0x06 写 HR[2]=1555、拆包重组与粘包批量解码
    let t4 = try runCommand(4, seq: 4, maxSteps: 60, stepMS: 5)
    let mb4 = try lab.modbusTCPSnapshot(mbId)
    let mbStream4 = try lab.modbusTCPStreamDiagnostics(mbId)
    try checkCase("modbus_tcp.stream.rw_split_coalesced", source: .mixed,
                  t4.modbusReadOkCount >= 1 && t4.modbusReadHr0 == 5000 && t4.modbusReadHr1 == 250 && t4.modbusReadHr2 == 1000
                  && t4.modbusWriteOkCount >= 1 && mb4.holdingRegisters[2] == 1555
                  && t4.modbusSplitOkCount >= 1 && mbStream4.splitFrameReassemblies >= 1
                  && t4.modbusCoalescedOkCount >= 1 && mbStream4.coalescedFrameBatches >= 1
                  && t4.modbusTidMatchCount >= 4 && t4.modbusTidMismatchCount == 0,
                  "固件经真实 TCP 字节流完成 Modbus FC 0x03/0x06、事务号匹配、拆包重组与粘包批量解码")

    // 5. Modbus TCP PLC 忙异常 (0x06)
    try lab.modbusTCPSetFaultMode(mbId, mode: .busy)
    let t5 = try runCommand(5, seq: 5)
    let mbStream5 = try lab.modbusTCPStreamDiagnostics(mbId)
    try checkCase("modbus_tcp.stream.plc_busy", source: .mixed,
                  t5.modbusBusyExcCount >= 1 && mbStream5.busyExceptions >= 1,
                  "注入 PLC 忙故障后固件收到并核实 Modbus 0x06 异常响应")

    // 6. Modbus TCP 错误协议 ID (PID != 0x0000) 拒收 + 正常 FIN 断连
    try lab.modbusTCPSetFaultMode(mbId, mode: .badProtocol)
    let t6 = try runCommand(6, seq: 6)
    try lab.modbusTCPSetFaultMode(mbId, mode: .none)
    let mqttFinal = try lab.mqttSnapshot(mqttId)
    let mqttStreamFinal = try lab.mqttStreamDiagnostics(mqttId)
    let mbFinal = try lab.modbusTCPSnapshot(mbId)
    let mbStreamFinal = try lab.modbusTCPStreamDiagnostics(mbId)
    let e2eAudit = MQTTModbusSessionAudit.verifyEndToEnd(
        telemetry: t6,
        mqttSnap: mqttFinal,
        mqttStream: mqttStreamFinal,
        modbusSnap: mbFinal,
        modbusStream: mbStreamFinal
    )
    try checkCase("mqtt_modbus.e2e_audit", source: .mixed,
                  t6.modbusBadPidRejectCount >= 1 && mbStreamFinal.badProtocolResponses >= 1 && e2eAudit.passed,
                  "错误协议 ID 拒收及 MQTT/Modbus TCP 全流程报文与固件业务结果交叉核对一致")

    // 7. 关闭 MCU 网络任务后推进仿真 50 ms，确认对端不得自行生成任何业务更新
    let t7 = try runCommand(7, seq: 7)
    let mqttBeforeIdle = try lab.mqttSnapshot(mqttId)
    let mbBeforeIdle = try lab.modbusTCPSnapshot(mbId)
    try lab.advance(milliseconds: 50)
    let mqttAfterIdle = try lab.mqttSnapshot(mqttId)
    let mbAfterIdle = try lab.modbusTCPSnapshot(mbId)
    let idleAudit = MQTTModbusSessionAudit.verifyNoAutonomousUpdates(
        beforeMqtt: mqttBeforeIdle,
        afterMqtt: mqttAfterIdle,
        beforeModbus: mbBeforeIdle,
        afterModbus: mbAfterIdle
    )
    try checkCase("mqtt_modbus.no_autonomous_updates", source: .mixed,
                  t7.netTaskEnabled == 0 && idleAudit.passed,
                  "关闭 MCU 网络任务后推进仿真 50 ms，MQTT Broker 与 Modbus TCP 服务器均零自行业务更新")
}
