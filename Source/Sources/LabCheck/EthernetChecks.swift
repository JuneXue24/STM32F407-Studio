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
