import XCTest
@testable import LabCore

final class MultiMCUI2CSPITests: XCTestCase {
    func testSlaveCapabilityMatrixAndPreLaunchGate() {
        // 优先确认 STM32F407 & STM32F103 两种 MCU 的从机能力
        for profile in [BoardProfile.xyd407, BoardProfile.mini103] {
            XCTAssertTrue(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .sevenBitAddress).isSupported)
            XCTAssertTrue(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .clockStretching).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .tenBitAddress).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .dualAddress).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .generalCall).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.i2cSlaveSupport(profile: profile, mode: .smbusAlert).isSupported)

            XCTAssertTrue(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .standardFullDuplex8Bit).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .frame16Bit).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .tiSynchronousMode).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .nssPulseMode).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .hardwareCRC).isSupported)
            XCTAssertFalse(MultiMCUSlaveCapabilityMatrix.spiSlaveSupport(profile: profile, mode: .bidirectionalHalfDuplex).isSupported)
        }

        // 未支持的从机模式必须在启动前显式抛出 MultiMCUSlaveCapabilityError
        XCTAssertThrowsError(try MultiMCUI2CNetworkSimulator(nodes: [
            MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
            MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-S", profile: .mini103, role: .slave, address7Bit: 0x21, slaveModes: [.tenBitAddress])
        ])) { error in
            XCTAssertTrue(error is MultiMCUSlaveCapabilityError)
        }

        XCTAssertThrowsError(try MultiMCUSPINetworkSimulator(nodes: [
            MultiMCUSPINodeConfig(nodeIndex: 0, nodeName: "F407-M", profile: .xyd407, role: .master),
            MultiMCUSPINodeConfig(nodeIndex: 1, nodeName: "F103-S", profile: .mini103, role: .slave, csChannel: 0, slaveModes: [.tiSynchronousMode])
        ])) { error in
            XCTAssertTrue(error is MultiMCUSlaveCapabilityError)
        }
    }

    func testI2CIncrementingRepeatedStartClockStretchNackAndDuplicateAddress() throws {
        var sim = try MultiMCUI2CNetworkSimulator(nodes: [
            MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-Master", profile: .xyd407, role: .master),
            MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-Slave1", profile: .mini103, role: .slave, address7Bit: 0x21, slaveModes: [.sevenBitAddress, .clockStretching], clockStretchUS: 40, initialSeed: 0x20),
            MultiMCUI2CNodeConfig(nodeIndex: 2, nodeName: "F103-Slave2", profile: .mini103, role: .slave, address7Bit: 0x22, slaveModes: [.sevenBitAddress], clockStretchUS: 0, initialSeed: 0x50)
        ])

        // 1. Repeated START + 时钟拉伸 + 主/从缓冲区与抓包三方一致
        let res = sim.masterWriteThenRepeatedStartRead(address: 0x21, registerOffset: 0x04, readCount: 4)
        XCTAssertTrue(res.acked)
        XCTAssertTrue(res.repeatedStartUsed)
        XCTAssertTrue(res.openDrainValid)
        XCTAssertEqual(res.clockStretchCount, 4)
        XCTAssertEqual(res.totalStretchUS, 160)
        XCTAssertEqual(res.masterRxBuffer, [0x20, 0x21, 0x22, 0x23])
        XCTAssertEqual(res.slaveSnapshots.first(where: { $0.nodeIndex == 1 })?.txGeneratedBytes, [0x20, 0x21, 0x22, 0x23])
        XCTAssertEqual(res.events.compactMap { $0.kind == .dataRead ? $0.byte : nil }, [0x20, 0x21, 0x22, 0x23])

        // 2. 无应答（NACK）
        let nack = sim.masterReadIncrementing(address: 0x5A, count: 2)
        XCTAssertFalse(nack.acked)
        XCTAssertFalse(nack.duplicateAddressConflict)
        XCTAssertTrue(nack.masterRxBuffer.isEmpty)

        // 3. 开漏线上拉失效检出
        sim.setPullUp(scl: false, sda: true)
        let odFault = sim.masterReadIncrementing(address: 0x21, count: 2)
        XCTAssertFalse(odFault.openDrainValid)
        XCTAssertFalse(odFault.acked)
        sim.setPullUp(scl: true, sda: true)

        // 4. 重复地址冲突
        var dupSim = try MultiMCUI2CNetworkSimulator(nodes: [
            MultiMCUI2CNodeConfig(nodeIndex: 0, nodeName: "F407-Master", profile: .xyd407, role: .master),
            MultiMCUI2CNodeConfig(nodeIndex: 1, nodeName: "F103-S1", profile: .mini103, role: .slave, address7Bit: 0x21),
            MultiMCUI2CNodeConfig(nodeIndex: 2, nodeName: "F103-S2", profile: .mini103, role: .slave, address7Bit: 0x21)
        ])
        let dupRes = dupSim.masterReadIncrementing(address: 0x21, count: 2)
        XCTAssertTrue(dupRes.duplicateAddressConflict)
        XCTAssertFalse(dupRes.acked)
    }

    func testSPIIncrementingWrongCSModeMismatchAndDualCSContention() throws {
        var sim = try MultiMCUSPINetworkSimulator(nodes: [
            MultiMCUSPINodeConfig(nodeIndex: 0, nodeName: "F407-Master", profile: .xyd407, role: .master, mode: .mode0),
            MultiMCUSPINodeConfig(nodeIndex: 1, nodeName: "F103-Slave1", profile: .mini103, role: .slave, mode: .mode0, csChannel: 0, initialSeed: 0x40),
            MultiMCUSPINodeConfig(nodeIndex: 2, nodeName: "F103-Slave2", profile: .mini103, role: .slave, mode: .mode3, csChannel: 1, initialSeed: 0x80)
        ])

        // 1. 正常 CS0 全双工读取递增数据
        let ok = sim.transfer(assertedCSChannels: [0], masterTxBytes: [0x01, 0x02, 0x03, 0x04])
        XCTAssertFalse(ok.wrongCSUnaddressed)
        XCTAssertFalse(ok.modeMismatchDetected)
        XCTAssertFalse(ok.dualCSContentionDetected)
        XCTAssertEqual(ok.masterRxBuffer, [0x40, 0x41, 0x42, 0x43])
        XCTAssertEqual(ok.slaveSnapshots.first(where: { $0.nodeIndex == 1 })?.txGeneratedBytes, [0x40, 0x41, 0x42, 0x43])
        XCTAssertEqual(ok.capture.misoBytes, [0x40, 0x41, 0x42, 0x43])

        // 2. 错误片选
        let wrong = sim.transfer(assertedCSChannels: [3], masterTxBytes: [0xAA, 0xBB])
        XCTAssertTrue(wrong.wrongCSUnaddressed)
        XCTAssertEqual(wrong.masterRxBuffer, [0xFF, 0xFF])

        // 3. 模式不匹配（Mode 0 vs Mode 3）
        let mismatch = sim.transfer(assertedCSChannels: [1], masterTxBytes: [0x11, 0x22])
        XCTAssertTrue(mismatch.modeMismatchDetected)
        XCTAssertNotEqual(mismatch.masterRxBuffer, [0x80, 0x81])

        // 4. 双从机同时选中（MISO 竞争）
        let dual = sim.transfer(assertedCSChannels: [0, 1], masterTxBytes: [0x55, 0x66])
        XCTAssertTrue(dual.dualCSContentionDetected)
        XCTAssertEqual(dual.selectedSlaveIndices, [1, 2])
    }

    func testDetailedSnapshotsParse() throws {
        let i2cSnap = try MultiMCUI2CDetailedSnapshot.parse(
            "MULTII2C_ 3 3 1 1 1 1 4 0|1 10000 F407-M 21 1 1 0 160 20212223|2 20000 F407-M 5A 1 0 0 0 -"
        )
        XCTAssertEqual(i2cSnap.nodeCount, 3)
        XCTAssertEqual(i2cSnap.repeatedStarts, 1)
        XCTAssertEqual(i2cSnap.duplicateAddressConflicts, 1)
        XCTAssertEqual(i2cSnap.events.count, 2)
        XCTAssertEqual(i2cSnap.events[0].payloadHex, "20212223")

        let spiSnap = try MultiMCUSPIDetailedSnapshot.parse(
            "MULTISPI_ 3 4 1 1 1 1|1 10000 F407-M 1 0 0 0 0 A1A2A3A4 40414243|2 20000 F407-M 8 0 1 0 0 A1A2 FFFF"
        )
        XCTAssertEqual(spiSnap.nodeCount, 3)
        XCTAssertEqual(spiSnap.wrongCSCount, 1)
        XCTAssertEqual(spiSnap.modeMismatchCount, 1)
        XCTAssertEqual(spiSnap.dualCSContentionCount, 1)
        XCTAssertEqual(spiSnap.events.count, 2)
        XCTAssertEqual(spiSnap.events[0].misoHex, "40414243")
    }
}
