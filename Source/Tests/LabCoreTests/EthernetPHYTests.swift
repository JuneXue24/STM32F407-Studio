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
}
