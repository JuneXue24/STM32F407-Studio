import XCTest
@testable import LabCore

final class MQTTTests: XCTestCase {
    func testLegacyTemplatePreservesSettings() throws {
        var spec = ModuleSpec.template(.mqttLab)
        spec.mqttLab = MQTTConfiguration(clientId: "custom-motor-42")
        let encoded = try JSONEncoder().encode(spec)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["mqtt"] = object.removeValue(forKey: "mqttLab")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ModuleSpec.self, from: legacy)
        XCTAssertEqual(decoded.mqttLab, spec.mqttLab)
    }

    func testConfigurationValidation() throws {
        let cfg = try MQTTConfiguration().checked()
        XCTAssertEqual(cfg.brokerName, "MQTT-Lab-0")
        XCTAssertEqual(cfg.brokerPort, 1883)
        XCTAssertEqual(cfg.subscriptions.count, 2)

        var badIP = MQTTConfiguration(); badIP.brokerIP = "999.1.1.1"
        XCTAssertThrowsError(try badIP.checked())

        var badLwt = MQTTConfiguration(); badLwt.lwtTopic = "stm32/+/status"
        XCTAssertThrowsError(try badLwt.checked())

        var badSub = MQTTConfiguration()
        badSub.subscriptions = [MQTTSubscriptionConfig(topicFilter: "stm32/#/cmd", qos: .qos0)]
        XCTAssertThrowsError(try badSub.checked())

        var dupSub = MQTTConfiguration()
        dupSub.subscriptions = [
            MQTTSubscriptionConfig(topicFilter: "stm32/cmd/#", qos: .qos0),
            MQTTSubscriptionConfig(topicFilter: "stm32/cmd/#", qos: .qos1)
        ]
        XCTAssertThrowsError(try dupSub.checked())
    }

    func testTopicWildcardMatchingAndProtocolPackets() throws {
        XCTAssertTrue(MQTTTopicMatcher.matches(filter: "stm32/cmd/#", topic: "stm32/cmd/led/1"))
        XCTAssertTrue(MQTTTopicMatcher.matches(filter: "stm32/telemetry/+", topic: "stm32/telemetry/temp"))
        XCTAssertFalse(MQTTTopicMatcher.matches(filter: "stm32/telemetry/+", topic: "stm32/telemetry/temp/raw"))
        XCTAssertFalse(MQTTTopicMatcher.isValidFilter("stm32/a+b/c"))
        XCTAssertFalse(MQTTTopicMatcher.isValidPublishTopic("stm32/cmd/#"))

        let encoded = try XCTUnwrap(MQTTTopicMatcher.encodeRemainingLength(321))
        XCTAssertEqual(encoded, Data([0xC1, 0x02]))
        let decoded = try XCTUnwrap(MQTTTopicMatcher.decodeRemainingLength(encoded))
        XCTAssertEqual(decoded.value, 321)
        XCTAssertEqual(decoded.consumed, 2)

        let conn = MQTTTopicMatcher.buildConnectPacket(clientId: "stm32", cleanSession: true, keepAlive: 60)
        XCTAssertEqual(conn[0], 0x10)
        XCTAssertEqual(conn[4], 0x4D) // 'M'

        let pub = MQTTTopicMatcher.buildPublishPacket(topic: "a/b", payload: Data("OK".utf8), qos: .qos1, retain: true, packetId: 7)
        XCTAssertEqual(pub[0], 0x33) // PUBLISH + QoS 1 + Retain
    }

    func testSnapshotParsingAndEventFiltering() throws {
        let raw = "MQTT-Lab-0,192.168.1.50,1883,stm32f407-node-01,reconnecting,0,60,1,3000,2,1,1,3,4,2|stm32/cmd/#,1,2;stm32/telemetry/+,0,2|stm32/status,1,7,6F66666C696E65|1,CONN,stm32f407-node-01,0,0,0,CONNACK_RESUME;2,PUB_TX,stm32/telemetry/temp,1,0,4,32362E34;3,LWT,stm32/status,1,1,7,6F66666C696E65"
        let snap = try MQTTSnapshot.parse(raw)
        XCTAssertEqual(snap.brokerName, "MQTT-Lab-0")
        XCTAssertEqual(snap.state, .reconnecting)
        XCTAssertEqual(snap.subscriptions.count, 2)
        XCTAssertEqual(snap.retainedMessages.count, 1)
        XCTAssertEqual(snap.retainedMessages[0].displayPayload, "offline")
        XCTAssertEqual(snap.events.count, 3)
        XCTAssertEqual(snap.events[1].displayPayload, "26.4")
        XCTAssertEqual(MQTTTopicMatcher.filterEvents(snap.events, eventType: .lwt).count, 1)
        XCTAssertEqual(MQTTTopicMatcher.filterEvents(snap.events, query: "26.4").count, 1)
        XCTAssertThrowsError(try MQTTSnapshot.parse("INVALID"))
    }

    func testWiringValidationAndCoexistence() throws {
        let mqtt1 = ModuleSpec.template(.mqttLab)
        var mqtt2 = ModuleSpec.template(.mqttLab); mqtt2.name = "MQTT 副本"
        let w5500 = ModuleSpec.template(.w5500)
        let phy = ModuleSpec.template(.ethernetPHY)
        let sw = ModuleSpec.template(.virtualSwitch)
        let na = ModuleSpec.template(.networkAssistant)

        XCTAssertEqual(try WiringValidator.validate([w5500, phy, sw, na, mqtt1]).count, 5)
        XCTAssertThrowsError(try WiringValidator.validate([mqtt1, mqtt2]))

        let roundTrip = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(mqtt1))
        XCTAssertEqual(roundTrip.mqttLab, mqtt1.mqttLab)
    }
}
