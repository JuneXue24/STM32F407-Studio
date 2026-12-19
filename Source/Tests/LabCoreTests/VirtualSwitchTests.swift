import XCTest
@testable import LabCore

final class VirtualSwitchTests: XCTestCase {
    func testDefaultConfigurationAndValidation() throws {
        let cfg = try VirtualSwitchConfiguration().checked()
        XCTAssertEqual(cfg.switchName, "LAN-SW0")
        XCTAssertEqual(cfg.nodes.count, 3)
        XCTAssertTrue(cfg.summary.contains("LAN-SW0"))
        XCTAssertTrue(cfg.summary.contains("4 端口"))

        var badPort = VirtualSwitchConfiguration()
        badPort.nodes[0].portIndex = 0
        XCTAssertThrowsError(try badPort.checked())

        var dupPort = VirtualSwitchConfiguration()
        dupPort.nodes[1].portIndex = dupPort.nodes[0].portIndex
        XCTAssertThrowsError(try dupPort.checked())

        var dupMac = VirtualSwitchConfiguration()
        dupMac.nodes[1].macAddress = dupMac.nodes[0].macAddress
        XCTAssertThrowsError(try dupMac.checked())

        var badLoss = VirtualSwitchConfiguration()
        badLoss.lossPercent = 101
        XCTAssertThrowsError(try badLoss.checked())
    }

    func testSnapshotParsingAndPacketFiltering() throws {
        let raw = "LAN-SW0,4,300,5,1000,1,12,1536,8,3,4,1,0,2,2|0,STM32-ETH,eth_mac,02-00-40-7E-01-01,192.168.1.101,1,0,5,4,0;1,Gateway,virtual_node,02-00-5E-00-00-01,192.168.1.1,1,1,4,5,0|02-00-40-7E-01-01,0,5;02-00-5E-00-00-01,1,4|1,1,13,FLOOD,ARP,42,02-00-5E-00-00-01,FF-FF-FF-FF-FF-FF,REQ:192.168.1.1->192.168.1.20;2,2,2,FWD,ICMP,74,02-00-5E-00-00-20,02-00-5E-00-00-01,192.168.1.20->192.168.1.1"
        let snap = try VirtualSwitchSnapshot.parse(raw)
        XCTAssertEqual(snap.switchName, "LAN-SW0")
        XCTAssertEqual(snap.portCount, 4)
        XCTAssertEqual(snap.lossPercent, 5)
        XCTAssertEqual(snap.latencyUS, 1000)
        XCTAssertEqual(snap.totalFrames, 12)
        XCTAssertEqual(snap.ports.count, 2)
        XCTAssertEqual(snap.macTable.count, 2)
        XCTAssertEqual(snap.packets.count, 2)
        XCTAssertEqual(snap.packets[0].action, .flood)
        XCTAssertEqual(snap.packets[1].action, .forward)

        let arpOnly = VirtualSwitchEngine.filterPackets(snap.packets, protocolFilter: "ARP")
        XCTAssertEqual(arpOnly.count, 1)
        XCTAssertEqual(arpOnly[0].sequence, 1)

        let port2All = VirtualSwitchEngine.filterPackets(snap.packets, protocolFilter: "ALL", portFilter: 2)
        XCTAssertEqual(port2All.count, 2)

        let port2Icmp = VirtualSwitchEngine.filterPackets(snap.packets, protocolFilter: "ICMP", portFilter: 2, query: "192.168.1.20")
        XCTAssertEqual(port2Icmp.count, 1)
        XCTAssertEqual(port2Icmp[0].protocolName, "ICMP")
    }

    func testL2EngineLearningForwardingAndLinkDownPrune() {
        var engine = VirtualSwitchEngine(linkUpPorts: [0, 1, 2, 3])
        // First unicast to unknown destination floods all other up ports
        let r1 = engine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:20")
        XCTAssertEqual(r1.action, .flood)
        XCTAssertEqual(r1.egressPorts, [0, 2, 3])
        XCTAssertEqual(engine.macTable["02:00:5E:00:00:01"], 1)

        // Reply from port 2 learns port 2 and forwards directly to port 1
        let r2 = engine.forward(ingressPort: 2, srcMAC: "02:00:5E:00:00:20", dstMAC: "02:00:5E:00:00:01")
        XCTAssertEqual(r2.action, .forward)
        XCTAssertEqual(r2.egressPorts, [1])
        XCTAssertEqual(engine.macTable["02:00:5E:00:00:20"], 2)

        // Same-port destination is filtered
        let r3 = engine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:01")
        XCTAssertEqual(r3.action, .filter)
        XCTAssertTrue(r3.egressPorts.isEmpty)

        // Link down prunes MAC entries on that port
        engine.setPortLink(2, up: false)
        XCTAssertNil(engine.macTable["02:00:5E:00:00:20"])
        let r4 = engine.forward(ingressPort: 1, srcMAC: "02:00:5E:00:00:01", dstMAC: "02:00:5E:00:00:20")
        XCTAssertEqual(r4.action, .flood)
        XCTAssertEqual(r4.egressPorts, [0, 3])
    }

    func testWiringValidationCoexistsWithEthPHYAndRejectsDuplicateSwitch() throws {
        let phy = ModuleSpec.template(.ethernetPHY)
        let sw1 = ModuleSpec.template(.virtualSwitch)
        let validated = try WiringValidator.validate([phy, sw1])
        XCTAssertEqual(validated.count, 2)

        let sw2 = ModuleSpec.template(.virtualSwitch)
        XCTAssertThrowsError(try WiringValidator.validate([sw1, sw2]))
    }

    func testModuleSpecRoundTrip() throws {
        let spec = ModuleSpec.template(.virtualSwitch)
        let encoded = try JSONEncoder().encode(spec)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: encoded)
        XCTAssertEqual(decoded.kind, .virtualSwitch)
        XCTAssertEqual(decoded.virtualSwitch?.switchName, "LAN-SW0")
        XCTAssertEqual(decoded.virtualSwitch?.nodes.count, 3)
    }
}
