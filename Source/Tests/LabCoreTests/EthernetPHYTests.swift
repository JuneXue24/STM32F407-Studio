import Foundation
import XCTest
@testable import LabCore

final class EthernetPHYTests: XCTestCase {
    func testConfigurationValidation() throws {
        let valid = try EthernetPHYConfiguration().checked()
        XCTAssertEqual(valid.chip, .lan8720a)
        XCTAssertEqual(valid.phyAddress, 0)
        XCTAssertEqual(valid.speed, .mbps100)

        var badAddr = EthernetPHYConfiguration()
        badAddr.phyAddress = 32
        XCTAssertThrowsError(try badAddr.checked())

        var badMAC = EthernetPHYConfiguration()
        badMAC.macAddress = "02:00:40:7E"
        XCTAssertThrowsError(try badMAC.checked())

        var badReset = EthernetPHYConfiguration()
        badReset.resetPin = "PZ9"
        XCTAssertThrowsError(try badReset.checked())

        var validReset = EthernetPHYConfiguration()
        validReset.resetPin = "pd3"
        XCTAssertEqual(try validReset.checked().resetPin, "PD3")
    }

    func testPHYIdentifiersAndVendorStatusRegisters() {
        XCTAssertEqual(EthernetPHYChip.lan8720a.phyID1, 0x0007)
        XCTAssertEqual(EthernetPHYChip.lan8720a.phyID2, 0xC0F1)
        XCTAssertEqual(EthernetPHYChip.dp83848.phyID1, 0x2000)
        XCTAssertEqual(EthernetPHYChip.dp83848.phyID2, 0x5C90)
        XCTAssertEqual(EthernetPHYChip.ksz8081.phyID1, 0x0022)
        XCTAssertEqual(EthernetPHYChip.ksz8081.phyID2, 0x1560)

        let lan100FD = EthernetFrameCodec.expectedStatusRegisters(chip: .lan8720a, linkUp: true, speed: .mbps100, fullDuplex: true, autoNegComplete: true)
        XCTAssertEqual(lan100FD.bmsr & 0x0024, 0x0024)
        XCTAssertEqual(lan100FD.vendor, 0x1058)

        let dp10HD = EthernetFrameCodec.expectedStatusRegisters(chip: .dp83848, linkUp: true, speed: .mbps10, fullDuplex: false, autoNegComplete: true)
        XCTAssertEqual(dp10HD.vendor, 0x0013)

        let ksz100FD = EthernetFrameCodec.expectedStatusRegisters(chip: .ksz8081, linkUp: true, speed: .mbps100, fullDuplex: true, autoNegComplete: true)
        XCTAssertEqual(ksz100FD.vendor, 0x0006)
    }

    func testARPAndICMPFrameCodec() throws {
        let arp = try XCTUnwrap(EthernetFrameCodec.buildARPRequest(
            srcMAC: "02:00:5E:00:00:10",
            srcIP: "192.168.1.10",
            targetIP: "192.168.1.101"
        ))
        XCTAssertEqual(arp.count, 42)
        let arpHdr = try XCTUnwrap(EthernetFrameCodec.parseHeader(arp))
        XCTAssertEqual(arpHdr.dstMAC, "FF:FF:FF:FF:FF:FF")
        XCTAssertEqual(arpHdr.srcMAC, "02:00:5E:00:00:10")
        XCTAssertEqual(arpHdr.etherType, 0x0806)

        let ping = try XCTUnwrap(EthernetFrameCodec.buildICMPPing(
            srcMAC: "02:00:5E:00:00:10",
            dstMAC: "02:00:40:7E:01:01",
            srcIP: "192.168.1.10",
            dstIP: "192.168.1.101",
            sequence: 7
        ))
        let pingHdr = try XCTUnwrap(EthernetFrameCodec.parseHeader(ping))
        XCTAssertEqual(pingHdr.etherType, 0x0800)
        // Verify IPv4 & ICMP checksums validate to 0
        XCTAssertEqual(EthernetFrameCodec.internetChecksum(ping.subdata(in: 14..<34)), 0)
        XCTAssertEqual(EthernetFrameCodec.internetChecksum(ping.subdata(in: 34..<ping.count)), 0)
    }

