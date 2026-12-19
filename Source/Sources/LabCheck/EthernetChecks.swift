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
