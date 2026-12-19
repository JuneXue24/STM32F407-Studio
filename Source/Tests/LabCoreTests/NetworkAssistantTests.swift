import XCTest
@testable import LabCore

final class NetworkAssistantTests: XCTestCase {
    func testDefaultConfigAndValidation() throws {
        let cfg = try NetworkAssistantConfiguration().checked()
        XCTAssertEqual(cfg.assistantName, "NetDebug-0")
        XCTAssertEqual(cfg.localIP, "192.168.1.10")
        XCTAssertEqual(cfg.sessions.count, 3)

        var dupTCPPort = NetworkAssistantConfiguration()
        dupTCPPort.sessions[1].localPort = dupTCPPort.sessions[0].localPort
        XCTAssertThrowsError(try dupTCPPort.checked())

        var badIP = NetworkAssistantConfiguration()
        badIP.localIP = "999.1.2.3"
        XCTAssertThrowsError(try badIP.checked())

        var empty = NetworkAssistantConfiguration()
        empty.sessions = []
        XCTAssertThrowsError(try empty.checked())
    }

    func testPayloadEncodingDecodingAndPreview() throws {
        let utf8 = try NetworkAssistantCodec.encodePayload("HELLO", hexMode: false, appendCRLF: true)
        XCTAssertEqual(utf8, Data("HELLO\r\n".utf8))
        XCTAssertEqual(NetworkAssistantCodec.previewText(utf8), "HELLO\\r\\n")

        let hex = try NetworkAssistantCodec.encodePayload("DE AD BE EF", hexMode: true)
        XCTAssertEqual(hex, Data([0xDE, 0xAD, 0xBE, 0xEF]))
        XCTAssertEqual(NetworkAssistantCodec.formatHex(hex), "DE AD BE EF")

        XCTAssertThrowsError(try NetworkAssistantCodec.encodePayload("123", hexMode: true))
        XCTAssertThrowsError(try NetworkAssistantCodec.encodePayload("", hexMode: false))
    }

    func testSnapshotParsingAndLogFiltering() throws {
        let raw = "NetDebug-0,192.168.1.10,1,1,3,3,2,3,12,18|0,TCP-Srv-8080,tcp_server,established,8080,192.168.1.100,5000,192.168.1.100,41234,1,1,8,8,1;1,TCP-Cli-5000,tcp_client,established,50100,192.168.1.100,5000,192.168.1.100,5000,0,0,0,0,1;2,UDP-Peer-9000,udp,bound,9000,192.168.1.100,9000,192.168.1.100,9000,1,2,4,10,0|1,0,SYS,tcp_server,192.168.1.100:41234,0,CONNECT;2,0,TX,tcp_server,192.168.1.100:41234,8,50494E472D544350;3,2,RX,udp,192.168.1.100:9000,6,5544502D4F4B"
        let snap = try NetworkAssistantSnapshot.parse(raw)
        XCTAssertEqual(snap.assistantName, "NetDebug-0")
        XCTAssertEqual(snap.activeSessionCount, 3)
        XCTAssertEqual(snap.sessions.count, 3)
        XCTAssertEqual(snap.logs.count, 3)
        XCTAssertEqual(snap.logs[1].displayPayload, "PING-TCP")
        XCTAssertEqual(snap.logs[2].displayPayload, "UDP-OK")

        let rxOnly = NetworkAssistantCodec.filterLogs(snap.logs, direction: .rx)
        XCTAssertEqual(rxOnly.count, 1)
        XCTAssertEqual(rxOnly[0].sessionId, 2)

        let queryMatch = NetworkAssistantCodec.filterLogs(snap.logs, query: "PING-TCP")
        XCTAssertEqual(queryMatch.count, 1)
        XCTAssertEqual(queryMatch[0].sequence, 2)
    }

    func testWiringValidationAndJSONRoundTrip() throws {
        let w5500 = ModuleSpec.template(.w5500)
        let phy = ModuleSpec.template(.ethernetPHY)
        let sw = ModuleSpec.template(.virtualSwitch)
        let na1 = ModuleSpec.template(.networkAssistant)
        var na2 = ModuleSpec.template(.networkAssistant)
        na2.name = "网络调试助手 2"

        XCTAssertEqual(try WiringValidator.validate([w5500, phy, sw, na1]).count, 4)
        XCTAssertThrowsError(try WiringValidator.validate([na1, na2]))

        let data = try JSONEncoder().encode(na1)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: data)
        XCTAssertEqual(decoded.kind, .networkAssistant)
        XCTAssertEqual(decoded.networkAssistant, na1.networkAssistant)
    }
}