    func testSnapshotParsing() throws {
        let raw = "LAN8720A,0,02-00-40-7E-01-01,192.168.1.101,1,100,1,1,1,1,1,1,1,1,3100,782C,1058,00010040,3,5,180,320,12,4,1,0,2|RX:ARP:42:02-00-5E-00-00-10:FF-FF-FF-FF-FF-FF;RX:IPv4:56:02-00-5E-00-00-10:02-00-40-7E-01-01"
        let snap = try EthernetPHYSnapshot.parse(raw)
        XCTAssertEqual(snap.chip, .lan8720a)
        XCTAssertEqual(snap.macAddress, "02:00:40:7E:01:01")
        XCTAssertTrue(snap.linkUp)
        XCTAssertEqual(snap.speedMbps, 100)
        XCTAssertEqual(snap.bmsr, 0x782C)
        XCTAssertEqual(snap.vendorStatus, 0x1058)
        XCTAssertEqual(snap.dmasr, 0x00010040)
        XCTAssertEqual(snap.mdioReads, 12)
        XCTAssertEqual(snap.frames.count, 2)
        XCTAssertEqual(snap.frames[0].protocolName, "ARP")
        XCTAssertEqual(snap.frames[1].length, 56)
    }

    func testWiringConstraintsAndJSONRoundTrip() throws {
        let phy1 = ModuleSpec.template(.ethernetPHY)
        var phy2 = ModuleSpec.template(.ethernetPHY)
        phy2.id = UUID()
        phy2.name = "DP83848 备用"
        phy2.ethernetPHY?.chip = .dp83848
        phy2.ethernetPHY?.phyAddress = 1
        XCTAssertThrowsError(try WiringValidator.validate([phy1, phy2]))

        // Coexistence with W5500 when resetPin is empty (hardware RC reset)
        let w5500 = ModuleSpec.template(.w5500)
        let validated = try WiringValidator.validate([phy1, w5500])
        XCTAssertEqual(validated.count, 2)

        let data = try JSONEncoder().encode(ModuleFile(modules: [phy1]))
        let decoded = try JSONDecoder().decode(ModuleFile.self, from: data)
        XCTAssertEqual(decoded.modules.first?.kind, .ethernetPHY)
        XCTAssertEqual(decoded.modules.first?.ethernetPHY?.chip, .lan8720a)
    }

    func testMACBackendComparison() {
        let cmp = EthernetMACBackendComparison.active
        XCTAssertEqual(cmp.selected, .xydSTM32EthMAC)
        XCTAssertTrue(cmp.selected.supportsIsolatedVirtualSwitch)
        XCTAssertFalse(cmp.selected.usesHostPhysicalNetwork)
        XCTAssertEqual(cmp.candidates.count, 2)
        XCTAssertFalse(cmp.rationale.isEmpty)
    }

    func testDMADiagnosticsParsing() throws {
        let diag = try EthernetDMADiagnostics.parse(
            "ETHDIAG_20000400,20000440,20000430,20000470,20000980,20000B80,2,2,1,1,1,00008400,002A0300,9"
        )
        XCTAssertEqual(diag.dmatdlar, 0x2000_0400)
        XCTAssertEqual(diag.dmardlar, 0x2000_0440)
        XCTAssertEqual(diag.dmachtdr, 0x2000_0430)
        XCTAssertEqual(diag.dmachrdr, 0x2000_0470)
        XCTAssertEqual(diag.txRingWraps, 2)
        XCTAssertEqual(diag.rxRingWraps, 2)
        XCTAssertEqual(diag.tbuEvents, 1)
        XCTAssertEqual(diag.rbuEvents, 1)
        XCTAssertEqual(diag.txLinkDrops, 1)
        XCTAssertEqual(diag.lastTxDescStatus, 0x0000_8400)
        XCTAssertEqual(diag.lastRxDescStatus, 0x002A_0300)
        XCTAssertEqual(diag.irqCount, 9)
        XCTAssertThrowsError(try EthernetDMADiagnostics.parse("BAD"))
    }

    func testDescriptorWordDecoding() {
        let txOk = EthernetDescriptorWord.decodeTX(0x7020_0000)
        XCTAssertFalse(txOk.ownedByDMA)
        XCTAssertFalse(txOk.errorSummary)
        XCTAssertFalse(txOk.noCarrier)
        XCTAssertTrue(txOk.endOfRing)
        XCTAssertTrue(txOk.firstSegment)
        XCTAssertTrue(txOk.lastSegment)

        let txLinkDown = EthernetDescriptorWord.decodeTX(0x7000_8400)
        XCTAssertFalse(txLinkDown.ownedByDMA)
        XCTAssertTrue(txLinkDown.errorSummary)
        XCTAssertTrue(txLinkDown.noCarrier)

        let rxOk = EthernetDescriptorWord.decodeRX(0x002A_0300)
        XCTAssertFalse(rxOk.ownedByDMA)
        XCTAssertFalse(rxOk.errorSummary)
        XCTAssertTrue(rxOk.firstDescriptor)
        XCTAssertTrue(rxOk.lastDescriptor)
        XCTAssertEqual(rxOk.frameLength, 42)
    }

