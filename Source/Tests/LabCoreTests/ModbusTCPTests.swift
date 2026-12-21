import XCTest
@testable import LabCore

final class ModbusTCPTests: XCTestCase {
    func testConfigurationValidation() throws {
        let valid = try ModbusTCPConfiguration().checked()
        XCTAssertEqual(valid.listenIP, "192.168.1.60")
        XCTAssertEqual(valid.listenPort, 502)
        XCTAssertEqual(valid.unitId, 1)

        var badIP = ModbusTCPConfiguration(); badIP.listenIP = "999.1.1.1"
        XCTAssertThrowsError(try badIP.checked())

        var badPort = ModbusTCPConfiguration(); badPort.listenPort = 70000
        XCTAssertThrowsError(try badPort.checked())

        var badUnit = ModbusTCPConfiguration(); badUnit.unitId = 248
        XCTAssertThrowsError(try badUnit.checked())

        var badReg = ModbusTCPConfiguration(); badReg.initialHoldingRegisters[40] = 1
        XCTAssertThrowsError(try badReg.checked())
    }

    func testMBAPFrameCodecAndRegisterParsing() throws {
        let req = ModbusTCPCodec.buildReadHoldingRegisters(transactionId: 0x001A, unitId: 1, start: 0, count: 2)
        XCTAssertEqual(req, Data([0x00, 0x1A, 0x00, 0x00, 0x00, 0x06, 0x01, 0x03, 0x00, 0x00, 0x00, 0x02]))
        let parsedReq = try ModbusTCPCodec.parseMBAPFrame(req)
        XCTAssertEqual(parsedReq.transactionId, 0x001A)
        XCTAssertEqual(parsedReq.protocolId, 0x0000)
        XCTAssertEqual(parsedReq.unitId, 1)
        XCTAssertEqual(parsedReq.functionCode, 0x03)

        let respPdu = Data([0x03, 0x04, 0x13, 0x88, 0x00, 0xFA]) // 5000, 250
        let resp = ModbusTCPCodec.buildMBAPFrame(transactionId: 0x001A, unitId: 1, pdu: respPdu)
        let parsedResp = try ModbusTCPCodec.parseMBAPFrame(resp)
        XCTAssertEqual(try ModbusTCPCodec.parseRegisterResponse(parsedResp), [5000, 250])

        let excPdu = Data([0x83, 0x02])
        let excFrame = try ModbusTCPCodec.parseMBAPFrame(ModbusTCPCodec.buildMBAPFrame(transactionId: 2, unitId: 1, pdu: excPdu))
        XCTAssertTrue(excFrame.isException)
        XCTAssertEqual(excFrame.exceptionCode, 0x02)
        XCTAssertThrowsError(try ModbusTCPCodec.parseRegisterResponse(excFrame))
    }

    func testSnapshotParsingAndLogFilter() throws {
        let coils = "1" + String(repeating: "0", count: 31)
        let dis = "11" + String(repeating: "0", count: 30)
        let hr = (["1388", "00FA"] + Array(repeating: "0000", count: 30)).joined(separator: ",")
        let ir = (["1383", "00F8"] + Array(repeating: "0000", count: 30)).joined(separator: ",")
        let logs = "1,1,192.168.1.100:50200,1,3,0,0,000100000006010300000002,000100000007010304138800FA;2,2,192.168.1.100:50200,1,3,1,2,000200000006010300200001,000200000003018302"
        let raw = "PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,2,1,1,0|\(coils)|\(dis)|\(hr)|\(ir)|\(logs)"
        let snap = try ModbusTCPSnapshot.parse(raw)
        XCTAssertEqual(snap.serverName, "PLC-ModbusTCP-0")
        XCTAssertTrue(snap.running)
        XCTAssertEqual(snap.holdingRegisters[0], 5000)
        XCTAssertEqual(snap.inputRegisters[0], 4995)
        XCTAssertEqual(snap.logs.count, 2)

        let onlyExc = ModbusTCPCodec.filterLogs(snap.logs, onlyExceptions: true)
        XCTAssertEqual(onlyExc.count, 1)
        XCTAssertEqual(onlyExc[0].exceptionCode, 2)
    }

    func testWiringCoexistenceAndSingleInstance() throws {
        let w5500 = ModuleSpec.template(.w5500)
        let mqtt = ModuleSpec.template(.mqttLab)
        let mbtcp1 = ModuleSpec.template(.modbusTCP)
        var mbtcp2 = ModuleSpec.template(.modbusTCP); mbtcp2.name = "Modbus TCP 副本"

        XCTAssertEqual(try WiringValidator.validate([w5500, mqtt, mbtcp1]).count, 3)
        XCTAssertThrowsError(try WiringValidator.validate([mbtcp1, mbtcp2]))

        let roundTrip = try JSONDecoder().decode(ModuleSpec.self, from: try JSONEncoder().encode(mbtcp1))
        XCTAssertEqual(roundTrip.modbusTCP, mbtcp1.modbusTCP)
    }

    func testStreamDiagnosticsAndNoAutonomousUpdates() throws {
        let diag = try ModbusTCPStreamDiagnostics.parse("8,96,88,6,1,1,1,1,1")
        XCTAssertEqual(diag.splitFrameReassemblies, 1)
        XCTAssertEqual(diag.coalescedFrameBatches, 1)
        XCTAssertEqual(diag.busyExceptions, 1)
        XCTAssertEqual(diag.badProtocolResponses, 1)
        XCTAssertThrowsError(try ModbusTCPStreamDiagnostics.parse("INVALID"))

        let coils = "1" + String(repeating: "0", count: 31)
        let hr = (["1388", "00FA", "0613", "0001"] + Array(repeating: "0000", count: 28)).joined(separator: ",")
        let before = try ModbusTCPSnapshot.parse("PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,7,5,2,0|\(coils)|\(coils)|\(hr)|\(hr)|-")
        let afterSame = before
        let afterMutated = try ModbusTCPSnapshot.parse("PLC-ModbusTCP-0,192.168.1.60,502,1,1,none,8,6,2,0|\(coils)|\(coils)|\(hr)|\(hr)|-")
        let mqttSnap = try MQTTSnapshot.parse("MQTT-Lab-0,192.168.1.50,1883,stm32f407-node-01,connected,0,60,0,3000,1,0,0,1,1,1|-|-|-")
        XCTAssertTrue(MQTTModbusSessionAudit.verifyNoAutonomousUpdates(beforeMqtt: mqttSnap, afterMqtt: mqttSnap, beforeModbus: before, afterModbus: afterSame).passed)
        XCTAssertFalse(MQTTModbusSessionAudit.verifyNoAutonomousUpdates(beforeMqtt: mqttSnap, afterMqtt: mqttSnap, beforeModbus: before, afterModbus: afterMutated).passed)
    }
}
