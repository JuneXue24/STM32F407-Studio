import Foundation
import XCTest
@testable import LabCore

final class W5500Tests: XCTestCase {
    func testConfigurationValidation() throws {
        let ok = try W5500Configuration(
            spiBus: 2,
            csPin: " pb12 ",
            intPin: " pd6 ",
            rstPin: " pd3 ",
            ipAddress: "192.168.10.50",
            subnetMask: "255.255.255.0",
            gateway: "192.168.10.1",
            macAddress: "00-08-dc-ab-cd-ef",
            linkUp: true,
            loopbackEcho: true
        ).checked()
        XCTAssertEqual(ok.csPin, "PB12")
        XCTAssertEqual(ok.intPin, "PD6")
        XCTAssertEqual(ok.rstPin, "PD3")
        XCTAssertEqual(ok.macAddress, "00:08:DC:AB:CD:EF")

        XCTAssertThrowsError(try W5500Configuration(spiBus: 1).checked())
        XCTAssertThrowsError(try W5500Configuration(csPin: "PB13").checked()) // SPI2 SCK conflict
        XCTAssertThrowsError(try W5500Configuration(csPin: "PB12", intPin: "PB12").checked())
        XCTAssertThrowsError(try W5500Configuration(ipAddress: "192.168.1.999").checked())
        XCTAssertThrowsError(try W5500Configuration(macAddress: "00:08:DC:12").checked())
    }

    func testSPICodecAndUDPHeader() {
        let rd = W5500SPICodec.buildReadFrame(address: 0x0039, bsb: W5500SPICodec.commonBSB, length: 1)
        XCTAssertEqual(rd, Data([0x00, 0x39, 0x00, 0x00]))

        let s0RegBsb = W5500SPICodec.socketRegisterBSB(0)
        let s0TxBsb = W5500SPICodec.socketTxBSB(0)
        let s0RxBsb = W5500SPICodec.socketRxBSB(0)
        XCTAssertEqual(s0RegBsb, 1)
        XCTAssertEqual(s0TxBsb, 2)
        XCTAssertEqual(s0RxBsb, 3)
        XCTAssertEqual(W5500SPICodec.socketRegisterBSB(7), 29)

        let wr = W5500SPICodec.buildWriteFrame(address: 0x0001, bsb: s0RegBsb, data: Data([0x01]))
        XCTAssertEqual(wr, Data([0x00, 0x01, 0x0C, 0x01]))
        let decoded = W5500SPICodec.decodeControlByte(wr[2])
        XCTAssertEqual(decoded.bsb, 1)
        XCTAssertTrue(decoded.write)
        XCTAssertEqual(decoded.opMode, 0)

        let hdr = W5500SPICodec.udpHeader(ip: "192.168.1.10", port: 5000, payloadLength: 12)
        XCTAssertEqual(hdr, Data([192, 168, 1, 10, 0x13, 0x88, 0x00, 0x0C]))
    }

    func testSnapshotParsing() throws {
        let raw = "1 BF 04 192.168.1.100 255.255.255.0 192.168.1.1 00:08:DC:12:34:56 00 01 1 24 3 2 128 64 1|"
            + "0,1,17,8080,192.168.1.10,5000,2048,16,04;"
            + "1,2,22,9000,0.0.0.0,0,2048,0,00;"
            + "2,0,00,0,0.0.0.0,0,2048,0,00;"
            + "3,0,00,0,0.0.0.0,0,2048,0,00;"
            + "4,0,00,0,0.0.0.0,0,2048,0,00;"
            + "5,0,00,0,0.0.0.0,0,2048,0,00;"
            + "6,0,00,0,0.0.0.0,0,2048,0,00;"
            + "7,0,00,0,0.0.0.0,0,2048,0,00|"
            + "1:S0:OPEN:SR=13;2:S0:RX:16B"
        let snap = try W5500Snapshot.parse(raw)
        XCTAssertTrue(snap.linkUp)
        XCTAssertEqual(snap.version, 0x04)
        XCTAssertEqual(snap.phycfgr, 0xBF)
        XCTAssertEqual(snap.ipAddress, "192.168.1.100")
        XCTAssertTrue(snap.intAsserted)
        XCTAssertEqual(snap.activeSocketCount, 2)
        XCTAssertEqual(snap.sockets[0].state, .established)
        XCTAssertEqual(snap.sockets[0].localPort, 8080)
        XCTAssertEqual(snap.sockets[0].rxReceivedSize, 16)
        XCTAssertEqual(snap.sockets[1].state, .udp)
        XCTAssertEqual(snap.events.count, 2)

        XCTAssertThrowsError(try W5500Snapshot.parse("INVALID"))
    }

    func testWiringValidationAndJSONRoundTrip() throws {
        let w1 = ModuleSpec.template(.w5500)
        var w2 = ModuleSpec.template(.w5500)
        w2.name = "W5500 副本"
        XCTAssertEqual(try WiringValidator.validate([w1]).count, 1)
        XCTAssertThrowsError(try WiringValidator.validate([w1, w2]))

        // Conflict with generic SPI2 slave on PB12/PB13/PC2/PC3
        let spiSlave = ModuleSpec.template(.spi)
        XCTAssertThrowsError(try WiringValidator.validate([w1, spiSlave]))

        let data = try JSONEncoder().encode(w1)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.w5500, w1.w5500)
    }
}