    func testLwIPNetifConfigValidation() throws {
        let valid = try LwIPNetifConfig.defaultIsolated.checked()
        XCTAssertEqual(valid.ipAddress, "192.168.1.101")
        XCTAssertEqual(valid.mtu, 1500)
        XCTAssertFalse(valid.usesHostPhysicalNetwork)

        var badHost = LwIPNetifConfig.defaultIsolated
        badHost.usesHostPhysicalNetwork = true
        XCTAssertThrowsError(try badHost.checked())

        var badMTU = LwIPNetifConfig.defaultIsolated
        badMTU.mtu = 400
        XCTAssertThrowsError(try badMTU.checked())

        var badIP = LwIPNetifConfig.defaultIsolated
        badIP.ipAddress = "999.1.1.1"
        XCTAssertThrowsError(try badIP.checked())
    }

    func testLwIPTelemetryAndSessionAudit() throws {
        let words: [UInt32] = [
            LwIPStackTelemetry.expectedMagic, 8, 0, 7, 140, 1, 3, 18, 15,
            18, 18, 0, 420, 15, 15, 140,
            1, 1, 0xC0A8_0114,
            2, 2, 202,
            2, 2, 2,
            LwIPTCPState.closed.rawValue, 8, 6, 1, 1, 2, 2
        ]
        let tel = try LwIPStackTelemetry.decode(words: words)
        XCTAssertEqual(tel.magic, LwIPStackTelemetry.expectedMagic)
        XCTAssertTrue(tel.isPbufBalanced)
        XCTAssertEqual(tel.formattedResolvedIP, "192.168.1.20")
        XCTAssertEqual(tel.tcpState, .closed)
        XCTAssertEqual(tel.tcpRetransmitCount, 1)
        XCTAssertEqual(tel.tcpTimeoutCount, 1)

        var leakWords = words
        leakWords[11] = 1
        let leakTel = try LwIPStackTelemetry.decode(words: leakWords)
        XCTAssertFalse(leakTel.isPbufBalanced)

        let swRaw = "LAN-SW0,4,300,0,0,1,18,1500,15,2,3,1,0,2,18|0,STM32-ETH,eth_mac,02-00-40-7E-01-01,192.168.1.101,1,0,18,15,0|02-00-40-7E-01-01,0,18|" + [
            "1,0,14,FLOOD,ARP,42,02-00-40-7E-01-01,FF-FF-FF-FF-FF-FF,REQ:192.168.1.101->192.168.1.20",
            "2,2,1,FWD,ARP,42,02-00-5E-00-00-20,02-00-40-7E-01-01,REPLY:192.168.1.20->192.168.1.101",
            "3,0,4,FWD,ICMP,56,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101->192.168.1.20",
            "4,2,1,FWD,ICMP,56,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20->192.168.1.101",
            "5,0,4,FWD,ICMP,56,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101->192.168.1.20",
            "6,2,1,FWD,ICMP,56,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20->192.168.1.101",
            "7,0,4,FWD,UDP,51,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:5001->192.168.1.20:7000[len=9]",
            "8,2,1,FWD,UDP,51,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:5001[len=9]",
            "9,0,4,FWD,UDP,51,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:5001->192.168.1.20:7000[len=9]",
            "10,2,1,FWD,UDP,51,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:5001[len=9]",
            "11,0,0,DROP,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49153->192.168.1.20:7000[SYN:len=0]",
            "12,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[SYN:len=0]",
            "13,2,1,FWD,TCP,54,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[SYN+ACK:len=0]",
            "14,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[ACK:len=0]",
            "15,0,4,FWD,TCP,63,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[PSH+ACK:len=9]",
            "16,2,1,FWD,TCP,63,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[PSH+ACK:len=9]",
            "17,0,4,FWD,TCP,54,02-00-40-7E-01-01,02-00-5E-00-00-20,192.168.1.101:49152->192.168.1.20:7000[FIN+ACK:len=0]",
            "18,2,1,FWD,TCP,54,02-00-5E-00-00-20,02-00-40-7E-01-01,192.168.1.20:7000->192.168.1.101:49152[FIN+ACK:len=0]"
        ].joined(separator: ";")
        let snap = try VirtualSwitchSnapshot.parse(swRaw)
        let audit = LwIPSessionAudit.verify(telemetry: tel, switchSnapshot: snap)
        XCTAssertTrue(audit.mcuSourceMACMatched)
        XCTAssertTrue(audit.countsConsistent)
        XCTAssertEqual(audit.arpPackets, 2)
        XCTAssertEqual(audit.icmpPackets, 4)
        XCTAssertEqual(audit.udpPackets, 4)
        XCTAssertEqual(audit.tcpPackets, 8)
        XCTAssertEqual(audit.droppedPackets, 1)

        let leakAudit = LwIPSessionAudit.verify(telemetry: leakTel, switchSnapshot: snap)
        XCTAssertFalse(leakAudit.countsConsistent)
    }
}
