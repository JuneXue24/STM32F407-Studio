import Foundation
import LabCore

/// Phase 12 · v0.38.4 多 MCU I²C 和 SPI 跨机验收：
/// 1) 启动前能力门禁：未支持的 I²C/SPI 从机模式在启动前必须显式拦截报错；
/// 2) 独立多 MCU I²C1 网络：主机经 Repeated START + 时钟拉伸读取另一块 MCU 生成的递增数据，
///    核对主从缓冲区与总线抓包，覆盖无应答（NACK）与重复地址冲突；
/// 3) 独立多 MCU SPI1 网络：主机绑定 SCK/MOSI/MISO/独立 CS 与 Mode 0–3 读取递增数据，
///    核对主从缓冲区与抓包，覆盖错误片选、模式不匹配与双从机同时选中（MISO 竞争）。
func checkMultiMCUI2CSPI(install: RenodeInstallation, firmwareDir: URL) throws {
    let dir = firmwareDir.hasDirectoryPath ? firmwareDir : firmwareDir.deletingLastPathComponent()
    let f407URL = dir.appendingPathComponent("link407.elf")
    let f103URL = dir.appendingPathComponent("mini103.elf")

    // 1. 启动前从机能力拦截验证（不启动 Renode 即明确拒绝未支持模式）
    var i2cPreLaunchRejected = false
    do {
        let badI2C = BoardNetwork(
            nodes: [
                try BoardNode(profile: .xyd407, name: "F407-I2C-M", url: f407URL, i2cRole: .master),
                try BoardNode(profile: .mini103, name: "F103-I2C-10Bit", url: f103URL, i2cRole: .slave, i2cAddress: 0x21, i2cSlaveModes: [.tenBitAddress])
            ],
            link: .i2c1
        )
        try badI2C.validate()
    } catch is MultiMCUSlaveCapabilityError {
        i2cPreLaunchRejected = true
    }

    var spiPreLaunchRejected = false
    do {
        let badSPI = BoardNetwork(
            nodes: [
                try BoardNode(profile: .xyd407, name: "F407-SPI-M", url: f407URL, spiRole: .master, spiMode: .mode0),
                try BoardNode(profile: .mini103, name: "F103-SPI-16Bit", url: f103URL, spiRole: .slave, spiMode: .mode0, spiCSChannel: 0, spiSlaveModes: [.frame16Bit])
            ],
            link: .spi1
        )
        try badSPI.validate()
    } catch is MultiMCUSlaveCapabilityError {
        spiPreLaunchRejected = true
    }

    try checkCase(
        "multii2cspi.prelaunch_capability_gate", source: .model,
        i2cPreLaunchRejected && spiPreLaunchRejected,
        "多 MCU I²C/SPI 未支持从机模式启动前拦截 · i2c10BitRejected=\(i2cPreLaunchRejected) spi16BitRejected=\(spiPreLaunchRejected)"
    )

    // 2. 独立多 MCU I²C1 网络（1 主 2 从：F407 主机 + F103 从机1(0x21) + F103 从机2(0x22)）
    let i2cNet = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-I2C-Master", url: f407URL, i2cRole: .master),
            try BoardNode(
                profile: .mini103,
                name: "F103-I2C-Slave1",
                url: f103URL,
                i2cRole: .slave,
                i2cAddress: 0x21,
                i2cSlaveModes: [.sevenBitAddress, .clockStretching],
                i2cClockStretchUS: 40
            ),
            try BoardNode(
                profile: .mini103,
                name: "F103-I2C-Slave2",
                url: f103URL,
                i2cRole: .slave,
                i2cAddress: 0x22,
                i2cSlaveModes: [.sevenBitAddress],
                i2cClockStretchUS: 0
            )
        ],
        link: .i2c1
    )
    let i2cRes = try i2cNet.runMultiI2CTrial(install: install, readCount: 4)
    let i2cCleanEvent = i2cRes.snapshot.events.first(where: { $0.acked && $0.repeatedStart && !$0.duplicateConflict })
    let i2cBuffersMatch = !i2cRes.masterRxHex.isEmpty
        && i2cRes.masterRxHex == i2cRes.slave1TxHex
        && i2cRes.masterRxHex == "20212223"
        && i2cCleanEvent?.payloadHex == i2cRes.masterRxHex
    try checkCase(
        "multii2c.incrementing_rstart_stretch", source: .firmware,
        i2cBuffersMatch
            && i2cRes.snapshot.repeatedStarts >= 1
            && i2cRes.snapshot.clockStretches >= 1
            && i2cRes.snapshot.openDrainFaults == 0,
        "多 MCU I²C 主从递增数据缓冲与抓包核对（Repeated START + 时钟拉伸） · rx=\(i2cRes.masterRxHex) slaveTx=\(i2cRes.slave1TxHex) stretches=\(i2cRes.snapshot.clockStretches)"
    )

    try checkCase(
        "multii2c.nack_and_duplicate_address", source: .firmware,
        i2cRes.snapshot.nackCount >= 1
            && i2cRes.snapshot.duplicateAddressConflicts >= 1
            && i2cRes.snapshot.events.contains(where: { !$0.acked && !$0.duplicateConflict })
            && i2cRes.snapshot.events.contains(where: { $0.duplicateConflict }),
        "多 MCU I²C 无应答与重复地址冲突 · nacks=\(i2cRes.snapshot.nackCount) dupAddr=\(i2cRes.snapshot.duplicateAddressConflicts)"
    )

    // 3. 独立多 MCU SPI1 网络（1 主 2 从：F407 主机 Mode 0 + F103 从机1(CS0) + F103 从机2(CS1)）
    let spiNet = BoardNetwork(
        nodes: [
            try BoardNode(profile: .xyd407, name: "F407-SPI-Master", url: f407URL, spiRole: .master, spiMode: .mode0),
            try BoardNode(profile: .mini103, name: "F103-SPI-Slave1", url: f103URL, spiRole: .slave, spiMode: .mode0, spiCSChannel: 0, spiSlaveModes: [.standardFullDuplex8Bit]),
            try BoardNode(profile: .mini103, name: "F103-SPI-Slave2", url: f103URL, spiRole: .slave, spiMode: .mode0, spiCSChannel: 1, spiSlaveModes: [.standardFullDuplex8Bit])
        ],
        link: .spi1
    )
    let spiRes = try spiNet.runMultiSPITrial(install: install, byteCount: 4)
    let spiCleanEvent = spiRes.snapshot.events.first(where: { !$0.wrongCS && !$0.modeMismatch && !$0.dualCSContention })
    let spiBuffersMatch = !spiRes.cleanRxHex.isEmpty
        && spiRes.cleanRxHex == spiRes.slave1TxHex
        && spiRes.cleanRxHex == "40414243"
        && spiCleanEvent?.misoHex == spiRes.cleanRxHex
    try checkCase(
        "multispi.incrementing_buffer_and_capture", source: .firmware,
        spiBuffersMatch && spiRes.snapshot.cleanTransfers >= 1,
        "多 MCU SPI 主从递增数据缓冲与抓包核对 · rx=\(spiRes.cleanRxHex) slaveTx=\(spiRes.slave1TxHex)"
    )

    try checkCase(
        "multispi.wrong_cs_mode_mismatch_dual_cs", source: .firmware,
        spiRes.snapshot.wrongCSCount >= 1
            && spiRes.snapshot.modeMismatchCount >= 1
            && spiRes.snapshot.dualCSContentionCount >= 1
            && spiRes.snapshot.events.contains(where: { $0.wrongCS && $0.misoHex == "FFFF" })
            && spiRes.snapshot.events.contains(where: { $0.modeMismatch })
            && spiRes.snapshot.events.contains(where: { $0.dualCSContention }),
        "多 MCU SPI 错误片选/模式不匹配/双从机同时选中 · wrongCS=\(spiRes.snapshot.wrongCSCount) modeMismatch=\(spiRes.snapshot.modeMismatchCount) dualCS=\(spiRes.snapshot.dualCSContentionCount)"
    )
}
